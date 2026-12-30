#include <neural_network_runtime/neural_network_core.h>
#include <dlfcn.h>
#include <string>
#include <sstream>

std::string probe() {
    std::ostringstream out;
    static void *h = dlopen("libhiai_foundation.so", RTLD_NOW | RTLD_LOCAL);
    auto version = h ? reinterpret_cast<const char*(*)()>(dlsym(h, "HMS_HiAI_GetVersion")) : nullptr;
    const char* v = version ? version() : nullptr;
    out << "HiAI " << (v ? v : "unavailable");
    static void *core = dlopen("libneural_network_core.so", RTLD_NOW | RTLD_LOCAL);
    if (!core) return out.str() + " · NNRt unavailable";
    auto devices = reinterpret_cast<decltype(&OH_NNDevice_GetAllDevicesID)>(dlsym(core, "OH_NNDevice_GetAllDevicesID"));
    auto getName = reinterpret_cast<decltype(&OH_NNDevice_GetName)>(dlsym(core, "OH_NNDevice_GetName"));
    auto getType = reinterpret_cast<decltype(&OH_NNDevice_GetType)>(dlsym(core, "OH_NNDevice_GetType"));
    if (!devices || !getName || !getType) return out.str() + " · NNRt API unavailable";
    const size_t *ids = nullptr; uint32_t count = 0;
    const auto rc = devices(&ids, &count);
    out << " · NNRt rc=" << int(rc) << " count=" << count;
    for (uint32_t i=0; i<count && ids; i++) {
        const char *name = nullptr; OH_NN_DeviceType type = OH_NN_OTHERS;
        getName(ids[i], &name); getType(ids[i], &type);
        out << " · " << (name ? name : "?") << " [type " << int(type) << "]";
    }
    return out.str();
}
