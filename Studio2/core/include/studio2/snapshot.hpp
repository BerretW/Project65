#pragma once

#include "studio2/system_bus.hpp"
#include <string>

namespace studio2 {

struct Snapshot {
    std::uint64_t timestamp;
    std::uint32_t addressWidth;
    std::string profileId;
    std::vector<std::uint8_t> memory;
};

bool saveSnapshot(const SystemBus& bus, std::string_view path,
                  std::string_view profileId);
bool loadSnapshot(SystemBus& bus, std::string_view path);

}
