#include "parakeet.h"
#include <future>
#if defined(__MINGW32__) && !defined(_stdcall)
#define _stdcall __stdcall  // ORT 1.16 uses the MSVC spelling in strict C++17.
#endif
#include "onnxruntime_cxx_api.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <complex>
#include <fstream>
#include <limits>
#include <stdexcept>
#include <type_traits>
#include <utility>
#ifdef _WIN32
#include <filesystem>
#endif

namespace x90cpu {
namespace {
using Clock = std::chrono::steady_clock;
double ms(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

constexpr int kBands = 128, kWindow = 400, kHop = 160, kFft = 512;
static_assert(kFft == 512, "Paired radix-4 FFT requires a 256-point complex transform");
constexpr int kWidth = 1024, kBlank = 1024, kHidden = 640;
constexpr double kPi = 3.14159265358979323846;
using Complex = std::complex<float>;

// Match the offline Sherpa NeMo transducer front end, not Whisper STFT.
struct Filterbank {
    std::array<float, kWindow> window{};
    std::array<int, kFft / 2> reversed{};
    std::array<Complex, kFft / 2> roots{}, split{};
    std::array<std::vector<std::pair<int, float>>, kBands> filters;

    Filterbank() {
        for (int i = 0; i < kWindow; ++i) {
            window[i] = static_cast<float>(std::pow(0.5 - 0.5 * std::cos(2 * kPi / (kWindow - 1) * i), 0.85));
        }
        for (int i = 0; i < kFft / 2; ++i) {
            reversed[i] = reversed[i / 4] / 4 + (i % 4) * (kFft / 8);
            roots[i] = std::polar(1.0, -4 * kPi * i / kFft);
            split[i] = std::polar(1.0, -kPi * (2.0 * i / kFft + 0.5));
        }

        // Slaney frequency scale, area-normalized triangles, 0..(Nyquist - 400 Hz).
        constexpr float step = 0.06875177742094911f;
        const float delta = (15 + 14.545078505785561f * std::log(7.6f)) / (kBands + 1);
        std::array<float, kBands + 2> edges{};
        for (int i = 0; i <= kBands + 1; ++i) {
            float mel = delta * i;
            edges[i] = static_cast<float>(mel <= 15 ? mel * (200.f / 3) : 1000 * std::exp((mel - 15) * step));
        }
        for (int b = 0; b < kBands; ++b) {
            float l = edges[b], c = edges[b + 1], r = edges[b + 2];
            for (int i = 0; i < kFft / 2; ++i) {
                float f = i * (16000.f / kFft);
                if (l < f && f < r) {
                    float w = std::min((f - l) / (c - l), (r - f) / (r - c));
                    filters[b].emplace_back(i, w * (2.f / (r - l)));
                }
            }
        }
    }

    std::vector<float> compute(const float* pcm, int n, int frames) const {
        std::vector<float> out(kBands * frames);
        for (int t = 0; t < frames; ++t) {
            std::array<Complex, kFft / 2> x{};
            float prev = 0;
            for (int i = 0; i < kWindow; ++i) {
                int j = t * kHop + (kHop - kWindow) / 2 + i;
                // snip_edges=false; reflect at both boundaries, repeating end samples.
                while (j < 0 || j >= n) j = j < 0 ? -1 - j : 2 * n - 1 - j;
                float s = pcm[j];
                float value = (s - 0.97f * (i ? prev : s)) * window[i];
                auto& pair = x[reversed[i / 2]];
                if (i % 2) pair.imag(value);
                else pair.real(value);
                prev = s;
            }
            // Radix-4 FFT of paired even/odd samples, followed by a real-spectrum split.
            for (int q = 1; q <= kFft / 8; q *= 4) {
                for (int base = 0; base < kFft / 2; base += q * 4) {
                    for (int i = 0; i < q; ++i) {
                        int k = i * (kFft / 8 / q);
                        auto p = x.data() + base + i;
                        Complex a = p[0], b = p[q] * roots[k];
                        Complex c = p[2 * q] * roots[2 * k], d = p[3 * q] * roots[3 * k];
                        Complex rot((b - d).imag(), -(b - d).real());
                        p[0] = (a + c) + (b + d);
                        p[q] = (a - c) + rot;
                        p[2 * q] = (a + c) - (b + d);
                        p[3 * q] = (a - c) - rot;
                    }
                }
            }
            // DC and Nyquist have zero weight in all 128 filters.
            for (int i = 1; i <= kFft / 4; ++i) {
                auto a = x[i], b = std::conj(x[kFft / 2 - i]);
                auto odd = (a - b) * split[i];
                x[i] = (a + b + odd) * 0.5f;
                x[kFft / 2 - i] = std::conj(a + b - odd) * 0.5f;
            }
            for (int b = 0; b < kBands; ++b) {
                float sum = 0;
                for (const auto& w : filters[b]) sum += w.second * std::norm(x[w.first]);
                out[b * frames + t] = std::log(sum + std::numeric_limits<float>::epsilon() / 2);
            }
        }
        for (int b = 0; b < kBands; ++b) {
            float* p = out.data() + b * frames;
            // Match Sherpa/Eigen column-mean reduction. Tiny rounding changes can
            // flip the dynamic INT8 quantizer at later encoder layers.
            float sum = p[0], variance = 0;
            int j = 1;
            for (; j + 3 < frames; j += 4) sum += (p[j] + p[j + 1]) + (p[j + 2] + p[j + 3]);
            for (; j < frames; ++j) sum += p[j];
            float mean = sum / frames;
            for (int i = 0; i < frames; ++i) variance += (p[i] - mean) * (p[i] - mean);
            float scale = 1.f / (std::sqrt(variance / frames) + 1e-5f);
            for (int i = 0; i < frames; ++i) p[i] = static_cast<float>((p[i] - mean) * scale);
        }
        return out;
    }
};

void require(bool valid, const char* message) {
    if (!valid) throw std::runtime_error(message);
}

void validateEncoding(const std::vector<float>& encoded, Stats& s) {
    s.encoded_frames = (s.mel_frames + 7) / 8;
    require(encoded.size() == static_cast<size_t>(s.encoded_frames * kWidth), "Bad encoder callback output size");
    require(std::all_of(encoded.begin(), encoded.end(), [](float f) { return std::isfinite(f); }),
            "Encoder returned non-finite values");
}

Ort::Session load(Ort::Env& env, const std::string& path, int threads, bool prepack = false) {
    Ort::SessionOptions opts;
    opts.SetIntraOpNumThreads(threads);
    opts.SetInterOpNumThreads(threads);
    if (!prepack) opts.AddConfigEntry("session.disable_prepacking", "1");
#ifdef _WIN32
    return Ort::Session(env, std::filesystem::u8path(path).c_str(), opts);
#else
    return Ort::Session(env, path.c_str(), opts);
#endif
}

template<class T>
Ort::Value tensor(T* data, std::initializer_list<int64_t> dims) {
    static const auto cpu = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    size_t count = 1;
    for (auto d : dims) count *= d;
    return Ort::Value::CreateTensor<T>(cpu, data, count, dims.begin(), dims.size());
}

template<class T>
const T* checked(const Ort::Value& value, std::initializer_list<int64_t> dims) {
    auto info = value.GetTensorTypeAndShapeInfo();
    require(info.GetElementType() == (std::is_same<T, float>::value ? ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT :
                                     ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64) &&
            info.GetShape() == std::vector<int64_t>(dims), "Unexpected Parakeet tensor shape or type");
    return value.GetTensorData<T>();
}
}  // namespace

struct Parakeet::Impl {
    Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "x90cpu"};
    Ort::Session encoder{nullptr}, decoder{nullptr}, joint{nullptr};
    Encode callback;
    Filterbank bank;
    std::vector<std::string> labels;

    Impl(const std::string& dir, int threads, Encode fn) : callback(std::move(fn)) {
        require(threads > 0, "Expected a positive CPU thread count");
#ifdef _WIN32
        std::ifstream input(std::filesystem::u8path(dir + "/tokens.txt"));
#else
        std::ifstream input(dir + "/tokens.txt");
#endif
        int id;
        std::string piece;
        while (input >> piece >> id) {
            require(id == static_cast<int>(labels.size()), "Unexpected Parakeet token ID");
            labels.push_back(piece);
        }
        require(labels.size() == kBlank + 1 && labels.back() == "<blk>", "Missing or invalid V2 tokens.txt");
        if (!callback) encoder = load(env, dir + "/encoder.int8.onnx", threads);
        decoder = load(env, dir + "/decoder.int8.onnx", threads, bool(callback));
        joint = load(env, dir + "/joiner.int8.onnx", threads, bool(callback));
    }

    std::vector<float> features(Segment segment, Stats& s) const {
        auto start = Clock::now();
        require(segment.pcm && segment.samples >= kHop / 2 && segment.samples <= 25 * 16000,
                "Expected 5 ms to 25 s of mono 16 kHz PCM");
        s.mel_frames = (segment.samples + kHop / 2) / kHop;
        auto mel = bank.compute(segment.pcm, static_cast<int>(segment.samples), static_cast<int>(s.mel_frames));
        require(std::all_of(mel.begin(), mel.end(), [](float f) { return std::isfinite(f); }),
                "Non-finite Parakeet features");
        s.mel_ms = ms(start);
        return mel;
    }

    void encode(std::vector<float>& mel, int64_t frames, std::vector<float>& out) {
        if (callback) {
            callback(mel.data(), frames, out);
            return;
        }
        const char* inputs[] = {"audio_signal", "length"};
        const char* outputs[] = {"outputs", "encoded_lengths"};
        Ort::Value values[] = {tensor(mel.data(), {1, kBands, frames}), tensor(&frames, {1})};
        auto result = encoder.Run(Ort::RunOptions{nullptr}, inputs, values, 2, outputs, 2);
        int64_t length = *checked<int64_t>(result[1], {1});
        require(length == (frames + 7) / 8, "Unexpected Parakeet encoder length");
        auto p = checked<float>(result[0], {1, kWidth, length});
        out.assign(p, p + length * kWidth);
    }

    void decode(const std::vector<float>& out, Result& r) {
        auto& s = r.stats;
        std::array<float, 2 * kHidden> h{}, c{};
        std::array<float, kHidden> prediction{};
        std::array<float, kWidth> frame{};
        auto predict = [&](int32_t token) {
            auto start = Clock::now();
            const char* inputs[] = {"targets", "target_length", "states.1", "onnx::Slice_3"};
            const char* outputs[] = {"outputs", "states", "162"};
            int32_t one = 1;
            Ort::Value values[] = {tensor(&token, {1, 1}), tensor(&one, {1}),
                                   tensor(h.data(), {2, 1, kHidden}), tensor(c.data(), {2, 1, kHidden})};
            auto result = decoder.Run(Ort::RunOptions{nullptr}, inputs, values, 4, outputs, 3);
            std::copy_n(checked<float>(result[0], {1, kHidden, 1}), kHidden, prediction.begin());
            std::copy_n(checked<float>(result[1], {2, 1, kHidden}), h.size(), h.begin());
            std::copy_n(checked<float>(result[2], {2, 1, kHidden}), c.size(), c.begin());
            s.decoder_ms += ms(start);
            ++s.decoder_calls;
        };
        predict(kBlank);
        int emissions = 0;
        for (int64_t t = 0; t < s.encoded_frames;) {
            auto start = Clock::now();
            for (int i = 0; i < kWidth; ++i) frame[i] = out[i * s.encoded_frames + t];
            const char* inputs[] = {"encoder_outputs", "decoder_outputs"};
            const char* outputs[] = {"outputs"};
            Ort::Value values[] = {tensor(frame.data(), {1, kWidth, 1}), tensor(prediction.data(), {1, kHidden, 1})};
            auto result = joint.Run(Ort::RunOptions{nullptr}, inputs, values, 2, outputs, 1);
            auto logits = checked<float>(result[0], {1, 1, 1, kBlank + 1 + 5});
            auto durations = logits + kBlank + 1;
            int id = static_cast<int>(std::max_element(logits, durations) - logits);
            int skip = static_cast<int>(std::max_element(durations, durations + 5) - durations);
            s.joint_ms += ms(start);
            ++s.joint_calls;
            if (id != kBlank) {
                r.ids.push_back(id);
                r.timestamps.push_back(static_cast<float>(t * 80) / 1000);
                const auto& piece = labels[id];
                r.tokens.push_back(piece);
                if (piece.compare(0, 3, "\xE2\x96\x81") == 0) {
                    if (!r.text.empty()) r.text += " ";
                    r.text.append(piece, 3);
                } else {
                    r.text += piece;
                }
                predict(id);
                ++emissions;
            }
            // A zero duration can emit another label without advancing the frame.
            if (skip == 0 && (id == kBlank || emissions >= 5)) skip = 1;
            if (skip) emissions = 0;
            t += skip;
        }
    }
};

Parakeet::Parakeet(const std::string& dir, int threads, Encode fn)
    : impl_(std::make_unique<Impl>(dir, threads, std::move(fn))) {}
Parakeet::~Parakeet() = default;

Result Parakeet::run(const float* pcm, size_t samples) {
    auto start = Clock::now();
    Result result;
    auto& s = result.stats;
    auto mel = impl_->features({pcm, samples}, s);
    auto encoderStart = Clock::now();
    std::vector<float> encoded;
    impl_->encode(mel, s.mel_frames, encoded);
    validateEncoding(encoded, s);
    s.encoder_ms = ms(encoderStart);
    impl_->decode(encoded, result);
    s.total_ms = ms(start);
    return result;
}

std::vector<Result> Parakeet::runBatch(const std::vector<Segment>& segments, BatchEncode fn) {
    if (segments.empty()) return {};
    require(static_cast<bool>(fn), "Missing batch encoder");
    std::vector<Result> results(segments.size());
    std::vector<std::vector<float>> mels, encoded;
    mels.reserve(segments.size());
    for (size_t i = 0; i < segments.size(); ++i) {
        mels.push_back(impl_->features(segments[i], results[i].stats));
    }

    auto encoderStart = Clock::now();
    fn(mels, encoded);
    require(encoded.size() == segments.size(), "Bad batch encoder output count");
    for (size_t i = 0; i < encoded.size(); ++i) validateEncoding(encoded[i], results[i].stats);
    results.front().stats.encoder_ms = ms(encoderStart);

    // One CPU ORT session per network. States and outputs belong to each segment;
    // concurrent Run calls never share a TDT state, cursor or scratch buffer.
    auto decode = [&](size_t i) {
        auto decodeStart = Clock::now();
        impl_->decode(encoded[i], results[i]);
        auto& s = results[i].stats;
        s.total_ms = s.mel_ms + s.encoder_ms + ms(decodeStart);
    };
    // Bound fan-out, use the caller as one worker and join even on exceptions.
    std::vector<std::future<void>> workers;
    const size_t lanes = std::min<size_t>(4, results.size());
    auto lane = [&, lanes](size_t offset) {
        for (size_t i = offset; i < results.size(); i += lanes) decode(i);
    };
    for (size_t i = 1; i < lanes; ++i) workers.push_back(std::async(std::launch::async, lane, i));
    lane(0);
    for (auto& worker : workers) worker.get();
    return results;
}
}  // namespace x90cpu
