#pragma once
#include <array>
#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <vector>

struct P65Machine;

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
class Machine {
public:
    static constexpr std::size_t traceCapacity = 4096;
    static constexpr std::size_t videoLogCapacity = 2048;
    static constexpr std::size_t spriteLogCapacity = 256;
    static constexpr std::size_t watchpointLimit = 64;
    Machine();
    ~Machine();
    Machine(Machine&&) noexcept;
    Machine& operator=(Machine&&) noexcept;
    Machine(const Machine&) = delete;
    Machine& operator=(const Machine&) = delete;

    void loadRom(std::span<const std::uint8_t> bytes);
    void reset();
    std::uint32_t step();
    // Returns true on an execution breakpoint or a modeled memory watchpoint.
    bool runStep();
    // Also stops at address before fetch, without changing persistent breakpoints.
    bool runStepUntil(std::uint16_t address);
    // Stops at address only when SP matches, still respecting persistent breakpoints.
    bool runStepUntilStack(std::uint16_t address, std::uint8_t sp);
    void setBreakpoint(std::uint16_t address, bool enabled);
    // The first modeled access is reported after its instruction or interrupt entry.
    void setWatchpoint(std::uint16_t address, MemoryAccess access);
    void setWatchpointRange(std::uint16_t first, std::uint16_t last, MemoryAccess access);
    std::optional<WatchHit> watchHit() const;
    void enableVideoLog(bool enabled);
    void enableSpriteProtocol(bool enabled);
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
    // Cannot change PC while WAI or STP is active.
    bool setPc(std::uint16_t address);
    bool setRegister(Register8 reg, std::uint8_t value);
    void renderVideo(std::span<std::uint32_t> pixels) const;
    PicoMemory videoMemory() const;
    bool editVideoCell(std::size_t index, std::uint8_t character, std::uint8_t attribute);
    void sendSerial(std::span<const std::uint8_t> bytes);
    std::size_t receiveSerial(std::span<std::uint8_t> bytes);

private:
    struct Deleter { void operator()(P65Machine*) const; };
    std::unique_ptr<W65C02> cpu_;
    std::unique_ptr<P65Machine, Deleter> machine_;
};
}
