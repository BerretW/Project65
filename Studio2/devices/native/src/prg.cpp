#include "p65/prg.hpp"

#include <stdexcept>

namespace p65 {
PrgProgram parsePrg(std::span<const std::uint8_t> input) {
    if (input.size() <= 2 || input.size() > 0xc002)
        throw std::invalid_argument("PRG must contain a two-byte address and nonempty RAM data.");
    const auto address = static_cast<std::uint16_t>(input[0] | (input[1] << 8));
    if (static_cast<std::size_t>(address) + input.size() - 2 > 0xc000)
        throw std::invalid_argument("PRG data must fit entirely in RAM ($0000-$BFFF).");
    return {address, {input.begin() + 2, input.end()}};
}
}
