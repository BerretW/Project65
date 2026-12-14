#include "p65/machine.hpp"
#include "cli_session.hpp"
#include <charconv>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string_view>
#include <vector>

int main(int argc, char** argv) {
    if (argc == 3 && std::string_view(argv[1]) == "--interactive") {
        try {
            std::ifstream file(argv[2], std::ios::binary);
            if (!file) throw std::runtime_error("Cannot open ROM");
            std::vector<std::uint8_t> rom(8193);
            file.read(reinterpret_cast<char*>(rom.data()), static_cast<std::streamsize>(rom.size()));
            if (file.bad()) throw std::runtime_error("Cannot read ROM");
            rom.resize(static_cast<std::size_t>(file.gcount()));
            p65::Machine machine;
            machine.loadRom(rom);
            machine.reset();
            return runCliSession(machine, std::cin, std::cout);
        } catch (const std::exception& e) {
            std::cerr << "Error: " << e.what() << '\n';
            return 1;
        }
    }
    if (argc != 3 || std::string_view(argv[1]) == "--help") {
        std::cerr << "Usage: p65studio-cli ROM.bin INSTRUCTIONS\n"
                     "       p65studio-cli --interactive ROM.bin\n";
        return argc == 2 && std::string_view(argv[1]) == "--help" ? 0 : 2;
    }
    try {
        std::uint64_t limit{};
        const std::string_view input(argv[2]);
        const auto [end, error] = std::from_chars(input.data(), input.data() + input.size(), limit);
        if (error != std::errc{} || end != input.data() + input.size() || limit == 0)
            throw std::invalid_argument("INSTRUCTIONS must be a positive integer");
        std::ifstream file(argv[1], std::ios::binary);
        if (!file) throw std::runtime_error("Cannot open ROM");
        const std::vector<std::uint8_t> rom{std::istreambuf_iterator<char>(file), {}};
        if (file.bad()) throw std::runtime_error("Cannot read ROM");
        p65::Machine machine;
        machine.loadRom(rom);
        machine.reset();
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
