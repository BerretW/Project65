#pragma once

#include <cstdint>
#include <string>
#include <unordered_map>

namespace studio2 {

enum class InterruptKind : std::uint8_t { Irq, Nmi };

class InterruptRouter {
public:
    void assertLine(const std::string& source, InterruptKind kind);
    void clearLine(const std::string& source, InterruptKind kind);
    bool irqAsserted() const;
    bool nmiAsserted() const;
    void reset();

private:
    std::unordered_map<std::string, InterruptKind> irq_;
    std::unordered_map<std::string, InterruptKind> nmi_;
};

}
