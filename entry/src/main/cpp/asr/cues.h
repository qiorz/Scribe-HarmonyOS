#pragma once
#include "engine.h"
#include "sherpa-onnx/c-api/c-api.h"

namespace scribe {
std::vector<Cue> makeCues(const SherpaOnnxOfflineRecognizerResult& result, int64_t durationMs);
} // namespace scribe
