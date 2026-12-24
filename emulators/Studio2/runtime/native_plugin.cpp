#include "native_plugin.hpp"

#ifdef _WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#endif

namespace studio2 {

NativePluginLoadResult loadNativePlugin(const std::filesystem::path& path) {
    NativePluginLoadResult result;
#ifdef _WIN32
    HMODULE library = LoadLibraryW(path.c_str());
    if (!library) {
        result.error = "Cannot load native plugin";
        return result;
    }
    using Entry = Studio2DeviceApi* (*)(void);
    auto entry = reinterpret_cast<Entry>(
        GetProcAddress(library, "studio2_device_api"));
    if (!entry) {
        FreeLibrary(library);
        result.error = "Plugin does not export studio2_device_api";
        return result;
    }
    auto* api = entry();
    if (!api) {
        FreeLibrary(library);
        result.error = "Plugin returned null Device API";
        return result;
    }
    result.api = *api;
    if (!api->metadata || api->metadata()->abi_version != STUDIO2_DEVICE_ABI_VERSION) {
        FreeLibrary(library);
        result.error = "Native ABI version mismatch";
        return result;
    }
    result.ok = true;
    return result;
#else
    void* library = dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        result.error = dlerror() ? dlerror() : "Cannot load native plugin";
        return result;
    }
    using Entry = Studio2DeviceApi* (*)(void);
    auto entry = reinterpret_cast<Entry>(
        dlsym(library, "studio2_device_api"));
    if (!entry) {
        dlclose(library);
        result.error = "Plugin does not export studio2_device_api";
        return result;
    }
    auto* api = entry();
    if (!api || !api->metadata ||
        api->metadata()->abi_version != STUDIO2_DEVICE_ABI_VERSION) {
        dlclose(library);
        result.error = "Native ABI version mismatch";
        return result;
    }
    result.api = *api;
    result.ok = true;
    return result;
#endif
}

}
