#include "p65/intel_hex.hpp"
#include "p65/prg.hpp"
#include "p65/srecord.hpp"

#include <array>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <initializer_list>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>

namespace {
void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

std::string record(std::uint16_t address, std::uint8_t type, std::initializer_list<std::uint8_t> data) {
    std::string result = ":";
    unsigned sum = 0;
    const auto append = [&](unsigned value) {
        constexpr char hex[] = "0123456789ABCDEF";
        result += hex[(value >> 4) & 15];
        result += hex[value & 15];
        sum += value;
    };
    append(static_cast<unsigned>(data.size()));
    append(address >> 8);
    append(address & 0xff);
    append(type);
    for (auto byte : data) append(byte);
    append((-sum) & 0xff);
    return result + "\n";
}

std::string srecord(unsigned type, std::uint32_t address, std::initializer_list<std::uint8_t> data) {
    const unsigned width = (type == 2 || type == 6 || type == 8) ? 3
                         : (type == 3 || type == 7) ? 4 : 2;
    std::string result = "S" + std::to_string(type);
    unsigned sum = 0;
    const auto append = [&](unsigned value) {
        constexpr char hex[] = "0123456789ABCDEF";
        result += hex[(value >> 4) & 15];
        result += hex[value & 15];
        sum += value;
    };
    append(width + static_cast<unsigned>(data.size()) + 1);
    for (unsigned i = width; i > 0; --i) append((address >> (8 * (i - 1))) & 0xff);
    for (auto byte : data) append(byte);
    append((~sum) & 0xff);
    return result + "\n";
}

void reject(const std::string& input, const char* message) {
    try {
        (void)p65::parseIntelHex(input);
    } catch (const std::invalid_argument&) {
        return;
    }
    throw std::runtime_error(message);
}
}

int main() {
    try {
        const auto eof = record(0, 1, {});
        const auto data = record(0x0200, 0, {0xa9, 0x42});
        auto program = p65::parseIntelHex(data + record(0, 4, {0, 0})
                         + record(0xbfff, 0, {0xdb}) + record(0, 5, {0, 0, 2, 0}) + eof);
        require(program.segments.size() == 2 && program.segments[0].address == 0x0200
                && program.segments[0].bytes == std::vector<std::uint8_t>({0xa9, 0x42})
                && program.segments[1].address == 0xbfff && program.entry == 0x0200,
                "linear records and entry");
        program = p65::parseIntelHex(record(0, 2, {0x01, 0x00}) + record(0x10, 0, {0xab})
                  + record(0, 3, {0x01, 0x00, 0, 0x10}) + eof);
        require(program.segments[0].address == 0x1010 && program.entry == 0x1010,
                "segment base and entry");
        program = p65::parseIntelHex(":01000000ab54\r\n:00000001ff\r\n");
        require(program.segments[0].bytes[0] == 0xab && !program.entry, "lowercase and CRLF");
        reject(data, "missing EOF");
        reject(data + eof + data, "record after EOF");
        reject(eof, "empty image");
        reject(":02020000A94200\n" + eof, "checksum");
        reject(":02020000A94Z13\n" + eof, "non-hexadecimal character");
        reject(":03020000A94213\n" + eof, "record length");
        reject(data + record(0x0201, 0, {0}) + eof, "overlap");
        reject(record(0xbfff, 0, {0, 1}) + eof, "RAM boundary");
        program = p65::parseIntelHex(record(0xbfff, 0, {0, 1}) + record(0xffff, 0, {0x42}) + eof, 0x10000);
        require(program.segments[0].address == 0xbfff && program.segments[1].address == 0xffff,
                "explicit full address space");
        try {
            (void)p65::parseIntelHex(record(0xffff, 0, {0, 1}) + eof, 0x10000);
            throw std::runtime_error("full address space wrap accepted");
        } catch (const std::invalid_argument&) {}
        reject(record(0xffff, 0, {0, 1}) + eof, "address wrap");
        reject(record(0, 4, {0, 1}) + data + eof, "extended address outside RAM");
        reject(data + record(0, 5, {0, 1, 0, 0}) + eof, "entry outside 16-bit space");
        reject(data + record(0, 5, {0, 0, 2, 0}) + record(0, 3, {0, 0, 2, 0}) + eof,
               "duplicate entry");
        reject(data + record(1, 1, {}) + eof, "invalid EOF");
        reject(data + record(0, 6, {}) + eof, "unknown type");
        const auto prg = p65::parsePrg(std::array<std::uint8_t, 4>{0x34, 0x12, 0xa9, 0xdb});
        require(prg.address == 0x1234 && prg.bytes == std::vector<std::uint8_t>({0xa9, 0xdb}),
                "PRG little-endian address and payload");
        require(p65::parsePrg(std::array<std::uint8_t, 3>{0xff, 0xbf, 0xdb}).address == 0xbfff,
                "PRG last RAM byte");
        const auto rejectPrg = [](std::span<const std::uint8_t> input) {
            try {
                (void)p65::parsePrg(input);
            } catch (const std::invalid_argument&) {
                return;
            }
            throw std::runtime_error("invalid PRG was accepted");
        };
        rejectPrg(std::array<std::uint8_t, 2>{0x00, 0x02});
        rejectPrg(std::array<std::uint8_t, 3>{0x00, 0xc0, 1});
        rejectPrg(std::array<std::uint8_t, 4>{0xff, 0xbf, 1, 2});
        const auto sdata = srecord(1, 0x200, {0xa9, 0x42});
        const auto send = srecord(9, 0x200, {});
        const auto sprogram = p65::parseSRecord(srecord(0, 0, {'P', '6', '5'})
            + sdata + srecord(2, 0xbfff, {0xdb}) + srecord(5, 2, {}) + send);
        require(sprogram.segments.size() == 2 && sprogram.segments[0].address == 0x0200
                && sprogram.segments[0].bytes == std::vector<std::uint8_t>({0xa9, 0x42})
                && sprogram.segments[1].address == 0xbfff && sprogram.entry == 0x0200,
                "S-record data, count and start");
        const auto s3 = p65::parseSRecord(srecord(3, 0x1000, {0x80}) + srecord(6, 1, {})
                                         + srecord(7, 0x1000, {}));
        require(s3.segments[0].address == 0x1000 && s3.entry == 0x1000, "S3/S6/S7");
        const auto s8 = p65::parseSRecord(srecord(2, 0x1010, {0x5a}) + srecord(8, 0x1010, {}));
        require(s8.segments[0].bytes[0] == 0x5a && s8.entry == 0x1010, "S2/S8");
        const auto rejectSrec = [](const std::string& input) {
            try {
                (void)p65::parseSRecord(input);
            } catch (const std::invalid_argument&) {
                return;
            }
            throw std::runtime_error("invalid S-record was accepted");
        };
        rejectSrec(sdata);
        rejectSrec(sdata + send + sdata);
        rejectSrec("S1050200A94200\n" + send);
        rejectSrec("S1050200A94Z0D\n" + send);
        rejectSrec("S1060200A9420D\n" + send);
        rejectSrec(sdata + srecord(1, 0x201, {0}) + send);
        rejectSrec(srecord(1, 0xbfff, {0, 1}) + send);
        rejectSrec(srecord(3, 0xffffffff, {1}) + send);
        rejectSrec(sdata + srecord(7, 0x10000, {}));
        rejectSrec(sdata + srecord(5, 2, {}) + send);
        rejectSrec(sdata + srecord(5, 1, {}) + sdata + send);
        rejectSrec(sdata + srecord(4, 0, {}) + send);
        const auto* hexPath = std::getenv("P65_TEST_PICO_HEX");
        const auto* binPath = std::getenv("P65_TEST_PICO_BIN");
        if (hexPath) {
            require(binPath, "P65_TEST_PICO_BIN is required with P65_TEST_PICO_HEX");
            std::ifstream hexFile(hexPath, std::ios::binary);
            std::ifstream binFile(binPath, std::ios::binary);
            require(hexFile.is_open() && binFile.is_open(), "cannot open PicoVGA fixture");
            const std::string hexText{std::istreambuf_iterator<char>(hexFile), {}};
            const std::string bin{std::istreambuf_iterator<char>(binFile), {}};
            require(!hexFile.bad() && !binFile.bad() && !bin.empty(), "cannot read PicoVGA fixture");
            const auto real = p65::parseIntelHex(hexText);
            std::size_t offset = 0;
            for (const auto& segment : real.segments) {
                require(segment.address == 0x3100 + offset && offset + segment.bytes.size() <= bin.size(),
                        "PicoVGA fixture addresses");
                for (auto byte : segment.bytes)
                    require(byte == static_cast<std::uint8_t>(bin[offset++]), "PicoVGA fixture data");
            }
            require(offset == bin.size(), "PicoVGA fixture length");
        }
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
