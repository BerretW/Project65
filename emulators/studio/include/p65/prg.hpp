#pragma once

#include <cstdint>
#include <span>
#include <vector>

namespace p65 {
struct PrgProgram {
    std::uint16_t address;
    std::vector<std::uint8_t> bytes;
};

// PRG begins with a little-endian 16-bit load address followed by RAM data.
PrgProgram parsePrg(std::span<const std::uint8_t> input);
}
