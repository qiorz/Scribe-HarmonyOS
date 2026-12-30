#pragma once
#include <cmath>
#include <cstdint>
#include <stdexcept>
#include <vector>

namespace scribe::x90 {
// Reference: scripts/x90/weights/selftest.py (independent Windows Lite CPU).
// Exercise the first masked attention graph, including relative shift, before ASR.
template<class Run> void checkAttention(Run run) {
    std::vector<float> x(294 * 1024);
    for (uint32_t i = 0; i < x.size(); ++i) {
        uint32_t v = i * 1664525u + 1013904223u;
        x[i] = (static_cast<int>(v >> 24) - 128) / 4096.f;
    }
    struct Sample { size_t offset; float expected; };
    constexpr Sample samples[] = {
        {454, 1.58703613e+00f},
        {181, 1.62917244e+00f},
        {861, 1.74238884e+00f},
        {37841, 1.50514936e+00f},
        {37318, 1.56162012e+00f},
        {37725, 1.85072911e+00f},
        {92113, 1.56226432e+00f},
        {91590, 1.62669945e+00f},
        {91997, 1.78427255e+00f},
        {144859, 1.66862631e+00f},
        {144565, 1.70907378e+00f},
        {145245, 1.76459348e+00f},
        {191669, 1.64341617e+00f},
        {191942, 1.80356717e+00f},
        {192349, 1.88238072e+00f},
    };
    const float* y = run(x);
    for (auto s : samples) {
        if (!(std::abs(y[s.offset] - s.expected) <= .04f))
            throw std::runtime_error("X90A 注意力数值自检失败");
    }
}
} // namespace scribe::x90
