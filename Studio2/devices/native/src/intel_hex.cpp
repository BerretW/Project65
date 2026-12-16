#include "p65/intel_hex.hpp"

#include <array>
#include <stdexcept>
#include <string>

namespace p65 {
ProgramImage parseIntelHex(std::string_view input, std::uint32_t addressLimit) {
    ProgramImage program;
    if (addressLimit == 0 || addressLimit > 0x10000)
        throw std::invalid_argument("Intel HEX: invalid address limit");
    std::array<bool, 0x10000> written{};
    std::uint32_t base = 0;
    bool eof = false;
    std::size_t lineNumber = 0;
    while (!input.empty()) {
        ++lineNumber;
        const auto end = input.find('\n');
        auto line = input.substr(0, end);
        input = end == std::string_view::npos ? std::string_view{} : input.substr(end + 1);
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        if (line.empty()) continue;
        const auto fail = [&](const char* reason) -> void {
            throw std::invalid_argument("Intel HEX line " + std::to_string(lineNumber) + ": " + reason);
        };
        if (eof) fail("data after EOF");
        if (line.size() < 11 || line.front() != ':' || line.size() > 521 || line.size() % 2 != 1)
            fail("invalid record length or prefix");
        const auto nibble = [&](char ch) -> unsigned {
            if (ch >= '0' && ch <= '9') return static_cast<unsigned>(ch - '0');
            if (ch >= 'A' && ch <= 'F') return static_cast<unsigned>(ch - 'A' + 10);
            if (ch >= 'a' && ch <= 'f') return static_cast<unsigned>(ch - 'a' + 10);
            fail("invalid hexadecimal digit");
            return 0;
        };
        std::array<std::uint8_t, 260> bytes{};
        const auto byteCount = (line.size() - 1) / 2;
        unsigned sum = 0;
        for (std::size_t i = 0; i < byteCount; ++i) {
            bytes[i] = static_cast<std::uint8_t>((nibble(line[1 + 2 * i]) << 4) | nibble(line[2 + 2 * i]));
            sum += bytes[i];
        }
        const auto count = bytes[0];
        if (byteCount != static_cast<std::size_t>(count) + 5) fail("byte count does not match record");
        if ((sum & 0xff) != 0) fail("checksum mismatch");
        const auto address = static_cast<std::uint16_t>((bytes[1] << 8) | bytes[2]);
        const auto type = bytes[3];
        const auto word = [&](std::size_t i) -> std::uint16_t {
            return static_cast<std::uint16_t>((bytes[i] << 8) | bytes[i + 1]);
        };
        if (type == 0) {
            if (static_cast<std::uint32_t>(address) + count > 0x10000) fail("record crosses address boundary");
            const auto first = static_cast<std::uint64_t>(base) + address;
            if (first + count > addressLimit) fail("data lies outside the allowed address range");
            if (count == 0) continue;
            for (std::size_t i = 0; i < count; ++i) {
                if (written[static_cast<std::size_t>(first) + i]) fail("overlapping data records");
                written[static_cast<std::size_t>(first) + i] = true;
            }
            program.segments.push_back({static_cast<std::uint16_t>(first),
                                        {bytes.begin() + 4, bytes.begin() + 4 + count}});
        } else if (type == 1) {
            if (count != 0 || address != 0) fail("invalid EOF record");
            eof = true;
        } else if (type == 2 || type == 4) {
            if (count != 2 || address != 0) fail("invalid extended address record");
            base = static_cast<std::uint32_t>(word(4)) << (type == 2 ? 4 : 16);
        } else if (type == 3 || type == 5) {
            if (count != 4 || address != 0 || program.entry) fail("invalid or duplicate start address");
            const auto value = type == 3 ? (static_cast<std::uint64_t>(word(4)) << 4) + word(6)
                                         : (static_cast<std::uint64_t>(word(4)) << 16) + word(6);
            if (value > 0xffff) fail("start address exceeds the 16-bit CPU address space");
            program.entry = static_cast<std::uint16_t>(value);
        } else {
            fail("unsupported record type");
        }
    }
    if (!eof) throw std::invalid_argument("Intel HEX: missing EOF record");
    if (program.segments.empty()) throw std::invalid_argument("Intel HEX: no data records");
    return program;
}
}
