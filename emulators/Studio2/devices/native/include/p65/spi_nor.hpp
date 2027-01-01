#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <vector>

namespace p65 {

// SPI mode 0 NOR flash (commands 02/03/05/06/20/9F) backed by an image file.
// Erase and program are instantaneous and written through to the file.
class SpiNor {
public:
    static constexpr std::size_t defaultSize = 8 * 1024 * 1024;   // W25Q64

    // A missing file is created erased. An existing one keeps its size, which
    // must be a power of two from 128 KiB to 16 MiB.
    explicit SpiNor(const std::filesystem::path& path) {
        const bool exists = std::filesystem::exists(path);
        const std::size_t size = exists
            ? static_cast<std::size_t>(std::filesystem::file_size(path)) : defaultSize;
        if (size < 0x20000 || size > 0x1000000 || (size & (size - 1)))
            throw std::invalid_argument("Flash image size must be a power of two, 128 KiB to 16 MiB.");
        data_.assign(size, 0xff);
        if (!exists) std::ofstream(path, std::ios::binary);
        file_.open(path, std::ios::binary | std::ios::in | std::ios::out);
        if (!file_) throw std::runtime_error("Cannot open flash image.");
        if (exists) file_.read(reinterpret_cast<char*>(data_.data()), static_cast<std::streamsize>(size));
        else store(0, size);
        if (!file_) throw std::runtime_error("Cannot access flash image.");
        while ((std::size_t{1} << capacity_) < size) ++capacity_;
    }

    void select() { command_.clear(); bits_ = 0; shift_ = 0; out_ = 0xff; }

    void deselect() {
        if (command_.empty()) return;
        const auto code = command_[0];
        if (code == 0x06) writeEnabled_ = true;
        else if (writeEnabled_ && code == 0x02 && command_.size() > 4) {
            writeEnabled_ = false;
            const auto start = address();
            const auto page = start & ~std::size_t{0xff};
            for (std::size_t i = 4; i < command_.size(); ++i)
                data_[page | ((start + i - 4) & 0xff)] &= command_[i];
            store(page, 0x100);
        } else if (writeEnabled_ && code == 0x20 && command_.size() == 4) {
            writeEnabled_ = false;
            const auto sector = address() & ~std::size_t{0xfff};
            std::fill_n(data_.begin() + static_cast<std::ptrdiff_t>(sector), 0x1000, 0xff);
            store(sector, 0x1000);
        }
        command_.clear();
    }

    // Rising SCK edge: returns the MISO bit and shifts in MOSI.
    bool clock(bool mosi) {
        const bool miso = (out_ >> (7 - bits_)) & 1;
        shift_ = static_cast<std::uint8_t>((shift_ << 1) | (mosi ? 1 : 0));
        if (++bits_ == 8) { bits_ = 0; received(shift_); }
        return miso;
    }

private:
    std::size_t address() const {
        return ((std::size_t{command_[1]} << 16) | (std::size_t{command_[2]} << 8) | command_[3])
            % data_.size();
    }
    void received(std::uint8_t value) {
        // A page program needs 4 + 256 bytes; longer reads only need their count.
        if (command_.size() < 260) command_.push_back(value);
        out_ = 0xff;
        const auto code = command_[0];
        if (code == 0x9f && command_.size() <= 3) {
            const std::array<std::uint8_t, 3> id{0xef, 0x40, capacity_};
            out_ = id[command_.size() - 1];
        } else if (code == 0x05) {
            out_ = writeEnabled_ ? 2 : 0;
        } else if (code == 0x03 && command_.size() >= 4) {
            if (command_.size() == 4) next_ = address();
            out_ = data_[next_];
            next_ = (next_ + 1) % data_.size();
        }
    }
    void store(std::size_t offset, std::size_t count) {
        file_.seekp(static_cast<std::streamoff>(offset));
        file_.write(reinterpret_cast<const char*>(data_.data() + offset),
                    static_cast<std::streamsize>(count));
        file_.flush();
    }

    std::vector<std::uint8_t> data_, command_;
    std::fstream file_;
    std::size_t next_ = 0;
    std::uint8_t capacity_ = 0, shift_ = 0, out_ = 0xff;
    unsigned bits_ = 0;
    bool writeEnabled_ = false;
};

// VIA PORTB wiring: PB0 MOSI, PB1 SCK, PB2..PB6 /CS0..4, PB7 MISO.
class SpiBus {
public:
    static constexpr unsigned devices = 5;

    void attach(unsigned cs, const std::filesystem::path& path) {
        if (cs >= devices) throw std::invalid_argument("Chip select must be 0 to 4.");
        chips_[cs].reset();
        chips_[cs] = std::make_unique<SpiNor>(path);
    }
    void detach(unsigned cs) {
        if (cs >= devices) throw std::invalid_argument("Chip select must be 0 to 4.");
        chips_[cs].reset();
    }
    bool connected() const {
        for (const auto& chip : chips_) if (chip) return true;
        return false;
    }
    // New level of the pins (inputs read as pulled high). Returns MISO.
    bool drive(std::uint8_t pins) {
        const auto old = pins_;
        pins_ = pins;
        bool selected = false;
        for (unsigned cs = 0; cs < devices; ++cs) {
            const auto line = static_cast<std::uint8_t>(4u << cs);
            const bool was = !(old & line), now = !(pins & line);
            if (!chips_[cs]) continue;
            if (now && !was) chips_[cs]->select();
            else if (was && !now) chips_[cs]->deselect();
            if (!now) continue;
            selected = true;
            if (was && (pins & 2) && !(old & 2)) miso_ = chips_[cs]->clock(pins & 1);
        }
        if (!selected) miso_ = true;
        return miso_;
    }

    // Call after a VIA register write: follows ORB/DDRB and presents MISO on PB7.
    template <class Via>
    void update(Via& via, std::uint16_t reg) {
        if (!connected() || ((reg & 15) != 0 && (reg & 15) != 2)) return;
        const bool miso = drive(static_cast<std::uint8_t>(via.orb | ~via.ddrb));
        via.setPortBInput(static_cast<std::uint8_t>((via.portBInput() & 0x7f) | (miso ? 0x80 : 0)));
    }

private:
    std::array<std::unique_ptr<SpiNor>, devices> chips_;
    std::uint8_t pins_ = 0xff;
    bool miso_ = true;
};
}
