#include "studio2/profile_loader.hpp"
#include "studio2/snapshot.hpp"
#include "studio2/system_bus.hpp"
#include "p65/machine.hpp"

#include <nlohmann/json.hpp>
#include <algorithm>
#include <charconv>
#include <cstdint>
#include <fstream>
#include <optional>
#include <stdexcept>
#include <iostream>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

namespace {
using json = nlohmann::json;

std::uint64_t unsignedField(const json& request, const char* name, std::uint64_t maximum) {
    const auto& value = request.at(name);
    if (!value.is_number_integer() ||
        (value.is_number_unsigned() ? value.get<std::uint64_t>() > maximum
                                    : value.get<std::int64_t>() < 0 ||
                                      static_cast<std::uint64_t>(value.get<std::int64_t>()) > maximum))
        throw std::invalid_argument(std::string(name) + " is out of range");
    return value.get<std::uint64_t>();
}

json registers(const p65::Machine& machine) {
    const auto r = machine.registers();
    return {{"pc", r.pc}, {"a", r.a}, {"x", r.x}, {"y", r.y}, {"sp", r.sp},
            {"p", r.p}, {"cycles", r.cycles}, {"instructions", r.instructions},
            {"halted", r.halted}, {"waiting", r.waiting}};
}

int machineInteractive(int argc, char** argv) {
    if (argc < 4)
        throw std::invalid_argument("--machine-interactive requires PROFILE.json ROM.bin [--pico-slot 3-15] [--exram] [--pga-sd-volatile] [--ee0 FILE]");
    const auto profile = studio2::loadProfile(argv[2]);
    if (!profile.valid)
        throw std::invalid_argument(profile.error);
    p65::BoardRevision revision;
    if (profile.profileId == "project65.bigboard.v10")
        revision = p65::BoardRevision::V10_2_1;
    else if (profile.profileId == "project65.bigboard.v11")
        revision = p65::BoardRevision::V11_1_1;
    else if (profile.profileId == "project65.bigboard.v11-2-1")
        revision = p65::BoardRevision::V11_2_1;
    else
        throw std::invalid_argument("Unsupported machine profile: " + profile.profileId);

    std::optional<std::uint8_t> picoSlot;
    bool volatileSd = false;
    bool exram = false;
    std::optional<std::string> ee0;
    for (int i = 4; i < argc; ++i) {
        const std::string_view option(argv[i]);
        if (option == "--pga-sd-volatile" && !volatileSd) {
            volatileSd = true;
        } else if (option == "--ee0" && !ee0 && i + 1 < argc) {
            ee0 = argv[++i];
        } else if (option == "--exram" && !exram) {
            exram = true;
        } else if (option == "--pico-slot" && !picoSlot && i + 1 < argc) {
            const std::string_view argument(argv[++i]);
            unsigned value = 0;
            const auto result = std::from_chars(argument.data(), argument.data() + argument.size(), value);
            if (result.ec != std::errc{} || result.ptr != argument.data() + argument.size() ||
                value < 3 || value > 15 || !p65::isV11Revision(revision))
                throw std::invalid_argument("PicoVGA slot must be CS3-CS15 on V11");
            picoSlot = static_cast<std::uint8_t>(value);
        } else {
            throw std::invalid_argument("Invalid or duplicate machine option");
        }
    }
    if (volatileSd && !picoSlot)
        throw std::invalid_argument("--pga-sd-volatile requires --pico-slot");

    std::ifstream rom(argv[3], std::ios::binary | std::ios::ate);
    if (!rom)
        throw std::invalid_argument("Cannot open ROM");
    const auto length = rom.tellg();
    if (length != 8192 && length != 16384)
        throw std::invalid_argument("ROM must contain 8192 or 16384 bytes");
    std::vector<std::uint8_t> image(static_cast<std::size_t>(length));
    rom.seekg(0);
    if (!rom.read(reinterpret_cast<char*>(image.data()), length))
        throw std::runtime_error("Cannot read ROM");

    p65::Machine machine(revision);
    machine.configureBoard(revision, picoSlot);
    if (exram && !machine.enableExram())
        throw std::invalid_argument("--exram requires a V11 board with free CS8/CS9");
    if (volatileSd) machine.enableVolatilePgaSd();
    if (ee0) {
        if (!p65::isV11Revision(revision))
            throw std::invalid_argument("--ee0 requires a V11 board");
        machine.spi().attach(0, *ee0);
    }
    machine.loadRom(image);
    machine.reset();
    std::cout << json({{"ok", true}, {"mode", "machine-interactive"},
                       {"profile", profile.profileId}, {"registers", registers(machine)}}).dump()
              << std::endl;
    std::string line;
    while (std::getline(std::cin, line)) {
        json response;
        bool quit = false;
        try {
            const auto request = json::parse(line);
            const auto command = request.at("command").get<std::string>();
            if (command == "machine.status") {
                response = {{"ok", true}, {"profile", profile.profileId},
                            {"registers", registers(machine)}};
                if (machine.exramEnabled())
                    response["exram_bank"] = machine.exramBank();
            } else if (command == "machine.reset") {
                machine.reset();
                response = {{"ok", true}, {"registers", registers(machine)}};
            } else if (command == "cpu.run") {
                const auto limit = unsignedField(request, "steps", 10000000);
                std::uint64_t steps = 0;
                while (steps < limit && !machine.registers().halted) {
                    machine.step();
                    ++steps;
                }
                response = {{"ok", true}, {"steps", steps},
                            {"reason", machine.registers().halted ? "halted" : "limit"},
                            {"registers", registers(machine)}};
            } else if (command == "memory.read") {
                const auto address = unsignedField(request, "address", 65535);
                const auto count = unsignedField(request, "count", 4096);
                if (count > 65536 - address)
                    throw std::invalid_argument("memory range exceeds address space");
                json values = json::array();
                for (std::uint64_t i = 0; i < count; ++i) {
                    const auto value = machine.peek(static_cast<std::uint16_t>(address + i));
                    values.push_back(value ? json(*value) : json(nullptr));
                }
                response = {{"ok", true}, {"values", std::move(values)}};
            } else if (command == "memory.write") {
                const auto address = unsignedField(request, "address", 65535);
                const auto value = unsignedField(request, "value", 255);
                if (!machine.writeRam(static_cast<std::uint16_t>(address),
                                      static_cast<std::uint8_t>(value)))
                    throw std::invalid_argument("address is not writable internal RAM");
                response = {{"ok", true}};
            } else if (command == "serial.send") {
                const auto& values = request.at("bytes");
                if (!values.is_array() || values.size() > p65::Machine::serialInputLimit)
                    throw std::invalid_argument("bytes must be an array of at most 65536 bytes");
                std::vector<std::uint8_t> bytes;
                bytes.reserve(values.size());
                for (const auto& value : values) {
                    if (!value.is_number_integer() ||
                        (value.is_number_unsigned() ? value.get<std::uint64_t>() > 255
                                                    : value.get<std::int64_t>() < 0 ||
                                                      value.get<std::int64_t>() > 255))
                        throw std::invalid_argument("serial byte must be 0..255");
                    bytes.push_back(value.get<std::uint8_t>());
                }
                machine.sendSerial(bytes);
                response = {{"ok", true}, {"count", bytes.size()}};
            } else if (command == "serial.read") {
                const auto count = unsignedField(request, "count", 65536);
                std::vector<std::uint8_t> bytes(static_cast<std::size_t>(count));
                bytes.resize(machine.receiveSerial(bytes));
                response = {{"ok", true}, {"bytes", std::move(bytes)}};
            } else if (command == "quit") {
                response = {{"ok", true}};
                quit = true;
            } else {
                throw std::invalid_argument("Unknown command");
            }
        } catch (const std::exception& error) {
            response = {{"ok", false}, {"error", error.what()}};
        }
        std::cout << response.dump() << std::endl;
        if (quit)
            break;
    }
    return 0;
}
}

int main(int argc, char** argv) {
    if (argc >= 2 && std::string_view(argv[1]) == "--machine-interactive") {
        try {
            return machineInteractive(argc, argv);
        } catch (const std::exception& error) {
            std::cerr << json({{"ok", false}, {"error", error.what()}}).dump() << '\n';
            return 2;
        }
    }
    if (argc >= 2 && std::string_view(argv[1]) == "--interactive") {
        if (argc != 3) {
            std::cerr << "{\"ok\":false,\"error\":\"--interactive requires PROFILE.json\"}\n";
            return 2;
        }
        const auto result = studio2::loadProfile(argv[2]);
        std::cout << "{\"ok\":" << (result.valid ? "true" : "false")
                  << ",\"mode\":\"interactive\",\"profile\":\"" << result.profileId
                  << "\",\"error\":\"" << result.error << "\"}\n";
        if (!result.valid)
            return 2;

        studio2::SystemBus bus(16, 0xff);
        bus.setAddressWindow(0, result.profileId.find(".v11") != std::string::npos
                                  ? 0x8000 : 0xc000);
        std::string line;
        while (std::getline(std::cin, line)) {
            nlohmann::json response;
            try {
                const auto request = nlohmann::json::parse(line);
                const auto command = request.value("command", std::string{});
                if (command == "machine.status") {
                    response = {{"ok", true}, {"profile", result.profileId},
                                {"address_width", 16}, {"paused", true},
                                {"cpu", {{"type", "cpu.w65c02"}}}};
                } else if (command == "memory.read") {
                    const auto address = request.value("address", 0u);
                    const auto count = std::min(request.value("count", 1u), 4096u);
                    nlohmann::json values = nlohmann::json::array();
                    for (std::uint32_t i = 0; i < count; ++i) {
                        const auto byte = bus.peek(address + i);
                        values.push_back(byte ? nlohmann::json(*byte) : nlohmann::json(nullptr));
                    }
                    response = {{"ok", true}, {"values", values}};
                } else if (command == "memory.write") {
                    const auto address = request.value("address", 0u);
                    const auto value = request.value("value", 0u);
                    if (value > 0xff)
                        throw std::runtime_error("value must be 0..255");
                    bus.write(address, static_cast<std::uint8_t>(value),
                              studio2::AccessType::DebuggerModification, "cli");
                    response = {{"ok", true}};
                } else if (command == "snapshot.save") {
                    const auto path = request.value("path", std::string{});
                    response = {{"ok", studio2::saveSnapshot(bus, path, result.profileId)}};
                } else if (command == "snapshot.load") {
                    const auto path = request.value("path", std::string{});
                    response = {{"ok", studio2::loadSnapshot(bus, path)}};
                } else if (command == "bus.trace") {
                    response = {{"ok", true}, {"count", bus.trace().size()}};
                } else if (command == "device.list") {
                    response = {{"ok", true}, {"devices", nlohmann::json::array()}};
                } else if (command == "quit") {
                    response = {{"ok", true}};
                    std::cout << response.dump() << '\n';
                    break;
                } else {
                    response = {{"ok", false}, {"error", "Unknown command"}};
                }
            } catch (const std::exception& error) {
                response = {{"ok", false}, {"error", error.what()}};
            }
            std::cout << response.dump() << '\n';
        }
        return 0;
    }
    if (argc == 2 && (std::string_view(argv[1]) == "--help" ||
                      std::string_view(argv[1]) == "-h")) {
        std::cout << "p65studio2-cli --profile PROFILE.json\n"
                     "p65studio2-cli --interactive PROFILE.json\n"
                     "p65studio2-cli --machine-interactive PROFILE.json ROM.bin [--pico-slot 3-15] [--pga-sd-volatile]\n";
        return 0;
    }

    for (int i = 1; i < argc; ++i) {
        if (std::string_view(argv[i]) == "--profile" && i + 1 < argc) {
            const auto result = studio2::loadProfile(argv[++i]);
            if (!result.valid) {
                std::cerr << "{\"ok\":false,\"error\":\"" << result.error << "\"}\n";
                return 2;
            }
            std::cout << "{\"ok\":true,\"profile\":\"" << result.profileId << "\"}\n";
            return 0;
        }
    }

    std::cerr << "Usage: p65studio2-cli --profile PROFILE.json\n";
    return 2;
}
