#pragma once
#include "asr/engine.h"
#include <stdexcept>
namespace scribe {
struct MediaError : std::runtime_error { using std::runtime_error::runtime_error; };
struct Chunk { int64_t nextMs; bool eof; std::vector<Cue> cues; };
Chunk recognize(int fd, int track, int64_t fromMs, const std::string &root, const std::string &kind, const std::string &lang, int threads);
std::vector<int16_t> preview(int fd, int track, int64_t start, int64_t end);
void releaseEngine();
}
