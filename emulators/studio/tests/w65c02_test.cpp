#include "p65/w65c02.hpp"
#include <algorithm>
#include <array>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
struct FlatBus : p65::CpuBus {
    std::array<std::uint8_t, 65536> memory{};
    std::uint8_t read(std::uint16_t address) override { return memory[address]; }
    void write(std::uint16_t address, std::uint8_t value) override { memory[address] = value; }
};
void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}
void decimalTest() {
    FlatBus bus;
    p65::W65C02 cpu;
    for (unsigned opcode : {0x69u, 0xe9u}) {
        bus.memory[0x200] = static_cast<std::uint8_t>(opcode);
        for (int lhs = 0; lhs < 256; ++lhs) {
            for (int rhs = 0; rhs < 256; ++rhs) {
                for (int carry = 0; carry < 2; ++carry) {
                    bus.memory[0x201] = static_cast<std::uint8_t>(rhs);
                    cpu.pc = 0x200;
                    cpu.a = static_cast<std::uint8_t>(lhs);
                    cpu.p = static_cast<std::uint8_t>(0x28 | carry);
                    const auto elapsed = cpu.step(bus);
                    int result, carryOut, overflow;
                    if (opcode == 0xe9) {
                        const int binary = lhs - rhs - (1 - carry);
                        const bool lowBorrow = (lhs & 15) < (rhs & 15) + 1 - carry;
                        result = (binary - (binary < 0 ? 0x60 : 0) - (lowBorrow ? 6 : 0)) & 255;
                        carryOut = binary >= 0;
                        const int signedLhs = lhs < 128 ? lhs : lhs - 256;
                        const int signedRhs = rhs < 128 ? rhs : rhs - 256;
                        const int signedResult = signedLhs - signedRhs - (1 - carry);
                        overflow = signedResult < -128 || signedResult > 127;
                    } else {
                        const int low = (lhs & 15) + (rhs & 15) + carry;
                        const bool lowCarry = low >= 10;
                        const int high = (lhs >> 4) + (rhs >> 4) + lowCarry;
                        result = (((high + (high >= 10 ? 6 : 0)) << 4)
                                  | ((low + (lowCarry ? 6 : 0)) & 15)) & 255;
                        carryOut = high >= 10;
                        const int lh = lhs >> 4, rh = rhs >> 4;
                        const int signedHigh = (lh < 8 ? lh : lh - 16)
                                             + (rh < 8 ? rh : rh - 16) + lowCarry;
                        overflow = signedHigh < -8 || signedHigh > 7;
                    }
                    const int flags = (result & 0x80) | (overflow << 6) | ((result == 0) << 1) | carryOut;
                    if (cpu.a != result || (cpu.p & 0xc3) != flags || elapsed != 3)
                        throw std::runtime_error("decimal arithmetic failed for opcode "
                            + std::to_string(opcode) + " operands " + std::to_string(lhs)
                            + ", " + std::to_string(rhs) + ", carry " + std::to_string(carry));
                }
            }
        }
    }
}
void instructionAndInterruptTest() {
    FlatBus bus;
    p65::W65C02 cpu;
    bus.memory[0x200] = 0xb2; // LDA ($ff), zero-page pointer wraps
    bus.memory[0x201] = 0xff;
    bus.memory[0xff] = 0x34;
    bus.memory[0] = 0x12;
    bus.memory[0x1234] = 0x81;
    cpu.pc = 0x200;
    require(cpu.step(bus) == 5 && cpu.a == 0x81, "zero-page indirect wrap");
    bus.memory[0x202] = 0x7d; // ADC $12ff,X, decimal and page crossing
    bus.memory[0x203] = 0xff; bus.memory[0x204] = 0x12; bus.memory[0x1300] = 1;
    cpu.a = 0x09; cpu.x = 1; cpu.p = 0x28;
    require(cpu.step(bus) == 6 && cpu.a == 0x10, "decimal indexed timing");
    bus.memory[0x205] = 0x87; bus.memory[0x206] = 0x10; // SMB0
    bus.memory[0x207] = 0x8f; bus.memory[0x208] = 0x10; bus.memory[0x209] = 2; // BBS0
    require(cpu.step(bus) == 5 && bus.memory[0x10] == 1, "SMB0");
    require(cpu.step(bus) == 6 && cpu.pc == 0x20c, "BBS0");
    bus.memory[0x20c] = 0xcb;
    cpu.p |= 4;
    require(cpu.step(bus) == 3 && cpu.waiting, "WAI");
    cpu.pollInterrupts(bus, false, false);
    require(cpu.waiting && cpu.step(bus) == 1, "WAI idle");
    cpu.pollInterrupts(bus, false, true);
    require(!cpu.waiting && cpu.pc == 0x20d, "masked IRQ wakes WAI");
    bus.memory[0xfffa] = 0; bus.memory[0xfffb] = 0x30;
    bus.memory[0xfffe] = 0; bus.memory[0xffff] = 0x40;
    bus.memory[0x3000] = 0x40; // RTI
    cpu.pc = 0x1234; cpu.p = 0x28; cpu.sp = 0xfd;
    cpu.pollInterrupts(bus, true, true);
    require(cpu.pc == 0x3000 && cpu.sp == 0xfa && bus.memory[0x1fb] == 0x28
            && bus.memory[0x1fc] == 0x34 && bus.memory[0x1fd] == 0x12
            && (cpu.p & 0x0c) == 4, "NMI priority and stack");
    require(cpu.step(bus) == 6 && cpu.pc == 0x1234 && (cpu.p & 0x0c) == 8, "RTI");
    cpu.pollInterrupts(bus, true, false);
    require(cpu.pc == 0x1234, "NMI needs a new edge");
    cpu.pollInterrupts(bus, false, false);
    cpu.pollInterrupts(bus, true, false);
    require(cpu.pc == 0x3000, "new NMI edge");
    bus.memory[0x3000] = 0xdb;
    require(cpu.step(bus) == 3 && cpu.halted, "STP");
    const auto stoppedPc = cpu.pc;
    const auto stoppedSp = cpu.sp;
    cpu.pollInterrupts(bus, false, true);
    cpu.pollInterrupts(bus, true, true);
    require(cpu.halted && cpu.pc == stoppedPc && cpu.sp == stoppedSp, "STP ignores interrupts");
    bus.memory[0xfffc] = 0x00; bus.memory[0xfffd] = 0x02;
    cpu.reset(bus);
    require(!cpu.halted && cpu.pc == 0x200, "reset releases STP");
}
void klausTest(const char* variable, std::uint16_t success) {
    const char* path = std::getenv(variable);
    if (!path) {
        std::cout << variable << " not set; optional test skipped\n";
        return;
    }
    std::ifstream input(path, std::ios::binary);
    if (!input) throw std::runtime_error(std::string("cannot read ") + variable);
    const std::vector<std::uint8_t> image((std::istreambuf_iterator<char>(input)), {});
    require(image.size() == 65536, "Klaus image must contain 65536 bytes");
    require(image[success] == 0x4c && image[success + 1] == (success & 255)
            && image[success + 2] == (success >> 8), "unexpected Klaus image");
    FlatBus bus;
    std::copy(image.begin(), image.end(), bus.memory.begin());
    p65::W65C02 cpu;
    cpu.pc = 0x400;
    for (unsigned n = 0; n < 200'000'000; ++n) {
        const auto oldPc = cpu.pc;
        if (oldPc == success) {
            std::cout << variable << " passed after " << n << " instructions\n";
            return;
        }
        cpu.step(bus);
        if (cpu.pc == oldPc || cpu.halted || cpu.waiting)
            throw std::runtime_error(std::string(variable) + " trapped at " + std::to_string(oldPc));
    }
    throw std::runtime_error(std::string(variable) + " instruction limit");
}
}
int main() {
    try {
        decimalTest();
        instructionAndInterruptTest();
        klausTest("P65_KLAUS_6502_BIN", 0x3469);
        klausTest("P65_KLAUS_65C02_BIN", 0x24f1);
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
