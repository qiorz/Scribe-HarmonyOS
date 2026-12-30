#pragma once

#include <cstdint>
#include <string>
#include <vector>

struct SherpaOnnxOfflineRecognizer;

namespace scribe {
struct TimedWord {
    int64_t startMs, endMs;
    std::string text;
};
struct Cue {
    int64_t startMs, endMs;
    std::string text;
    bool coarse = false;
    std::vector<TimedWord> words{};
};

// One caller at a time. Each decode accepts one 16 kHz mono speech region.
class Engine {
public:
    Engine();
    ~Engine();
    Engine(const Engine&) = delete;
    Engine& operator=(const Engine&) = delete;
    void load(const std::string& modelDir, const std::string& kind, const std::string& lang, int threads);
    std::vector<Cue> decode(const float* samples, int count);

private:
    const SherpaOnnxOfflineRecognizer* recognizer_ = nullptr;
    std::string streamLanguage_;
};
} // namespace scribe
