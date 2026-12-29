#include "p65/board.hpp"
#include <algorithm>
#include <limits>
#include <stdexcept>
#include <utility>

namespace p65 {
namespace {
bool slotSelected(std::optional<std::uint8_t> slot, std::uint16_t address) {
    return slot && *slot == static_cast<std::uint8_t>((address >> 4) & 0x0f);
}
}

std::uint8_t BoardVia::readPortA() const {
    const auto inputs = (acr & 0x01) && aLatchValid_ ? latchedA_ : inputA_;
    return static_cast<std::uint8_t>((ora & ddra) | (inputs & static_cast<std::uint8_t>(~ddra)));
}
std::uint8_t BoardVia::readPortB() const {
    const auto inputs = (acr & 0x02) && bLatchValid_ ? latchedB_ : inputB_;
    auto value = static_cast<std::uint8_t>((orb & ddrb) | (inputs & static_cast<std::uint8_t>(~ddrb)));
    if ((acr & 0x80) && (ddrb & 0x80))
        value = static_cast<std::uint8_t>((value & 0x7f) | (t1Pb7_ ? 0x80 : 0));
    return value;
}
std::uint8_t BoardVia::portA() const { return readPortA(); }
std::uint8_t BoardVia::portB() const { return readPortB(); }
void BoardVia::updateIrq() {
    ifr = static_cast<std::uint8_t>((ifr & 0x7f) | ((ifr & ier & 0x7f) ? 0x80 : 0));
}
void BoardVia::setPortAInput(std::uint8_t value) { inputA_ = value; }
void BoardVia::setPortBInput(std::uint8_t value) {
    const bool oldPb6 = (inputB_ & 0x40) != 0;
    inputB_ = value;
    if (!(ddrb & 0x40) && oldPb6 && !(value & 0x40)) countT2Pulse();
}
void BoardVia::setCa1(bool level) {
    if (ca1_ == level) return;
    const bool active = (pcr & 0x01) ? level : !level;
    ca1_ = level;
    if (active) {
        ifr |= 0x02;
        if (acr & 0x01) { latchedA_ = inputA_; aLatchValid_ = true; }
        if (((pcr >> 1) & 7) == 4) ca2Output_ = true;
    }
    updateIrq();
}
void BoardVia::setCa2(bool level) {
    const auto mode = static_cast<std::uint8_t>((pcr >> 1) & 7);
    if (ca2_ == level || mode >= 4) return;
    const bool active = (mode & 2) ? level : !level;
    ca2_ = level;
    if (active) ifr |= 0x01;
    updateIrq();
}
void BoardVia::setCb1(bool level) {
    if (cb1_ == level) return;
    const bool active = (pcr & 0x10) ? level : !level;
    cb1_ = level;
    if (active) {
        ifr |= 0x10;
        if (acr & 0x02) { latchedB_ = inputB_; bLatchValid_ = true; }
        if (((pcr >> 5) & 7) == 4 && ((acr >> 2) & 7) == 0) cb2Output_ = true;
        const auto mode = static_cast<std::uint8_t>((acr >> 2) & 7);
        if (mode == 3 || mode == 7) shiftOnce();
    }
    updateIrq();
}
void BoardVia::setCb2(bool level) {
    const auto shiftMode = static_cast<std::uint8_t>((acr >> 2) & 7);
    const auto mode = static_cast<std::uint8_t>((pcr >> 5) & 7);
    if (cb2_ == level || cb2OutputEnabled()) return;
    if (shiftMode != 0) { cb2_ = level; return; }
    const bool active = (mode & 2) ? level : !level;
    cb2_ = level;
    if (active) ifr |= 0x08;
    updateIrq();
}
bool BoardVia::ca2Pin() const {
    const auto mode = static_cast<std::uint8_t>((pcr >> 1) & 7);
    return mode >= 4 ? ca2Output_ : ca2_;
}
bool BoardVia::cb2Pin() const {
    return cb2OutputEnabled() ? cb2Output_ : cb2_;
}
bool BoardVia::cb2OutputEnabled() const {
    const auto shiftMode = static_cast<std::uint8_t>((acr >> 2) & 7);
    return shiftMode != 0 ? shiftMode >= 4 : ((pcr >> 5) & 7) >= 4;
}
void BoardVia::portAccess(bool portA) {
    if (portA) {
        ifr &= static_cast<std::uint8_t>(~0x02);
        const auto mode = static_cast<std::uint8_t>((pcr >> 1) & 7);
        if (mode == 0 || mode == 2) ifr &= static_cast<std::uint8_t>(~0x01);
        if (mode == 4) ca2Output_ = false;
        if (mode == 5) { ca2Output_ = false; ca2PulsePending_ = true; }
    } else {
        ifr &= static_cast<std::uint8_t>(~0x10);
        const auto mode = static_cast<std::uint8_t>((pcr >> 5) & 7);
        if (mode == 0 || mode == 2) ifr &= static_cast<std::uint8_t>(~0x08);
        if (mode == 4 && ((acr >> 2) & 7) == 0) cb2Output_ = false;
        if (mode == 5 && ((acr >> 2) & 7) == 0) {
            cb2Output_ = false;
            cb2PulsePending_ = true;
        }
    }
    updateIrq();
}
std::uint8_t BoardVia::peek(std::uint16_t reg) const {
    switch (reg & 15) {
    case 0: return readPortB();
    case 1: case 15: return readPortA();
    case 2: return ddrb; case 3: return ddra;
    case 4: return static_cast<std::uint8_t>(t1Counter);
    case 5: return static_cast<std::uint8_t>(t1Counter >> 8);
    case 6: return static_cast<std::uint8_t>(t1Latch);
    case 7: return static_cast<std::uint8_t>(t1Latch >> 8);
    case 8: return static_cast<std::uint8_t>(t2Counter);
    case 9: return static_cast<std::uint8_t>(t2Counter >> 8);
    case 10: return sr; case 11: return acr; case 12: return pcr;
    case 13: return ifr; default: return ier | 0x80;
    }
}
std::uint8_t BoardVia::read(std::uint16_t reg) {
    const auto value = peek(reg);
    switch (reg & 15) {
    case 0: portAccess(false); break;
    case 1: portAccess(true); break;
    case 4: ifr &= static_cast<std::uint8_t>(~0x40); break;
    case 8: ifr &= static_cast<std::uint8_t>(~0x20); break;
    case 10: ifr &= static_cast<std::uint8_t>(~0x04); break;
    default: break;
    }
    updateIrq();
    return value;
}
void BoardVia::updateControlOutputs() {
    const auto ca2Mode = static_cast<std::uint8_t>((pcr >> 1) & 7);
    if (ca2Mode == 6) ca2Output_ = false;
    else if (ca2Mode == 7 || ca2Mode == 4 || ca2Mode == 5) ca2Output_ = true;
    const auto cb2Mode = static_cast<std::uint8_t>((pcr >> 5) & 7);
    if (((acr >> 2) & 7) == 0) {
        if (cb2Mode == 6) cb2Output_ = false;
        else if (cb2Mode == 7 || cb2Mode == 4 || cb2Mode == 5) cb2Output_ = true;
    }
}
void BoardVia::write(std::uint16_t reg, std::uint8_t value) {
    switch (reg & 15) {
    case 0: orb = value; portAccess(false); break;
    case 1: ora = value; portAccess(true); break;
    case 2: ddrb = value; break;
    case 3: ddra = value; break;
    case 4: case 6: t1Latch = static_cast<std::uint16_t>((t1Latch & 0xff00) | value); break;
    case 5:
        t1Latch = static_cast<std::uint16_t>((t1Latch & 0x00ff) | (std::uint16_t(value) << 8));
        t1Counter = t1Latch; t1Running = true; t1Pb7_ = false;
        ifr &= static_cast<std::uint8_t>(~0x40); break;
    case 7:
        t1Latch = static_cast<std::uint16_t>((t1Latch & 0x00ff) | (std::uint16_t(value) << 8));
        ifr &= static_cast<std::uint8_t>(~0x40); break;
    case 8: t2LatchLow = value; break;
    case 9:
        t2Counter = static_cast<std::uint16_t>(t2LatchLow | (std::uint16_t(value) << 8));
        t2Running = true; ifr &= static_cast<std::uint8_t>(~0x20); break;
    case 10:
        sr = value; shiftBits_ = 0; shiftMode_ = static_cast<std::uint8_t>((acr >> 2) & 7);
        shiftRunning_ = shiftMode_ != 0;
        shiftDivider_ = static_cast<std::uint32_t>(t2LatchLow) + 2;
        if (shiftMode_ >= 4) cb2Output_ = (sr & 0x80) != 0;
        ifr &= static_cast<std::uint8_t>(~0x04); break;
    case 11: {
        const auto oldMode = static_cast<std::uint8_t>((acr >> 2) & 7);
        acr = value;
        const auto newMode = static_cast<std::uint8_t>((acr >> 2) & 7);
        if (oldMode != newMode) {
            shiftMode_ = newMode; shiftBits_ = 0; shiftRunning_ = false;
        }
        break;
    }
    case 12: pcr = value; updateControlOutputs(); break;
    case 13: ifr &= static_cast<std::uint8_t>(~(value & 0x7f)); break;
    case 14:
        if (value & 0x80) ier |= value & 0x7f;
        else ier &= static_cast<std::uint8_t>(~(value & 0x7f));
        break;
    case 15: ora = value; break;
    }
    updateIrq();
}
void BoardVia::shiftOnce() {
    if (!shiftRunning_) return;
    const bool output = shiftMode_ >= 4;
    if (output) {
        sr = static_cast<std::uint8_t>(sr << 1);
        cb2Output_ = (sr & 0x80) != 0;
    } else {
        sr = static_cast<std::uint8_t>((sr << 1) | (cb2_ ? 1 : 0));
    }
    if (++shiftBits_ == 8) {
        ifr |= 0x04;
        if (shiftMode_ == 4) shiftBits_ = 0;
        else shiftRunning_ = false;
    }
}
void BoardVia::shiftMany(std::uint64_t count) {
    if (!shiftRunning_ || count == 0) return;
    if (shiftMode_ == 4 && count >= 8 - shiftBits_) {
        const auto first = static_cast<std::uint64_t>(8 - shiftBits_);
        for (std::uint64_t i = 0; i < first; ++i) shiftOnce();
        count -= first;
        if (count >= 8) {
            ifr |= 0x04;
            shiftBits_ = 0;
            sr = 0; cb2Output_ = false;
            count %= 8;
        }
    }
    while (count-- && shiftRunning_) shiftOnce();
}
void BoardVia::tickTimer1(std::uint32_t cycles) {
    if (!t1Running || !cycles) return;
    if (cycles <= t1Counter) {
        t1Counter = static_cast<std::uint16_t>(t1Counter - cycles);
        return;
    }
    ifr |= 0x40;
    if (acr & 0x40) {
        const auto period = static_cast<std::uint64_t>(t1Latch) + 1;
        const auto afterFirst = static_cast<std::uint64_t>(cycles) - t1Counter - 1;
        const auto underflows = 1 + afterFirst / period;
        t1Counter = static_cast<std::uint16_t>(t1Latch - (afterFirst % period));
        if (acr & 0x80) t1Pb7_ = t1Pb7_ != ((underflows & 1) != 0);
    } else {
        t1Counter = static_cast<std::uint16_t>(t1Counter - cycles);
        t1Running = false;
        t1Pb7_ = true;
    }
}
void BoardVia::tickTimer2(std::uint32_t cycles) {
    if (!t2Running || (acr & 0x20) || !cycles) return;
    if (cycles <= t2Counter) t2Counter = static_cast<std::uint16_t>(t2Counter - cycles);
    else {
        t2Counter = static_cast<std::uint16_t>(t2Counter - cycles);
        t2Running = false;
        ifr |= 0x20;
    }
}
void BoardVia::countT2Pulse() {
    if (!t2Running || !(acr & 0x20)) return;
    if (t2Counter == 0) {
        t2Counter = 0xffff; t2Running = false; ifr |= 0x20;
        updateIrq();
    } else --t2Counter;
}
bool BoardVia::tick(std::uint32_t cycles) {
    tickTimer1(cycles);
    tickTimer2(cycles);
    if (cycles && ca2PulsePending_) { ca2Output_ = true; ca2PulsePending_ = false; }
    if (cycles && cb2PulsePending_) { cb2Output_ = true; cb2PulsePending_ = false; }

    if (shiftRunning_ && (shiftMode_ == 2 || shiftMode_ == 6)) {
        shiftMany(cycles);
    } else if (shiftRunning_ && (shiftMode_ == 1 || shiftMode_ == 4 || shiftMode_ == 5)) {
        const auto period = static_cast<std::uint64_t>(t2LatchLow) + 2;
        const auto remaining = static_cast<std::uint64_t>(cycles);
        if (remaining >= shiftDivider_) {
            const auto afterFirst = remaining - shiftDivider_;
            const auto pulses = 1 + afterFirst / period;
            shiftDivider_ = static_cast<std::uint32_t>(period - (afterFirst % period));
            shiftMany(pulses);
        } else {
            shiftDivider_ -= static_cast<std::uint32_t>(remaining);
        }
    }
    updateIrq();
    return (ifr & ier & 0x7f) != 0;
}

void BoardAcia::updateStatus() {
    irqPending = rdrf && !(command & 2);
    status = 0x10 | (rdrf ? 8 : 0) | (irqPending ? 0x80 : 0);
}
std::uint8_t BoardAcia::peek(std::uint16_t reg) const {
    switch (reg & 3) { case 0: return rxData; case 1: return status;
    case 2: return command; default: return control; }
}
std::uint8_t BoardAcia::read(std::uint16_t reg) {
    const auto value = peek(reg);
    if ((reg & 3) == 0) { rdrf = false; updateStatus(); }
    return value;
}
void BoardAcia::write(std::uint16_t reg, std::uint8_t value) {
    static constexpr std::uint32_t baud[] = {0,50,75,109,134,150,300,600,1200,1800,2400,3600,4800,7200,9600,19200};
    switch (reg & 3) {
    case 0: tx.push_back(value); break;
    case 1: status = 0x10; command = 0; rdrf = irqPending = false; break;
    case 2: command = value; updateStatus(); break;
    case 3: control = value; baudDivider = baud[value & 15] ? 1000000 / baud[value & 15] : 52; updateStatus(); break;
    }
}
bool BoardAcia::tick(std::uint32_t cycles) {
    rxTimer = static_cast<std::uint32_t>(std::min<std::uint64_t>(std::uint64_t(rxTimer) + cycles, std::numeric_limits<std::uint32_t>::max()));
    if (rxTimer >= baudDivider) {
        rxTimer -= baudDivider;
        if (!rdrf && !rx.empty()) {
            rxData = rx.front(); rx.pop_front(); rdrf = true; updateStatus();
        }
    }
    return irqPending && (command & 0x0c) != 0x04;
}

BoardPicoVga::BoardPicoVga() { reset(); }
void BoardPicoVga::initializePgaPalette() {
    static constexpr std::array<std::uint16_t, 8> colors{
        0x000, 0x700, 0x070, 0x770, 0x007, 0x707, 0x077, 0x777};
    for (auto& palette : pgaPalette_) {
        std::copy(colors.begin(), colors.end(), palette.begin());
        for (std::uint16_t shade = 0; shade < 8; ++shade) {
            const auto level = static_cast<std::uint16_t>(shade);
            palette[shade + 8] = static_cast<std::uint16_t>((level << 8) | (level << 4) | level);
        }
    }
}
void BoardPicoVga::reset() {
    characters.fill(' '); attributes.fill(2); characters80.fill(' '); attributes80.fill(2);
    std::fill(sprites.begin(), sprites.end(), BoardPicoSprite{});
    for (auto& sprite : sprites) sprite.width = sprite.height = 16;
    address = 0; x = y = 0; color = 2; control = 5; colorMemory = false;
    opcode_.reset(); spriteEvent_.reset(); packet_.clear(); started_ = std::chrono::steady_clock::now();
    sdEscape_ = false; responseBank_ = 0; sdDecoder_.reset();
    initializePgaPalette();
    spritePalettes_.fill(0);
    pgaStagedScrollX_.fill(0); pgaStagedScrollY_.fill(0);
    pgaScrollX_.fill(0); pgaScrollY_.fill(0);
    pgaStagedConfig_.fill(0); pgaConfig_.fill(0);
    pgaCursor_ = 0; pgaTarget_ = pgaGroup_ = pgaOpcode_ = pgaPacketLength_ = 0;
    pgaPacketPosition_ = pgaPalettePosition_ = pgaStatus_ = pgaResult_ = 0;
    pgaResponseBank_ = pgaTextPalette_ = 0;
    pgaTransformStatus_ = pgaCollisionResult_ = 0;
    pgaGraphicsEnabled_ = pgaEscapePending_ = false;
    pgaPacketState_ = ExtendedPacketState::Idle;
    cache_.reset();
    if (sd_) sd_->reset();
}
void BoardPicoVga::enablePgaSd(std::uint32_t sectorCount) {
    attachPgaSd(std::make_unique<PgaSdService>(sectorCount));
}
void BoardPicoVga::attachPgaSd(std::unique_ptr<PgaSdService> service) {
    if (!service) throw std::invalid_argument("PGA SD service is required");
    sd_ = std::move(service);
    sdEscape_ = false; responseBank_ = 0; sdDecoder_.reset();
    opcode_.reset(); packet_.clear();
    cache_.reset();
}
void BoardPicoVga::tick() {
    if (!sd_) return;
    sd_->poll();
    cache_.step([this](std::uint8_t reg, std::uint8_t value) { apply(reg, value); },
        [this] { return liveResponse(); });
}
void BoardPicoVga::injectSdFault(SdFault fault, std::uint8_t opcode) {
    fault_ = {fault, opcode};
    sdDecoder_.intercept = [this](std::uint8_t actual, std::span<std::uint8_t> payload) {
        if (!fault_ || fault_->second != actual) return true;
        const auto kind = fault_->first;
        fault_.reset();
        if (kind == SdFault::Reset) {
            reset();
            return false;
        }
        if (payload.size() >= 2 && payload[0] > 1) --payload[0];
        return true;
    };
}
void BoardPicoVga::apply(std::uint8_t reg, std::uint8_t value) {
    if (reg == 0) put(value);
    else if (reg == 14) {
        if (value <= 11 || (value == 12 && text80Supported)) responseBank_ = value;
    } else if (value < 16) pgaTextPalette_ = value;
}
std::uint8_t BoardPicoVga::liveResponse() const {
    const auto bank = sd_ ? responseBank_ : pgaResponseBank_;
    if (sd_ && bank >= 4 && bank <= 6) return sd_->response(bank);
    switch (bank) {
    case 0: return 255;
    case 1: return pgaStatus_;
    case 2: return pgaResult_;
    case 3: return 0;
    case 9: return 83;
    case 10: return pgaTransformStatus_;
    case 11: return pgaCollisionResult_;
    case 12: return text80Supported ? 0xc8 : 0xff;
    default: return 0xff;
    }
}
bool BoardPicoVga::cursorVisible() const {
    const auto us = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now() - started_).count();
    return (us / 266667) % 2 == 1;
}
void BoardPicoVga::setSpriteProtocol(bool enabled) {
    if (spriteProtocol != enabled) {
        spriteProtocol = enabled; opcode_.reset(); spriteEvent_.reset(); packet_.clear();
        std::fill(sprites.begin(), sprites.end(), BoardPicoSprite{});
        for (auto& sprite : sprites) sprite.width = sprite.height = 16;
        sdEscape_ = false;
    }
}
bool BoardPicoVga::editCell(std::size_t i, std::uint8_t ch, std::uint8_t attr) {
    if (i >= cells) return false;
    characters[i] = ch; attributes[i] = attr; return true;
}
std::uint8_t BoardPicoVga::pgaTileMapByte(std::size_t layer, std::size_t offset) const {
    return layer < 2 && offset < pgaTileMapBytes
        ? pgaTileMaps_[layer * pgaTileMapBytes + offset] : 0xff;
}
std::uint8_t BoardPicoVga::pgaTilesetByte(std::size_t offset) const {
    return offset < pgaTileset_.size() ? pgaTileset_[offset] : 0xff;
}
std::uint8_t BoardPicoVga::pgaBitmapByte(std::size_t offset) const {
    return offset < pgaBitmap_.size() ? pgaBitmap_[offset] : 0xff;
}
std::uint8_t* BoardPicoVga::pgaTarget(std::uint8_t target, std::size_t& size) {
    switch (target) {
    case 0:
        size = pgaStagedConfig_[0] == 1 ? 320 * 240 * 2
            : pgaStagedConfig_[0] == 2 ? pgaBitmap_.size() : 0;
        return pgaBitmap_.data();
    case 1: case 2:
        size = pgaTileMapBytes;
        return pgaTileMaps_.data() + (target - 1) * pgaTileMapBytes;
    case 3: size = pgaTileset_.size(); return pgaTileset_.data();
    default: size = 0; return nullptr;
    }
}
const std::uint8_t* BoardPicoVga::pgaTarget(std::uint8_t target, std::size_t& size) const {
    switch (target) {
    case 0:
        size = pgaStagedConfig_[0] == 1 ? 320 * 240 * 2
            : pgaStagedConfig_[0] == 2 ? pgaBitmap_.size() : 0;
        return pgaBitmap_.data();
    case 1: case 2:
        size = pgaTileMapBytes;
        return pgaTileMaps_.data() + (target - 1) * pgaTileMapBytes;
    case 3: size = pgaTileset_.size(); return pgaTileset_.data();
    default: size = 0; return nullptr;
    }
}
std::uint8_t BoardPicoVga::attribute() const { return (color & 0x77) | ((control & 2) ? 8 : 0); }
void BoardPicoVga::clear() {
    auto chars = activeCharacters(), attrs = activeAttributes();
    std::fill(chars.begin(), chars.end(), ' ');
    std::fill(attrs.begin(), attrs.end(), color & 0x77);
    x = y = 0;
}
void BoardPicoVga::nextRow() {
    if (y < 24) { ++y; return; }
    auto chars = activeCharacters(), attrs = activeAttributes();
    auto width = columns();
    std::move(chars.begin() + width, chars.end(), chars.begin());
    std::move(attrs.begin() + width, attrs.end(), attrs.begin());
    std::fill(chars.end() - width, chars.end(), ' ');
    std::fill(attrs.end() - width, attrs.end(), static_cast<std::uint8_t>(color & 0x77));
}
void BoardPicoVga::right() { if (++x == columns()) { x = 0; nextRow(); } }
void BoardPicoVga::left() { if (x) --x; else if (y) { x = columns() - 1; --y; } }
void BoardPicoVga::advance() { if (++address >= activeCharacters().size()) address = 0; }
std::uint8_t BoardPicoVga::peek(std::uint16_t reg) const {
    const auto index = reg & 15;
    if (index == 14) return sd_ ? cache_.response() : liveResponse();
    if (index == 15) return sd_ ? cache_.id() : 0xa4;
    if (sd_ && index >= 8) return 0xff;
    switch (index & 7) {
    case 0: {
        const auto us = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - started_).count();
        return static_cast<std::uint8_t>(0x80 | (us % 16667 >= 15238 ? 1 : 0));
    }
    case 1: return static_cast<std::uint8_t>(address);
    case 2: return ((address >> 8) & (columns() == 80 ? 7 : 3)) | (colorMemory ? 0x80 : 0);
    case 3: return address < activeCharacters().size() ? (colorMemory ? activeAttributes()[address] : activeCharacters()[address]) : 0;
    case 4: return x; case 5: return y; case 6: return color; default: return control;
    }
}
std::uint8_t BoardPicoVga::read(std::uint16_t reg) {
    auto value = peek(reg);
    if ((!sd_ || (reg & 15) < 8) && (reg & 7) == 3) advance();
    if (sd_ && (reg & 15) >= 14) tick();
    return value;
}
void BoardPicoVga::write(std::uint16_t reg, std::uint8_t value) {
    const auto index = reg & 15;
    if (sd_) {
        if (index == 0 || index >= 14) {
            cache_.write(static_cast<std::uint8_t>(index), value);
            return;
        }
        if (index >= 8) return;
        cache_.flush([this](std::uint8_t r, std::uint8_t v) { apply(r, v); },
            [this] { return liveResponse(); });
    }
    if (index == 14) {
        if (value <= 11) pgaResponseBank_ = value;
        return;
    }
    if (index == 15) {
        if (value < 16) pgaTextPalette_ = value;
        return;
    }
    switch (index & 7) {
    case 0: put(value); break;
    case 1: address = (address & (columns() == 80 ? 0x700 : 0x300)) | value; break;
    case 2: address = (address & 0xff) | ((value & (columns() == 80 ? 7 : 3)) << 8); colorMemory = value & 0x80; break;
    case 3:
        if (address < activeCharacters().size()) {
            if (colorMemory) activeAttributes()[address] = value;
            else { activeCharacters()[address] = value; activeAttributes()[address] = attribute(); }
        }
        advance(); break;
    case 4: if (value < columns()) x = value; break;
    case 5: if (value < 25) y = value; break;
    case 6: color = value; break;
    case 7: {
        const auto oldWidth = columns();
        if (value != 0x80) control = value & 0x7f;
        if (oldWidth != columns()) { address = 0; colorMemory = false; clear(); }
        else if (value & 0x80) clear();
        break;
    }
    }
}
std::optional<BoardSpriteCommand> BoardPicoVga::takeSpriteEvent() {
    auto event = spriteEvent_; spriteEvent_.reset(); return event;
}
bool BoardPicoVga::receiveSprite(std::uint8_t v) {
    if (!opcode_) { if (v != 0x1b) return false; opcode_ = std::uint8_t{0}; return true; }
    if (*opcode_ == 0) {
        if (v != 1 && v != 2 && v != 3 && v != 11 && v != 12) {
            BoardSpriteCommand e; e.opcode = v; e.status = 2; spriteEvent_ = e;
            opcode_.reset();
        } else {
            opcode_ = v;
        }
        packet_.clear(); return true;
    }
    packet_.push_back(v);
    const auto op = *opcode_;
    const std::size_t size = op == 1 ? 38 : op == 2 ? 5 : op == 3 ? 133 : op == 11 ? 4 : 2;
    if (packet_.size() == size) {
        if (op == 11) {
            BoardSpriteCommand e;
            e.opcode = op; e.sprite = packet_[0]; e.status = 1;
            spriteEvent_ = e;
            const bool idValid = packet_[0] < sprites.size();
            const bool widthValid = packet_[1] == 8 || packet_[1] == 16 || packet_[1] == 32;
            const bool heightValid = packet_[2] == 8 || packet_[2] == 16 || packet_[2] == 32;
            const bool flagsValid = packet_[3] <= 3;
            if (!idValid || !widthValid || !heightValid || !flagsValid) {
                pgaTransformStatus_ = 1;
                opcode_.reset();
                return true;
            }
            auto& sprite = sprites[packet_[0]];
            sprite.width = packet_[1]; sprite.height = packet_[2]; sprite.flip = packet_[3];
            pgaTransformStatus_ = 0;
            opcode_.reset();
            return true;
        }
        if (op == 12) {
            BoardSpriteCommand e;
            e.opcode = op; e.sprite = packet_[0]; e.status = 1;
            spriteEvent_ = e;
            pgaCollisionResult_ = 0;
            if (packet_[0] < sprites.size() && packet_[1] < sprites.size()) {
                const auto& a = sprites[packet_[0]];
                const auto& b = sprites[packet_[1]];
                if (packet_[0] != packet_[1] && a.enabled && b.enabled) {
                    const auto overlap =
                        a.x < b.x + b.width && b.x < a.x + a.width &&
                        a.y < b.y + b.height && b.y < a.y + a.height;
                    if (overlap) {
                        auto sourceIndex = [](const BoardPicoSprite& s, std::size_t dx, std::size_t dy) {
                            std::size_t sx = dx * 16 / s.width;
                            std::size_t sy = dy * 16 / s.height;
                            if ((s.flip & 1) != 0) sx = 15 - sx;
                            if ((s.flip & 2) != 0) sy = 15 - sy;
                            return sy * 16 + sx;
                        };
                        const std::uint16_t ax0 = a.x;
                        const std::uint16_t ay0 = a.y;
                        const std::uint16_t bx0 = b.x;
                        const std::uint16_t by0 = b.y;
                        const std::uint16_t x0 = ax0 > bx0 ? ax0 : bx0;
                        const std::uint16_t y0 = ay0 > by0 ? ay0 : by0;
                        const std::uint16_t ax1 = static_cast<std::uint16_t>(ax0 + a.width);
                        const std::uint16_t ay1 = static_cast<std::uint16_t>(ay0 + a.height);
                        const std::uint16_t bx1 = static_cast<std::uint16_t>(bx0 + b.width);
                        const std::uint16_t by1 = static_cast<std::uint16_t>(by0 + b.height);
                        const std::uint16_t x1 = ax1 < bx1 ? ax1 : bx1;
                        const std::uint16_t y1 = ay1 < by1 ? ay1 : by1;
                        for (std::uint16_t y = y0; y < y1 && !pgaCollisionResult_; ++y) {
                            for (std::uint16_t x = x0; x < x1; ++x) {
                                const auto ai = sourceIndex(a, x - ax0, y - ay0);
                                const auto bi = sourceIndex(b, x - bx0, y - by0);
                                auto opaque = [](const BoardPicoSprite& s, std::size_t i) {
                                    if (!s.multicolor) {
                                        const auto sx = i % 16, sy = i / 16;
                                        return (s.bitmap[sy * 2 + sx / 8] & (0x80 >> (sx % 8))) != 0;
                                    }
                                    const auto byte = s.bitmap[(i / 16) * 8 + (i % 16) / 2];
                                    const auto index = (i % 16) % 2 == 0 ? byte >> 4 : byte & 15;
                                    return index != 0;
                                };
                                if (opaque(a, ai) && opaque(b, bi)) pgaCollisionResult_ = 1;
                            }
                        }
                    }
                }
            }
            opcode_.reset();
            return true;
        }
        const auto px = std::uint16_t(packet_[1] | (packet_[2] << 8));
        const bool valid = packet_[2] <= 1
            && px < 320 && packet_[3] < 240;
        BoardSpriteCommand e;
        e.opcode = op; e.sprite = packet_[0]; e.x = px; e.y = packet_[3];
        e.color = op == 1 ? packet_[4] : 0;
        e.visible = packet_[op == 1 ? 37 : op == 2 ? 4 : 132];
        e.status = valid ? 1 : 3;
        e.bitmapLength = op == 1 ? 32 : op == 3 ? 128 : 0;
        if (e.bitmapLength) std::copy_n(packet_.begin() + (op == 1 ? 5 : 4), e.bitmapLength, e.bitmap.begin());
        spriteEvent_ = e;
        if (valid) {
            auto& s = sprites[packet_[0]]; s.x = px; s.y = packet_[3];
            s.palette = spritePalettes_[packet_[0]];
            if (op == 1) {
                s.multicolor = false; s.color = packet_[4] & 15;
                std::copy_n(packet_.begin() + 5, 32, s.bitmap.begin()); s.enabled = packet_[37] != 0;
            } else if (op == 2) s.enabled = packet_[4] != 0;
            else {
                s.multicolor = true; std::copy_n(packet_.begin() + 4, 128, s.bitmap.begin());
                s.enabled = packet_[132] != 0;
            }
        }
        opcode_.reset();
    }
    return true;
}
void BoardPicoVga::receiveExtendedByte(std::uint8_t value) {
    if (pgaPacketState_ == ExtendedPacketState::Opcode) {
        pgaOpcode_ = value;
        pgaPacketState_ = ExtendedPacketState::Length;
        return;
    }
    if (pgaPacketState_ == ExtendedPacketState::Length) {
        pgaPacketLength_ = value;
        pgaPacketPosition_ = 0;
        if (value == 0) {
            applyExtendedPacket();
            pgaPacketState_ = ExtendedPacketState::Idle;
        } else {
            pgaPacketState_ = ExtendedPacketState::Payload;
        }
        return;
    }
    if (pgaPacketState_ == ExtendedPacketState::PalettePayload) {
        const auto expected = pgaOpcode_ == 6 ? 4 : 2;
        if (pgaPalettePosition_ < pgaPalettePacket_.size())
            pgaPalettePacket_[pgaPalettePosition_] = value;
        ++pgaPalettePosition_;
        if (pgaPalettePosition_ == expected) {
            if (pgaOpcode_ == 6 && pgaPalettePacket_[0] < 16 && pgaPalettePacket_[1] < 16
                && (pgaPalettePacket_[2] & 0x88) == 0 && (pgaPalettePacket_[3] & 0xf8) == 0) {
                pgaPalette_[pgaPalettePacket_[0]][pgaPalettePacket_[1]]
                    = static_cast<std::uint16_t>((pgaPalettePacket_[3] << 8) | pgaPalettePacket_[2]);
            } else if (pgaOpcode_ == 7 && pgaPalettePacket_[1] < 16) {
                spritePalettes_[pgaPalettePacket_[0]] = pgaPalettePacket_[1];
                sprites[pgaPalettePacket_[0]].palette = pgaPalettePacket_[1];
            } else {
                pgaStatus_ = 2;
            }
            pgaPacketState_ = ExtendedPacketState::Idle;
        }
        return;
    }
    if (pgaPacketPosition_ < pgaPacket_.size())
        pgaPacket_[pgaPacketPosition_] = value;
    ++pgaPacketPosition_;
    if (pgaPacketPosition_ == pgaPacketLength_) {
        applyExtendedPacket();
        pgaPacketState_ = ExtendedPacketState::Idle;
    }
}
void BoardPicoVga::applyExtendedPacket() {
    pgaStatus_ = 0;
    if (pgaGroup_ != 8) return;
    const auto length = pgaPacketLength_;
    const auto byteAt = [this](std::size_t index) { return pgaPacket_[index]; };
    switch (pgaOpcode_) {
    case 0:
        if (length != 3 || byteAt(0) > 2 || byteAt(1) > 63 || byteAt(2) > 1) {
            pgaStatus_ = 2;
            return;
        }
        std::copy_n(pgaPacket_.begin(), 3, pgaStagedConfig_.begin());
        break;
    case 1:
        if (length != 5 || byteAt(0) > 1) {
            pgaStatus_ = 2;
            return;
        }
        {
            const auto scrollX = static_cast<std::uint16_t>(byteAt(1) | (byteAt(2) << 8));
            const auto scrollY = static_cast<std::uint16_t>(byteAt(3) | (byteAt(4) << 8));
            if (scrollX > 511 || scrollY > 511) {
                pgaStatus_ = 2;
                return;
            }
            pgaStagedScrollX_[byteAt(0)] = scrollX;
            pgaStagedScrollY_[byteAt(0)] = scrollY;
        }
        break;
    case 2:
        if (length != 0) {
            pgaStatus_ = 2;
            return;
        }
        pgaConfig_ = pgaStagedConfig_;
        pgaScrollX_ = pgaStagedScrollX_;
        pgaScrollY_ = pgaStagedScrollY_;
        pgaGraphicsEnabled_ = true;
        break;
    case 3:
        if (length != 4 || byteAt(0) > 3) {
            pgaStatus_ = 2;
            return;
        }
        pgaTarget_ = byteAt(0);
        pgaCursor_ = static_cast<std::uint32_t>(byteAt(1))
            | (static_cast<std::uint32_t>(byteAt(2)) << 8)
            | (static_cast<std::uint32_t>(byteAt(3)) << 16);
        {
            std::size_t size = 0;
            pgaTarget(pgaTarget_, size);
            if (pgaCursor_ > size) pgaStatus_ = 2;
        }
        break;
    case 4: {
        if (length == 0 || length > 128) {
            pgaStatus_ = 2;
            return;
        }
        std::size_t size = 0;
        auto* target = pgaTarget(pgaTarget_, size);
        if (!target || (pgaTarget_ == 0 && pgaStagedConfig_[0] == 0)
            || pgaCursor_ > size || length > size - pgaCursor_
            || ((pgaTarget_ == 0 && pgaStagedConfig_[0] == 1) && ((pgaCursor_ | length) & 1))
            || ((pgaTarget_ == 1 || pgaTarget_ == 2) && ((pgaCursor_ | length) & 1))) {
            pgaStatus_ = 2;
            return;
        }
        std::copy_n(pgaPacket_.begin(), length, target + pgaCursor_);
        pgaCursor_ += length;
        break;
    }
    case 5: {
        if (length != 0) {
            pgaStatus_ = 2;
            return;
        }
        std::size_t size = 0;
        const auto* target = pgaTarget(pgaTarget_, size);
        if (!target || (pgaTarget_ == 0 && pgaStagedConfig_[0] == 0)
            || pgaCursor_ >= size) {
            pgaStatus_ = 2;
            return;
        }
        pgaResult_ = target[pgaCursor_++];
        break;
    }
    case 6:
    case 7: {
        const auto expected = pgaOpcode_ == 6 ? 6 : 10;
        if (length != expected && length != expected - 1) {
            pgaStatus_ = 2;
            return;
        }
        const auto x = static_cast<std::uint16_t>(byteAt(0) | (byteAt(1) << 8));
        const auto y = static_cast<std::uint16_t>(byteAt(2) | (byteAt(3) << 8));
        const auto width = pgaOpcode_ == 6 ? 1 : static_cast<std::uint16_t>(byteAt(4) | (byteAt(5) << 8));
        const auto height = pgaOpcode_ == 6 ? 1 : static_cast<std::uint16_t>(byteAt(6) | (byteAt(7) << 8));
        const auto colorOffset = pgaOpcode_ == 6 ? 4 : 8;
        const auto colorLength = length - colorOffset;
        const auto colorMode = pgaStagedConfig_[0];
        const auto maxWidth = colorMode == 2 ? 640u : 320u;
        const auto maxHeight = colorMode == 2 ? 480u : 240u;
        if (width == 0 || height == 0 || x >= maxWidth || y >= maxHeight
            || width > maxWidth - x || height > maxHeight - y
            || (colorMode == 0) || colorLength != (colorMode == 1 ? 2 : 1)) {
            pgaStatus_ = 2;
            return;
        }
        for (std::uint16_t row = 0; row < height; ++row) {
            for (std::uint16_t column = 0; column < width; ++column) {
                const auto offset = colorMode == 2
                    ? static_cast<std::size_t>(y + row) * 640 + x + column
                    : (static_cast<std::size_t>(y + row) * 320 + x + column) * 2;
                pgaBitmap_[offset] = byteAt(colorOffset);
                if (colorLength == 2) pgaBitmap_[offset + 1] = byteAt(colorOffset + 1);
            }
        }
        break;
    }
    default:
        pgaStatus_ = 2;
        break;
    }
}
void BoardPicoVga::put(std::uint8_t v) {
    if (sd_ && sdDecoder_.active()) {
        sdDecoder_.receive(v, *sd_);
        return;
    }
    if (pgaPacketState_ != ExtendedPacketState::Idle) {
        receiveExtendedByte(v);
        return;
    }
    if (pgaEscapePending_) {
        pgaEscapePending_ = false;
        if (v == 8 || v == 9 || v == 10) {
            if (v == 10 && sd_) {
                sdDecoder_.begin();
                return;
            }
            pgaGroup_ = v;
            pgaPacketState_ = ExtendedPacketState::Opcode;
            return;
        }
        if (v == 6 || v == 7) {
            pgaOpcode_ = v;
            pgaPalettePosition_ = 0;
            pgaPalettePacket_.fill(0);
            pgaPacketState_ = ExtendedPacketState::PalettePayload;
            return;
        }
        if (spriteProtocol) {
            receiveSprite(0x1b);
            receiveSprite(v);
            return;
        }
    } else if (v == 0x1b) {
        pgaEscapePending_ = true;
        return;
    }
    if (spriteProtocol && receiveSprite(v)) return;
    switch (v) {
    case 0x08: case 0x14: { left(); auto i = std::size_t(y)*columns()+x; activeCharacters()[i]=' '; activeAttributes()[i]=color&0x77; break; }
    case 0x0a: case 0x11: nextRow(); break;
    case 0x0c: case 0x93: clear(); break;
    case 0x0d: x=0; if (control&4) nextRow(); break;
    case 0x12: control|=2; break; case 0x13: x=y=0; break;
    case 0x1d: right(); break; case 0x91: if (y) --y; break;
    case 0x92: control&=~2; break; case 0x9d: left(); break;
    case 0x05: case 0x1c: case 0x1e: case 0x1f: case 0x90: case 0x9c: case 0x9e: case 0x9f: {
        const auto fg = v==0x90?0:v==0x1c?1:v==0x1e?2:v==0x9e?3:v==0x1f?4:v==0x9c?5:v==0x9f?6:7;
        color=static_cast<std::uint8_t>((color&0x70)|fg); break;
    }
    default:
        if (v>=0x80 && v<=0x87) color=(color&7)|((v&7)<<4);
        else if ((v>=0x20 && v<=0x7f) || v>=0xa0) {
            const auto i=std::size_t(y)*columns()+x; activeCharacters()[i]=v; activeAttributes()[i]=attribute(); right();
        }
    }
}

Board::Board(BoardRevision revision)
    : revision_(revision), gal_(GalConfiguration::parse(GalConfiguration::defaultSource())) {
    gal_.validateV11();
    rom_.fill(0xff);
    updateGalTable();
    updateIoBase();
}
bool Board::loadRom(std::span<const std::uint8_t> bytes) {
    if (bytes.size() != 0x2000 && !(isV11Revision(revision_) && bytes.size() == 0x4000)) return false;
    rom_.fill(0xff);
    auto offset = isV11Revision(revision_) && bytes.size() == 0x2000 ? 0x2000 : 0;
    std::copy(bytes.begin(), bytes.end(), rom_.begin() + offset); romLength_ = bytes.size(); return true;
}
std::span<const std::uint8_t> Board::romImage() const {
    const auto offset = isV11Revision(revision_) && romLength_ == 0x2000 ? 0x2000 : 0;
    return {rom_.data() + offset, romLength_};
}
bool Board::loadRam(std::uint16_t address, std::span<const std::uint8_t> bytes) {
    const std::size_t end = revision_ == BoardRevision::V10_2_1 ? 0xc000 : 0x8000;
    if (address >= end || bytes.size() > end - address) return false;
    std::copy(bytes.begin(), bytes.end(), ram_.begin() + address); return true;
}
bool Board::writeRam(std::uint16_t address, std::uint8_t value) {
    if (address >= (revision_ == BoardRevision::V10_2_1 ? 0xc000 : 0x8000)) return false;
    ram_[address] = value; return true;
}
bool Board::assignPicoVgaSlot(std::uint8_t slot) {
    if (!isV11Revision(revision_) || slot < 3 || slot > 15) return false;
    auto map = ioDeviceMap_;
    map.picoVgaSlot = slot;
    return assignIoDeviceMap(map);
}
bool Board::assignIoDeviceMap(const IoDeviceMap& map) {
    if (!isV11Revision(revision_)) return false;
    std::array<bool, 16> assigned{};
    const std::array slots{map.aciaSlot, map.viaSlot, map.irqLatchSlot, map.picoVgaSlot};
    for (const auto slot : slots) {
        if (!slot) continue;
        if (*slot > 15 || assigned[*slot]) return false;
        if (exramEnabled_ && (*slot == 8 || *slot == 9)) return false;
        assigned[*slot] = true;
    }
    ioDeviceMap_ = map;
    return true;
}
bool Board::enableExram(bool enabled, std::size_t banks) {
    if (!isV11Revision(revision_)) return false;
    if (enabled) {
        if (banks != 8 && banks != exramBankCount) return false;
        const std::array slots{ioDeviceMap_.aciaSlot, ioDeviceMap_.viaSlot,
                               ioDeviceMap_.irqLatchSlot, ioDeviceMap_.picoVgaSlot};
        if (std::any_of(slots.begin(), slots.end(), [](const auto slot) {
                return slot && (*slot == 8 || *slot == 9);
            }))
            return false;
    }
    const auto size = enabled ? banks * exramBankSize : 0;
    if (exram_.size() != size) {
        std::vector<std::uint8_t>(size).swap(exram_);
        exramEnabled_ = enabled;
        exramBank_ = 0;
    }
    return true;
}
bool Board::loadExram(std::span<const std::uint8_t> bytes) {
    if (!exramEnabled_ || bytes.size() > exram_.size()) return false;
    std::copy(bytes.begin(), bytes.end(), exram_.begin());
    return true;
}
void Board::loadGalConfig(std::string_view source) {
    if (!isV11Revision(revision_))
        throw std::invalid_argument("GAL configuration is only available on board V11.");
    auto replacement = GalConfiguration::parse(source);
    replacement.validateV11();
    gal_ = std::move(replacement);
    updateGalTable();
    updateIoBase();
}
std::optional<std::uint16_t> Board::ioBase() const {
    return ioBase_;
}
void Board::updateIoBase() {
    ioBase_.reset();
    if (!isV11Revision(revision_)) return;
    for (std::uint32_t page = 0; page <= 0xff00; page += 0x100) {
        const auto address = static_cast<std::uint16_t>(page);
        const auto selects = decodeGal(address, false);
        if (selects.io && !selects.ram && !selects.mmuA && !selects.mmuB && !selects.rom) {
            ioBase_ = address;
            return;
        }
    }
}
std::optional<std::uint16_t> Board::picoVgaBase() const {
    if (revision_ == BoardRevision::V10_2_1) return 0xcf00;
    if (!ioDeviceMap_.picoVgaSlot || !ioBase_) return std::nullopt;
    return static_cast<std::uint16_t>(*ioBase_ + *ioDeviceMap_.picoVgaSlot * 16);
}
Board::GalSelects Board::decodeGal(std::uint16_t address, bool write) const {
    const auto index = static_cast<std::size_t>(address >> 8) * 2 + static_cast<std::size_t>(write);
    return galDecodeTable_[index];
}
Board::GalSelects Board::evaluateGal(std::uint16_t address, bool write) const {
    std::array<bool, 24> pins{};
    pins[1] = true;
    pins[2] = (address & 0x0100) != 0;
    pins[3] = (address & 0x0200) != 0;
    pins[4] = (address & 0x0400) != 0;
    pins[5] = (address & 0x0800) != 0;
    pins[6] = (address & 0x1000) != 0;
    pins[7] = (address & 0x2000) != 0;
    pins[8] = (address & 0x4000) != 0;
    pins[9] = (address & 0x8000) != 0;
    pins[10] = !write;
    pins[11] = true;
    pins[13] = true;
    const auto outputs = gal_.simulate(pins);
    return {!outputs[23], !outputs[22], !outputs[21], !outputs[20], !outputs[19],
            !outputs[18], !outputs[17]};
}
void Board::updateGalTable() {
    for (std::size_t page = 0; page < 256; ++page) {
        const auto address = static_cast<std::uint16_t>(page << 8);
        galDecodeTable_[page * 2] = evaluateGal(address, false);
        galDecodeTable_[page * 2 + 1] = evaluateGal(address, true);
    }
}
bool Board::picoVgaSelected(std::uint16_t address, bool ioSelected) const {
    if (revision_ == BoardRevision::V10_2_1)
        return address >= 0xcf00 && address <= 0xcfff;
    return ioSelected && slotSelected(ioDeviceMap_.picoVgaSlot, address);
}
std::uint8_t Board::irqEncoded() const {
    if (!irqActive_) return isV11Revision(revision_) ? 0x0e : 0x7f;
    std::uint8_t line=0; while (!(irqActive_ & (1u<<line))) ++line;
    return isV11Revision(revision_) ? static_cast<std::uint8_t>(line << 1) : static_cast<std::uint8_t>(0x80 | line);
}
std::optional<std::uint8_t> Board::peek(std::uint16_t a) const {
    if (isV11Revision(revision_)) {
        const auto selects = decodeGal(a, false);
        const unsigned selectedCount = static_cast<unsigned>(selects.ram)
            + static_cast<unsigned>(selects.mmuA) + static_cast<unsigned>(selects.mmuB)
            + static_cast<unsigned>(selects.rom) + static_cast<unsigned>(selects.io);
        if (selectedCount != 1) return std::nullopt;
        if (exramEnabled_ && a >= 0x8000 && a <= 0xbfff
            && (selects.mmuA || selects.mmuB))
            return exram_[exramOffset(a)];
        if (selects.ram) return ram_[a & 0x7fff];
        if (selects.rom) return rom_[a & 0x3fff];
        if (!selects.io) return std::nullopt;

        const auto offset = static_cast<std::uint8_t>(a);
        if (slotSelected(ioDeviceMap_.aciaSlot, a)) return acia_.peek(offset);
        if (slotSelected(ioDeviceMap_.viaSlot, a)) return via2_.peek(offset);
        if (slotSelected(ioDeviceMap_.irqLatchSlot, a)) return irqEncoded();
        if (fdcSelected(a)) return fdc_.peek(offset);
        if (picoVgaSelected(a, true)) return pico_.peek(a);
        return std::nullopt;
    }
    if (a < 0x8000 || (revision_ == BoardRevision::V10_2_1 && a < 0xc000)) return ram_[a];
    if (a < 0xc000) return std::nullopt;
    if (a >= 0xe000) return rom_[a & 0x1fff];
    if (a >= 0xc400 && a < 0xc800) return (a & 0x80) ? irqEncoded() : std::uint8_t{0xff};
    if (a >= 0xc800 && a < 0xcc00) return acia_.peek(a);
    if (a >= 0xcc00 && a < 0xcc80) return via1_.peek(a);
    if (a >= 0xcc80 && a < 0xcd00) return via2_.peek(a);
    if (picoVgaSelected(a, true)) return pico_.peek(a);
    return std::nullopt;
}
std::uint8_t Board::read(std::uint16_t a) {
    if (isV11Revision(revision_)) {
        const auto selects = decodeGal(a, false);
        const unsigned selectedCount = static_cast<unsigned>(selects.ram)
            + static_cast<unsigned>(selects.mmuA) + static_cast<unsigned>(selects.mmuB)
            + static_cast<unsigned>(selects.rom) + static_cast<unsigned>(selects.io);
        if (selectedCount != 1 || !selects.memRead) return 0xff;
        if (selects.ram) return ram_[a & 0x7fff];
        if (selects.rom) return rom_[a & 0x3fff];
        if (exramEnabled_ && a >= 0x8000 && a <= 0xbfff
            && (selects.mmuA || selects.mmuB))
            return exram_[exramOffset(a)];
        if (!selects.io) return 0xff;

        const auto offset = static_cast<std::uint8_t>(a);
        if (slotSelected(ioDeviceMap_.aciaSlot, a)) return acia_.read(offset);
        if (slotSelected(ioDeviceMap_.viaSlot, a)) return via2_.read(offset);
        if (slotSelected(ioDeviceMap_.irqLatchSlot, a)) return irqEncoded();
        if (fdcSelected(a)) return fdc_.read(offset);
        if (picoVgaSelected(a, true)) return pico_.read(a);
        return 0xff;
    }
    if (a >= 0xc800 && a < 0xcc00) return acia_.read(a);
    if (a >= 0xcc00 && a < 0xcc80) return via1_.read(a);
    if (a >= 0xcc80 && a < 0xcd00) return via2_.read(a);
    if (picoVgaSelected(a, true)) return pico_.read(a);
    return peek(a).value_or(0xff);
}
void Board::write(std::uint16_t a, std::uint8_t v) {
    if (isV11Revision(revision_)) {
        const auto selects = decodeGal(a, true);
        const unsigned selectedCount = static_cast<unsigned>(selects.ram)
            + static_cast<unsigned>(selects.mmuA) + static_cast<unsigned>(selects.mmuB)
            + static_cast<unsigned>(selects.rom) + static_cast<unsigned>(selects.io);
        if (selectedCount != 1 || !selects.memWrite) return;
        if (selects.ram) { ram_[a & 0x7fff] = v; return; }
        if (exramEnabled_ && a >= 0x8000 && a <= 0xbfff
            && (selects.mmuA || selects.mmuB)) {
            exram_[exramOffset(a)] = v;
            return;
        }
        if (!selects.io) return;
        for (std::uint8_t line = 2; line <= 7; ++line) {
            if (testIrqAck_[line] == a) {
                setIrqLine(line, false);
                testIrqAck_[line].reset();
            }
        }

        if (exramEnabled_ && a >= 0xc080 && a <= 0xc09f) {
            exramBank_ = static_cast<std::uint8_t>(a - 0xc080);
            return;
        }
        const auto offset = static_cast<std::uint8_t>(a);
        if (slotSelected(ioDeviceMap_.aciaSlot, a)) { acia_.write(offset, v); return; }
        if (slotSelected(ioDeviceMap_.viaSlot, a)) { via2_.write(offset, v); return; }
        if (slotSelected(ioDeviceMap_.irqLatchSlot, a)) return;
        if (fdcSelected(a)) { fdc_.write(offset, v); return; }
        if (!picoVgaSelected(a, true)) return;
        pico_.write(a, v);
        auto event = pico_.takeSpriteEvent();
        if (videoLogEnabled_) {
            if (videoLog_.size() == 2048) videoLog_.pop_front();
            videoLog_.push_back({cycles_,a,v});
            if (event) {
                if (spriteLog_.size() == 256) spriteLog_.pop_front();
                event->cycles = cycles_; spriteLog_.push_back(*event);
            }
        }
        return;
    }

    if (writeRam(a, v)) return;
    if (a >= 0xc400 && a < 0xc800) {
        if (!(a & 0x80)) setIrqLine(v&7,false);
        return;
    }
    if (a >= 0xc800 && a < 0xcc00) { acia_.write(a,v); return; }
    if (a >= 0xcc00 && a < 0xcc80) { via1_.write(a,v); return; }
    if (a >= 0xcc80 && a < 0xcd00) { via2_.write(a,v); return; }
    if (picoVgaSelected(a, true)) {
        pico_.write(a,v);
        auto event = pico_.takeSpriteEvent();
        if (videoLogEnabled_) {
            if (videoLog_.size() == 2048) videoLog_.pop_front();
            videoLog_.push_back({cycles_,a,v});
            if (event) {
                if (spriteLog_.size() == 256) spriteLog_.pop_front();
                event->cycles = cycles_; spriteLog_.push_back(*event);
            }
        }
    }
}
bool Board::setIrqLine(std::uint8_t line, bool asserted) {
    if (line > 7) return false;
    if (asserted) irqActive_ |= 1u << line; else irqActive_ &= ~(1u << line);
    return true;
}
bool Board::setTestIrq(std::uint8_t line, bool asserted, std::optional<std::uint16_t> ack) {
    if (!isV11Revision(revision_) || line < 2 || line > 7) return false;
    testIrqAck_[line] = asserted ? ack : std::nullopt;
    return setIrqLine(line, asserted);
}
BoardLines Board::tick(std::uint32_t cycles) {
    pico_.tick();
    if (videoLogEnabled_) {
        if (auto event = pico_.takeSpriteEvent()) { // queued writes of an SD card
            if (spriteLog_.size() == 256) spriteLog_.pop_front();
            event->cycles = cycles_; spriteLog_.push_back(*event);
        }
    }
    const bool acia = acia_.tick(cycles);
    const bool irqVia = via2_.tick(cycles), nmiVia = via1_.tick(cycles);
    setIrqLine(0,acia); setIrqLine(1,irqVia);
    cycles_ += cycles;
    return {revision_ == BoardRevision::V10_2_1 && nmiVia, irqActive_ != 0};
}
void Board::sendSerial(std::span<const std::uint8_t> bytes) { acia_.rx.insert(acia_.rx.end(), bytes.begin(), bytes.end()); }
std::size_t Board::receiveSerial(std::span<std::uint8_t> bytes) {
    const auto n = std::min(bytes.size(), acia_.tx.size());
    for (std::size_t i=0; i<n; ++i) { bytes[i]=acia_.tx.front(); acia_.tx.pop_front(); }
    return n;
}
void Board::resetVideo() { pico_.reset(); }
}
