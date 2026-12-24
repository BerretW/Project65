#pragma once

#include "studio2/system_bus.hpp"
#include "studio2/signal_net.hpp"
#include <cstdint>
#include <string>
#include <vector>

namespace studio2 {

struct SignalCaptureEntry {
    std::uint64_t timestamp;
    std::string netName;
    LogicState state;
    bool contention;
};

struct BusCapture {
    std::vector<BusTransaction> entries;
    void capture(const BusTransaction& entry);
    void clear();
    std::string csv() const;
};

struct SignalCapture {
    std::vector<SignalCaptureEntry> entries;
    std::size_t limit = 4096;
    void capture(std::string_view netName,
                 std::uint64_t timestamp,
                 const ResolvedNet& resolved);
    void clear();
    std::string csv() const;
    std::string vcd(std::string_view clockName = "Studio2") const;
};

}
