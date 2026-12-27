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
    // Module type (1 APP, 2 DRIVER, 3 LIBRARY, 5 SERVICE), interface version 1,
    // then init, shutdown and extension table addresses in bank 0 (0 = none).
    const auto le16 = [&](std::size_t offset) {
        return static_cast<std::uint16_t>(bytes[offset] | (bytes[offset + 1] << 8));
    };
    const auto moduleType = bytes[56];
    if ((moduleType < 1 || moduleType > 3) && moduleType != 5)
        fail("Unsupported P65 module type.");
    if (bytes[57] != 1) fail("Unsupported P65 module interface version.");
    const auto inside = [&](unsigned bank, std::uint16_t target) {
        const auto offset = bank * Board::exramBankSize + target - 0x8000;
        return target >= 0x8000 && target < 0xc000 && offset >= 64 && offset < size;
    };
    for (const auto field : {58u, 60u, 62u})
        if (le16(field) && !inside(0, le16(field)))
            fail("P65 init, shutdown or extension table address is outside bank 0.");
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

    // Extension table: version, export and requirement counts, then
    // {id, version, bank, address} and {id, minimum version}, IDs ascending.
    if (const auto table = le16(62)) {
        const std::size_t offset = table - 0x8000;
        const auto limit = std::min<std::size_t>(size, Board::exramBankSize);
        const auto badTable = "Invalid P65 module extension table.";
        if (offset + 3 > limit) fail(badTable);
        const unsigned exports = bytes[offset + 1], requires_ = bytes[offset + 2];
        if (bytes[offset] != 1 || exports > 8 || requires_ > 8
            || offset + 3 + 5 * exports + 2 * requires_ > limit)
            fail(badTable);
        auto position = offset + 3;
        const auto entries = [&](unsigned count, unsigned stride) {
            unsigned previous = 0;
            for (unsigned i = 0; i != count; ++i, position += stride) {
                if (bytes[position] <= previous || bytes[position] == 0xff || !bytes[position + 1])
                    fail("P65 interface IDs must be 1-254, ascending, with non-zero versions.");
                previous = bytes[position];
                if (stride == 5 && (bytes[position + 2] >= 32
                        || !inside(bytes[position + 2], le16(position + 3))))
                    fail("P65 exported routine is outside the image.");
            }
        };
        entries(exports, 5);
        entries(requires_, 2);
    }
    return {std::string(name.begin(), end), bytes[7], bytes[12], bytes[15], bytes[20], address, size,
            moduleType};
}
}
