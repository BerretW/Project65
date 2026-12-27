#pragma once

#include <array>
#include <cstdint>
#include <deque>
#include <vector>

namespace p65 {

// Minimal polled, non-DMA 82077AA with one 1.44 MB drive 0 at $C0E0-$C0E7.
// Read only; data is delivered without rotation delays. Without a disk, READ ID
// and READ DATA never finish, as on hardware without index pulses.
class Fdc82077 {
public:
    static constexpr std::size_t imageSize = 2880 * 512;
    void connect(bool connected);
    // An empty image ejects the disk. Connects the controller.
    void insert(std::vector<std::uint8_t> image);
    void setWriteProtected(bool value) { writeProtected_ = value; }
    // The next reads of this sector end with a data CRC error.
    void failReads(std::uint32_t lba, unsigned count) { faultLba_ = lba; faults_ = count; }
    bool connected() const { return connected_; }
    void reset();
    std::uint8_t read(std::uint16_t reg);
    void write(std::uint16_t reg, std::uint8_t value);
    std::uint8_t peek(std::uint16_t reg) const;

private:
    void execute();
    void readData();
    bool connected_ = false;
    bool writeProtected_ = false;
    bool hung_ = false;
    std::uint8_t dor_ = 0;
    std::uint8_t cylinder_ = 0;
    std::uint8_t pending_ = 0;          // drives reporting after a reset
    bool seekDone_ = false;
    std::uint32_t faultLba_ = 0;
    unsigned faults_ = 0;
    std::vector<std::uint8_t> image_;
    std::vector<std::uint8_t> command_;
    std::deque<std::uint8_t> data_;
    std::deque<std::uint8_t> result_;
};

}
