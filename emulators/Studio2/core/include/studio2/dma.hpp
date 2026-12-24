#pragma once

#include "studio2/system_bus.hpp"
#include <cstdint>
#include <optional>
#include <string>

namespace studio2 {

struct DmaTransfer {
    std::uint32_t source;
    std::uint32_t destination;
    std::uint32_t length;
};

class DmaController {
public:
    bool transfer(SystemBus& bus, const DmaTransfer& transfer);
};

}
