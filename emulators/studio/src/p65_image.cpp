#include "p65/p65_image.hpp"

#include "p65/board.hpp"
#include <algorithm>
#include <array>
#include <stdexcept>

namespace p65 {
P65Image parseP65(std::span<const std::uint8_t> bytes) {
    const auto fail = [](const char* reason) { throw std::invalid_argument(reason); };
    if (bytes.size() < 65 || bytes.size() > Board::exramSize)
        fail("P65 image must contain 65 to 524288 bytes.");
    if (bytes[0] != 'P' || bytes[1] != '6' || bytes[2] != '5' || bytes[3] != 'C'
        || bytes[5] != 64 || bytes[6] != 0)
        fail("Invalid or unsupported P65 header.");
    if (bytes[4] == 1) fail("P65 version 1 images are not supported; rebuild them as version 2.");
    if (bytes[4] != 2) fail("Unsupported P65 format version.");
    const auto le32 = [&](std::size_t offset) {
        std::uint32_t result = 0;
        for (unsigned i = 0; i != 4; ++i)
            result |= std::uint32_t(bytes[offset + i]) << (8 * i);
        return result;
    };
    const auto size = le32(8);
    auto address = static_cast<std::uint16_t>(bytes[13] | (bytes[14] << 8));
    if (size != bytes.size() || bytes[7] != (size + Board::exramBankSize - 1) / Board::exramBankSize
        || bytes[12] >= bytes[7] || address < 0x8000 || address >= 0xc000)
        fail("Invalid P65 length, bank count or entry address.");
    const auto entry = bytes[12] * Board::exramBankSize + address - 0x8000;
    if (entry < 64 || entry >= size) fail("P65 entry is outside the payload.");
    if (le32(20) & ~std::uint32_t{0x3f}) fail("Undefined P65 hardware requirement.");
    // Module type APP, interface version 1; init, shutdown and extensions unused.
    constexpr std::array<std::uint8_t, 8> moduleFields{1, 1, 0, 0, 0, 0, 0, 0};
    if (!std::equal(moduleFields.begin(), moduleFields.end(), bytes.begin() + 56))
        fail("Unsupported P65 module type, interface or reserved fields.");
    const auto name = bytes.subspan(24, 32);
    const auto end = std::find(name.begin(), name.end(), 0);
    if (end == name.end() || std::any_of(end, name.end(), [](auto b) { return b != 0; })
        || std::any_of(name.begin(), end, [](auto b) { return b < 32 || b >= 127; }))
        fail("P65 name must be printable ASCII and NUL padded.");
    std::uint32_t crc = 0xffffffff;
    for (std::size_t i = 0; i != bytes.size(); ++i) {
        if (i < 16 || i >= 20) crc ^= bytes[i];
        for (unsigned bit = 0; bit != 8; ++bit)
            crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320u : 0u);
    }
    if (~crc != le32(16)) fail("P65 image CRC32 mismatch.");
    return {std::string(name.begin(), end), bytes[7], bytes[12], bytes[15], bytes[20], address, size};
}
}
