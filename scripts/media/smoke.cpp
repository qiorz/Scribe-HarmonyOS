#include "media/audio.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fcntl.h>
#include <stdexcept>
#include <string>
#include <unistd.h>

static int openMedia(const char* name) {
#ifdef O_BINARY
    int fd = open(name, O_RDONLY | O_BINARY);
#else
    int fd = open(name, O_RDONLY);
#endif
    assert(fd >= 0);
    assert(lseek(fd, 7, SEEK_SET) == 7);
    return fd;
}

static void verify(int fd, int index, int64_t start, float level) {
    int64_t total = 0;
    scribe::decodeAudio(fd, index, start, [&](const float* samples, int n, int64_t ms) {
        assert(n > 0 && ms == start + total / 16);
        for (int i = 0; i < n; ++i) assert(std::abs(samples[i] - level) < 0.001f);
        total += n;
        return true;
    });
    std::printf("stream=%d from=%lld samples=%lld\n", index, (long long)start, (long long)total);
    assert(total == (4000 - start) * 16);
    assert(lseek(fd, 0, SEEK_CUR) == 7);
}

static void publicFixtures() {
    for (const char* name : {"dual.mp4", "dual.mkv", "english.webm", "english.m4a", "english.ogg", "chinese.opus", "no_audio.mp4"}) {
        std::string path = std::string("../../fixtures/") + name;
        int fd = openMedia(path.c_str());
        auto streams = scribe::tracks(fd);
        int index = 0;
        if (std::string(name) == "no_audio.mp4") {
            assert(streams.empty()); close(fd); continue;
        }
        if (std::string(name).find("dual.") == 0) {
            assert(streams.size() == 2);
            index = std::string(name) == "dual.mkv" ? 2 : 1;
            assert(streams[index-1].language == "eng" && streams[index-1].index == index);
        } else {
            assert(streams.size() == 1); index = streams.front().index;
        }
        int64_t samples = 0, start = -1; double energy = 0;
        scribe::decodeAudio(fd, index, 2300, [&](const float* x, int n, int64_t ms) {
            if (!samples) start = ms;
            int count = std::min(n, int(16000 - samples));
            for (int i=0; i<count; ++i) energy += x[i]*x[i];
            samples += count; return samples < 16000;
        });
        std::printf("%s track=%d start=%lld samples=%lld energy=%.3f\n", name, index, (long long)start, (long long)samples, energy);
        assert(samples == 16000 && start >= 2300 && start <= 2310 && energy > 0 && std::isfinite(energy));
        assert(lseek(fd, 0, SEEK_CUR) == 7);
        close(fd);
    }
}

static void verifyAacTail(const char* path, int duration) {
    int fd = openMedia(path);
    const auto list = scribe::tracks(fd);
    assert(list.size() == 1 && list[0].durationMs == duration && list[0].codec == "aac");
    for (int from : {0, duration - 1300, 2345, duration - 1, duration, duration + 1}) {
        int64_t total = 0;
        scribe::detail::decodeSamples(fd, 0, from, [&](const float*, int n, int64_t sample) {
            assert(n > 0 && sample == 16 * from + total);
            total += n;
            return true;
        });
        const int expected = from >= duration ? 0 : (duration - from) * 16;
        std::printf("AAC from=%d samples=%lld expected=%d\n", from, (long long)total, expected);
        assert(total == expected && lseek(fd, 0, SEEK_CUR) == 7);
    }
    close(fd);
    std::puts("PASS AAC final partial frame, seek and EOF");
}

static void verifyFlacTail() {
    for (int from : {0, 203136, 219000, 222122, 222124}) {
        std::vector<float> expected;
        for (const char* name : {"clean.flac", "suffix.flac"}) {
            int fd = openMedia(name);
            std::vector<float> pcm;
            scribe::detail::decodeSamples(fd, 0, from, [&](const float* src, int n, int64_t sample) {
                assert(sample == from * 16 + int64_t(pcm.size()));
                pcm.insert(pcm.end(), src, src + n);
                return true;
            });
            assert(lseek(fd, 0, SEEK_CUR) == 7);
            close(fd);
            // Resampling phase after a seek may change the rounded end by one sample.
            if (!from) assert(pcm.size() == 3553969);
            else if (from >= 222124) assert(pcm.empty());
            else assert(std::abs(int64_t(pcm.size()) + from * 16 - 3553969) <= 1);
            if (!pcm.empty()) assert(std::abs(pcm.back() - .25f) < .001f);
            if (std::string(name) == "clean.flac") expected.swap(pcm);
            else assert(pcm == expected);
        }
    }
    for (const char* name : {"bad-crc.flac", "missing-frame.flac"}) {
        int fd = openMedia(name);
        for (int from : {0, 203136}) {
            try {
                scribe::decodeAudio(fd, 0, from, [](const float*, int, int64_t) { return true; });
                assert(false);
            } catch (const std::runtime_error&) {}
        }
        close(fd);
    }
    std::puts("PASS long FLAC, exact PCM with suffix, resume, EOF, CRC and missing frame");
}

int main() {
    std::setbuf(stdout, nullptr);
    verifyFlacTail();
    verifyAacTail("short-tail.m4a", 3009);
    verifyAacTail("resample-tail.m4a", 3010);
    if (access("../../fixtures/dual.mp4", R_OK) == 0) publicFixtures();
    int fd = openMedia("dual.mkv");
    auto list = scribe::tracks(fd);
    assert(list.size() == 2 && list[0].index == 1 && list[1].index == 2);
    assert(list[0].codec == "opus" && list[0].language == "eng" && list[0].title == "Voice");
    assert(list[1].codec == "pcm_s16le" && list[1].language == "jpn" && list[1].title == "Dub");
    assert(list[1].durationMs == 4000);
    verify(fd, 1, 0, 0.f);
    verify(fd, 2, 2345, 0.25f);
    // Use a fresh private directory. Never overwrite or remove a pre-existing file.
    char folder[] = "tmp/replay-XXXXXX";
    assert(mkdtemp(folder));
    char absolute[4096];
    assert(realpath(folder, absolute));
    const std::string cache = std::string(absolute) + "/selected.wav";
    try { scribe::cacheAudio(fd, 0, cache); assert(false); } catch (const std::runtime_error&) {}
    assert(access(cache.c_str(), F_OK) != 0);
    scribe::cacheAudio(fd, 2, cache);
    try { scribe::cacheAudio(fd, 1, cache); assert(false); } catch (const std::runtime_error&) {}
    int replay = openMedia(cache.c_str());
    auto saved = scribe::tracks(replay);
    assert(saved.size()==1 && saved[0].index==0 && saved[0].durationMs==4000);
    verify(replay, 0, 0, 0.25f);
    verify(replay, 0, 2345, 0.25f);
    close(replay);
    assert(unlink(cache.c_str()) == 0 && rmdir(absolute) == 0);
    std::puts("PASS selected track cache, no overwrite, failed cache cleanup and sample-accurate resume");
    int callbacks = 0;
    scribe::decodeAudio(fd, 2, 123, [&](const float*, int, int64_t ms) {
        assert(ms == 123);
        ++callbacks;
        return false;
    });
    assert(callbacks == 1);
    try {
        verify(fd, 0, 0, 0.f);
        assert(false);
    } catch (const std::runtime_error&) {}
    assert(lseek(fd, 0, SEEK_CUR) == 7);
    close(fd);
    fd = openMedia("voice.webm");
    verify(fd, -1, 2345, 0.f);
    close(fd);
    fd = openMedia("stereo.wav");
    verify(fd, 0, 0, 0.25f);
    verify(fd, 0, 2345, 0.25f);
    close(fd);
    std::puts("OK");
}
