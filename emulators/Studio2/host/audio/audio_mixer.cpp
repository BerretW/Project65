#include "audio_mixer.hpp"

namespace studio2 {

void AudioMixer::submit(std::span<const std::int16_t> samples) {
    queue_.insert(queue_.end(), samples.begin(), samples.end());
    if (queue_.size() > 65536)
        queue_.erase(queue_.begin(), queue_.begin() + (queue_.size() - 65536));
}

std::size_t AudioMixer::available() const { return queue_.size(); }

std::vector<std::int16_t> AudioMixer::take(std::size_t count) {
    count = std::min(count, queue_.size());
    std::vector<std::int16_t> result(queue_.begin(), queue_.begin() + count);
    queue_.erase(queue_.begin(), queue_.begin() + count);
    return result;
}

}
