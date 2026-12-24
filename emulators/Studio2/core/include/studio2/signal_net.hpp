#pragma once

#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

namespace studio2 {

enum class LogicState : std::uint8_t { Low, High, HighImpedance, Undefined };

enum class DriveType : std::uint8_t {
    PushPull,
    OpenDrain,
    OpenCollector,
    TriState,
    Passive
};

struct PinState {
    std::string pinId;
    DriveType drive = DriveType::Passive;
    LogicState strong = LogicState::HighImpedance;
    LogicState pull = LogicState::HighImpedance;
};

struct ResolvedNet {
    LogicState state = LogicState::HighImpedance;
    bool contention = false;
};

class SignalNet {
public:
    explicit SignalNet(std::uint64_t timestamp = 0);
    void setPull(LogicState pull);
    void addPin(PinState pin);
    void removePin(const std::string& pinId);
    PinState* findPin(const std::string& pinId);
    ResolvedNet resolve(std::uint64_t timestamp);
    const std::vector<PinState>& pins() const;

private:
    std::uint64_t timestamp_;
    LogicState pull_ = LogicState::HighImpedance;
    std::vector<PinState> pins_;
};

}
