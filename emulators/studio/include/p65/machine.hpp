#pragma once

#include "p65/board.hpp"
#include <array>
#include <cstdint>
#include <deque>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace p65 {
class W65C02;
struct Registers {
    std::uint64_t cycles;
    std::uint64_t instructions;
    std::uint16_t pc;
    std::uint8_t a, x, y, sp, p;
    bool halted, waiting;
};
struct PicoMemory {
    std::array<std::uint8_t, 1000> characters;
    std::array<std::uint8_t, 1000> attributes;
};
struct TraceEntry {
    std::uint64_t cycles;
    std::uint16_t pc;
    std::uint8_t opcode, a, x, y, sp, p;
};
enum class Register8 : std::uint8_t { A, X, Y, SP, P };
enum class MemoryAccess : std::uint8_t { None = 0, Read = 1, Write = 2, ReadWrite = 3 };
struct WatchHit {
    std::uint16_t address;
    std::uint8_t value;
    MemoryAccess access;
};
struct VideoWrite {
    std::uint64_t cycles;
    std::uint16_t address;
    std::uint8_t value;
};
enum class SpriteStatus : std::uint8_t { Applied = 1, UnknownOpcode = 2, InvalidParameters = 3 };
struct SpriteCommand {
    std::uint64_t cycles;
    std::uint16_t x;
    std::uint8_t opcode, sprite, y, color, visible;
    SpriteStatus status;
    std::uint8_t bitmapLength;
    std::array<std::uint8_t, 128> bitmap;
};

// Not thread-safe: one owner must serialize all machine access.
class Machine final : private CpuBus {
public:
    static constexpr std::size_t traceCapacity = 4096;
    static constexpr std::size_t videoLogCapacity = 2048;
    static constexpr std::size_t spriteLogCapacity = 256;
    static constexpr std::size_t watchpointLimit = 64;
    static constexpr std::size_t serialInputLimit = 65536;
    explicit Machine(BoardRevision revision = BoardRevision::V10_2_1);
    ~Machine();
    Machine(Machine&&) noexcept;
    Machine& operator=(Machine&&) noexcept;
    Machine(const Machine&) = delete;
    Machine& operator=(const Machine&) = delete;

    void configureBoard(BoardRevision revision, std::optional<std::uint8_t> picoSlot = {});
    bool configureIoDeviceMap(const IoDeviceMap& map);
    bool enableExram(bool enabled = true, std::size_t banks = Board::exramBankCount);
    bool exramEnabled() const;
    std::uint8_t exramBank() const;
    std::span<const std::uint8_t> exram() const;
    bool loadExram(std::span<const std::uint8_t> bytes);
    bool startExram(std::uint8_t bank, std::uint16_t entry);
    BoardRevision boardRevision() const;
    const IoDeviceMap& ioDeviceMap() const;
    std::optional<std::uint8_t> picoVgaSlot() const;
    std::optional<std::uint16_t> ioBase() const;
    std::optional<std::uint16_t> picoVgaBase() const;
    const BoardVia& via(ViaId id) const;
    void loadGalConfig(std::string_view source);
    std::string_view galConfigName() const;
    std::size_t ramSize() const;
    void loadRom(std::span<const std::uint8_t> bytes);
    std::span<const std::uint8_t> romImage() const;
    void reset();
    std::uint32_t step();
    // Returns true on an execution breakpoint or a modeled memory watchpoint.
    bool runStep();
    // Also stops at address before fetch, without changing persistent breakpoints.
    bool runStepUntil(std::uint16_t address);
    // Stops at address only when SP matches, still respecting persistent breakpoints.
    bool runStepUntilStack(std::uint16_t address, std::uint8_t sp);
    void setBreakpoint(std::uint16_t address, bool enabled);
    void setBankBreakpoint(std::uint8_t bank, std::uint16_t address, bool enabled);
    // The first modeled access is reported after its instruction or interrupt entry.
    void setWatchpoint(std::uint16_t address, MemoryAccess access);
    void setWatchpointRange(std::uint16_t first, std::uint16_t last, MemoryAccess access);
    std::optional<WatchHit> watchHit() const;
    void enableVideoLog(bool enabled);
    void enableSpriteProtocol(bool enabled);
    void enableVolatilePgaSd(std::uint32_t sectorCount = 131072);
    void setSdFence(bool supported);
    bool setTestIrq(std::uint8_t line, bool asserted, std::optional<std::uint16_t> ack) { return board_.setTestIrq(line, asserted, ack); }
    void injectSdFault(bool cardReset, std::uint8_t opcode);
    void addVolatileSdFile(std::string_view path, std::span<const std::uint8_t> bytes);
    Fdc82077& fdc() { return board_.fdc(); }
    SpiBus& spi() { return board_.spi(); }
    void clearVideoLog();
    std::vector<VideoWrite> videoLog(std::size_t limit) const;
    std::vector<SpriteCommand> spriteLog(std::size_t limit) const;
    void enableTrace(bool enabled);
    void clearTrace();
    std::vector<TraceEntry> trace(std::size_t limit) const;
    Registers registers() const;
    // Returns nullopt for unmapped addresses; never triggers device read side effects.
    std::optional<std::uint8_t> peek(std::uint16_t address) const;
    bool writeRam(std::uint16_t address, std::uint8_t value);
    bool loadRam(std::uint16_t address, std::span<const std::uint8_t> bytes);
    // Cannot change PC while WAI or STP is active.
    bool setPc(std::uint16_t address);
    bool setRegister(Register8 reg, std::uint8_t value);
    void renderVideo(std::span<std::uint32_t> pixels) const;
    PicoMemory videoMemory() const;
    void enableVideoText80() { board_.picoVga().text80Supported = true; }
    unsigned videoColumns() const { return board_.picoVga().columns(); }
    std::span<const std::uint8_t> videoCharacters() const { return board_.picoVga().activeCharacters(); }
    std::span<const std::uint8_t> videoAttributes() const { return board_.picoVga().activeAttributes(); }
    bool editVideoCell(std::size_t index, std::uint8_t character, std::uint8_t attribute);
    void setViaPortInput(ViaId via, BoardPort port, std::uint8_t value);
    void setViaControlLine(ViaId via, BoardControlLine line, bool level);
    void sendSerial(std::span<const std::uint8_t> bytes);
    std::size_t receiveSerial(std::span<std::uint8_t> bytes);

private:
    struct WatchRange {
        std::uint16_t first, last;
        MemoryAccess access;
    };
    std::unique_ptr<W65C02> cpu_;
    Board board_;
    std::string galConfigSource_;
    std::vector<WatchRange> watchpoints_;
    std::vector<std::uint16_t> breakpoints_;
    std::vector<std::pair<std::uint8_t, std::uint16_t>> bankBreakpoints_;
    std::deque<TraceEntry> trace_;
    std::optional<WatchHit> watchHit_;
    bool watchpointsArmed_ = false;
    bool breakHit_ = false;
    bool traceEnabled_ = false;
    bool nmi_ = false, irq_ = false;

    std::uint8_t read(std::uint16_t address) override;
    void write(std::uint16_t address, std::uint8_t value) override;
    std::uint32_t stepUntil(bool checkBreakpoints, std::optional<std::uint16_t> stopAt,
                            std::optional<std::uint8_t> stopSp);
    void recordWatchpoint(std::uint16_t address, std::uint8_t value, MemoryAccess access);
};
}
