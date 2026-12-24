#include "p65/srecord.hpp"

#include <array>
#include <stdexcept>
#include <string>

namespace p65 {
ProgramImage parseSRecord(std::string_view input) {
    ProgramImage program;
    std::array<bool, 0xc000> written{};
    std::size_t lineNumber = 0;
    std::size_t dataRecords = 0;
    bool header = false, counted = false, terminated = false;
    while (!input.empty()) {
        ++lineNumber;
        const auto end = input.find('\n');
        auto line = input.substr(0, end);
        input = end == std::string_view::npos ? std::string_view{} : input.substr(end + 1);
        if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
        if (line.empty()) continue;
        const auto fail = [&](const char* reason) -> void {
            throw std::invalid_argument("S-record line " + std::to_string(lineNumber) + ": " + reason);
        };
        if (terminated) fail("data after termination");
        if (line.size() < 4 || line.size() > 514 || line.size() % 2 != 0
            || line[0] != 'S' || line[1] < '0' || line[1] > '9')
            fail("invalid record length or prefix");
        const auto type = line[1] - '0';
        unsigned addressBytes = 0;
        switch (type) {
        case 0: case 1: case 5: case 9: addressBytes = 2; break;
        case 2: case 6: case 8: addressBytes = 3; break;
        case 3: case 7: addressBytes = 4; break;
        default: fail("unsupported record type");
        }
        const auto nibble = [&](char ch) -> unsigned {
            if (ch >= '0' && ch <= '9') return static_cast<unsigned>(ch - '0');
            if (ch >= 'A' && ch <= 'F') return static_cast<unsigned>(ch - 'A' + 10);
            if (ch >= 'a' && ch <= 'f') return static_cast<unsigned>(ch - 'a' + 10);
            fail("invalid hexadecimal digit");
            return 0;
        };
        std::array<std::uint8_t, 256> bytes{};
        const auto byteCount = (line.size() - 2) / 2;
        unsigned sum = 0;
        for (std::size_t i = 0; i < byteCount; ++i) {
            bytes[i] = static_cast<std::uint8_t>((nibble(line[2 + 2 * i]) << 4) | nibble(line[3 + 2 * i]));
            sum += bytes[i];
        }
        if (byteCount != static_cast<std::size_t>(bytes[0]) + 1
            || bytes[0] < addressBytes + 1) fail("byte count does not match record");
        if ((sum & 0xff) != 0xff) fail("checksum mismatch");
        std::uint32_t address = 0;
        for (unsigned i = 0; i < addressBytes; ++i) address = (address << 8) | bytes[1 + i];
        const auto dataLength = static_cast<std::size_t>(bytes[0] - addressBytes - 1);
        const auto dataStart = 1 + addressBytes;
        if (type >= 1 && type <= 3) {
            if (counted) fail("data after count record");
            ++dataRecords;
            if (static_cast<std::uint64_t>(address) + dataLength > written.size())
                fail("data lies outside RAM $0000-$BFFF");
            for (std::size_t i = 0; i < dataLength; ++i) {
                if (written[address + i]) fail("overlapping data records");
                written[address + i] = true;
            }
            if (dataLength != 0) {
                program.segments.push_back({static_cast<std::uint16_t>(address),
                    {bytes.begin() + dataStart, bytes.begin() + dataStart + dataLength}});
            }
        } else if (type == 0) {
            if (header || dataRecords != 0 || counted || address != 0) fail("invalid header record");
            header = true;
        } else if (type == 5 || type == 6) {
            if (counted || dataLength != 0 || address != dataRecords) fail("invalid data record count");
            counted = true;
        } else {
            if (dataLength != 0 || address > 0xffff) fail("invalid or out-of-range start address");
            program.entry = static_cast<std::uint16_t>(address);
            terminated = true;
        }
    }
    if (!terminated) throw std::invalid_argument("S-record: missing termination record");
    if (program.segments.empty()) throw std::invalid_argument("S-record: no data records");
    return program;
}
}
