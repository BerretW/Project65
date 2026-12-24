#pragma once

#include "p65/program_image.hpp"
#include <string_view>

namespace p65 {
// Rejects malformed, overlapping, out-of-range, or incomplete images.
ProgramImage parseIntelHex(std::string_view input, std::uint32_t addressLimit = 0xc000);
}
