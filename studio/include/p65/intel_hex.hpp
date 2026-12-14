#pragma once

#include "p65/program_image.hpp"
#include <string_view>

namespace p65 {
// Rejects malformed, overlapping, out-of-RAM, or incomplete images.
ProgramImage parseIntelHex(std::string_view input);
}
