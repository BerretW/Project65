#include "studio2/analyzers.hpp"

#include <algorithm>
#include <string>

namespace studio2 {

void BusCapture::capture(const BusTransaction& entry) {
    entries.push_back(entry);
    if (entries.size() > 4096)
        entries.erase(entries.begin());
}

void BusCapture::clear() { entries.clear(); }
std::string BusCapture::csv() const {
    std::string output = "timestamp,address,data,access,direction,master,target\n";
    for (const auto& entry : entries) {
        output += std::to_string(entry.timestamp) + "," +
                  std::to_string(entry.address) + "," +
                  std::to_string(entry.data) + "," +
                  std::to_string(static_cast<unsigned>(entry.type)) + "," +
                  std::to_string(static_cast<unsigned>(entry.direction)) + "," +
                  entry.master + "," +
                  (entry.device ? *entry.device : "") + "\n";
    }
    return output;
}

void SignalCapture::capture(std::string_view netName,
                            std::uint64_t timestamp,
                            const ResolvedNet& resolved) {
    entries.push_back({timestamp, std::string(netName),
                       resolved.state, resolved.contention});
    if (entries.size() > limit)
        entries.erase(entries.begin(), entries.begin() +
                       (entries.size() - limit));
}

void SignalCapture::clear() { entries.clear(); }
std::string SignalCapture::csv() const {
    std::string output = "timestamp,net,state,contention\n";
    for (const auto& entry : entries) {
        output += std::to_string(entry.timestamp) + "," +
                  entry.netName + "," +
                  std::to_string(static_cast<unsigned>(entry.state)) + "," +
                  (entry.contention ? "1" : "0") + "\n";
    }
    return output;
}

std::string SignalCapture::vcd(std::string_view clockName) const {
    std::string output =
        "$date 2026-12-15 $end\n"
        "$version Studio2 $end\n"
        "$timescale 1 cycle $end\n"
        "$scope module project65 $end\n"
        "$var wire 1 ! ";
    output += std::string(clockName);
    output += " $end\n$upscope $end\n$enddefinitions $end\n";
    for (const auto& entry : entries) {
        output += "#" + std::to_string(entry.timestamp) + "\n";
        output += std::to_string(entry.contention
                                     ? 2
                                     : static_cast<unsigned>(entry.state))
                  + "!\n";
    }
    return output;
}

}
