#include "studio2/system_bus.hpp"

#include <algorithm>
#include <stdexcept>
#include <string>

namespace studio2 {

SystemBus::SystemBus(std::uint32_t addressBits, std::uint8_t openBusValue)
    : addressBits_(addressBits),
      addressLimit_(addressBits >= 32 ? 0xffffffffu : ((std::uint64_t{1} << addressBits) - 1)),
      openBusValue_(openBusValue) {}

void SystemBus::setOpenBusValue(std::uint8_t value) { openBusValue_ = value; }
std::uint8_t SystemBus::openBusValue() const { return openBusValue_; }
std::uint32_t SystemBus::addressWidth() const { return addressBits_; }

void SystemBus::setAddressWindow(std::uint32_t base, std::uint32_t size) {
    if (base > addressLimit_ || size == 0 || std::uint64_t(base) + size > std::uint64_t(addressLimit_) + 1)
        throw std::invalid_argument("RAM address window exceeds the configured address space");
    ramBase_ = base;
    ramSize_ = size;
    ram_.assign(size, openBusValue_);
}

bool SystemBus::addressValid(std::uint32_t address) const {
    return address <= addressLimit_;
}

void SystemBus::writeRam(std::uint32_t address, std::uint8_t value) {
    if (!addressValid(address) || address < ramBase_ || address - ramBase_ >= ramSize_)
        throw std::out_of_range("Address is outside the configured RAM window");
    ram_[address - ramBase_] = value;
}

std::optional<std::uint8_t> SystemBus::readRam(std::uint32_t address) const {
    if (!addressValid(address) || address < ramBase_ || address - ramBase_ >= ramSize_)
        return std::nullopt;
    return ram_[address - ramBase_];
}

std::uint8_t SystemBus::read(std::uint32_t address, AccessType type, std::string_view master) {
    ++timestamp_;
    const auto value = peek(address).value_or(openBusValue_);
    if (traceLimit_ != 0) {
        trace_.push_back({timestamp_, address, value, type, AccessDirection::Read,
                          std::string(master), std::nullopt, std::nullopt, std::nullopt,
                          !peek(address).has_value()});
        if (trace_.size() > traceLimit_)
            trace_.erase(trace_.begin(), trace_.begin() + (trace_.size() - traceLimit_));
    }
    return value;
}

void SystemBus::write(std::uint32_t address, std::uint8_t value, AccessType type,
                      std::string_view master) {
    ++timestamp_;
    if (peek(address).has_value())
        writeRam(address, value);
    if (traceLimit_ != 0) {
        trace_.push_back({timestamp_, address, value, type, AccessDirection::Write,
                          std::string(master), std::nullopt, std::nullopt, std::nullopt,
                          !peek(address).has_value()});
        if (trace_.size() > traceLimit_)
            trace_.erase(trace_.begin(), trace_.begin() + (trace_.size() - traceLimit_));
    }
}

std::optional<std::uint8_t> SystemBus::peek(std::uint32_t address) const {
    if (!addressValid(address) || address < ramBase_ || address - ramBase_ >= ramSize_)
        return std::nullopt;
    return ram_[address - ramBase_];
}

const std::vector<BusTransaction>& SystemBus::trace() const { return trace_; }
void SystemBus::clearTrace() { trace_.clear(); }
void SystemBus::setTraceLimit(std::size_t limit) { traceLimit_ = limit; }

}
