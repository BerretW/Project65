#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace studio2 {

enum class AccessType : std::uint8_t {
    CpuInstructionFetch,
    CpuDataRead,
    CpuDataWrite,
    DebuggerInspection,
    DebuggerModification,
    DmaRead,
    DmaWrite,
    DeviceOriginated
};

enum class AccessDirection : std::uint8_t {
    Read,
    Write
};

struct BusTransaction {
    std::uint64_t timestamp = 0;
    std::uint32_t address = 0;
    std::uint8_t data = 0;
    AccessType type = AccessType::CpuDataRead;
    AccessDirection direction = AccessDirection::Read;
    std::string master;
    std::optional<std::string> device;
    std::optional<std::string> chipSelect;
    std::optional<std::uint32_t> offset;
    bool unmapped = false;
};

class SystemBus {
public:
    explicit SystemBus(std::uint32_t addressBits = 16,
                       std::uint8_t openBusValue = 0xff);

    void setOpenBusValue(std::uint8_t value);
    std::uint8_t openBusValue() const;
    std::uint32_t addressWidth() const;

    void writeRam(std::uint32_t address, std::uint8_t value);
    std::optional<std::uint8_t> readRam(std::uint32_t address) const;
    void setAddressWindow(std::uint32_t base, std::uint32_t size);

    std::uint8_t read(std::uint32_t address, AccessType type = AccessType::CpuDataRead,
                      std::string_view master = "cpu");
    void write(std::uint32_t address, std::uint8_t value,
               AccessType type = AccessType::CpuDataWrite,
               std::string_view master = "cpu");

    std::optional<std::uint8_t> peek(std::uint32_t address) const;
    const std::vector<BusTransaction>& trace() const;
    void clearTrace();
    void setTraceLimit(std::size_t limit);

private:
    std::uint32_t addressBits_;
    std::uint32_t addressLimit_;
    std::uint8_t openBusValue_;
    std::uint64_t timestamp_ = 0;
    std::size_t traceLimit_ = 4096;
    std::uint32_t ramBase_ = 0;
    std::uint32_t ramSize_ = 0;
    std::vector<std::uint8_t> ram_;
    std::vector<BusTransaction> trace_;

    bool addressValid(std::uint32_t address) const;
};

}
