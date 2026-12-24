#pragma once

#include <cstdint>
#include <optional>
#include <vector>

namespace p65 {
struct ProgramSegment {
    std::uint16_t address;
    std::vector<std::uint8_t> bytes;
};

struct ProgramImage {
    std::vector<ProgramSegment> segments;
    std::optional<std::uint16_t> entry;
};
}
