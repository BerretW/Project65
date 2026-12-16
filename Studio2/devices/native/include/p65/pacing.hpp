#pragma once
#include <algorithm>
#include <cstdint>

namespace p65 {
class CyclePacer {
public:
    // A frequency of zero means unthrottled.
    void setFrequencyHz(std::uint64_t frequency) { frequencyHz_ = frequency; reset(); }
    void setPercent(unsigned percent) { setFrequencyHz(static_cast<std::uint64_t>(percent) * 10000); }
    void reset() { budget_ = 0; }
    void advance(std::uint64_t elapsedNanoseconds) {
        if (frequencyHz_ == 0) return;
        const auto earned = static_cast<double>(elapsedNanoseconds) * frequencyHz_ / 1000000000.0;
        budget_ = std::min(budget_ + earned, 100000.0);
    }
    bool canStep() const { return frequencyHz_ == 0 || budget_ >= 1.0; }
    void consume(std::uint64_t cycles) {
        if (frequencyHz_ != 0) budget_ -= static_cast<double>(cycles);
    }
    double budget() const { return budget_; }
    bool unlimited() const { return frequencyHz_ == 0; }
private:
    std::uint64_t frequencyHz_ = 1000000;
    double budget_ = 0;
};
}
