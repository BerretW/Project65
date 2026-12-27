#pragma once

#include <cstdint>
#include <span>
#include <string>

namespace p65 {
struct P65Image {
    std::string name;
    std::uint8_t banks, entryBank, minimumAbi, hardware;
    std::uint16_t entryAddress;
    std::uint32_t size;
    std::uint8_t moduleType;
};

P65Image parseP65(std::span<const std::uint8_t> bytes);
}
