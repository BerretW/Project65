#include "p65/machine.hpp"
#include "p65/w65c02.hpp"
#include "ffi.h"
#include <algorithm>
#include <stdexcept>

namespace p65 {
namespace {
class CallbackBus final : public CpuBus {
public:
    explicit CallbackBus(P65CpuBus* bus) : bus_(bus) {}
    std::uint8_t read(std::uint16_t address) override { return p65_cpu_bus_read(bus_, address); }
    void write(std::uint16_t address, std::uint8_t value) override { p65_cpu_bus_write(bus_, address, value); }
private:
    P65CpuBus* bus_;
};
void loadState(W65C02& cpu, const P65CpuState& s) {
    cpu.cycles = s.cycles; cpu.instructions = s.instructions; cpu.pc = s.pc;
    cpu.a = s.a; cpu.x = s.x; cpu.y = s.y; cpu.sp = s.sp; cpu.p = s.p;
    cpu.lastOpcode = s.last_opcode; cpu.halted = s.halted != 0; cpu.waiting = s.waiting != 0;
}
void saveState(const W65C02& cpu, P65CpuState& s) {
    s.cycles = cpu.cycles; s.instructions = cpu.instructions; s.pc = cpu.pc;
    s.a = cpu.a; s.x = cpu.x; s.y = cpu.y; s.sp = cpu.sp; s.p = cpu.p;
    s.last_opcode = cpu.lastOpcode; s.halted = cpu.halted; s.waiting = cpu.waiting;
}
std::uint32_t cpuStep(void* context, P65CpuState* state, P65CpuBus* bus) {
    auto& cpu = *static_cast<W65C02*>(context);
    CallbackBus adapter(bus);
    loadState(cpu, *state);
    const auto cycles = cpu.step(adapter);
    saveState(cpu, *state);
    return cycles;
}
void cpuPoll(void* context, P65CpuState* state, P65CpuBus* bus, bool nmi, bool irq) {
    auto& cpu = *static_cast<W65C02*>(context);
    CallbackBus adapter(bus);
    loadState(cpu, *state);
    cpu.pollInterrupts(adapter, nmi, irq);
    saveState(cpu, *state);
}
void cpuReset(void* context, P65CpuState* state, P65CpuBus* bus) {
    auto& cpu = *static_cast<W65C02*>(context);
    CallbackBus adapter(bus);
    loadState(cpu, *state);
    cpu.reset(adapter);
    saveState(cpu, *state);
}
}
void Machine::Deleter::operator()(P65Machine* machine) const { p65_destroy(machine); }
Machine::Machine() : cpu_(std::make_unique<W65C02>()), machine_(p65_create()) {
    if (!machine_) throw std::runtime_error("Cannot create emulated machine");
    const P65CpuCallbacks callbacks{cpu_.get(), cpuStep, cpuPoll, cpuReset};
    if (!p65_set_cpu_callbacks(machine_.get(), &callbacks))
        throw std::runtime_error("Cannot attach C++ CPU");
}
Machine::~Machine() = default;
Machine::Machine(Machine&&) noexcept = default;
Machine& Machine::operator=(Machine&&) noexcept = default;

void Machine::loadRom(std::span<const std::uint8_t> bytes) {
    if (!p65_load_rom(machine_.get(), bytes.data(), bytes.size()))
        throw std::invalid_argument("ROM must contain exactly 8192 bytes");
}
void Machine::reset() {
    if (!p65_reset(machine_.get())) throw std::runtime_error("Cannot reset machine");
}
std::uint32_t Machine::step() { return p65_step(machine_.get()); }
bool Machine::runStep() { return p65_run_step(machine_.get()); }
bool Machine::runStepUntil(std::uint16_t address) { return p65_run_step_until(machine_.get(), address); }
bool Machine::runStepUntilStack(std::uint16_t address, std::uint8_t sp) {
    return p65_run_step_until_stack(machine_.get(), address, sp);
}
void Machine::setBreakpoint(std::uint16_t address, bool enabled) {
    if (!p65_breakpoint(machine_.get(), address, enabled))
        throw std::runtime_error("Cannot update breakpoint");
}
void Machine::setWatchpoint(std::uint16_t address, MemoryAccess access) {
    setWatchpointRange(address, address, access);
}
void Machine::setWatchpointRange(std::uint16_t first, std::uint16_t last, MemoryAccess access) {
    if (!p65_watchpoint_range(machine_.get(), first, last, static_cast<std::uint8_t>(access)))
        throw std::invalid_argument("Invalid memory breakpoint range, access type, or limit exceeded");
}
std::optional<WatchHit> Machine::watchHit() const {
    P65WatchHit hit{};
    if (!p65_watch_hit(machine_.get(), &hit)) return std::nullopt;
    if (hit.access != static_cast<std::uint8_t>(MemoryAccess::Read)
        && hit.access != static_cast<std::uint8_t>(MemoryAccess::Write))
        throw std::runtime_error("Invalid memory watchpoint hit");
    return WatchHit{hit.address, hit.value, static_cast<MemoryAccess>(hit.access)};
}
void Machine::enableVideoLog(bool enabled) {
    if (!p65_video_log_enable(machine_.get(), enabled))
        throw std::runtime_error("Cannot configure PicoVGA write log");
}
void Machine::enableSpriteProtocol(bool enabled) {
    if (!p65_video_sprite_protocol(machine_.get(), enabled))
        throw std::runtime_error("Cannot configure PicoVGA sprite protocol");
}
void Machine::clearVideoLog() {
    if (!p65_video_log_clear(machine_.get())) throw std::runtime_error("Cannot clear PicoVGA write log");
}
std::vector<VideoWrite> Machine::videoLog(std::size_t limit) const {
    std::vector<P65VideoWrite> raw(std::min(limit, videoLogCapacity));
    const auto count = p65_video_log_read(machine_.get(), raw.data(), raw.size());
    std::vector<VideoWrite> entries;
    entries.reserve(count);
    for (std::size_t i = 0; i < count; ++i)
        entries.push_back({raw[i].cycles, raw[i].address, raw[i].value});
    return entries;
}
std::vector<SpriteCommand> Machine::spriteLog(std::size_t limit) const {
    std::vector<P65SpriteCommand> raw(std::min(limit, spriteLogCapacity));
    const auto count = p65_sprite_log_read(machine_.get(), raw.data(), raw.size());
    std::vector<SpriteCommand> entries;
    entries.reserve(count);
    for (std::size_t i = 0; i < count; ++i) {
        const auto& e = raw[i];
        if (e.status < 1 || e.status > 3) throw std::runtime_error("Invalid PicoVGA command status");
        if (e.bitmap_len > 128) throw std::runtime_error("Invalid PicoVGA bitmap length");
        SpriteCommand command{e.cycles, e.x, e.opcode, e.sprite, e.y, e.color, e.visible,
                              static_cast<SpriteStatus>(e.status), e.bitmap_len, {}};
        std::copy_n(e.bitmap, e.bitmap_len, command.bitmap.begin());
        entries.push_back(command);
    }
    return entries;
}
void Machine::enableTrace(bool enabled) {
    if (!p65_trace_enable(machine_.get(), enabled))
        throw std::runtime_error("Cannot configure instruction trace");
}
void Machine::clearTrace() {
    if (!p65_trace_clear(machine_.get())) throw std::runtime_error("Cannot clear instruction trace");
}
std::vector<TraceEntry> Machine::trace(std::size_t limit) const {
    std::vector<P65TraceEntry> raw(std::min(limit, traceCapacity));
    const auto count = p65_trace_read(machine_.get(), raw.data(), raw.size());
    std::vector<TraceEntry> entries;
    entries.reserve(count);
    for (std::size_t i = 0; i < count; ++i) {
        const auto& e = raw[i];
        entries.push_back({e.cycles, e.pc, e.opcode, e.a, e.x, e.y, e.sp, e.p});
    }
    return entries;
}
Registers Machine::registers() const {
    P65Registers r{};
    if (!p65_registers(machine_.get(), &r)) throw std::runtime_error("Cannot read CPU state");
    return {r.cycles, r.instructions, r.pc, r.a, r.x, r.y, r.sp, r.p, r.halted != 0, r.waiting != 0};
}
std::optional<std::uint8_t> Machine::peek(std::uint16_t address) const {
    std::uint8_t value{};
    if (!p65_peek_memory(machine_.get(), address, &value)) return std::nullopt;
    return value;
}
bool Machine::writeRam(std::uint16_t address, std::uint8_t value) {
    return p65_write_ram(machine_.get(), address, value);
}
bool Machine::setPc(std::uint16_t address) { return p65_set_pc(machine_.get(), address); }
bool Machine::setRegister(Register8 reg, std::uint8_t value) {
    return p65_set_register8(machine_.get(), static_cast<std::uint8_t>(reg), value);
}
void Machine::renderVideo(std::span<std::uint32_t> pixels) const {
    if (!p65_video(machine_.get(), pixels.data(), pixels.size()))
        throw std::invalid_argument("PicoVGA frame must contain 320 x 240 pixels");
}
PicoMemory Machine::videoMemory() const {
    PicoMemory memory{};
    if (!p65_video_memory(machine_.get(), memory.characters.data(), memory.attributes.data(),
                          memory.characters.size()))
        throw std::runtime_error("Cannot inspect PicoVGA memory");
    return memory;
}
bool Machine::editVideoCell(std::size_t index, std::uint8_t character, std::uint8_t attribute) {
    return p65_video_edit_cell(machine_.get(), index, character, attribute);
}
void Machine::sendSerial(std::span<const std::uint8_t> bytes) {
    if (!p65_serial_send(machine_.get(), bytes.data(), bytes.size()))
        throw std::runtime_error("Cannot queue serial input; the input queue may be full.");
}
std::size_t Machine::receiveSerial(std::span<std::uint8_t> bytes) {
    return p65_serial_receive(machine_.get(), bytes.data(), bytes.size());
}
}
