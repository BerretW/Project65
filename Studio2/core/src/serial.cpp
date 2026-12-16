#include "studio2/serial.hpp"

namespace studio2 {

void SerialService::send(std::span<const std::uint8_t> bytes) {
    for (auto byte : bytes)
        tx_.push_back(byte);
}

std::size_t SerialService::receive(std::span<std::uint8_t> bytes) {
    std::size_t count = 0;
    while (count < bytes.size() && !tx_.empty()) {
        bytes[count++] = tx_.front();
        tx_.pop_front();
    }
    return count;
}

std::deque<std::uint8_t>& SerialService::output() { return tx_; }
const std::deque<std::uint8_t>& SerialService::output() const { return tx_; }

}
