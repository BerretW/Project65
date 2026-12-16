#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

namespace studio2 {

class Buffer {
public:
    explicit Buffer(std::size_t size);
    std::size_t size() const;
    std::optional<std::uint8_t> read8(std::uint32_t offset) const;
    bool write8(std::uint32_t offset, std::uint8_t value);
    void fill(std::uint8_t value);
    std::vector<std::uint8_t> copy() const;

private:
    std::vector<std::uint8_t> data_;
};

}
