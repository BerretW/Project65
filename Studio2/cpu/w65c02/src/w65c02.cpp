#include "w65c02.hpp"

namespace studio2 {
namespace {
constexpr std::uint8_t C = 0x01, Z = 0x02, I = 0x04, D = 0x08;
constexpr std::uint8_t B = 0x10, U = 0x20, V = 0x40, N = 0x80;
}

std::uint8_t W65C02::fetch(CpuBus& bus) {
    const auto value = bus.read(pc);
    ++pc;
    return value;
}
std::uint16_t W65C02::fetch16(CpuBus& bus) {
    const auto lo = fetch(bus);
    const auto hi = fetch(bus);
    return static_cast<std::uint16_t>(lo | (hi << 8));
}
std::uint16_t W65C02::read16(CpuBus& bus, std::uint16_t address) {
    const auto lo = bus.read(address);
    const auto hi = bus.read(static_cast<std::uint16_t>(address + 1));
    return static_cast<std::uint16_t>(lo | (hi << 8));
}
std::uint16_t W65C02::zpIndirect(CpuBus& bus, std::uint8_t address) {
    const auto lo = bus.read(address);
    const auto hi = bus.read(static_cast<std::uint8_t>(address + 1));
    return static_cast<std::uint16_t>(lo | (hi << 8));
}
std::pair<std::uint16_t, bool> W65C02::indexed(std::uint16_t base, std::uint8_t index) {
    const auto address = static_cast<std::uint16_t>(base + index);
    return {address, (base & 0xff00) != (address & 0xff00)};
}
void W65C02::push(CpuBus& bus, std::uint8_t value) {
    bus.write(static_cast<std::uint16_t>(0x100 | sp), value);
    --sp;
}
std::uint8_t W65C02::pop(CpuBus& bus) {
    ++sp;
    return bus.read(static_cast<std::uint16_t>(0x100 | sp));
}
void W65C02::setNz(std::uint8_t value) {
    p = static_cast<std::uint8_t>((p & ~(N | Z)) | (value & N) | (value == 0 ? Z : 0));
}
bool W65C02::flag(std::uint8_t mask) const { return (p & mask) != 0; }
void W65C02::setFlag(std::uint8_t mask, bool value) {
    p = static_cast<std::uint8_t>(value ? p | mask : p & ~mask);
}
void W65C02::adc(std::uint8_t value) {
    if (flag(D)) {
        unsigned lo = (a & 0x0f) + (value & 0x0f) + flag(C);
        if (lo >= 10) lo = ((lo + 6) & 0x0f) + 0x10;
        unsigned sum = (a & 0xf0) + (value & 0xf0) + lo;
        setFlag(V, (~(a ^ value) & (a ^ sum) & 0x80) != 0);
        if (sum >= 0xa0) sum += 0x60;
        setFlag(C, sum >= 0x100);
        a = static_cast<std::uint8_t>(sum);
    } else {
        const unsigned sum = a + value + flag(C);
        const auto result = static_cast<std::uint8_t>(sum);
        setFlag(C, sum > 0xff);
        setFlag(V, (~(a ^ value) & (a ^ result) & 0x80) != 0);
        a = result;
    }
    setNz(a);
}
void W65C02::sbc(std::uint8_t value) {
    if (!flag(D)) {
        adc(static_cast<std::uint8_t>(~value));
        return;
    }
    const int borrow = 1 - static_cast<int>(flag(C));
    const int low = (a & 15) - (value & 15) - borrow;
    const int binary = a - value - borrow;
    setFlag(C, binary >= 0);
    setFlag(V, ((a ^ value) & (a ^ static_cast<std::uint8_t>(binary)) & 0x80) != 0);
    const int result = binary - (binary < 0 ? 0x60 : 0) - (low < 0 ? 6 : 0);
    a = static_cast<std::uint8_t>(result);
    setNz(a);
}
void W65C02::compare(std::uint8_t left, std::uint8_t right) {
    setFlag(C, left >= right);
    setNz(static_cast<std::uint8_t>(left - right));
}
unsigned W65C02::branch(CpuBus& bus, bool condition) {
    const auto raw = fetch(bus);
    if (!condition) return 0;
    const auto old = pc;
    const int displacement = raw < 0x80 ? raw : static_cast<int>(raw) - 0x100;
    pc = static_cast<std::uint16_t>(pc + displacement);
    return (old & 0xff00) == (pc & 0xff00) ? 1 : 2;
}
void W65C02::interrupt(CpuBus& bus, std::uint16_t vector) {
    push(bus, static_cast<std::uint8_t>(pc >> 8));
    push(bus, static_cast<std::uint8_t>(pc));
    push(bus, static_cast<std::uint8_t>(p & ~B));
    p = static_cast<std::uint8_t>((p | I) & ~D);
    pc = read16(bus, vector);
    cycles += 7;
}
void W65C02::reset(CpuBus& bus) {
    pc = read16(bus, 0xfffc);
    sp = 0xfd;
    p = U | I;
    halted = waiting = nmiPending = false;
    cycles += 7;
}
void W65C02::pollInterrupts(CpuBus& bus, bool nmi, bool irq) {
    if (halted) return;
    if (nmi && !previousNmi_) nmiPending = true;
    previousNmi_ = nmi;
    if (waiting) {
        if (!nmi && !irq) return;
        waiting = false;
    }
    if (nmiPending) {
        nmiPending = false;
        interrupt(bus, 0xfffa);
    } else if (irq && !flag(I)) {
        interrupt(bus, 0xfffe);
    }
}

std::uint32_t W65C02::step(CpuBus& bus) {
    if (halted || waiting) return 1;
    const auto op = fetch(bus);
    lastOpcode = op;
    ++instructions;
    unsigned elapsed = 0;
    const auto group = op >> 5;
    const auto low = op & 0x1f;
    const bool alu = low == 0x01 || low == 0x05 || low == 0x09 || low == 0x0d
        || low == 0x11 || low == 0x12 || low == 0x15 || low == 0x19 || low == 0x1d;
    if (alu && !(group == 4 && low == 0x09)) {
        std::uint16_t address = 0;
        bool crossed = false;
        switch (low) {
        case 0x01: address = zpIndirect(bus, static_cast<std::uint8_t>(fetch(bus) + x)); elapsed = 6; break;
        case 0x05: address = fetch(bus); elapsed = 3; break;
        case 0x09: elapsed = 2; break;
        case 0x0d: address = fetch16(bus); elapsed = 4; break;
        case 0x11: {
            const auto base = zpIndirect(bus, fetch(bus));
            const auto result = indexed(base, y); address = result.first; crossed = result.second;
            elapsed = group == 4 ? 6 : 5 + crossed; break;
        }
        case 0x12: address = zpIndirect(bus, fetch(bus)); elapsed = 5; break;
        case 0x15: address = static_cast<std::uint8_t>(fetch(bus) + x); elapsed = 4; break;
        case 0x19: case 0x1d: {
            const auto base = fetch16(bus);
            const auto result = indexed(base, low == 0x19 ? y : x);
            address = result.first; crossed = result.second;
            elapsed = group == 4 ? 5 : 4 + crossed; break;
        }
        }
        if (group == 4) {
            bus.write(address, a);
        } else {
            const auto value = low == 0x09 ? fetch(bus) : bus.read(address);
            switch (group) {
            case 0: a |= value; setNz(a); break;
            case 1: a &= value; setNz(a); break;
            case 2: a ^= value; setNz(a); break;
            case 3: adc(value); if (flag(D)) ++elapsed; break;
            case 5: a = value; setNz(a); break;
            case 6: compare(a, value); break;
            case 7: sbc(value); if (flag(D)) ++elapsed; break;
            }
        }
    } else if ((op & 0x0f) == 0x07) {
        const auto address = fetch(bus);
        const auto value = bus.read(address);
        const auto bit = static_cast<std::uint8_t>(1u << ((op >> 4) & 7));
        bus.write(address, static_cast<std::uint8_t>((op & 0x80) ? value | bit : value & ~bit));
        elapsed = 5;
    } else if ((op & 0x0f) == 0x0f) {
        const auto value = bus.read(fetch(bus));
        const auto bit = static_cast<std::uint8_t>(1u << ((op >> 4) & 7));
        elapsed = 5 + branch(bus, ((value & bit) != 0) == ((op & 0x80) != 0));
    } else if (op < 0x80 && (low == 0x0a || low == 0x06 || low == 0x16 || low == 0x0e || low == 0x1e)) {
        std::uint16_t address = 0;
        switch (low) {
        case 0x0a: elapsed = 2; break;
        case 0x06: address = fetch(bus); elapsed = 5; break;
        case 0x16: address = static_cast<std::uint8_t>(fetch(bus) + x); elapsed = 6; break;
        case 0x0e: address = fetch16(bus); elapsed = 6; break;
        case 0x1e: address = indexed(fetch16(bus), x).first; elapsed = 6; break;
        }
        const auto value = low == 0x0a ? a : bus.read(address);
        const auto carry = static_cast<std::uint8_t>(flag(C));
        std::uint8_t result = 0;
        switch (group) {
        case 0: setFlag(C, value & 0x80); result = static_cast<std::uint8_t>(value << 1); break;
        case 1: setFlag(C, value & 0x80); result = static_cast<std::uint8_t>((value << 1) | carry); break;
        case 2: setFlag(C, value & 1); result = static_cast<std::uint8_t>(value >> 1); break;
        case 3: setFlag(C, value & 1); result = static_cast<std::uint8_t>((value >> 1) | (carry << 7)); break;
        }
        setNz(result);
        if (low == 0x0a) a = result;
        else bus.write(address, result);
    } else {
        const auto zp = [&] { return static_cast<std::uint16_t>(fetch(bus)); };
        const auto zpx = [&] { return static_cast<std::uint16_t>(static_cast<std::uint8_t>(fetch(bus) + x)); };
        const auto zpy = [&] { return static_cast<std::uint16_t>(static_cast<std::uint8_t>(fetch(bus) + y)); };
        const auto abs = [&] { return fetch16(bus); };
        const auto absx = [&] { return indexed(fetch16(bus), x); };
        const auto absy = [&] { return indexed(fetch16(bus), y); };
        const auto bit = [&](std::uint8_t value, bool immediate) {
            setFlag(Z, (a & value) == 0);
            if (!immediate) { setFlag(N, value & N); setFlag(V, value & V); }
        };
        const auto modify = [&](std::uint16_t address, int delta) {
            const auto value = static_cast<std::uint8_t>(bus.read(address) + delta);
            bus.write(address, value);
            setNz(value);
        };
        switch (op) {
        case 0x00:
            ++pc;
            push(bus, static_cast<std::uint8_t>(pc >> 8)); push(bus, static_cast<std::uint8_t>(pc));
            push(bus, static_cast<std::uint8_t>(p | B)); p = static_cast<std::uint8_t>((p | I) & ~D);
            pc = read16(bus, 0xfffe); elapsed = 7; break;
        case 0x20: {
            const auto target = fetch16(bus);
            const auto ret = static_cast<std::uint16_t>(pc - 1);
            push(bus, static_cast<std::uint8_t>(ret >> 8)); push(bus, static_cast<std::uint8_t>(ret));
            pc = target; elapsed = 6; break;
        }
        case 0x40: { p = static_cast<std::uint8_t>(pop(bus) | U); const auto lo = pop(bus); const auto hi = pop(bus); pc = static_cast<std::uint16_t>(lo | (hi << 8)); elapsed = 6; break; }
        case 0x60: { const auto lo = pop(bus); const auto hi = pop(bus); pc = static_cast<std::uint16_t>((lo | (hi << 8)) + 1); elapsed = 6; break; }
        case 0x4c: pc = abs(); elapsed = 3; break;
        case 0x6c: { const auto ptr = abs(); pc = read16(bus, ptr); elapsed = 5; break; }
        case 0x7c: { const auto ptr = static_cast<std::uint16_t>(abs() + x); pc = read16(bus, ptr); elapsed = 6; break; }
        case 0x80: elapsed = 2 + branch(bus, true); break;
        case 0x10: elapsed = 2 + branch(bus, !flag(N)); break;
        case 0x30: elapsed = 2 + branch(bus, flag(N)); break;
        case 0x50: elapsed = 2 + branch(bus, !flag(V)); break;
        case 0x70: elapsed = 2 + branch(bus, flag(V)); break;
        case 0x90: elapsed = 2 + branch(bus, !flag(C)); break;
        case 0xb0: elapsed = 2 + branch(bus, flag(C)); break;
        case 0xd0: elapsed = 2 + branch(bus, !flag(Z)); break;
        case 0xf0: elapsed = 2 + branch(bus, flag(Z)); break;
        case 0xa2: x = fetch(bus); setNz(x); elapsed = 2; break;
        case 0xa6: x = bus.read(zp()); setNz(x); elapsed = 3; break;
        case 0xb6: x = bus.read(zpy()); setNz(x); elapsed = 4; break;
        case 0xae: x = bus.read(abs()); setNz(x); elapsed = 4; break;
        case 0xbe: { const auto [addr, cross] = absy(); x = bus.read(addr); setNz(x); elapsed = 4 + cross; break; }
        case 0xa0: y = fetch(bus); setNz(y); elapsed = 2; break;
        case 0xa4: y = bus.read(zp()); setNz(y); elapsed = 3; break;
        case 0xb4: y = bus.read(zpx()); setNz(y); elapsed = 4; break;
        case 0xac: y = bus.read(abs()); setNz(y); elapsed = 4; break;
        case 0xbc: { const auto [addr, cross] = absx(); y = bus.read(addr); setNz(y); elapsed = 4 + cross; break; }
        case 0x86: bus.write(zp(), x); elapsed = 3; break;
        case 0x96: bus.write(zpy(), x); elapsed = 4; break;
        case 0x8e: bus.write(abs(), x); elapsed = 4; break;
        case 0x84: bus.write(zp(), y); elapsed = 3; break;
        case 0x94: bus.write(zpx(), y); elapsed = 4; break;
        case 0x8c: bus.write(abs(), y); elapsed = 4; break;
        case 0x64: bus.write(zp(), 0); elapsed = 3; break;
        case 0x74: bus.write(zpx(), 0); elapsed = 4; break;
        case 0x9c: bus.write(abs(), 0); elapsed = 4; break;
        case 0x9e: bus.write(absx().first, 0); elapsed = 5; break;
        case 0xe0: compare(x, fetch(bus)); elapsed = 2; break;
        case 0xe4: compare(x, bus.read(zp())); elapsed = 3; break;
        case 0xec: compare(x, bus.read(abs())); elapsed = 4; break;
        case 0xc0: compare(y, fetch(bus)); elapsed = 2; break;
        case 0xc4: compare(y, bus.read(zp())); elapsed = 3; break;
        case 0xcc: compare(y, bus.read(abs())); elapsed = 4; break;
        case 0x24: bit(bus.read(zp()), false); elapsed = 3; break;
        case 0x34: bit(bus.read(zpx()), false); elapsed = 4; break;
        case 0x2c: bit(bus.read(abs()), false); elapsed = 4; break;
        case 0x3c: { const auto [addr, cross] = absx(); bit(bus.read(addr), false); elapsed = 4 + cross; break; }
        case 0x89: bit(fetch(bus), true); elapsed = 2; break;
        case 0x04: case 0x0c: case 0x14: case 0x1c: {
            const auto address = (op & 8) ? abs() : zp();
            const auto value = bus.read(address);
            setFlag(Z, (a & value) == 0);
            bus.write(address, static_cast<std::uint8_t>((op & 0x10) ? value & ~a : value | a));
            elapsed = (op & 8) ? 6 : 5; break;
        }
        case 0x1a: ++a; setNz(a); elapsed = 2; break;
        case 0x3a: --a; setNz(a); elapsed = 2; break;
        case 0xe6: modify(zp(), 1); elapsed = 5; break;
        case 0xf6: modify(zpx(), 1); elapsed = 6; break;
        case 0xee: modify(abs(), 1); elapsed = 6; break;
        case 0xfe: modify(absx().first, 1); elapsed = 7; break;
        case 0xc6: modify(zp(), -1); elapsed = 5; break;
        case 0xd6: modify(zpx(), -1); elapsed = 6; break;
        case 0xce: modify(abs(), -1); elapsed = 6; break;
        case 0xde: modify(absx().first, -1); elapsed = 7; break;
        case 0xe8: ++x; setNz(x); elapsed = 2; break;
        case 0xca: --x; setNz(x); elapsed = 2; break;
        case 0xc8: ++y; setNz(y); elapsed = 2; break;
        case 0x88: --y; setNz(y); elapsed = 2; break;
        case 0xaa: x = a; setNz(x); elapsed = 2; break;
        case 0xa8: y = a; setNz(y); elapsed = 2; break;
        case 0x8a: a = x; setNz(a); elapsed = 2; break;
        case 0x98: a = y; setNz(a); elapsed = 2; break;
        case 0xba: x = sp; setNz(x); elapsed = 2; break;
        case 0x9a: sp = x; elapsed = 2; break;
        case 0x48: push(bus, a); elapsed = 3; break;
        case 0x08: push(bus, static_cast<std::uint8_t>(p | B | U)); elapsed = 3; break;
        case 0x5a: push(bus, y); elapsed = 3; break;
        case 0xda: push(bus, x); elapsed = 3; break;
        case 0x68: a = pop(bus); setNz(a); elapsed = 4; break;
        case 0x28: p = static_cast<std::uint8_t>(pop(bus) | U); elapsed = 4; break;
        case 0x7a: y = pop(bus); setNz(y); elapsed = 4; break;
        case 0xfa: x = pop(bus); setNz(x); elapsed = 4; break;
        case 0x18: setFlag(C, false); elapsed = 2; break;
        case 0x38: setFlag(C, true); elapsed = 2; break;
        case 0x58: setFlag(I, false); elapsed = 2; break;
        case 0x78: setFlag(I, true); elapsed = 2; break;
        case 0xd8: setFlag(D, false); elapsed = 2; break;
        case 0xf8: setFlag(D, true); elapsed = 2; break;
        case 0xb8: setFlag(V, false); elapsed = 2; break;
        case 0xea: elapsed = 2; break;
        case 0xcb: waiting = true; elapsed = 3; break;
        case 0xdb: halted = true; elapsed = 3; break;
        case 0x02: case 0x22: case 0x42: case 0x62: case 0x82: case 0xc2: case 0xe2:
            ++pc; elapsed = 2; break;
        case 0x44: case 0x54: case 0xd4: case 0xf4:
            ++pc; elapsed = 3; break;
        case 0x5c: case 0xdc: case 0xfc:
            pc = static_cast<std::uint16_t>(pc + 2); elapsed = 4; break;
        default: elapsed = 1; break;
        }
    }
    cycles += elapsed;
    return elapsed;
}
}
