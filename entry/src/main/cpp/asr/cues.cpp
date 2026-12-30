#include "cues.h"

#include <algorithm>
#include <cmath>
#include <string_view>
#include <utility>

namespace scribe {
namespace {
using Result = SherpaOnnxOfflineRecognizerResult;
using View = std::string_view;

int64_t ms(double seconds, int64_t limit) {
    if (!std::isfinite(seconds) || seconds < 0) return -1;
    return std::llround(std::min(seconds * 1000, static_cast<double>(limit)));
}

bool space(char c) {
    return c == 32 || c == 9 || c == 10 || c == 13;
}

// Align segments or tokens to the final transcript; sherpa trims spaces
// on the full text but not necessarily on the individual pieces.
bool consume(View text, size_t& pos, View piece) {
    for (char c : piece) {
        if (space(c)) continue;
        while (pos < text.size() && space(text[pos])) ++pos;
        if (pos == text.size() || text[pos++] != c) return false;
    }
    return true;
}

std::vector<Cue> segments(const Result& r, int64_t limit) {
    if (!r.segment_texts_arr || !r.segment_timestamps || !r.segment_durations) return {};
    std::vector<Cue> cues;
    View text(r.text);
    size_t pos = 0;
    for (int i = 0; i < r.segment_count; ++i) {
        const char* piece = r.segment_texts_arr[i];
        if (!piece || !*piece) continue;
        double t = r.segment_timestamps[i];
        auto start = ms(t, limit);
        auto end = ms(t + r.segment_durations[i], limit);
        if (start < 0 || end <= start || (!cues.empty() && start < cues.back().endMs)) return {};
        size_t begin = pos;
        if (!consume(text, pos, piece)) return {};
        if (pos > begin) cues.push_back({start, end, std::string(text.substr(begin, pos - begin))});
    }
    // Some Whisper outputs have trailing text without a closing timestamp.
    if (cues.empty()) return {};
    for (char c : text.substr(pos)) if (!space(c)) return {};
    cues.back().text += text.substr(pos);
    return cues;
}

bool sentenceEnd(View s) {
    while (!s.empty() && space(s.back())) s.remove_suffix(1);
    for (View mark : {".", "!", "?", "。", "！", "？", "；", ";", "…"}) {
        if (s.size() >= mark.size() && s.substr(s.size() - mark.size()) == mark) return true;
    }
    return false;
}

// Match model tokens to the final, normalized text. Only ignore whitespace;
// if real characters differ, do not guess positions or replace the transcript.
std::vector<Cue> tokens(const Result& r, int64_t limit) {
    if (!r.tokens_arr || !r.timestamps || r.count <= 0) return {};
    View text(r.text);
    std::vector<Cue> cues;
    size_t begin = 0, pos = 0;
    int64_t start = ms(r.timestamps[0], limit), previous = start;
    int64_t wordStart = start;
    size_t wordBegin = 0;
    std::vector<TimedWord> words;
    if (start < 0 || start >= limit) return {};
    for (int i = 0; i < r.count; ++i) {
        if (!r.tokens_arr[i]) return {};
        View token(r.tokens_arr[i]);
        if (token.substr(0, 3) == "▁") token.remove_prefix(3);
        if (!consume(text, pos, token)) return {};
        const bool last = i + 1 == r.count;
        const auto next = last ? limit : ms(r.timestamps[i + 1], limit);
        if (next < previous) return {};
        // Never cut a byte-level BPE fragment or an unfinished Latin word.
        const bool boundary = pos > begin && pos < text.size() &&
            (space(text[pos]) || static_cast<unsigned char>(text[pos]) >= 0xC0 ||
             (static_cast<unsigned char>(text[pos]) < 0x80 && static_cast<unsigned char>(text[pos-1]) >= 0x80));
        if (last) {
            while (pos < text.size() && space(text[pos])) ++pos;
            if (pos != text.size()) return {};
        }
        // Keep every safe, strictly timed word boundary for the ArkTS layout pass.
        // The enclosing native cue remains usable by standalone native clients.
        if (last || (boundary && next > wordStart && next < limit)) {
            auto end = next;
            if (r.durations && r.durations[i] > 0) {
                auto stop = ms(double(r.timestamps[i]) + r.durations[i], limit);
                if (stop > wordStart) end = std::min(end, stop);
            }
            if (pos > wordBegin && end > wordStart) {
                words.push_back({wordStart, end, std::string(text.substr(wordBegin, pos - wordBegin))});
                wordBegin = pos;
                wordStart = next;
            }
            if (!words.empty() && (last || sentenceEnd(text.substr(begin, pos - begin)) ||
                next - previous >= 650 || next - start >= 5500 || pos - begin >= 72)) {
                cues.push_back({start, words.back().endMs, std::string(text.substr(begin, pos - begin)),
                                false, std::move(words)});
                words.clear();
                begin = pos;
                start = next;
            }
        }
        previous = next;
    }
    return cues;
}
} // namespace

std::vector<Cue> makeCues(const Result& result, int64_t durationMs) {
    if (!result.text || !*result.text || durationMs <= 0) return {};
    auto cues = segments(result, durationMs);
    if (cues.empty()) cues = tokens(result, durationMs);
    if (cues.empty()) cues.push_back({0, durationMs, result.text, true});
    return cues;
}
} // namespace scribe
