#include "studio2/signal_net.hpp"

#include <algorithm>

namespace studio2 {

SignalNet::SignalNet(std::uint64_t timestamp) : timestamp_(timestamp) {}
void SignalNet::setPull(LogicState pull) { pull_ = pull; }

void SignalNet::addPin(PinState pin) {
    if (findPin(pin.pinId))
        return;
    pins_.push_back(std::move(pin));
}

void SignalNet::removePin(const std::string& pinId) {
    pins_.erase(std::remove_if(pins_.begin(), pins_.end(),
                               [&](const PinState& pin) { return pin.pinId == pinId; }),
                pins_.end());
}

PinState* SignalNet::findPin(const std::string& pinId) {
    for (auto& pin : pins_)
        if (pin.pinId == pinId)
            return &pin;
    return nullptr;
}

const std::vector<PinState>& SignalNet::pins() const { return pins_; }

ResolvedNet SignalNet::resolve(std::uint64_t) {
    LogicState strong = LogicState::HighImpedance;
    bool strongSeen = false;
    bool contention = false;

    for (const auto& pin : pins_) {
        if (pin.strong == LogicState::HighImpedance ||
            pin.strong == LogicState::Undefined)
            continue;
        if (!strongSeen) {
            strong = pin.strong;
            strongSeen = true;
        } else if (strong != pin.strong) {
            contention = true;
        }
    }

    if (contention)
        return {LogicState::Undefined, true};
    if (strongSeen)
        return {strong, false};
    if (pull_ != LogicState::HighImpedance)
        return {pull_, false};
    return {LogicState::HighImpedance, false};
}

}
