#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace x90cpu {
struct Stats {
    double mel_ms = 0, encoder_ms = 0, decoder_ms = 0, joint_ms = 0, total_ms = 0;
    int64_t mel_frames = 0, encoded_frames = 0, decoder_calls = 0, joint_calls = 0;
};
struct Result {
    std::string text;
    std::vector<int> ids;
    std::vector<std::string> tokens;  // SentencePiece pieces
    std::vector<float> timestamps;    // token starts in seconds
    Stats stats;
};

// float32 [1,128,T] -> [1,1024,U] contiguous channel-major, no padding.
// Throw std::runtime_error on failure. Encoder data belongs to the caller.
using Encode = std::function<void(const float* mel, int64_t T, std::vector<float>& encoded)>;
struct Segment {
    const float* pcm;
    size_t samples;
};
// Fill the initially empty output in input order, with no padding in either vector.
using BatchEncode = std::function<void(const std::vector<std::vector<float>>& mels,
                                      std::vector<std::vector<float>>& encoded)>;

class Parakeet {
public:
    // Pass an encoder to skip loading encoder.int8.onnx entirely.
    // All loaded ORT sessions share the same thread count; use 1 per concurrent hybrid lane.
    Parakeet(const std::string& model_dir, int threads, Encode encoder = {});
    ~Parakeet();
    // Mono 16 kHz normalized PCM, 80..400000 samples. Serialize calls per instance.
    Result run(const float* pcm, size_t samples);
    // Independent features and decoder states; one synchronous callback per nonempty batch.
    // Only the first result includes the shared encoder time in encoder_ms and total_ms.
    std::vector<Result> runBatch(const std::vector<Segment>& segments, BatchEncode fn);
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}  // namespace x90cpu
