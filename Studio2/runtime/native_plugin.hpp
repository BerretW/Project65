#pragma once

#include "studio2_device_abi.h"
#include <filesystem>
#include <string>

namespace studio2 {

struct NativePluginLoadResult {
    bool ok = false;
    std::string error;
    Studio2DeviceApi api{};
};

NativePluginLoadResult loadNativePlugin(const std::filesystem::path& path);

}
