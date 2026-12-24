#pragma once

#include <cstdint>
#include <algorithm>
#include <span>
#include <vector>

namespace studio2 {

class AudioMixer {
public:
    void submit(std::span<const std::int16_t> samples);
    std::size_t available() const;
    std::vector<std::int16_t> take(std::size_t count);

private:
    std::vector<std::int16_t> queue_;
};

}
