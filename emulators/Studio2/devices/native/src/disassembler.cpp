#include "p65/disassembler.hpp"
#include <iomanip>
#include <sstream>

namespace p65 {
namespace {
enum class Mode { Imp, Acc, Imm, Zp, ZpX, ZpY, Abs, AbsX, AbsY, Ind, IndX,
                  IndY, ZpInd, AbsIndX, Rel, ZpRel, Brk };
struct Op { const char* mnemonic; Mode mode; };
using enum Mode;
#define OP(name, mode) Op{name, mode}
#define N OP("NOP", Imp)
constexpr std::array<Op, 256> ops{{
    OP("BRK",Brk), OP("ORA",IndX), OP("NOP",Imm), N, OP("TSB",Zp), OP("ORA",Zp), OP("ASL",Zp), OP("RMB0",Zp), OP("PHP",Imp), OP("ORA",Imm), OP("ASL",Acc), N, OP("TSB",Abs), OP("ORA",Abs), OP("ASL",Abs), OP("BBR0",ZpRel),
    OP("BPL",Rel), OP("ORA",IndY), OP("ORA",ZpInd), N, OP("TRB",Zp), OP("ORA",ZpX), OP("ASL",ZpX), OP("RMB1",Zp), OP("CLC",Imp), OP("ORA",AbsY), OP("INC",Acc), N, OP("TRB",Abs), OP("ORA",AbsX), OP("ASL",AbsX), OP("BBR1",ZpRel),
    OP("JSR",Abs), OP("AND",IndX), OP("NOP",Imm), N, OP("BIT",Zp), OP("AND",Zp), OP("ROL",Zp), OP("RMB2",Zp), OP("PLP",Imp), OP("AND",Imm), OP("ROL",Acc), N, OP("BIT",Abs), OP("AND",Abs), OP("ROL",Abs), OP("BBR2",ZpRel),
    OP("BMI",Rel), OP("AND",IndY), OP("AND",ZpInd), N, OP("BIT",ZpX), OP("AND",ZpX), OP("ROL",ZpX), OP("RMB3",Zp), OP("SEC",Imp), OP("AND",AbsY), OP("DEC",Acc), N, OP("BIT",AbsX), OP("AND",AbsX), OP("ROL",AbsX), OP("BBR3",ZpRel),
    OP("RTI",Imp), OP("EOR",IndX), OP("NOP",Imm), N, OP("NOP",Zp), OP("EOR",Zp), OP("LSR",Zp), OP("RMB4",Zp), OP("PHA",Imp), OP("EOR",Imm), OP("LSR",Acc), N, OP("JMP",Abs), OP("EOR",Abs), OP("LSR",Abs), OP("BBR4",ZpRel),
    OP("BVC",Rel), OP("EOR",IndY), OP("EOR",ZpInd), N, OP("NOP",ZpX), OP("EOR",ZpX), OP("LSR",ZpX), OP("RMB5",Zp), OP("CLI",Imp), OP("EOR",AbsY), OP("PHY",Imp), N, OP("NOP",Abs), OP("EOR",AbsX), OP("LSR",AbsX), OP("BBR5",ZpRel),
    OP("RTS",Imp), OP("ADC",IndX), OP("NOP",Imm), N, OP("STZ",Zp), OP("ADC",Zp), OP("ROR",Zp), OP("RMB6",Zp), OP("PLA",Imp), OP("ADC",Imm), OP("ROR",Acc), N, OP("JMP",Ind), OP("ADC",Abs), OP("ROR",Abs), OP("BBR6",ZpRel),
    OP("BVS",Rel), OP("ADC",IndY), OP("ADC",ZpInd), N, OP("STZ",ZpX), OP("ADC",ZpX), OP("ROR",ZpX), OP("RMB7",Zp), OP("SEI",Imp), OP("ADC",AbsY), OP("PLY",Imp), N, OP("JMP",AbsIndX), OP("ADC",AbsX), OP("ROR",AbsX), OP("BBR7",ZpRel),
    OP("BRA",Rel), OP("STA",IndX), OP("NOP",Imm), N, OP("STY",Zp), OP("STA",Zp), OP("STX",Zp), OP("SMB0",Zp), OP("DEY",Imp), OP("BIT",Imm), OP("TXA",Imp), N, OP("STY",Abs), OP("STA",Abs), OP("STX",Abs), OP("BBS0",ZpRel),
    OP("BCC",Rel), OP("STA",IndY), OP("STA",ZpInd), N, OP("STY",ZpX), OP("STA",ZpX), OP("STX",ZpY), OP("SMB1",Zp), OP("TYA",Imp), OP("STA",AbsY), OP("TXS",Imp), N, OP("STZ",Abs), OP("STA",AbsX), OP("STZ",AbsX), OP("BBS1",ZpRel),
    OP("LDY",Imm), OP("LDA",IndX), OP("LDX",Imm), N, OP("LDY",Zp), OP("LDA",Zp), OP("LDX",Zp), OP("SMB2",Zp), OP("TAY",Imp), OP("LDA",Imm), OP("TAX",Imp), N, OP("LDY",Abs), OP("LDA",Abs), OP("LDX",Abs), OP("BBS2",ZpRel),
    OP("BCS",Rel), OP("LDA",IndY), OP("LDA",ZpInd), N, OP("LDY",ZpX), OP("LDA",ZpX), OP("LDX",ZpY), OP("SMB3",Zp), OP("CLV",Imp), OP("LDA",AbsY), OP("TSX",Imp), N, OP("LDY",AbsX), OP("LDA",AbsX), OP("LDX",AbsY), OP("BBS3",ZpRel),
    OP("CPY",Imm), OP("CMP",IndX), OP("NOP",Imm), N, OP("CPY",Zp), OP("CMP",Zp), OP("DEC",Zp), OP("SMB4",Zp), OP("INY",Imp), OP("CMP",Imm), OP("DEX",Imp), OP("WAI",Imp), OP("CPY",Abs), OP("CMP",Abs), OP("DEC",Abs), OP("BBS4",ZpRel),
    OP("BNE",Rel), OP("CMP",IndY), OP("CMP",ZpInd), N, OP("NOP",ZpX), OP("CMP",ZpX), OP("DEC",ZpX), OP("SMB5",Zp), OP("CLD",Imp), OP("CMP",AbsY), OP("PHX",Imp), OP("STP",Imp), OP("NOP",AbsX), OP("CMP",AbsX), OP("DEC",AbsX), OP("BBS5",ZpRel),
    OP("CPX",Imm), OP("SBC",IndX), OP("NOP",Imm), N, OP("CPX",Zp), OP("SBC",Zp), OP("INC",Zp), OP("SMB6",Zp), OP("INX",Imp), OP("SBC",Imm), OP("NOP",Imp), N, OP("CPX",Abs), OP("SBC",Abs), OP("INC",Abs), OP("BBS6",ZpRel),
    OP("BEQ",Rel), OP("SBC",IndY), OP("SBC",ZpInd), N, OP("NOP",ZpX), OP("SBC",ZpX), OP("INC",ZpX), OP("SMB7",Zp), OP("SED",Imp), OP("SBC",AbsY), OP("PLX",Imp), N, OP("NOP",AbsX), OP("SBC",AbsX), OP("INC",AbsX), OP("BBS7",ZpRel)
}};
#undef N
#undef OP

unsigned length(Mode mode) {
    switch (mode) {
    case Imp: case Acc: return 1;
    case Abs: case AbsX: case AbsY: case Ind: case AbsIndX: case ZpRel: return 3;
    default: return 2;
    }
}
std::string hex(unsigned value, unsigned width) {
    std::ostringstream out;
    out << '$' << std::uppercase << std::hex << std::setfill('0') << std::setw(width) << value;
    return out.str();
}
std::string byte(const std::optional<std::uint8_t>& v) {
    return v ? hex(*v, 2) : "$??";
}
std::string word(const std::optional<std::uint8_t>& lo, const std::optional<std::uint8_t>& hi) {
    return lo && hi ? hex(*lo | (static_cast<unsigned>(*hi) << 8), 4) : "$????";
}
std::optional<std::uint16_t> relative(std::uint16_t address, unsigned len, const std::optional<std::uint8_t>& v) {
    if (!v) return std::nullopt;
    const int offset = *v < 128 ? *v : static_cast<int>(*v) - 256;
    return static_cast<std::uint16_t>(address + len + offset);
}
}

DecodedInstruction disassemble(const Machine& machine, std::uint16_t address) {
    DecodedInstruction result{address, {}, 1, "???", "", std::nullopt};
    result.bytes[0] = machine.peek(address);
    if (!result.bytes[0]) return result;
    const auto& op = ops[*result.bytes[0]];
    result.length = length(op.mode);
    result.mnemonic = op.mnemonic;
    for (unsigned i = 1; i < result.length; ++i)
        result.bytes[i] = machine.peek(static_cast<std::uint16_t>(address + i));
    const auto& a = result.bytes[1];
    const auto& b = result.bytes[2];
    switch (op.mode) {
    case Imp: case Brk: break;
    case Acc: result.operand = "A"; break;
    case Imm: result.operand = "#" + byte(a); break;
    case Zp: result.operand = byte(a); break;
    case ZpX: result.operand = byte(a) + ",X"; break;
    case ZpY: result.operand = byte(a) + ",Y"; break;
    case Abs:
        result.operand = word(a, b);
        if ((*result.bytes[0] == 0x4c || *result.bytes[0] == 0x20) && a && b)
            result.target = static_cast<std::uint16_t>(*a | (static_cast<unsigned>(*b) << 8));
        break;
    case AbsX: result.operand = word(a, b) + ",X"; break;
    case AbsY: result.operand = word(a, b) + ",Y"; break;
    case Ind: result.operand = "(" + word(a, b) + ")"; break;
    case IndX: result.operand = "(" + byte(a) + ",X)"; break;
    case IndY: result.operand = "(" + byte(a) + "),Y"; break;
    case ZpInd: result.operand = "(" + byte(a) + ")"; break;
    case AbsIndX: result.operand = "(" + word(a, b) + ",X)"; break;
    case Rel:
        result.target = relative(address, 2, a);
        result.operand = result.target ? hex(*result.target, 4) : "$????";
        break;
    case ZpRel:
        result.target = relative(address, 3, b);
        result.operand = byte(a) + "," + (result.target ? hex(*result.target, 4) : "$????");
        break;
    }
    return result;
}
}
