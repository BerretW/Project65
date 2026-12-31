#pragma once

#include "p65/pga_bus_cache.hpp"
#include "p65/pga_sd_service.hpp"
#include <array>
#include <chrono>
#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <utility>
#include <vector>

namespace p65 {

struct BoardPicoSprite {
    std::uint16_t x = 0;
    std::uint8_t y = 0, color = 0, palette = 0;
    std::uint8_t width = 16, height = 16, flip = 0;
    bool enabled = false, multicolor = false;
    std::array<std::uint8_t, 128> bitmap{};
};
struct BoardVideoWrite {
    std::uint64_t cycles;
    std::uint16_t address;
    std::uint8_t value;
};
struct BoardSpriteCommand {
    std::uint64_t cycles = 0;
    std::uint16_t x = 0;
    std::uint8_t opcode = 0, sprite = 0, y = 0, color = 0, visible = 0;
    // 1 = applied, 2 = unknown opcode, 3 = invalid parameters.
    std::uint8_t status = 0, bitmapLength = 0;
    std::array<std::uint8_t, 128> bitmap{};
};
struct BoardPicoVga {
    static constexpr std::size_t cells = 1000;
    static constexpr std::size_t spriteCount = 256;
    static constexpr std::size_t pgaTileMapBytes = 64 * 64 * 2;
    static constexpr std::size_t pgaTileCount = 1024;
    static constexpr std::size_t pgaTilesetBytes = pgaTileCount * 32;
    static constexpr std::size_t pgaBitmapBytes = 640 * 480;
    std::array<std::uint8_t, cells> characters{}, attributes{};
    std::array<std::uint8_t, 2000> characters80{}, attributes80{};
    bool text80Supported = false;
    unsigned columns() const { return text80Supported && (control & 8) ? 80 : 40; }
    std::span<std::uint8_t> activeCharacters() { return columns() == 80 ? std::span<std::uint8_t>(characters80) : std::span<std::uint8_t>(characters); }
    std::span<std::uint8_t> activeAttributes() { return columns() == 80 ? std::span<std::uint8_t>(attributes80) : std::span<std::uint8_t>(attributes); }
    std::span<const std::uint8_t> activeCharacters() const { return columns() == 80 ? std::span<const std::uint8_t>(characters80) : std::span<const std::uint8_t>(characters); }
    std::span<const std::uint8_t> activeAttributes() const { return columns() == 80 ? std::span<const std::uint8_t>(attributes80) : std::span<const std::uint8_t>(attributes); }
    std::vector<BoardPicoSprite> sprites = std::vector<BoardPicoSprite>(spriteCount);
    std::uint16_t address = 0;
    std::uint8_t x = 0, y = 0, color = 2, control = 5;
    bool colorMemory = false, spriteProtocol = true;
    BoardPicoVga();
    void reset();
    void enablePgaSd(std::uint32_t sectorCount);
    void attachPgaSd(std::unique_ptr<PgaSdService> service);
    PgaSdService* sdService() { return sd_.get(); }
    void setSdFence(bool supported) { cache_.fence = supported; }
    enum class SdFault { Reset, Short };
    // Disturb the next SD packet with this opcode.
    void injectSdFault(SdFault fault, std::uint8_t opcode);
    void tick();
    bool cursorVisible() const;
    void setSpriteProtocol(bool enabled);
    bool editCell(std::size_t index, std::uint8_t character, std::uint8_t attribute);
    bool pgaGraphicsEnabled() const { return pgaGraphicsEnabled_; }
    std::uint8_t pgaMode() const { return pgaConfig_[0]; }
    std::uint8_t pgaLayerMask() const { return pgaConfig_[1]; }
    std::uint8_t pgaHudTransparent() const { return pgaConfig_[2]; }
    std::uint8_t pgaTextPalette() const { return pgaTextPalette_; }
    std::uint16_t pgaScrollX(std::size_t layer) const { return pgaScrollX_[layer & 1]; }
    std::uint16_t pgaScrollY(std::size_t layer) const { return pgaScrollY_[layer & 1]; }
    std::uint16_t pgaPaletteColor(std::uint8_t palette, std::uint8_t index) const {
        return pgaPalette_[palette & 15][index & 15];
    }
    std::uint8_t pgaTileMapByte(std::size_t layer, std::size_t offset) const;
    std::uint8_t pgaTilesetByte(std::size_t offset) const;
    std::uint8_t pgaBitmapByte(std::size_t offset) const;
    std::uint8_t pgaSpritePalette(std::size_t id) const { return spritePalettes_[id & 0xff]; }
    std::uint8_t pgaStatus() const { return pgaStatus_; }
    std::uint8_t peek(std::uint16_t reg) const;
    std::uint8_t read(std::uint16_t reg);
    void write(std::uint16_t reg, std::uint8_t value);
    std::optional<BoardSpriteCommand> takeSpriteEvent();
private:
    enum class ExtendedPacketState : std::uint8_t { Idle, Opcode, Length, Payload, PalettePayload, RegisterPayload };
    std::chrono::steady_clock::time_point started_;
    std::optional<std::uint8_t> opcode_;
    std::optional<BoardSpriteCommand> spriteEvent_;
    std::vector<std::uint8_t> packet_;
    std::unique_ptr<PgaSdService> sd_;
    PgaSdPacketDecoder sdDecoder_;
    PgaBusCache cache_; // only used with an SD card
    std::optional<std::pair<SdFault, std::uint8_t>> fault_;
    void apply(std::uint8_t reg, std::uint8_t value);
    std::uint8_t liveResponse() const;
    bool sdEscape_ = false;
    std::uint8_t responseBank_ = 0;
    std::vector<std::uint8_t> pgaTileMaps_ = std::vector<std::uint8_t>(2 * pgaTileMapBytes);
    std::vector<std::uint8_t> pgaTileset_ = std::vector<std::uint8_t>(pgaTilesetBytes);
    std::vector<std::uint8_t> pgaBitmap_ = std::vector<std::uint8_t>(pgaBitmapBytes);
    std::array<std::uint8_t, spriteCount> spritePalettes_{};
    std::array<std::array<std::uint16_t, 16>, 16> pgaPalette_{};
    std::array<std::uint16_t, 2> pgaStagedScrollX_{}, pgaStagedScrollY_{};
    std::array<std::uint16_t, 2> pgaScrollX_{}, pgaScrollY_{};
    std::array<std::uint8_t, 4> pgaStagedConfig_{}, pgaConfig_{};
    std::array<std::uint8_t, 128> pgaPacket_{};
    std::array<std::uint8_t, 4> pgaPalettePacket_{};
    std::uint32_t pgaCursor_ = 0;
    std::uint8_t pgaTarget_ = 0, pgaGroup_ = 0, pgaOpcode_ = 0, pgaPacketLength_ = 0;
    std::uint8_t pgaPacketPosition_ = 0, pgaPalettePosition_ = 0, pgaStatus_ = 0, pgaResult_ = 0;
    std::uint8_t pgaResponseBank_ = 0, pgaTextPalette_ = 0;
    std::uint8_t apiEcho_ = 0xa6, windowRegister_ = 0;
    std::uint8_t pgaTransformStatus_ = 0, pgaCollisionResult_ = 0;
    bool pgaGraphicsEnabled_ = false, pgaEscapePending_ = false;
    ExtendedPacketState pgaPacketState_ = ExtendedPacketState::Idle;
    void clear();
    void nextRow();
    void right();
    void left();
    void advance();
    void put(std::uint8_t value);
    bool receiveSprite(std::uint8_t value);
    void receiveExtendedByte(std::uint8_t value);
    void applyExtendedPacket();
    void writeLogical(std::uint8_t reg, std::uint8_t value);
    std::uint8_t readLogical(std::uint8_t reg) const;
    std::uint8_t* pgaTarget(std::uint8_t target, std::size_t& size);
    const std::uint8_t* pgaTarget(std::uint8_t target, std::size_t& size) const;
    void initializePgaPalette();
    std::uint8_t attribute() const;
};

// Logical 320x240 preview, shared by both Studio front ends.
void renderPicoVga(const BoardPicoVga& pico, std::span<std::uint32_t> pixels);

} // namespace p65
