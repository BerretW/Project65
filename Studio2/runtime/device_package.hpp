#pragma once

#include <cstdint>
#include <filesystem>
#include <string>

namespace studio2 {

struct DevicePackageInfo {
    std::string id;
    std::string name;
    std::string runtime;
    std::string entry;
    std::uint32_t registerCount = 0;
};

class DevicePackageLoader {
public:
    static bool load(const std::filesystem::path& directory,
                     DevicePackageInfo& info,
                     std::string& error);
};

}
