#include "p65/machine.hpp"
#include "p65/w65c02.hpp"
#include "pga_fat_volume.hpp"

#include <algorithm>
#include <stdexcept>
#include <string>

namespace p65 {
namespace {
BoardVia& viaFor(Board& board, ViaId id) {
    switch (id) {
    case ViaId::Via1: return board.via1();
    case ViaId::Via2: return board.via2();
    }
    throw std::invalid_argument("Unknown VIA.");
}
const BoardVia& viaFor(const Board& board, ViaId id) {
    switch (id) {
    case ViaId::Via1: return board.via1();
    case ViaId::Via2: return board.via2();
    }
    throw std::invalid_argument("Unknown VIA.");
}


}

Machine::Machine(BoardRevision revision)
    : cpu_(std::make_unique<W65C02>()), board_(revision),
      galConfigSource_(board_.galConfigSource()) {}
Machine::~Machine() = default;
Machine::Machine(Machine&&) noexcept = default;
Machine& Machine::operator=(Machine&&) noexcept = default;

void Machine::configureBoard(BoardRevision revision, std::optional<std::uint8_t> picoSlot) {
    Board replacement(revision);
    if (picoSlot && !replacement.assignPicoVgaSlot(*picoSlot))
        throw std::invalid_argument("PicoVGA slot must be CS3-CS15 on board 11-1-1.");
    if (isV11Revision(revision))
        replacement.loadGalConfig(galConfigSource_);

    const auto image = board_.romImage();
    if (!image.empty() && !replacement.loadRom(image))
        throw std::invalid_argument("The loaded ROM is not valid for the selected board.");

    replacement.spi() = std::move(board_.spi());
    board_ = std::move(replacement);
    nmi_ = irq_ = false;
    watchHit_.reset();
    breakHit_ = false;
    if (!image.empty()) reset();
}

BoardRevision Machine::boardRevision() const { return board_.revision(); }
bool Machine::configureIoDeviceMap(const IoDeviceMap& map) {
    return board_.assignIoDeviceMap(map);
}
bool Machine::enableExram(bool enabled, std::size_t banks) { return board_.enableExram(enabled, banks); }
bool Machine::exramEnabled() const { return board_.exramEnabled(); }
std::uint8_t Machine::exramBank() const { return board_.exramBank(); }
std::span<const std::uint8_t> Machine::exram() const { return board_.exram(); }
bool Machine::loadExram(std::span<const std::uint8_t> bytes) { return board_.loadExram(bytes); }
bool Machine::startExram(std::uint8_t bank, std::uint16_t entry) {
    if (!board_.exramEnabled() || bank >= Board::exramBankCount || entry < 0x8000 || entry >= 0xc000
        || cpu_->waiting || cpu_->halted)
        return false;
    board_.write(static_cast<std::uint16_t>(0xc080 + bank), 0);
    return board_.exramBank() == bank && setPc(entry);
}
const IoDeviceMap& Machine::ioDeviceMap() const { return board_.ioDeviceMap(); }
std::optional<std::uint8_t> Machine::picoVgaSlot() const { return board_.picoVgaSlot(); }
std::optional<std::uint16_t> Machine::ioBase() const { return board_.ioBase(); }
std::optional<std::uint16_t> Machine::picoVgaBase() const { return board_.picoVgaBase(); }
const BoardVia& Machine::via(ViaId id) const { return viaFor(board_, id); }
void Machine::loadGalConfig(std::string_view source) {
    board_.loadGalConfig(source);
    galConfigSource_ = board_.galConfigSource();
}
std::string_view Machine::galConfigName() const { return board_.galConfigName(); }
std::size_t Machine::ramSize() const {
    return board_.revision() == BoardRevision::V10_2_1 ? 0xc000 : 0x8000;
}

void Machine::loadRom(std::span<const std::uint8_t> bytes) {
    if (!board_.loadRom(bytes)) {
        throw std::invalid_argument(board_.revision() == BoardRevision::V10_2_1
            ? "ROM must contain exactly 8192 bytes for board 10-2-1."
            : "ROM must contain 8192 or 16384 bytes for board V11.");
    }
}
std::span<const std::uint8_t> Machine::romImage() const { return board_.romImage(); }

void Machine::reset() {
    board_.resetVideo();
    board_.resetExramBank();
    board_.fdc().connect(board_.fdc().connected());
    board_.setCycleCount(cpu_->cycles);
    watchHit_.reset();
    watchpointsArmed_ = false;
    breakHit_ = false;
    nmi_ = irq_ = false;
    cpu_->reset(*this);
}

std::uint32_t Machine::step() { return stepUntil(false, std::nullopt, std::nullopt); }
bool Machine::runStep() {
    stepUntil(true, std::nullopt, std::nullopt);
    return breakHit_;
}
bool Machine::runStepUntil(std::uint16_t address) {
    stepUntil(true, address, std::nullopt);
    return breakHit_;
}
bool Machine::runStepUntilStack(std::uint16_t address, std::uint8_t sp) {
    stepUntil(true, address, sp);
    return breakHit_;
}

std::uint32_t Machine::stepUntil(bool checkBreakpoints, std::optional<std::uint16_t> stopAt,
                                 std::optional<std::uint8_t> stopSp) {
    breakHit_ = false;
    watchHit_.reset();
    watchpointsArmed_ = checkBreakpoints && !watchpoints_.empty();
    if (cpu_->halted) {
        watchpointsArmed_ = false;
        return 0;
    }

    board_.setCycleCount(cpu_->cycles);
    const auto beforeInterrupt = cpu_->cycles;
    cpu_->pollInterrupts(*this, nmi_, irq_);
    const auto interruptCycles = static_cast<std::uint32_t>(cpu_->cycles - beforeInterrupt);
    if (interruptCycles != 0) {
        const auto lines = board_.tick(interruptCycles);
        nmi_ = lines.nmi;
        irq_ = lines.irq;
    }

    const bool runTargetReached = stopAt && !cpu_->waiting && cpu_->pc == *stopAt
        && (!stopSp || cpu_->sp == *stopSp);
    const bool persistentBreakpoint = std::find(breakpoints_.begin(), breakpoints_.end(), cpu_->pc)
        != breakpoints_.end() || (board_.exramEnabled() &&
        std::find(bankBreakpoints_.begin(), bankBreakpoints_.end(),
                  std::pair{board_.exramBank(), cpu_->pc}) != bankBreakpoints_.end());
    if (watchHit_ || (checkBreakpoints && !cpu_->waiting && (runTargetReached || persistentBreakpoint))) {
        breakHit_ = true;
        watchpointsArmed_ = false;
        return interruptCycles;
    }

    const auto instructionPc = cpu_->pc;
    const auto instructionsBefore = cpu_->instructions;
    board_.setCycleCount(cpu_->cycles);
    const auto cycles = cpu_->step(*this);
    const auto lines = board_.tick(cycles);
    nmi_ = lines.nmi;
    irq_ = lines.irq;
    watchpointsArmed_ = false;
    breakHit_ = watchHit_.has_value();

    if (traceEnabled_ && cpu_->instructions != instructionsBefore) {
        if (trace_.size() == traceCapacity) trace_.pop_front();
        trace_.push_back({cpu_->cycles, instructionPc, cpu_->lastOpcode,
                          cpu_->a, cpu_->x, cpu_->y, cpu_->sp, cpu_->p});
    }
    return interruptCycles + cycles;
}

void Machine::setBreakpoint(std::uint16_t address, bool enabled) {
    const auto it = std::find(breakpoints_.begin(), breakpoints_.end(), address);
    if (enabled && it == breakpoints_.end()) breakpoints_.push_back(address);
    else if (!enabled && it != breakpoints_.end()) breakpoints_.erase(it);
}
void Machine::setBankBreakpoint(std::uint8_t bank, std::uint16_t address, bool enabled) {
    if (bank >= Board::exramBankCount || address < 0x8000 || address >= 0xc000)
        throw std::invalid_argument("Invalid EXRAM breakpoint bank or address.");
    const auto value = std::pair{bank, address};
    const auto it = std::find(bankBreakpoints_.begin(), bankBreakpoints_.end(), value);
    if (enabled && it == bankBreakpoints_.end()) bankBreakpoints_.push_back(value);
    else if (!enabled && it != bankBreakpoints_.end()) bankBreakpoints_.erase(it);
}

void Machine::setWatchpoint(std::uint16_t address, MemoryAccess access) {
    setWatchpointRange(address, address, access);
}
void Machine::setWatchpointRange(std::uint16_t first, std::uint16_t last, MemoryAccess access) {
    const auto mask = static_cast<std::uint8_t>(access);
    if (first > last || mask > static_cast<std::uint8_t>(MemoryAccess::ReadWrite))
        throw std::invalid_argument("Invalid memory breakpoint range or access type.");
    const auto it = std::find_if(watchpoints_.begin(), watchpoints_.end(), [=](const WatchRange& range) {
        return range.first == first && range.last == last;
    });
    if (access == MemoryAccess::None) {
        if (it != watchpoints_.end()) watchpoints_.erase(it);
        return;
    }
    if (it == watchpoints_.end()) {
        if (watchpoints_.size() == watchpointLimit)
            throw std::invalid_argument("Memory breakpoint limit exceeded.");
        watchpoints_.push_back({first, last, access});
    } else {
        it->access = access;
    }
}
std::optional<WatchHit> Machine::watchHit() const { return watchHit_; }

void Machine::enableVideoLog(bool enabled) { board_.enableVideoLog(enabled); }
void Machine::enableSpriteProtocol(bool enabled) { board_.picoVga().setSpriteProtocol(enabled); }
void Machine::enableVolatilePgaSd(std::uint32_t sectorCount) {
    if (!isV11Revision(board_.revision()) || !board_.picoVgaSlot())
        throw std::invalid_argument("PGA2350 requires a configured V11 PicoVGA slot.");
    if (board_.picoVga().sdService())
        throw std::logic_error("A volatile SD card is already attached.");
    auto service = std::make_unique<PgaSdService>(sectorCount);
    {
        PgaFatVolume volume(service->image());
        const auto result = volume.format();
        if (result != 0)
            throw std::runtime_error("Cannot format volatile SD card (FatFs error " +
                                     std::to_string(result) + ").");
        bool unsupported = false;
        const auto mountResult = volume.mount(unsupported);
        if (mountResult != 0 || unsupported)
            throw std::runtime_error("Volatile SD card is not FAT16 or FAT32.");
    }
    board_.picoVga().attachPgaSd(std::move(service));
}
void Machine::setSdFence(bool supported) { board_.picoVga().setSdFence(supported); }
void Machine::injectSdFault(bool cardReset, std::uint8_t opcode) {
    board_.picoVga().injectSdFault(cardReset ? BoardPicoVga::SdFault::Reset
                                             : BoardPicoVga::SdFault::Short, opcode);
}
void Machine::addVolatileSdFile(std::string_view path, std::span<const std::uint8_t> bytes) {
    auto* service = board_.picoVga().sdService();
    if (!service || service->response(4) != 0)
        throw std::invalid_argument("An idle, unmounted volatile SD card is required.");
    PgaFatVolume volume(service->image());
    bool unsupported = false;
    PgaFatEntry entry;
    if (volume.mount(unsupported) != 0 || unsupported)
        throw std::runtime_error("Cannot mount the volatile SD image.");
    // FatFs result 4 is FR_NO_FILE; do not overwrite or disregard other failures.
    if (volume.stat(path, entry) != 4 || volume.open(path, PgaFatVolume::OpenMode::Create) != 0)
        throw std::runtime_error("Cannot create the requested new SD file.");
    while (!bytes.empty()) {
        const auto block = bytes.first(std::min<std::size_t>(bytes.size(), 512));
        std::uint16_t written = 0;
        if (volume.write(block, written) != 0 || written != block.size())
            throw std::runtime_error("Cannot write the complete SD file.");
        bytes = bytes.subspan(written);
    }
    if (volume.unmount() != 0) throw std::runtime_error("Cannot close and unmount the SD file.");
}
void Machine::clearVideoLog() { board_.clearVideoLog(); }
std::vector<VideoWrite> Machine::videoLog(std::size_t limit) const {
    const auto& log = board_.videoLog();
    const auto count = std::min(limit, log.size());
    std::vector<VideoWrite> entries;
    entries.reserve(count);
    for (auto it = log.end() - static_cast<std::ptrdiff_t>(count); it != log.end(); ++it)
        entries.push_back({it->cycles, it->address, it->value});
    return entries;
}
std::vector<SpriteCommand> Machine::spriteLog(std::size_t limit) const {
    const auto& log = board_.spriteLog();
    const auto count = std::min(limit, log.size());
    std::vector<SpriteCommand> entries;
    entries.reserve(count);
    for (auto it = log.end() - static_cast<std::ptrdiff_t>(count); it != log.end(); ++it) {
        if (it->status < 1 || it->status > 3 || it->bitmapLength > 128)
            throw std::runtime_error("Invalid PicoVGA command data.");
        SpriteCommand command{it->cycles, it->x, it->opcode, it->sprite, it->y, it->color,
                              it->visible, static_cast<SpriteStatus>(it->status),
                              it->bitmapLength, {}};
        std::copy_n(it->bitmap.begin(), it->bitmapLength, command.bitmap.begin());
        entries.push_back(command);
    }
    return entries;
}

void Machine::enableTrace(bool enabled) { traceEnabled_ = enabled; }
void Machine::clearTrace() { trace_.clear(); }
std::vector<TraceEntry> Machine::trace(std::size_t limit) const {
    const auto count = std::min(limit, trace_.size());
    std::vector<TraceEntry> entries;
    entries.reserve(count);
    for (auto it = trace_.end() - static_cast<std::ptrdiff_t>(count); it != trace_.end(); ++it)
        entries.push_back(*it);
    return entries;
}
Registers Machine::registers() const {
    return {cpu_->cycles, cpu_->instructions, cpu_->pc, cpu_->a, cpu_->x, cpu_->y,
            cpu_->sp, cpu_->p, cpu_->halted, cpu_->waiting};
}
std::optional<std::uint8_t> Machine::peek(std::uint16_t address) const { return board_.peek(address); }
bool Machine::writeRam(std::uint16_t address, std::uint8_t value) {
    return board_.writeRam(address, value);
}
bool Machine::loadRam(std::uint16_t address, std::span<const std::uint8_t> bytes) {
    return board_.loadRam(address, bytes);
}
bool Machine::setPc(std::uint16_t address) {
    if (cpu_->halted || cpu_->waiting) return false;
    cpu_->pc = address;
    return true;
}
bool Machine::setRegister(Register8 reg, std::uint8_t value) {
    switch (reg) {
    case Register8::A: cpu_->a = value; break;
    case Register8::X: cpu_->x = value; break;
    case Register8::Y: cpu_->y = value; break;
    case Register8::SP: cpu_->sp = value; break;
    case Register8::P: cpu_->p = value | 0x20; break;
    default: return false;
    }
    return true;
}
PicoMemory Machine::videoMemory() const {
    const auto& pico = board_.picoVga();
    return {pico.characters, pico.attributes};
}
bool Machine::editVideoCell(std::size_t index, std::uint8_t character, std::uint8_t attribute) {
    return board_.picoVga().editCell(index, character, attribute);
}
void Machine::setViaPortInput(ViaId id, BoardPort port, std::uint8_t value) {
    auto& via = viaFor(board_, id);
    switch (port) {
    case BoardPort::A: via.setPortAInput(value); break;
    case BoardPort::B: via.setPortBInput(value); break;
    default: throw std::invalid_argument("Unknown VIA port.");
    }
    const auto lines = board_.tick(0);
    nmi_ = lines.nmi; irq_ = lines.irq;
}
void Machine::setViaControlLine(ViaId id, BoardControlLine line, bool level) {
    auto& via = viaFor(board_, id);
    switch (line) {
    case BoardControlLine::CA1: via.setCa1(level); break;
    case BoardControlLine::CA2: via.setCa2(level); break;
    case BoardControlLine::CB1: via.setCb1(level); break;
    case BoardControlLine::CB2: via.setCb2(level); break;
    default: throw std::invalid_argument("Unknown VIA control line.");
    }
    const auto lines = board_.tick(0);
    nmi_ = lines.nmi; irq_ = lines.irq;
}

void Machine::renderVideo(std::span<std::uint32_t> pixels) const {
    renderPicoVga(board_.picoVga(), pixels);
}

void Machine::sendSerial(std::span<const std::uint8_t> bytes) {
    const auto queued = board_.acia().rx.size();
    if (bytes.size() > serialInputLimit - std::min(queued, serialInputLimit))
        throw std::runtime_error("Cannot queue serial input; the input queue may be full.");
    board_.sendSerial(bytes);
}
std::size_t Machine::receiveSerial(std::span<std::uint8_t> bytes) {
    return board_.receiveSerial(bytes);
}

void Machine::recordWatchpoint(std::uint16_t address, std::uint8_t value, MemoryAccess access) {
    if (!watchpointsArmed_ || watchHit_) return;
    const auto hit = std::find_if(watchpoints_.begin(), watchpoints_.end(), [=](const WatchRange& range) {
        return address >= range.first && address <= range.last
            && (static_cast<std::uint8_t>(range.access) & static_cast<std::uint8_t>(access)) != 0;
    });
    if (hit != watchpoints_.end()) watchHit_ = WatchHit{address, value, access};
}
std::uint8_t Machine::read(std::uint16_t address) {
    const auto value = board_.read(address);
    recordWatchpoint(address, value, MemoryAccess::Read);
    return value;
}
void Machine::write(std::uint16_t address, std::uint8_t value) {
    board_.write(address, value);
    recordWatchpoint(address, value, MemoryAccess::Write);
}
}
