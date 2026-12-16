#pragma once

#include "studio2/system_bus.hpp"
#include <cstdint>
#include <string>
#include <unordered_map>

namespace studio2 {

struct CpuRegister {
    std::string name;
    std::uint32_t width = 8;
};

class Cpu {
public:
    virtual ~Cpu() = default;
    virtual void reset(SystemBus& bus) = 0;
    virtual std::uint32_t step(SystemBus& bus) = 0;
    virtual void setInterrupt(SystemBus& bus, bool irq, bool nmi) = 0;
    virtual std::unordered_map<std::string, std::uint64_t> registers() const = 0;
    virtual bool halted() const = 0;
    virtual bool waiting() const = 0;
    virtual std::uint32_t addressWidth() const = 0;
    virtual std::uint32_t dataWidth() const = 0;
};

}
