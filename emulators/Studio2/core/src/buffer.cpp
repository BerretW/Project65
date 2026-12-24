#include "studio2/buffer.hpp"

namespace studio2 {

Buffer::Buffer(std::size_t size) : data_(size, 0) {}
std::size_t Buffer::size() const { return data_.size(); }

std::optional<std::uint8_t> Buffer::read8(std::uint32_t offset) const {
    if (offset >= data_.size())
        return std::nullopt;
    return data_[offset];
}

bool Buffer::write8(std::uint32_t offset, std::uint8_t value) {
    if (offset >= data_.size())
        return false;
    data_[offset] = value;
    return true;
}

void Buffer::fill(std::uint8_t value) {
    for (auto& byte : data_)
        byte = value;
}

std::vector<std::uint8_t> Buffer::copy() const { return data_; }

}
