#pragma once
#include "asr/engine.h"
namespace scribe {
struct Chunk { int64_t nextMs; bool eof; std::vector<Cue> cues; bool englishFallback=false; };
Chunk recognize(int fd, int track, int64_t fromMs, const std::string &root, const std::string &kind, const std::string &lang, int threads);
std::vector<int16_t> preview(int fd, int track, int64_t start, int64_t end);
void releaseEngine();
}
