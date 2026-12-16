#include "native_plugin.hpp"

#include <iostream>
#include <filesystem>

int main(int argc, char** argv) {
    if (argc != 2)
        return 1;
    const auto result = studio2::loadNativePlugin(argv[1]);
    if (!result.ok)
        return 2;
    if (!result.api.metadata ||
        result.api.metadata()->abi_version != STUDIO2_DEVICE_ABI_VERSION)
        return 3;
    Studio2DeviceHandle* handle = nullptr;
    if (!result.api.create || result.api.create(&handle) != STUDIO2_OK || !handle)
        return 4;
    if (result.api.reset && result.api.reset(handle) != STUDIO2_OK)
        return 5;
    if (result.api.destroy && result.api.destroy(handle) != STUDIO2_OK)
        return 6;

    std::cout << "Studio2 native plugin ABI test passed\n";
    return 0;
}
