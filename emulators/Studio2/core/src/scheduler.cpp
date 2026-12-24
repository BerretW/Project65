#include "studio2/scheduler.hpp"

#include <utility>

namespace studio2 {

std::uint64_t Scheduler::cycles() const { return cycles_; }

void Scheduler::pause() { paused_ = true; }
void Scheduler::resume() { paused_ = false; }

void Scheduler::advance(std::uint64_t cycles) {
    if (paused_)
        return;
    cycles_ += cycles;
    while (!events_.empty() && events_.top().deadline <= cycles_) {
        auto event = events_.top();
        events_.pop();
        event.callback();
        if (event.period != 0) {
            Event repeat{event.deadline + event.period, ++sequence_, event.period,
                         std::move(event.callback)};
            events_.push(std::move(repeat));
        }
    }
}

void Scheduler::after(std::uint64_t delayCycles, Callback callback) {
    events_.push({cycles_ + delayCycles, ++sequence_, 0, std::move(callback)});
}

void Scheduler::every(std::uint64_t periodCycles, Callback callback) {
    if (periodCycles == 0)
        return;
    events_.push({cycles_ + periodCycles, ++sequence_, periodCycles,
                  std::move(callback)});
}

std::size_t Scheduler::pending() const { return events_.size(); }

}
