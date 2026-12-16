#pragma once

#include <cstdint>
#include <functional>
#include <queue>
#include <vector>

namespace studio2 {

class Scheduler {
public:
    using Callback = std::function<void()>;

    std::uint64_t cycles() const;
    void advance(std::uint64_t cycles);
    void pause();
    void resume();
    void after(std::uint64_t delayCycles, Callback callback);
    void every(std::uint64_t periodCycles, Callback callback);
    std::size_t pending() const;

private:
    struct Event {
        std::uint64_t deadline;
        std::uint64_t sequence;
        std::uint64_t period;
        Callback callback;
    };
    struct Compare {
        bool operator()(const Event& a, const Event& b) const {
            if (a.deadline != b.deadline)
                return a.deadline > b.deadline;
            return a.sequence > b.sequence;
        }
    };
    std::uint64_t cycles_ = 0;
    std::uint64_t sequence_ = 0;
    bool paused_ = false;
    std::priority_queue<Event, std::vector<Event>, Compare> events_;
};

}
