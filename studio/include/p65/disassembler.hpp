#pragma once
#include "p65/machine.hpp"
#include <array>
#include <optional>
#include <string>

namespace p65 {
struct DecodedInstruction {
    std::uint16_t address;
    std::array<std::optional<std::uint8_t>, 3> bytes;
    unsigned length;
    std::string mnemonic;
    std::string operand;
    std::optional<std::uint16_t> target;
};

// Reads through Machine::peek; unmapped bytes are represented as unknown.
DecodedInstruction disassemble(const Machine& machine, std::uint16_t address);
}
