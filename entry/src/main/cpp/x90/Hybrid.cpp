#include "Hybrid.h"
#include "SelfTest.h"
#include "asr/cues.h"
#include <algorithm>
#include <arm_neon.h>
#include <cmath>
#include <cstring>
#include <fstream>
#include <mindspore/model.h>
#include <stdexcept>

namespace scribe::x90 {
namespace {
using Vec = std::vector<float>;
constexpr int U = 294, D = 1024, T = 2350;
void check(bool b, const std::string &s) {
    if (!b) throw std::runtime_error(s);
}
size_t onlineDevice() {
    size_t n = 0;
    auto list = OH_AI_GetAllNNRTDeviceDescs(&n);
    size_t id = 0;
    std::string device;
    for (size_t i = 0; list && i < n; i++) {
        auto d = OH_AI_GetElementOfNNRTDeviceDescs(list, i);
        if (!d || OH_AI_GetTypeFromNNRTDeviceDesc(d) != OH_AI_NNRTDEVICE_ACCELERATOR) continue;
        auto name = OH_AI_GetNameFromNNRTDeviceDesc(d);
        if (name && std::string(name) == "NPU_ohos.boot.hardware.KirinX90A_v2_0") {
            id = OH_AI_GetDeviceIdFromNNRTDeviceDesc(d);
            device = name;
            break;
        }
    }
    if (list) OH_AI_DestroyAllNNRTDeviceDescs(&list);
    check(id && !device.empty(), "未找到麒麟 X90A 在线设备");
    return id;
}
struct Model {
    OH_AI_ContextHandle ctx = OH_AI_ContextCreate();
    OH_AI_ModelHandle model = OH_AI_ModelCreate();
    ~Model() {
        if (model) OH_AI_ModelDestroy(&model);
        if (ctx) OH_AI_ContextDestroy(&ctx);
    }
    void build(size_t id, const std::string &path) {
        check(ctx && model, "无法分配 NPU 模型");
        OH_AI_ContextSetThreadNum(ctx, 4);
        auto info = OH_AI_DeviceInfoCreate(OH_AI_DEVICETYPE_NNRT);
        check(info, "在线 NNRt 不可用");
        OH_AI_DeviceInfoSetDeviceId(info, id);
        if (OH_AI_DeviceInfoGetDeviceId(info) != id) {
            OH_AI_DeviceInfoDestroy(&info);
            throw std::runtime_error("NPU 设备不匹配");
        }
        OH_AI_DeviceInfoSetPerformanceMode(info, OH_AI_PERFORMANCE_HIGH);
        OH_AI_ContextAddDeviceInfo(ctx, info);
        check(OH_AI_ModelBuildFromFile(model, path.c_str(), OH_AI_MODELTYPE_MINDIR, ctx) == 0,
              "X90A 模型加载失败");
    }
};
struct Masks {
    Vec keep = Vec(U * U), bias = Vec(U * U, -10000.f), pad = Vec(U);
    void add(int at, int len) {
        for (int i = at; i < at + len; ++i) {
            pad[i] = 1;
            std::fill_n(keep.data() + i * U + at, len, 1.f);
            std::fill_n(bias.data() + i * U + at, len, 0.f);
        }
    }
};
struct Block {
    Model m;
    OH_AI_TensorHandleArray inputs{}, outputs{};
    std::string name;
    Block(size_t id, const std::string &dir, std::string file) : name(std::move(file)) {
        m.build(id, dir + "/" + name + ".ms");
        inputs = OH_AI_ModelGetInputs(m.model);
        outputs = OH_AI_ModelGetOutputs(m.model);
        check(inputs.handle_num > 0 && outputs.handle_num == 1, "stage arity " + name);
    }
    const float *step(const Vec &x, const Masks &mask) {
        bool haveX = false;
        for (size_t j = 0; j < inputs.handle_num; ++j) {
            auto tensor = inputs.handle_list[j];
            auto raw = OH_AI_TensorGetName(tensor);
            std::string key = raw ? raw : "";
            const Vec *v = nullptr;
            if (key == "x") {
                v = &x;
                haveX = true;
            }
            if (key == "padding_keep") v = &mask.pad;
            if (key == "attention_keep") v = &mask.keep;
            if (key == "attention_bias") v = &mask.bias;
            check(v && OH_AI_TensorGetDataType(tensor) == OH_AI_DATATYPE_NUMBERTYPE_FLOAT32 &&
                      OH_AI_TensorGetDataSize(tensor) == 4 * v->size(),
                  "input " + name + ":" + key);
            auto dst = OH_AI_TensorGetMutableData(tensor);
            check(dst, "empty input");
            std::memcpy(dst, v->data(), v->size() * 4);
        }
        check(haveX, "missing feature input");
        auto rc = OH_AI_ModelPredict(m.model, inputs, &outputs, nullptr, nullptr);
        check(!rc && outputs.handle_num == 1, "execution failed " + name);
        auto t = outputs.handle_list[0];
        check(OH_AI_TensorGetDataType(t) == OH_AI_DATATYPE_NUMBERTYPE_FLOAT32 &&
                  OH_AI_TensorGetDataSize(t) == 4 * U * D,
              "output " + name);
        auto src = static_cast<const float *>(OH_AI_TensorGetData(t));
        check(src, "empty output");
        return src;
    }
};

// Per-row FP32 normalization. No half-precision squaring of large residuals.
static void normalize(const Vec &src, Vec &dst, const float *w, int used) {
    for (int i = 0; i < used; i++) {
        auto p = src.data() + i * D;
        auto q = dst.data() + i * D;
        auto sum = vdupq_n_f32(0), sq = sum;
        for (int j = 0; j < D; j += 4) sum = vaddq_f32(sum, vld1q_f32(p + j));
        float mean = vaddvq_f32(sum) / D;
        for (int j = 0; j < D; j += 4) {
            auto c = vsubq_f32(vld1q_f32(p + j), vdupq_n_f32(mean));
            sq = vfmaq_f32(sq, c, c);
        }
        float inv = 1.f / std::sqrt(vaddvq_f32(sq) / D + 1.e-5f);
        for (int j = 0; j < D; j += 4) {
            auto c = vsubq_f32(vld1q_f32(p + j), vdupq_n_f32(mean));
            vst1q_f32(q + j, vfmaq_f32(vld1q_f32(w + D + j), vmulq_n_f32(c, inv), vld1q_f32(w + j)));
        }
    }
    std::fill(dst.begin() + used * D, dst.end(), 0.f);
}

} // namespace
struct Hybrid::Impl {
    std::unique_ptr<Block> pre;
    std::vector<std::unique_ptr<Block>> blocks;
    Vec scales;
    x90cpu::Parakeet decoder;
    explicit Impl(const std::string &models)
        : decoder(models + "/parakeet-v2", 1,
                  [](const float *, int64_t, Vec &) { throw std::logic_error("expected batch encoder"); }) {
        const auto dir = models + "/x90-v2";
        const auto device = onlineDevice();
        std::ifstream f(dir + "/norms.bin", std::ios::binary);
        scales.resize(24 * 10 * D);
        check(bool(f.read(reinterpret_cast<char *>(scales.data()), 4 * scales.size())),
              "读取归一化参数失败");
        pre = std::make_unique<Block>(device, dir, "pre");
        for (int i = 0; i < 24; ++i) {
            const std::string num = (i < 10 ? "0" : "") + std::to_string(i);
            for (std::string part : {"ffn1_", "attn_", "conv_", "ffn2_"})
                blocks.push_back(std::make_unique<Block>(device, dir, part + num));
        }
        Masks test;
        test.add(0, 188);
        checkAttention([&](const Vec &x) { return blocks[1]->step(x, test); });
    }
    void batch(const std::vector<Vec> &mel, std::vector<Vec> &result) {
        result.resize(mel.size());
        for (size_t first = 0; first < mel.size();) {
            Masks masks;
            Vec in(T * 128, 0.f);
            int used = 0;
            size_t last = first;
            std::vector<int> starts;
            for (; last < mel.size(); ++last) {
                const auto &a = mel[last];
                int n = a.size() / 128;
                int frames = (n + 7) / 8;
                check(n >= 1 && n <= T && a.size() == size_t(n * 128), "mel shape");
                // Four masked frames isolate both 9-tap depthwise convolutions and pre-encoder context.
                int start = used ? used + 4 : 0;
                if (start * 8 + n > T) break;
                for (int c = 0; c < 128; ++c)
                    for (int k = 0; k < n; ++k) in[(start * 8 + k) * 128 + c] = a[c * n + k];
                masks.add(start, frames);
                starts.push_back(start);
                used = start + frames;
            }
            check(first < last, "empty group");
            auto p = pre->step(in, masks);
            Vec x(p, p + U * D), z(U * D);
            for (int i = 0; i < 24; ++i) {

                const auto w = scales.data() + i * 10 * D;
                for (int k = 0; k < 4; ++k) {
                    normalize(x, z, w + k * 2 * D, used);
                    p = blocks[4 * i + k]->step(z, masks);
                    float coeff = k == 0 || k == 3 ? .5f : 1.f;
                    for (int j = 0; j < used * D; ++j) x[j] += p[j] * coeff;
                }
                normalize(x, z, w + 8 * D, used);
                x.swap(z);
            }
            for (size_t i = first; i < last; ++i) {
                int n = (mel[i].size() / 128 + 7) / 8;
                auto &y = result[i];
                y.resize(n * D);
                for (int t = 0; t < n; ++t)
                    for (int j = 0; j < D; ++j) y[j * n + t] = x[(starts[i - first] + t) * D + j];
            }
            first = last;
        }
    }
};
Hybrid::Hybrid(const std::string &models) : impl_(std::make_unique<Impl>(models)) {}
Hybrid::~Hybrid() = default;

std::vector<std::vector<Cue>> Hybrid::decode(const std::vector<x90cpu::Segment> &spans) {
    auto results = impl_->decoder.runBatch(
        spans, [this](const auto &inputs, auto &out) { impl_->batch(inputs, out); });
    std::vector<std::vector<Cue>> cues;
    cues.reserve(spans.size());
    for (size_t i = 0; i < spans.size(); ++i) {
        auto &r = results.at(i);
        std::vector<const char *> pieces;
        for (const auto &piece : r.tokens) pieces.push_back(piece.c_str());
        SherpaOnnxOfflineRecognizerResult result{};
        result.text = r.text.c_str();
        result.count = pieces.size();
        result.tokens_arr = pieces.data();
        result.timestamps = r.timestamps.data();
        cues.push_back(makeCues(result, (spans[i].samples + 15) / 16));
    }
    return cues;
}
} // namespace scribe::x90
