#pragma once

#include <cstdint>
#include <deque>
#include <span>

namespace studio2 {

class SerialService {
public:
    void send(std::span<const std::uint8_t> bytes);
    std::size_t receive(std::span<std::uint8_t> bytes);
    std::deque<std::uint8_t>& output();
    const std::deque<std::uint8_t>& output() const;

private:
    std::deque<std::uint8_t> tx_;
};

}
