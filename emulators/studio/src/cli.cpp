#include "p65/machine.hpp"
#include "cli_session.hpp"

#include <charconv>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <iterator>
#include <optional>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace {
void printUsage(std::ostream& out) {
    out << "Usage: p65studio-cli [BOARD OPTIONS] ROM.bin INSTRUCTIONS\n"
           "       p65studio-cli [BOARD OPTIONS] --interactive ROM.bin\n"
           "Options:\n"
           "  --board v10|v11|v11-2-1 Select BigBoard 10-2-1, 11-1-1 or 11-2-1 (default: v10)\n"
           "  --pico-slot CS        Assign PicoVGA to CS3-CS15 (v11 only)\n"
           "  --exram               Enable the V11 EXRAM model\n"
           "  --exram-banks 8|32    Enable EXRAM with 128 KiB (mirrored) or 512 KiB\n"
           "  --pga-sd-volatile     Attach a blank volatile FAT SD image (requires --pico-slot)\n"
           "  --pga-sd-legacy       Card firmware without the $C0FF ordering fence\n"
           "  --gal-config FILE     Load a CUPL .pld source (v11 only)\n"
           "  --ee0 FILE            SPI NOR image on /CS0; created erased (v11 only)\n";
}

std::uint8_t parseSlot(std::string_view text) {
    unsigned value{};
    const auto [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    if (error != std::errc{} || end != text.data() + text.size() || value < 3 || value > 15)
        throw std::invalid_argument("Expansion slot must be a decimal CS number from 3 to 15.");
    return static_cast<std::uint8_t>(value);
}

std::vector<std::uint8_t> readRom(std::string_view path) {
    std::ifstream file(std::string(path), std::ios::binary);
    if (!file) throw std::runtime_error("Cannot open ROM");
    std::vector<std::uint8_t> bytes(16385);
    file.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    if (file.bad()) throw std::runtime_error("Cannot read ROM");
    const auto count = static_cast<std::size_t>(file.gcount());
    if (count > 16384) throw std::invalid_argument("ROM exceeds 16384 bytes");
    bytes.resize(count);
    return bytes;
}

std::string readGalConfig(std::string_view path) {
    constexpr std::size_t limit = 64 * 1024;
    std::ifstream file(std::string(path), std::ios::binary);
    if (!file) throw std::runtime_error("Cannot open GAL source");
    std::string source(limit + 1, '\0');
    file.read(source.data(), static_cast<std::streamsize>(source.size()));
    if (file.bad()) throw std::runtime_error("Cannot read GAL source");
    const auto count = static_cast<std::size_t>(file.gcount());
    if (count > limit) throw std::invalid_argument("GAL source exceeds 64 KiB");
    source.resize(count);
    return source;
}

struct Arguments {
    bool interactive = false;
    bool volatileSd = false;
    bool legacySd = false;
    bool exram = false;
    std::size_t exramBanks = p65::Board::exramBankCount;
    p65::BoardRevision revision = p65::BoardRevision::V10_2_1;
    std::optional<std::uint8_t> picoSlot;
    std::optional<std::string_view> galConfig;
    std::optional<std::string_view> ee0;
    std::vector<std::string_view> positional;
};

Arguments parseArguments(int argc, char** argv) {
    Arguments result;
    for (int i = 1; i < argc; ++i) {
        const std::string_view arg(argv[i]);
        const auto next = [&](const char* option) -> std::string_view {
            if (++i >= argc) throw std::invalid_argument(std::string("Missing value for ") + option);
            return argv[i];
        };
        if (arg == "--interactive") result.interactive = true;
        else if (arg == "--exram") result.exram = true;
        else if (arg == "--exram-banks") {
            const auto value = next("--exram-banks");
            if (value != "8" && value != "32")
                throw std::invalid_argument("--exram-banks must be 8 or 32.");
            result.exramBanks = value == "8" ? 8 : 32;
            result.exram = true;
        }
        else if (arg == "--board") {
            const auto value = next("--board");
            if (value == "v10" || value == "10-2-1")
                result.revision = p65::BoardRevision::V10_2_1;
            else if (value == "v11" || value == "11-1-1")
                result.revision = p65::BoardRevision::V11_1_1;
            else if (value == "v11-2-1" || value == "11-2-1")
                result.revision = p65::BoardRevision::V11_2_1;
            else throw std::invalid_argument("Board must be v10, v11, or v11-2-1.");
        } else if (arg == "--pico-slot") result.picoSlot = parseSlot(next("--pico-slot"));
        else if (arg == "--pga-sd-volatile") result.volatileSd = true;
        else if (arg == "--pga-sd-legacy") result.legacySd = true;
        else if (arg == "--gal-config") result.galConfig = next("--gal-config");
        else if (arg == "--ee0") result.ee0 = next("--ee0");
        else if (arg == "--help" || arg == "-h") {
            printUsage(std::cout);
            std::exit(0);
        } else if (arg.starts_with("--")) {
            throw std::invalid_argument("Unknown option: " + std::string(arg));
        } else {
            result.positional.push_back(arg);
        }
    }
    return result;
}
}

int main(int argc, char** argv) {
    try {
        const auto args = parseArguments(argc, argv);
        const bool hasSlots = args.picoSlot.has_value();
        const bool hasGalConfig = args.galConfig.has_value();
        if (args.interactive ? args.positional.size() != 1 : args.positional.size() != 2) {
            printUsage(std::cerr);
            return 2;
        }
        if (hasSlots && !p65::isV11Revision(args.revision))
            throw std::invalid_argument("Expansion slot options require --board v11.");
        if (hasGalConfig && !p65::isV11Revision(args.revision))
            throw std::invalid_argument("--gal-config requires --board v11.");
        if (args.volatileSd && (!hasSlots || !p65::isV11Revision(args.revision)))
            throw std::invalid_argument("--pga-sd-volatile requires a V11 board and --pico-slot.");
        if (args.exram && !p65::isV11Revision(args.revision))
            throw std::invalid_argument("--exram requires a V11 board.");

        p65::Machine machine(args.revision);
        if (hasSlots)
            machine.configureBoard(args.revision, args.picoSlot);
        if (args.exram && !machine.enableExram(true, args.exramBanks))
            throw std::invalid_argument("EXRAM conflicts with the configured V11 I/O map.");
        if (args.volatileSd)
            machine.enableVolatilePgaSd();
        if (args.legacySd)
            machine.setSdFence(false);
        if (hasGalConfig)
            machine.loadGalConfig(readGalConfig(*args.galConfig));
        if (args.ee0) {
            if (!p65::isV11Revision(args.revision))
                throw std::invalid_argument("--ee0 requires a V11 board.");
            machine.spi().attach(0, std::string(*args.ee0));
        }
        const auto rom = readRom(args.positional[0]);
        machine.loadRom(rom);
        machine.reset();
        if (args.interactive) return runCliSession(machine, std::cin, std::cout);

        std::uint64_t limit{};
        const auto input = args.positional[1];
        const auto [end, error] = std::from_chars(input.data(), input.data() + input.size(), limit);
        if (error != std::errc{} || end != input.data() + input.size() || limit == 0)
            throw std::invalid_argument("INSTRUCTIONS must be a positive integer");
        std::uint64_t executed = 0;
        while (executed < limit && !machine.registers().halted) {
            machine.step();
            ++executed;
        }
        const auto r = machine.registers();
        std::cout << "PC=$" << std::hex << std::uppercase << std::setfill('0')
                  << std::setw(4) << r.pc << " A=$" << std::setw(2) << unsigned(r.a)
                  << " X=$" << std::setw(2) << unsigned(r.x)
                  << " Y=$" << std::setw(2) << unsigned(r.y)
                  << " SP=$" << std::setw(2) << unsigned(r.sp)
                  << " P=$" << std::setw(2) << unsigned(r.p)
                  << std::dec << " cycles=" << r.cycles << " steps=" << executed
                  << " halted=" << r.halted << " waiting=" << r.waiting << '\n';
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "Error: " << e.what() << '\n';
        return 1;
    }
}
