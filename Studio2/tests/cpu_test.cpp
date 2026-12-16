#include "studio2/system_bus.hpp"
#include "w65c02.hpp"

#include <array>
#include <cstdint>
#include <iostream>

namespace {
struct FlatBus : studio2::CpuBus {
    std::array<std::uint8_t, 65536> memory{};
    std::uint8_t read(std::uint16_t address) override { return memory[address]; }
    void write(std::uint16_t address, std::uint8_t value) override { memory[address] = value; }
};
}

int main() {
    FlatBus bus;
    studio2::W65C02 cpu;

    bus.memory[0xfffc] = 0x00;
    bus.memory[0xfffd] = 0x20;
    bus.memory[0x2000] = 0xea;
    cpu.reset(bus);
    if (cpu.pc != 0x2000)
        return 1;

    const auto cycles = cpu.step(bus);
    if (cycles != 2 || cpu.instructions != 1)
        return 2;

    studio2::SystemBus system(16, 0xff);
    system.setAddressWindow(0x0000, 0x8000);
    system.write(0x1234, 0x42);
    if (system.read(0x1234) != 0x42)
        return 3;
    if (system.read(0x8000) != 0xff)
        return 4;
    if (system.trace().size() != 3)
        return 5;

    std::cout << "Studio2 CPU and system bus tests passed\n";
    return 0;
}
