#pragma once

#include <cstdint>
#include <utility>

namespace studio2 {
class CpuBus {
public:
    virtual ~CpuBus() = default;
    virtual std::uint8_t read(std::uint16_t address) = 0;
    virtual void write(std::uint16_t address, std::uint8_t value) = 0;
};

// Instruction-level W65C02 model; dummy bus cycles are not modeled.
class W65C02 {
public:
    std::uint8_t a = 0, x = 0, y = 0, sp = 0xfd, p = 0x24, lastOpcode = 0;
    std::uint16_t pc = 0xfffc;
    std::uint64_t cycles = 0, instructions = 0;
    bool halted = false, waiting = false, nmiPending = false;

    void reset(CpuBus& bus);
    void pollInterrupts(CpuBus& bus, bool nmi, bool irq);
    std::uint32_t step(CpuBus& bus);

private:
    bool previousNmi_ = false;
    std::uint8_t fetch(CpuBus& bus);
    std::uint16_t fetch16(CpuBus& bus);
    std::uint16_t read16(CpuBus& bus, std::uint16_t address);
    std::uint16_t zpIndirect(CpuBus& bus, std::uint8_t address);
    std::pair<std::uint16_t, bool> indexed(std::uint16_t base, std::uint8_t index);
    void push(CpuBus& bus, std::uint8_t value);
    std::uint8_t pop(CpuBus& bus);
    void setNz(std::uint8_t value);
    bool flag(std::uint8_t mask) const;
    void setFlag(std::uint8_t mask, bool value);
    void adc(std::uint8_t value);
    void sbc(std::uint8_t value);
    void compare(std::uint8_t left, std::uint8_t right);
    unsigned branch(CpuBus& bus, bool condition);
    void interrupt(CpuBus& bus, std::uint16_t vector);
};
}
