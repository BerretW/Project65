#pragma once

#include "p65/fdc.hpp"
#include "p65/gal.hpp"
#include "p65/pga_bus_cache.hpp"
#include "p65/pga_sd_service.hpp"
#include "p65/w65c02.hpp"
#include <array>
#include <chrono>
#include <cstdint>
#include <deque>
#include <memory>
#include <optional>
#include <span>
#include <utility>
#include <vector>

namespace p65 {

enum class BoardRevision { V10_2_1, V11_1_1, V11_2_1 };
constexpr bool isV11Revision(BoardRevision revision) noexcept {
    return revision == BoardRevision::V11_1_1 || revision == BoardRevision::V11_2_1;
}
enum class ViaId { Via1, Via2 };
enum class BoardPort { A, B };
enum class BoardControlLine { CA1, CA2, CB1, CB2 };

struct IoDeviceMap {
    std::optional<std::uint8_t> aciaSlot = 0;
    std::optional<std::uint8_t> viaSlot = 1;
    std::optional<std::uint8_t> irqLatchSlot = 2;
    std::optional<std::uint8_t> picoVgaSlot;
};

struct BoardLines { bool nmi, irq; };

struct BoardVia {
    std::uint8_t ora = 0, orb = 0, ddra = 0, ddrb = 0;
    std::uint8_t sr = 0, acr = 0, pcr = 0, ifr = 0, ier = 0;
    std::uint16_t t1Counter = 0xffff, t1Latch = 0xffff, t2Counter = 0xffff;
    std::uint8_t t2LatchLow = 0xff;
    bool t1Running = false, t2Running = false;
    std::uint8_t portA() const;
    std::uint8_t portB() const;
    std::uint8_t portAInput() const { return inputA_; }
    std::uint8_t portBInput() const { return inputB_; }
    bool ca2OutputEnabled() const { return ((pcr >> 1) & 7) >= 4; }
    bool cb2OutputEnabled() const;
    bool ca1Pin() const { return ca1_; }
    void setPortAInput(std::uint8_t value);
    void setPortBInput(std::uint8_t value);
    void setCa1(bool level);
    void setCa2(bool level);
    bool cb1Pin() const { return cb1_; }
    void setCb1(bool level);
    void setCb2(bool level);
    bool ca2Pin() const;
    bool cb2Pin() const;
    std::uint8_t peek(std::uint16_t reg) const;
    std::uint8_t read(std::uint16_t reg);
    void write(std::uint16_t reg, std::uint8_t value);
    bool tick(std::uint32_t cycles);
private:
    std::uint8_t inputA_ = 0xff, inputB_ = 0xff;
    std::uint8_t latchedA_ = 0xff, latchedB_ = 0xff;
    bool aLatchValid_ = false, bLatchValid_ = false;
    bool ca1_ = true, ca2_ = true, cb1_ = true, cb2_ = true;
    bool ca2Output_ = true, cb2Output_ = true, t1Pb7_ = true;
    bool ca2PulsePending_ = false, cb2PulsePending_ = false;
    bool shiftRunning_ = false;
    std::uint8_t shiftBits_ = 0, shiftMode_ = 0;
    std::uint32_t shiftDivider_ = 0;
    std::uint8_t readPortA() const;
    std::uint8_t readPortB() const;
    void portAccess(bool portA);
    void shiftOnce();
    void shiftMany(std::uint64_t count);
    void tickTimer1(std::uint32_t cycles);
    void tickTimer2(std::uint32_t cycles);
    void countT2Pulse();
    void updateControlOutputs();
    void updateIrq();
};

struct BoardAcia {
    std::uint8_t status = 0x10, command = 0, control = 0, rxData = 0;
    bool rdrf = false, irqPending = false;
    std::uint32_t baudDivider = 8680, rxTimer = 0;
    std::deque<std::uint8_t> rx, tx;
    std::uint8_t peek(std::uint16_t reg) const;
    std::uint8_t read(std::uint16_t reg);
    void write(std::uint16_t reg, std::uint8_t value);
    bool tick(std::uint32_t cycles);
private:
    void updateStatus();
};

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
    static constexpr std::size_t pgaTilesetBytes = 256 * 32;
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
    enum class ExtendedPacketState : std::uint8_t { Idle, Opcode, Length, Payload, PalettePayload };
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
    std::uint8_t* pgaTarget(std::uint8_t target, std::size_t& size);
    const std::uint8_t* pgaTarget(std::uint8_t target, std::size_t& size) const;
    void initializePgaPalette();
    std::uint8_t attribute() const;
};

// Single-owner, not thread-safe. tick returns asserted line levels, not edges.
class Board final : public CpuBus {
public:
    static constexpr std::size_t exramBankSize = 0x4000;
    static constexpr std::size_t exramBankCount = 32;
    static constexpr std::size_t exramSize = exramBankSize * exramBankCount;
    explicit Board(BoardRevision revision = BoardRevision::V10_2_1);
    BoardRevision revision() const { return revision_; }
    bool loadRom(std::span<const std::uint8_t> bytes);
    // Empty before the first successful load; content changes on the next successful load.
    std::span<const std::uint8_t> romImage() const;
    bool loadRam(std::uint16_t address, std::span<const std::uint8_t> bytes);
    bool writeRam(std::uint16_t address, std::uint8_t value);
    bool assignPicoVgaSlot(std::uint8_t slot);
    bool assignIoDeviceMap(const IoDeviceMap& map);
    // banks is 32 (512 KiB) or 8 (128 KiB, where bank n selects bank n & 7).
    bool enableExram(bool enabled = true, std::size_t banks = exramBankCount);
    bool exramEnabled() const { return exramEnabled_; }
    std::uint8_t exramBank() const { return exramBank_; }
    std::span<const std::uint8_t> exram() const { return exram_; }
    bool loadExram(std::span<const std::uint8_t> bytes);
    void resetExramBank() { exramBank_ = 0; }
    // Optional floppy controller at $C0E0 (V11 boards); disconnected by default.
    Fdc82077& fdc() { return fdc_; }
    const IoDeviceMap& ioDeviceMap() const { return ioDeviceMap_; }
    std::optional<std::uint8_t> picoVgaSlot() const { return ioDeviceMap_.picoVgaSlot; }
    std::optional<std::uint16_t> ioBase() const;
    std::optional<std::uint16_t> picoVgaBase() const;
    void loadGalConfig(std::string_view source);
    std::string_view galConfigName() const { return gal_.name(); }
    std::string_view galConfigSource() const { return gal_.source(); }
    std::uint8_t read(std::uint16_t address) override;
    void write(std::uint16_t address, std::uint8_t value) override;
    std::optional<std::uint8_t> peek(std::uint16_t address) const;
    BoardLines tick(std::uint32_t cycles);
    void setCycleCount(std::uint64_t cycles) { cycles_ = cycles; }
    // Lines 0-1 are updated by tick; 2-7 are available to external devices.
    bool setIrqLine(std::uint8_t line, bool asserted);
    bool setTestIrq(std::uint8_t line, bool asserted, std::optional<std::uint16_t> ack);
    std::uint8_t irqActive() const { return irqActive_; }
    void sendSerial(std::span<const std::uint8_t> bytes);
    std::size_t receiveSerial(std::span<std::uint8_t> bytes);
    void resetVideo();
    // Bounded logs (2048 writes, 256 commands), timestamped at the last tick.
    void enableVideoLog(bool enabled) { videoLogEnabled_ = enabled; }
    void clearVideoLog() { videoLog_.clear(); spriteLog_.clear(); }
    const std::deque<BoardVideoWrite>& videoLog() const { return videoLog_; }
    const std::deque<BoardSpriteCommand>& spriteLog() const { return spriteLog_; }
    BoardAcia& acia() { return acia_; }
    const BoardAcia& acia() const { return acia_; }
    BoardVia& via1() { return via1_; }
    const BoardVia& via1() const { return via1_; }
    BoardVia& via2() { return via2_; }
    const BoardVia& via2() const { return via2_; }
    BoardPicoVga& picoVga() { return pico_; }
    const BoardPicoVga& picoVga() const { return pico_; }
private:
    struct GalSelects {
        bool ram = false, mmuA = false, mmuB = false, rom = false, io = false;
        bool memRead = false, memWrite = false;
    };
    BoardRevision revision_;
    std::array<std::uint8_t, 0xc000> ram_{};
    std::vector<std::uint8_t> exram_;
    std::array<std::uint8_t, 0x4000> rom_{};
    std::size_t romLength_ = 0;
    BoardAcia acia_;
    BoardVia via1_, via2_;
    BoardPicoVga pico_;
    Fdc82077 fdc_;
    GalConfiguration gal_;
    std::optional<std::uint16_t> ioBase_;
    std::array<GalSelects, 512> galDecodeTable_{};
    IoDeviceMap ioDeviceMap_;
    std::uint8_t irqActive_ = 0;
    std::array<std::optional<std::uint16_t>, 8> testIrqAck_{};
    std::uint8_t exramBank_ = 0;
    bool exramEnabled_ = false;
    bool videoLogEnabled_ = false;
    std::uint64_t cycles_ = 0;
    std::deque<BoardVideoWrite> videoLog_;
    std::deque<BoardSpriteCommand> spriteLog_;
    std::uint8_t irqEncoded() const;
    GalSelects decodeGal(std::uint16_t address, bool write) const;
    GalSelects evaluateGal(std::uint16_t address, bool write) const;
    void updateGalTable();
    void updateIoBase();
    bool picoVgaSelected(std::uint16_t address, bool ioSelected) const;
    bool fdcSelected(std::uint16_t address) const {
        return fdc_.connected() && (address & 0xfff8) == 0xc0e0;
    }
    std::size_t exramOffset(std::uint16_t address) const {
        return (std::size_t(exramBank_) * exramBankSize + (address - 0x8000)) % exram_.size();
    }
};
}
