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
std::string deviceErrorMessage(const MappedIoDevice& device,
                               const std::string& error) {
    return device.instanceId + ": " +
           (error.empty() ? "I/O callback failed." : error);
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
    if (!mappedIoDevices_.empty() && ioBase_) {
        for (const auto& device : mappedIoDevices_) {
            const auto mappedSlot =
                static_cast<std::uint8_t>((device.baseAddress - *ioBase_) / 16);
            if (assigned[mappedSlot])
                return false;
        }
    }
    ioDeviceMap_ = map;
    return true;
}
bool Board::enableExram(bool enabled) {
    if (!isV11Revision(revision_)) return false;
    if (enabled) {
        const std::array slots{ioDeviceMap_.aciaSlot, ioDeviceMap_.viaSlot,
                               ioDeviceMap_.irqLatchSlot, ioDeviceMap_.picoVgaSlot};
        if (std::any_of(slots.begin(), slots.end(), [](const auto slot) {
                return slot && (*slot == 8 || *slot == 9);
            }))
            return false;
    }
    if (exramEnabled_ != enabled) {
        if (enabled) exram_.resize(exramSize);
        else exram_.clear();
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
bool Board::mapIoDevice(MappedIoDevice device) {
    if (device.instanceId.empty() || device.size == 0 ||
        (!device.read && !device.write) ||
        std::uint32_t(device.baseAddress) + device.size > 0x10000)
        return false;

    if (isV11Revision(revision_)) {
        if (!ioBase_ || device.baseAddress < *ioBase_)
            return false;
        const auto displacement =
            static_cast<std::uint32_t>(device.baseAddress - *ioBase_);
        const auto slot = displacement / 16;
        if (exramEnabled_ && (slot == 8 || slot == 9))
            return false;
        if (displacement % 16 != 0 || slot < 3 || slot > 14 ||
            device.size > 16 ||
            displacement + device.size > (slot + 1) * 16)
            return false;
        const std::array reservedSlots{
            ioDeviceMap_.aciaSlot, ioDeviceMap_.viaSlot,
            ioDeviceMap_.irqLatchSlot, ioDeviceMap_.picoVgaSlot
        };
        if (std::any_of(reservedSlots.begin(), reservedSlots.end(),
                [slot](const auto reserved) {
                    return reserved && *reserved == slot;
                }))
            return false;
        for (std::uint32_t address = device.baseAddress;
             address < std::uint32_t(device.baseAddress) + device.size;
             ++address) {
            const auto readSelect = decodeGal(
                static_cast<std::uint16_t>(address), false);
            const auto writeSelect = decodeGal(
                static_cast<std::uint16_t>(address), true);
            const auto selectedCount = [](const GalSelects& selects) {
                return static_cast<unsigned>(selects.ram) +
                       static_cast<unsigned>(selects.mmuA) +
                       static_cast<unsigned>(selects.mmuB) +
                       static_cast<unsigned>(selects.rom) +
                       static_cast<unsigned>(selects.io);
            };
            if (selectedCount(readSelect) != 1 || !readSelect.io ||
                !readSelect.memRead || selectedCount(writeSelect) != 1 ||
                !writeSelect.io || !writeSelect.memWrite)
                return false;
        }
    } else if ((device.baseAddress != 0xcd00 && device.baseAddress != 0xce00) ||
               device.size > 0x100) {
        return false;
    }

    for (const auto& existing : mappedIoDevices_) {
        const auto newEnd = std::uint32_t(device.baseAddress) + device.size;
        const auto existingEnd =
            std::uint32_t(existing.baseAddress) + existing.size;
        if (existing.instanceId == device.instanceId ||
            (std::uint32_t(device.baseAddress) < existingEnd &&
             std::uint32_t(existing.baseAddress) < newEnd))
            return false;
    }
    mappedIoDevices_.push_back(std::move(device));
    return true;
}
bool Board::unmapIoDevice(std::string_view instanceId) {
    const auto it = std::find_if(mappedIoDevices_.begin(), mappedIoDevices_.end(),
        [instanceId](const auto& device) { return device.instanceId == instanceId; });
    if (it == mappedIoDevices_.end())
        return false;
    mappedIoDevices_.erase(it);
    return true;
}
std::optional<std::string> Board::takeIoDeviceError() {
    auto error = std::move(ioDeviceError_);
    ioDeviceError_.reset();
    return error;
}
void Board::loadGalConfig(std::string_view source) {
    if (!isV11Revision(revision_))
        throw std::invalid_argument("GAL configuration is only available on a V11 board.");
    if (!mappedIoDevices_.empty())
        throw std::invalid_argument("Remove mapped I/O devices before changing the GAL.");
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
void Board::setJoystickInput(std::uint8_t value) { joystickInput_ = value; }
void Board::setSevenSegment(std::uint8_t value) { sevenSegment_ = value; }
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
const MappedIoDevice* Board::mappedIoDevice(std::uint16_t address) const {
    const auto it = std::find_if(mappedIoDevices_.begin(), mappedIoDevices_.end(),
        [address](const auto& device) {
            return address >= device.baseAddress &&
                   std::uint32_t(address) <
                       std::uint32_t(device.baseAddress) + device.size;
        });
    return it == mappedIoDevices_.end() ? nullptr : &*it;
}
std::uint8_t Board::irqEncoded() const {
    if (!irqActive_) return 0x7f;
    std::uint8_t line=0; while (!(irqActive_ & (1u<<line))) ++line;
    return 0x80 | line;
}
std::optional<std::uint8_t> Board::peek(std::uint16_t a) const {
    if (isV11Revision(revision_)) {
        const auto selects = decodeGal(a, false);
        const unsigned selectedCount = static_cast<unsigned>(selects.ram)
            + static_cast<unsigned>(selects.mmuA) + static_cast<unsigned>(selects.mmuB)
            + static_cast<unsigned>(selects.rom) + static_cast<unsigned>(selects.io);
        if (selectedCount != 1) return std::nullopt;
        if (exramEnabled_ && a >= 0x8000 && a <= 0xbfff &&
            (selects.mmuA || selects.mmuB))
            return exram_[std::size_t(exramBank_) * exramBankSize + (a - 0x8000)];
        if (selects.ram) return ram_[a & 0x7fff];
        if (selects.rom) return rom_[a & 0x3fff];
        if (!selects.io) return std::nullopt;

        const auto offset = static_cast<std::uint8_t>(a);
        if (slotSelected(ioDeviceMap_.aciaSlot, a)) return acia_.peek(offset);
        if (slotSelected(ioDeviceMap_.viaSlot, a)) return via2_.peek(offset);
        if (slotSelected(ioDeviceMap_.irqLatchSlot, a)) return irqEncoded();
        if (revision_ == BoardRevision::V11_2_1 && a >= 0xc030 && a <= 0xc03f)
            return joystickInput_;
        if (revision_ == BoardRevision::V11_2_1 && a >= 0xc040 && a <= 0xc04f)
            return 0xff;
        if (picoVgaSelected(a, true)) return pico_.peek(a);
        if (const auto* device = mappedIoDevice(a)) {
            if (!device->peek) return std::nullopt;
            std::optional<std::uint8_t> value;
            std::string error;
            if (device->peek(
                    static_cast<std::uint16_t>(a - device->baseAddress), value, error))
                return value;
            ioDeviceError_ = deviceErrorMessage(*device, error);
            return std::nullopt;
        }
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
    if (const auto* device = mappedIoDevice(a)) {
        if (!device->peek) return std::nullopt;
        std::optional<std::uint8_t> value;
        std::string error;
        if (device->peek(
                static_cast<std::uint16_t>(a - device->baseAddress), value, error))
            return value;
        ioDeviceError_ = deviceErrorMessage(*device, error);
    }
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
        if (exramEnabled_ && a >= 0x8000 && a <= 0xbfff &&
            (selects.mmuA || selects.mmuB))
            return exram_[std::size_t(exramBank_) * exramBankSize + (a - 0x8000)];
        if (!selects.io) return 0xff;

        const auto offset = static_cast<std::uint8_t>(a);
        if (slotSelected(ioDeviceMap_.aciaSlot, a)) return acia_.read(offset);
        if (slotSelected(ioDeviceMap_.viaSlot, a)) return via2_.read(offset);
        if (slotSelected(ioDeviceMap_.irqLatchSlot, a)) return irqEncoded();
        if (revision_ == BoardRevision::V11_2_1 && a >= 0xc030 && a <= 0xc03f)
            return joystickInput_;
        if (revision_ == BoardRevision::V11_2_1 && a >= 0xc040 && a <= 0xc04f)
            return 0xff;
        if (picoVgaSelected(a, true)) return pico_.read(a);
        if (const auto* device = mappedIoDevice(a)) {
            if (!device->read) return 0xff;
            std::uint8_t value = 0xff;
            std::string error;
            if (device->read(
                    static_cast<std::uint16_t>(a - device->baseAddress), value, error))
                return value;
            ioDeviceError_ = deviceErrorMessage(*device, error);
        }
        return 0xff;
    }
    if (a >= 0xc800 && a < 0xcc00) return acia_.read(a);
    if (a >= 0xcc00 && a < 0xcc80) return via1_.read(a);
    if (a >= 0xcc80 && a < 0xcd00) return via2_.read(a);
    if (picoVgaSelected(a, true)) return pico_.read(a);
    if (const auto* device = mappedIoDevice(a)) {
        if (!device->read) return 0xff;
        std::uint8_t value = 0xff;
        std::string error;
        if (device->read(
                static_cast<std::uint16_t>(a - device->baseAddress), value, error))
            return value;
        ioDeviceError_ = deviceErrorMessage(*device, error);
    }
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
        if (exramEnabled_ && a >= 0x8000 && a <= 0xbfff &&
            (selects.mmuA || selects.mmuB)) {
            exram_[std::size_t(exramBank_) * exramBankSize + (a - 0x8000)] = v;
            return;
        }
        if (!selects.io) return;

        const auto offset = static_cast<std::uint8_t>(a);
        if (exramEnabled_ && a >= 0xc080 && a <= 0xc09f) {
            exramBank_ = static_cast<std::uint8_t>(a - 0xc080);
            return;
        }
        if (revision_ == BoardRevision::V11_2_1 && a >= 0xc040 && a <= 0xc04f) {
            sevenSegment_ = v;
            return;
        }
        if (slotSelected(ioDeviceMap_.aciaSlot, a)) { acia_.write(offset, v); return; }
        if (slotSelected(ioDeviceMap_.viaSlot, a)) { via2_.write(offset, v); spi_.update(via2_, offset); return; }
        if (slotSelected(ioDeviceMap_.irqLatchSlot, a)) return;
        if (picoVgaSelected(a, true)) {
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
        if (const auto* device = mappedIoDevice(a); device && device->write) {
            std::string error;
            if (!device->write(
                    static_cast<std::uint16_t>(a - device->baseAddress), v, error))
                ioDeviceError_ = deviceErrorMessage(*device, error);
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
        return;
    }
    if (const auto* device = mappedIoDevice(a); device && device->write) {
        std::string error;
        if (!device->write(
                static_cast<std::uint16_t>(a - device->baseAddress), v, error))
            ioDeviceError_ = deviceErrorMessage(*device, error);
    }
}
bool Board::setIrqLine(std::uint8_t line, bool asserted) {
    if (line > 7) return false;
    if (asserted) irqActive_ |= 1u << line; else irqActive_ &= ~(1u << line);
    return true;
}
BoardLines Board::tick(std::uint32_t cycles) {
    pico_.tick();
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
void Board::resetVideo() {
    pico_.reset();
    joystickInput_ = 0xff;
    sevenSegment_ = 0x00;
}
}
