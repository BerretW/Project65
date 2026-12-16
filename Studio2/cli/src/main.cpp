#include "studio2/profile_loader.hpp"
#include "studio2/snapshot.hpp"
#include "studio2/system_bus.hpp"

#include <nlohmann/json.hpp>
#include <algorithm>
#include <stdexcept>
#include <iostream>
#include <sstream>
#include <string>
#include <string_view>

int main(int argc, char** argv) {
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
                     "p65studio2-cli --interactive PROFILE.json\n";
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
