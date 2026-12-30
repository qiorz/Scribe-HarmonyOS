#include "engine.h"
#include "cues.h"

#include <deque>
#include <fstream>
#include <memory>
#include <stdexcept>

namespace scribe {
namespace {
constexpr int kRate = 16000;

std::string qwenHint(const std::string& lang) {
    if (lang == "zh") return "Chinese";
    if (lang == "en") return "English";
    if (lang == "ja") return "Japanese";
    if (lang == "ko") return "Korean";
    if (lang == "yue") return "Cantonese";
    return {}; // Allow Qwen to detect other languages.
}
} // namespace

Engine::Engine() = default;

Engine::~Engine() {
    if (recognizer_) SherpaOnnxDestroyOfflineRecognizer(recognizer_);
}

void Engine::load(const std::string& modelDir, const std::string& kind, const std::string& lang, int threads) {
    if (modelDir.empty() || threads <= 0) throw std::runtime_error("Invalid ASR settings");
    // Keep all C strings alive until CreateOfflineRecognizer copies the config.
    std::deque<std::string> files;
    auto file = [&](const char* name) {
        files.push_back(modelDir + "/" + name);
        std::ifstream input(files.back(), std::ios::binary);
        if (!input || input.peek() == EOF) throw std::runtime_error("Missing or empty ASR file: " + files.back());
        return files.back().c_str();
    };

    SherpaOnnxOfflineRecognizerConfig config{};
    config.feat_config.sample_rate = kRate;
    config.feat_config.feature_dim = 80;
    config.decoding_method = "greedy_search";
    auto& model = config.model_config;
    model.num_threads = threads;
    std::string provider = "cpu";
    std::string language;
    std::string tokenizer = modelDir + "/tokenizer";
    if (kind == "base" || kind == "small") {
        model.whisper.encoder = file("encoder.int8.onnx");
        model.whisper.decoder = file("decoder.int8.onnx");
        // Only the per-stream API checks unknown language IDs before decoding.
        if (lang != "auto") language = lang == "yue" ? "zh" : lang;
        model.whisper.task = "transcribe";
        model.whisper.enable_segment_timestamps = 1;
    } else if (kind == "sensevoice") {
        model.sense_voice.model = file("model.int8.onnx");
        model.sense_voice.language = lang.empty() ? "auto" : lang.c_str();
        model.sense_voice.use_itn = 1;
    } else if (kind == "parakeet-v2" || kind == "parakeet-ultra") {
        model.transducer.encoder = file("encoder.int8.onnx");
        model.transducer.decoder = file("decoder.int8.onnx");
        model.transducer.joiner = file("joiner.int8.onnx");
        model.model_type = "nemo_transducer";
        file("encoder.int8.weights"); // External weights are read by ONNX Runtime.
        provider += std::string(":") + file("ort.config");
    } else if (kind == "firered-ctc") {
        model.fire_red_asr_ctc.model = file("model.int8.onnx");
    } else if (kind == "qwen3-06") {
        language = qwenHint(lang);
        model.qwen3_asr.conv_frontend = file("conv_frontend.onnx");
        model.qwen3_asr.encoder = file("encoder.int8.onnx");
        model.qwen3_asr.decoder = file("decoder.int8.onnx");
        file("tokenizer/vocab.json");
        file("tokenizer/merges.txt");
        file("tokenizer/tokenizer_config.json");
        model.qwen3_asr.tokenizer = tokenizer.c_str();
        model.qwen3_asr.max_total_len = 512;
        model.qwen3_asr.max_new_tokens = 256;
    } else {
        throw std::runtime_error("Unknown ASR model: " + kind);
    }
    model.provider = provider.c_str();
    if (kind != "qwen3-06") model.tokens = file("tokens.txt");

    // Do not hold two large ONNX sessions concurrently during model changes.
    if (recognizer_) SherpaOnnxDestroyOfflineRecognizer(recognizer_);
    recognizer_ = nullptr;
    streamLanguage_ = language;
    recognizer_ = SherpaOnnxCreateOfflineRecognizer(&config);
    if (!recognizer_) throw std::runtime_error("Failed to load ASR model: " + kind);
}

std::vector<Cue> Engine::decode(const float* samples, int count) {
    if (!recognizer_) throw std::runtime_error("ASR model not loaded");
    if (!samples || count <= 0 || count > 25 * kRate) throw std::runtime_error("Invalid ASR audio region");
    std::unique_ptr<const SherpaOnnxOfflineStream, decltype(&SherpaOnnxDestroyOfflineStream)> stream(
        SherpaOnnxCreateOfflineStream(recognizer_), SherpaOnnxDestroyOfflineStream);
    if (!stream) throw std::runtime_error("Failed to create ASR stream");
    if (!streamLanguage_.empty()) {
        SherpaOnnxOfflineStreamSetOption(stream.get(), "language", streamLanguage_.c_str());
    }
    // Short CJK utterances can exceed Whisper’s default six BPE tokens/s,
    // especially with segment timestamps. Other decoders ignore this option.
    SherpaOnnxOfflineStreamSetOption(stream.get(), "max_tokens_per_second", "12");
    SherpaOnnxAcceptWaveformOffline(stream.get(), kRate, samples, count);
    SherpaOnnxDecodeOfflineStream(recognizer_, stream.get());
    std::unique_ptr<const SherpaOnnxOfflineRecognizerResult, decltype(&SherpaOnnxDestroyOfflineRecognizerResult)>
        result(SherpaOnnxGetOfflineStreamResult(stream.get()), SherpaOnnxDestroyOfflineRecognizerResult);
    if (!result || !result->text) throw std::runtime_error("Missing ASR result");
    return makeCues(*result, (count + 15) / 16);
}
} // namespace scribe
