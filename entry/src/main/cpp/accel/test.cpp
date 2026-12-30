#include "test.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <dlfcn.h>
#include <iomanip>
#include <memory>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <vector>
#include <neural_network_runtime/neural_network_runtime.h>

namespace scribe {
namespace {
using Clock = std::chrono::steady_clock;
constexpr int rows = 64, inner = 128, cols = 64, runs = 5;

double elapsed(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

void check(OH_NN_ReturnCode code, const char* step) {
    if (code != OH_NN_SUCCESS) {
        throw std::runtime_error(std::string(step) + " 返回错误码 " + std::to_string(code));
    }
}

// Pin both libraries for the process: NNRT backends may register callbacks.
void* symbol(const char* name) {
    static void* core = dlopen("libneural_network_core.so", RTLD_NOW | RTLD_LOCAL);
    static void* runtime = dlopen("libneural_network_runtime.so", RTLD_NOW | RTLD_LOCAL);
    if (!core || !runtime) throw std::runtime_error("系统缺少 NNRT 核心库或运行库");
    void* ptr = dlsym(core, name);
    if (!ptr) ptr = dlsym(runtime, name);
    if (!ptr) throw std::runtime_error(std::string("缺少 NNRT 接口 ") + name);
    return ptr;
}

#define NN(fn) reinterpret_cast<decltype(&OH_NN##fn)>(symbol("OH_NN" #fn))
#define CALL(fn, ...) check(NN(fn)(__VA_ARGS__), #fn)

template <class T, class Destroy, class Create, class... Args>
auto makeHandle(Destroy destroy, Create create, const char* label, Args... args) {
    auto release = [destroy](T* ptr) { destroy(&ptr); };
    T* ptr = create(args...);
    if (!ptr) throw std::runtime_error(std::string(label) + " 创建失败");
    return std::unique_ptr<T, decltype(release)>(ptr, release);
}

void matrix(OH_NNModel* model, const char* name, int32_t m, int32_t n) {
    auto desc = makeHandle<NN_TensorDesc>(NN(TensorDesc_Destroy), NN(TensorDesc_Create), name);
    const int32_t shape[]{m, n};
    CALL(TensorDesc_SetName, desc.get(), name);
    CALL(TensorDesc_SetDataType, desc.get(), OH_NN_FLOAT32);
    CALL(TensorDesc_SetShape, desc.get(), shape, 2);
    CALL(TensorDesc_SetFormat, desc.get(), OH_NN_FORMAT_NHWC);
    CALL(Model_AddTensorToModel, model, desc.get());
}

struct Buffer {
    using DescFn = decltype(&OH_NNExecutor_CreateInputTensorDesc);
    std::shared_ptr<NN_TensorDesc> desc;
    std::shared_ptr<NN_Tensor> tensor;
    void* data;

    Buffer(OH_NNExecutor* executor, size_t device, DescFn create, size_t bytes)
        : desc(makeHandle<NN_TensorDesc>(NN(TensorDesc_Destroy), create, "执行张量描述", executor, 0)),
          tensor(makeHandle<NN_Tensor>(NN(Tensor_Destroy), NN(Tensor_Create), "执行张量", device, desc.get())) {
        size_t size = 0;
        OH_NN_DataType type = OH_NN_UNKNOWN;
        CALL(TensorDesc_GetDataType, desc.get(), &type);
        CALL(Tensor_GetSize, tensor.get(), &size);
        data = NN(Tensor_GetDataBuffer)(tensor.get());
        if (!data || type != OH_NN_FLOAT32 || size < bytes) {
            throw std::runtime_error("执行张量地址、精度或容量不符合预期");
        }
    }
};

std::string run(size_t device) {
    std::vector<float> x(rows * inner), weights(inner * cols), ref(rows * cols), result(rows * cols);
    for (size_t i = 0; i < weights.size(); ++i) {
        weights[i] = (static_cast<int>((i * 37 + i / cols) % 31) - 15) / 64.f;
    }
    auto model = makeHandle<OH_NNModel>(NN(Model_Destroy), NN(Model_Construct), "模型");
    matrix(model.get(), "input", rows, inner);
    matrix(model.get(), "weight", inner, cols);
    matrix(model.get(), "output", rows, cols);
    CALL(Model_SetTensorData, model.get(), 1, weights.data(), weights.size() * sizeof(float));
    uint32_t operands[]{0, 1}, output[]{2};
    OH_NN_UInt32Array params{nullptr, 0}, inputs{operands, 2}, outputs{output, 1}, external{operands, 1};
    // Empty parameters select the default MatMul: no transposition or activation.
    CALL(Model_AddOperation, model.get(), OH_NN_OPS_MATMUL, &params, &inputs, &outputs);
    CALL(Model_SpecifyInputsAndOutputs, model.get(), &external, &outputs);
    CALL(Model_Finish, model.get());
    const bool* supported = nullptr;
    uint32_t count = 0;
    CALL(Model_GetAvailableOperations, model.get(), device, &supported, &count);
    if (!supported || count != 1 || !supported[0]) throw std::runtime_error("不支持此 MatMul 图");

    auto compilation = makeHandle<OH_NNCompilation>(NN(Compilation_Destroy), NN(Compilation_Construct),
                                                    "编译器", model.get());
    CALL(Compilation_SetDevice, compilation.get(), device);
    auto start = Clock::now();
    CALL(Compilation_Build, compilation.get());
    const double buildMs = elapsed(start);
    auto executor = makeHandle<OH_NNExecutor>(NN(Executor_Destroy), NN(Executor_Construct),
                                              "执行器", compilation.get());
    Buffer in(executor.get(), device, NN(Executor_CreateInputTensorDesc), x.size() * sizeof(float));
    Buffer out(executor.get(), device, NN(Executor_CreateOutputTensorDesc), result.size() * sizeof(float));
    NN_Tensor* args[]{in.tensor.get()};
    NN_Tensor* results[]{out.tensor.get()};
    auto infer = NN(Executor_RunSync);
    double deviceMs = 0, cpuMs = 0;
    float maxError = 0;
    for (int pass = 0; pass <= runs; ++pass) {
        for (size_t i = 0; i < x.size(); ++i) {
            x[i] = (static_cast<int>((i * 17 + pass * 5) % 29) - 14) / 64.f;
        }
        std::memcpy(in.data, x.data(), x.size() * sizeof(float));
        start = Clock::now();
        auto status = infer(executor.get(), args, 1, results, 1);
        const double duration = elapsed(start);
        check(status, "Executor_RunSync");
        std::memcpy(result.data(), out.data, result.size() * sizeof(float));
        start = Clock::now();
        std::fill(ref.begin(), ref.end(), 0.f);
        for (int r = 0; r < rows; ++r) {
            for (int k = 0; k < inner; ++k) {
                for (int c = 0; c < cols; ++c) {
                    ref[r * cols + c] += x[r * inner + k] * weights[k * cols + c];
                }
            }
        }
        const double reference = elapsed(start);
        if (pass) { deviceMs += duration; cpuMs += reference; }
        for (size_t i = 0; i < result.size(); ++i) {
            if (!std::isfinite(result[i])) throw std::runtime_error("推理结果含非有限值");
            maxError = std::max(maxError, std::abs(result[i] - ref[i]));
        }
    }
    std::ostringstream text;
    text << (maxError <= 0.01f ? "数值通过" : "数值不符")
         << "，最大绝对误差 " << maxError << std::fixed << std::setprecision(3)
         << "；编译 " << buildMs << " ms，预热后 " << runs << " 次均值：RunSync "
         << deviceMs / runs << " ms，CPU 朴素参考 " << cpuMs / runs << " ms";
    return text.str();
}

std::string probe() {
    const size_t* ids = nullptr;
    uint32_t count = 0;
    CALL(Device_GetAllDevicesID, &ids, &count);
    if (!ids || !count) return "NNRT 未发现可用设备";
    std::ostringstream report;
    report << "MatMul FP32 64×128×64（仅测算子，不代表语音模型加速）";
    bool found = false;
    for (size_t id : std::vector<size_t>(ids, ids + count)) {
        OH_NN_DeviceType type = OH_NN_OTHERS;
        auto status = NN(Device_GetType)(id, &type);
        if (status != OH_NN_SUCCESS) {
            report << "\n设备 " << id << " 查询类型失败：" << status;
            continue;
        }
        if (type != OH_NN_ACCELERATOR) continue;
        found = true;
        const char* name = nullptr;
        report << "\n加速器 " << id;
        if (NN(Device_GetName)(id, &name) == OH_NN_SUCCESS && name) report << " " << name;
        report << "：";
        // QXS-W00 API 26: querying this backend crashes inside NNBackend::GetSupportedOperation.
        // A native signal cannot be caught by the normal error handling below.
        if (!name || std::strcmp(name, "HIAI_F") == 0) {
            report << "为避免系统运行库异常，未调用原生 MatMul 支持查询；编码器另测";
            continue;
        }
        try { report << run(id); }
        catch (const std::exception& e) { report << e.what(); }
    }
    if (!found) report << "\n未发现 OH_NN_ACCELERATOR，未执行推理";
    return report.str();
}
#undef CALL
#undef NN
} // namespace

std::string testAccel() {
    try {
        static std::mutex lock;
        std::unique_lock<std::mutex> guard(lock, std::try_to_lock);
        if (!guard) return "NNRT 测试正在进行";
        return probe();
    } catch (const std::exception& e) {
        return std::string("NNRT 不可用：") + e.what();
    } catch (...) {
        return "NNRT 测试异常";
    }
}
} // namespace scribe
