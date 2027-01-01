#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace scribe {
struct Track {
    int index; // Absolute stream index, not the ordinal among audio tracks.
    std::string language, title, codec;
    int64_t durationMs; // Zero if unknown.
};

// The seekable file descriptor remains owned by the caller; its offset is unchanged.
std::vector<Track> tracks(int fd, std::string* container = nullptr);

// Exclusively create a mono PCM WAV; reopen it with stream index 0.
void cacheAudio(int fd, int trackIndex, const std::string& path);

namespace detail {
// Last callback argument is a sample position, not rounded milliseconds.
void decodeSamples(int fd, int trackIndex, int64_t fromMs,
                   const std::function<bool(const float*, int, int64_t)>& emit);
}

// -1 selects the preferred audio stream. Samples are mono 16 kHz, valid during
// emit only. The timestamp is the first sample on the global media timeline.
void decodeAudio(int fd, int trackIndex, int64_t fromMs,
                 const std::function<bool(const float*, int, int64_t)>& emit);
} // namespace scribe
