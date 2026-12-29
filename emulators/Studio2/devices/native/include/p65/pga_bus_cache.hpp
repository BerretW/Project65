#pragma once

#include <cstdint>
#include <deque>

namespace p65 {

// Bus front end of the RP2350 PicoVGA: register writes wait in a FIFO and reads
// of $C0FE come from a cache which lags behind the card. Only the $F0/$F1 fence
// written to $C0FF guarantees that both have caught up.
class PgaBusCache {
public:
    static constexpr unsigned latency = 8; // calls of step()

    bool fence = true; // false models firmware without the fence (API $A5)

    void reset() {
        writes_.clear();
        response_ = 0xff;
        token_ = 0xa6;
        now_ = publishing_ = 0;
    }
    void write(std::uint8_t reg, std::uint8_t value) {
        writes_.push_back({reg, value, now_ + latency});
    }
    std::uint8_t id() const { return fence ? token_ : 0xa5; }
    std::uint8_t response() const { return response_; }
    // A logical register write received inside an ESC packet is already
    // ordered with preceding bus writes, just like a direct fence.
    void acknowledgeFence(std::uint8_t value, std::uint8_t response) {
        response_ = response;
        token_ = value == 0xf2 ? 0xa6 : value;
    }

    // apply(reg, value) processes a queued write; live() is the card's current
    // response byte.
    template <class Apply, class Live>
    void step(Apply apply, Live live) {
        if (!writes_.empty() && ++now_ >= writes_.front().due) process(apply, live);
        const std::uint8_t current = live();
        if (current == response_) publishing_ = 0;
        else if (++publishing_ >= latency) {
            response_ = current;
            publishing_ = 0;
        }
    }

    // Process everything at once, to keep other register accesses in order.
    template <class Apply, class Live>
    void flush(Apply apply, Live live) {
        while (!writes_.empty()) process(apply, live);
    }

private:
    template <class Apply, class Live>
    void process(Apply apply, Live live) {
        const auto [reg, value, due] = writes_.front();
        writes_.pop_front();
        if (fence && reg == 15 && value >= 0xf0 && value <= 0xf2) {
            acknowledgeFence(value, live());
        } else {
            apply(reg, value);
        }
    }
    struct Write { std::uint8_t reg, value; std::uint32_t due; };
    std::deque<Write> writes_;
    std::uint8_t response_ = 0xff, token_ = 0xa6;
    std::uint32_t now_ = 0;
    unsigned publishing_ = 0;
};

}
