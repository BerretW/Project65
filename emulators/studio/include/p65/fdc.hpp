#pragma once

#include <array>
#include <cstdint>
#include <deque>
#include <vector>

namespace p65 {

// Minimal polled, non-DMA 82077AA with one standard PC floppy drive 0 at $C0E0-$C0E7.
// Data is delivered without rotation delays. Empty drives can simulate no
// index pulses or the immediate missing-ID/not-ready results seen on hardware.
class Fdc82077 {
public:
    static constexpr std::size_t imageSize = 2880 * 512;
    void connect(bool connected);
    // An empty image ejects the disk. Connects the controller.
    void insert(std::vector<std::uint8_t> image);
    void setWriteProtected(bool value) { writeProtected_ = value; }
    // The next reads of this sector end with a data CRC error.
    void failReads(std::uint32_t lba, unsigned count, bool missing = false) {
        faultLba_ = lba; faults_ = count; missingSector_ = missing;
    }
    void setEmptyMode(unsigned mode) { emptyMode_ = mode; }
    void setDoubleStep(bool enabled) { doubleStep_ = enabled; }
    void failWrites(std::uint32_t lba, unsigned count) { writeFaultLba_ = lba; writeFaults_ = count; }
    const std::vector<std::uint8_t>& image() const { return image_; }
    bool connected() const { return connected_; }
    void reset();
    std::uint8_t read(std::uint16_t reg);
    void write(std::uint16_t reg, std::uint8_t value);
    std::uint8_t peek(std::uint16_t reg) const;

private:
    void execute();
    bool unavailable(std::uint8_t drive, std::uint8_t c, std::uint8_t h,
                     std::uint8_t r, std::uint8_t n);
    void readData();
    void beginWrite();
    void beginFormat();
    void finishFormat();
    void writeData(std::uint8_t value);
    bool connected_ = false;
    bool writeProtected_ = false;
    bool hung_ = false;
    unsigned emptyMode_ = 0;
    bool missingSector_ = false;
    bool doubleStep_ = false;
    unsigned idPosition_ = 0;
    unsigned spt_ = 18, cylinders_ = 80, rate_ = 0, ccr_ = 0;
    unsigned logicalCylinder() const { return doubleStep_ ? cylinder_ / 2 : cylinder_; }
    bool geometryReady() const { return ccr_ == (doubleStep_ ? 1u : rate_) &&
        (!doubleStep_ || (spt_ == 9 && cylinders_ == 40 && !(cylinder_ & 1))) &&
        logicalCylinder() < cylinders_; }
    std::uint8_t dor_ = 0;
    std::uint8_t cylinder_ = 0;
    std::uint8_t pending_ = 0;          // drives reporting after a reset
    bool seekDone_ = false;
    std::uint32_t faultLba_ = 0;
    unsigned faults_ = 0;
    std::uint32_t writeFaultLba_ = 0, writeLba_ = 0;
    unsigned writeFaults_ = 0;
    std::size_t writePos_ = 0;
    bool writing_ = false;
    bool formatting_ = false;
    bool diskChanged_ = true;
    unsigned formatBytes_ = 0;
    std::uint8_t formatFill_ = 0;
    std::array<std::uint8_t, 512> writeBuffer_{};
    std::array<std::uint8_t, 7> writeResult_{};
    std::vector<std::uint8_t> image_;
    std::vector<std::uint8_t> command_;
    std::deque<std::uint8_t> data_;
    std::deque<std::uint8_t> result_;
};

}
