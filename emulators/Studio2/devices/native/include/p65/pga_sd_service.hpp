#pragma once

#include <array>
#include <bitset>
#include <cstdint>
#include <functional>
#include <memory>
#include <span>
#include <unordered_map>
#include <vector>

namespace p65 {

class PgaFatVolume;
class PgaSdImage {
public:
    static constexpr std::size_t sectorSize = 512;
    explicit PgaSdImage(std::uint32_t sectorCount);
    std::uint32_t sectorCount() const { return sectorCount_; }
    bool read(std::uint32_t lba, std::span<std::uint8_t> bytes) const;
    bool write(std::uint32_t lba, std::span<const std::uint8_t> bytes);

private:
    using Sector = std::array<std::uint8_t, sectorSize>;
    std::uint32_t sectorCount_;
    std::unordered_map<std::uint32_t, Sector> sectors_;
    bool inRange(std::uint32_t lba, std::size_t bytes) const;
};

// In-memory SD service; host-directory synchronization is not implemented.
class PgaSdService {
public:
    static constexpr std::size_t sectorSize = PgaSdImage::sectorSize;
    explicit PgaSdService(std::uint32_t sectorCount);
    ~PgaSdService();

    void reset();
    void submit(std::uint8_t opcode, std::span<const std::uint8_t> payload);
    void poll();
    std::uint8_t response(std::uint8_t bank) const;
    PgaSdImage& image() { return image_; }
    const PgaSdImage& image() const { return image_; }

private:
    enum class Phase : std::uint8_t { Idle, Busy, Done, Error };
    enum class Owner : std::uint8_t { None, Raw, File };
    enum class FileAccess { None, Read, Write, Append };
    using Sector = std::array<std::uint8_t, sectorSize>;

    PgaSdImage image_;
    std::unique_ptr<PgaFatVolume> volume_;
    Sector buffer_{};
    std::bitset<sectorSize> coverage_;
    bool uploading_ = false, rejected_ = false, malformed_ = false;
    Phase phase_ = Phase::Idle;
    Owner owner_ = Owner::None;
    std::uint8_t opcode_ = 0, error_ = 0, data_ = 0, flags_ = 0, fatResult_ = 0;
    FileAccess fileAccess_ = FileAccess::None;
    std::vector<std::uint8_t> request_;
    std::uint16_t length_ = 0, count_ = 0, cursor_ = 0;

    std::uint8_t metadata(std::uint8_t index) const;
    std::uint8_t execute();
};

// Consumes the bytes following ESC,10; payload bytes are always literal.
class PgaSdPacketDecoder {
public:
    void begin();
    void reset();
    bool active() const;
    bool receive(std::uint8_t byte, PgaSdService& service);
    // Test hook: may change a complete packet, or drop it by returning false.
    std::function<bool(std::uint8_t opcode, std::span<std::uint8_t> payload)> intercept;

private:
    enum class State { Idle, Opcode, Length, Payload };
    State state_ = State::Idle;
    std::uint8_t opcode_ = 0, length_ = 0;
    std::size_t received_ = 0;
    std::array<std::uint8_t, 255> payload_{};
};

}
