#include "cli_session.hpp"
#include "p65/disassembler.hpp"
#include "p65/intel_hex.hpp"
#include "p65/p65_image.hpp"

#include <algorithm>
#include <charconv>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <istream>
#include <ostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace {
std::string jsonString(std::string_view text) {
    std::ostringstream result;
    result << '"';
    for (unsigned char ch : text) {
        if (ch == '"' || ch == '\\') result << '\\' << static_cast<char>(ch);
        else if (ch < 32) result << "\\u00" << std::hex << std::setw(2) << std::setfill('0') << unsigned(ch);
        else result << static_cast<char>(ch);
    }
    return result.str() + '"';
}

std::uint64_t number(std::string_view text, unsigned base, std::uint64_t max) {
    if (base == 16 && text.starts_with("0x")) text.remove_prefix(2);
    else if (base == 16 && text.starts_with('$')) text.remove_prefix(1);
    std::uint64_t value{};
    const auto [end, error] = std::from_chars(text.data(), text.data() + text.size(), value, base);
    if (text.empty() || error != std::errc{} || end != text.data() + text.size() || value > max)
        throw std::invalid_argument("Invalid or out-of-range number");
    return value;
}

std::string token(std::istream& input) {
    std::string value;
    if (!(input >> value)) throw std::invalid_argument("Missing argument");
    return value;
}

void endArguments(std::istream& input) {
    std::string extra;
    if (input >> extra) throw std::invalid_argument("Unexpected argument");
}

std::vector<std::uint8_t> hexBytes(const std::string& text, std::size_t max) {
    if (text.empty() || text.size() % 2 || text.size() / 2 > max)
        throw std::invalid_argument("Expected a nonempty even-length hex string within the size limit");
    std::vector<std::uint8_t> bytes;
    bytes.reserve(text.size() / 2);
    for (std::size_t i = 0; i < text.size(); i += 2) {
        unsigned value{};
        const auto [end, error] = std::from_chars(text.data() + i, text.data() + i + 2, value, 16);
        if (error != std::errc{} || end != text.data() + i + 2)
            throw std::invalid_argument("Invalid hexadecimal byte");
        bytes.push_back(static_cast<std::uint8_t>(value));
    }
    return bytes;
}

std::string hexString(std::span<const std::uint8_t> bytes) {
    constexpr char digits[] = "0123456789ABCDEF";
    std::string text;
    text.reserve(bytes.size() * 2);
    for (const auto byte : bytes) {
        text.push_back(digits[byte >> 4]);
        text.push_back(digits[byte & 15]);
    }
    return text;
}

std::vector<std::uint8_t> readFile(const std::string& path, std::size_t max) {
    std::ifstream file(path, std::ios::binary);
    if (!file) throw std::runtime_error("Cannot open file");
    std::vector<std::uint8_t> bytes(max + 1);
    file.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    if (file.bad()) throw std::runtime_error("Cannot read file");
    const auto count = static_cast<std::size_t>(file.gcount());
    if (count > max) throw std::invalid_argument("File exceeds size limit");
    bytes.resize(count);
    return bytes;
}

std::string remainingPath(std::istream& input) {
    std::string path;
    std::getline(input >> std::ws, path);
    if (path.empty()) throw std::invalid_argument("Missing file path");
    return path;
}

void writeRam(p65::Machine& machine, std::uint16_t address, std::span<const std::uint8_t> bytes) {
    if (bytes.empty() || static_cast<std::size_t>(address) + bytes.size() > machine.ramSize())
        throw std::invalid_argument("Write must fit within the selected board's internal RAM.");
    if (!machine.loadRam(address, bytes)) throw std::runtime_error("RAM write failed.");
}

void registers(std::ostream& out, const p65::Registers& r) {
    out << "{\"pc\":" << r.pc << ",\"a\":" << unsigned(r.a) << ",\"x\":" << unsigned(r.x)
        << ",\"y\":" << unsigned(r.y) << ",\"sp\":" << unsigned(r.sp) << ",\"p\":" << unsigned(r.p)
        << ",\"cycles\":" << r.cycles << ",\"instructions\":" << r.instructions
        << ",\"halted\":" << (r.halted ? "true" : "false")
        << ",\"waiting\":" << (r.waiting ? "true" : "false") << '}';
}

std::string command(p65::Machine& machine, const std::string& line, bool& quit) {
    std::istringstream in(line);
    const auto name = token(in);
    std::ostringstream out;
    out << "{\"ok\":true,\"command\":" << jsonString(name);
    if (name == "status") {
        endArguments(in);
        out << ",\"board\":"
            << jsonString(machine.boardRevision() == p65::BoardRevision::V10_2_1
                ? "10-2-1"
                : machine.boardRevision() == p65::BoardRevision::V11_2_1
                    ? "11-2-1" : "11-1-1")
            << ",\"ram_bytes\":" << machine.ramSize()
            << ",\"gal_config\":"
            << jsonString(p65::isV11Revision(machine.boardRevision())
                ? machine.galConfigName() : std::string_view{})
            << ",\"registers\":";
        registers(out, machine.registers());
        if (machine.exramEnabled())
            out << ",\"exram_bank\":" << unsigned(machine.exramBank());
    } else if (name == "irq") {
        const auto line = number(token(in), 10, 7);
        const auto asserted = number(token(in), 10, 1);
        std::string ackText;
        std::optional<std::uint16_t> ack;
        if (in >> ackText) {
            const auto address = number(ackText, 16, 0xffff);
            if (!asserted || address < 0xc030 || address > 0xc0ff
                || (address >= 0xc080 && address < 0xc0a0))
                throw std::invalid_argument("Invalid synthetic IRQ ACK address");
            ack = static_cast<std::uint16_t>(address);
        }
        endArguments(in);
        if (!machine.setTestIrq(static_cast<std::uint8_t>(line), asserted != 0, ack))
            throw std::invalid_argument("Synthetic IRQ requires V11 and line 2..7");
    } else if (name == "reset") {
        endArguments(in);
        machine.reset();
    } else if (name == "quit") {
        endArguments(in);
        quit = true;
    } else if (name == "step" || name == "run") {
        const auto limit = number(token(in), 10, 10000000);
        if (!limit) throw std::invalid_argument("Step count must be positive");
        std::string untilText;
        const bool hasUntil = name == "run" && static_cast<bool>(in >> untilText);
        const auto until = hasUntil ? number(untilText, 16, 0xffff) : 0;
        endArguments(in);
        std::uint64_t steps = 0;
        std::string_view reason = "limit";
        while (steps < limit) {
            if (machine.registers().halted) { reason = "halted"; break; }
            if (name == "step") machine.step();
            else if (hasUntil ? machine.runStepUntil(static_cast<std::uint16_t>(until)) : machine.runStep()) {
                reason = "breakpoint";
                break;
            }
            ++steps;
        }
        if (machine.registers().halted) reason = "halted";
        out << ",\"steps\":" << steps << ",\"reason\":" << jsonString(reason) << ",\"registers\":";
        registers(out, machine.registers());
    } else if (name == "break-bank") {
        const auto bank = number(token(in), 10, p65::Board::exramBankCount - 1);
        const auto address = number(token(in), 16, 0xffff);
        const auto state = token(in);
        endArguments(in);
        if (state != "on" && state != "off") throw std::invalid_argument("Breakpoint state must be on or off");
        machine.setBankBreakpoint(static_cast<std::uint8_t>(bank), static_cast<std::uint16_t>(address), state == "on");
    } else if (name == "break") {
        const auto address = number(token(in), 16, 0xffff);
        const auto state = token(in);
        endArguments(in);
        if (state != "on" && state != "off") throw std::invalid_argument("Breakpoint state must be on or off");
        machine.setBreakpoint(static_cast<std::uint16_t>(address), state == "on");
    } else if (name == "set") {
        const auto reg = token(in);
        const auto value = number(token(in), 16, reg == "pc" ? 0xffff : 0xff);
        endArguments(in);
        bool updated = false;
        if (reg == "pc") updated = machine.setPc(static_cast<std::uint16_t>(value));
        else {
            p65::Register8 id;
            if (reg == "a") id = p65::Register8::A;
            else if (reg == "x") id = p65::Register8::X;
            else if (reg == "y") id = p65::Register8::Y;
            else if (reg == "sp") id = p65::Register8::SP;
            else if (reg == "p") id = p65::Register8::P;
            else throw std::invalid_argument("Unknown register");
            updated = machine.setRegister(id, static_cast<std::uint8_t>(value));
        }
        if (!updated) throw std::runtime_error("Register cannot be changed in the current CPU state");
    } else if (name == "read") {
        const auto address = number(token(in), 16, 0xffff);
        const auto count = number(token(in), 10, 4096);
        endArguments(in);
        if (!count || address + count > 0x10000) throw std::invalid_argument("Invalid read range");
        out << ",\"address\":" << address << ",\"bytes\":[";
        for (std::uint64_t i = 0; i < count; ++i) {
            if (i) out << ',';
            const auto value = machine.peek(static_cast<std::uint16_t>(address + i));
            if (value) out << unsigned(*value); else out << "null";
        }
        out << ']';
    } else if (name == "write") {
        const auto address = number(token(in), 16, 0xffff);
        const auto bytes = hexBytes(token(in), machine.ramSize());
        endArguments(in);
        writeRam(machine, static_cast<std::uint16_t>(address), bytes);
        out << ",\"bytes_written\":" << bytes.size();
    } else if (name == "load-p65") {
        if (!machine.exramEnabled()) throw std::invalid_argument("EXRAM is not enabled.");
        const auto bytes = readFile(remainingPath(in), p65::Board::exramSize);
        const auto image = p65::parseP65(bytes);
        if (!machine.loadExram(bytes)) throw std::runtime_error("EXRAM write failed.");
        out << ",\"bytes_written\":" << image.size << ",\"name\":" << jsonString(image.name)
            << ",\"banks\":" << unsigned(image.banks) << ",\"entry_bank\":" << unsigned(image.entryBank)
            << ",\"entry\":" << image.entryAddress;
    } else if (name == "sd-fault") {
        const auto action = token(in);
        if (action != "reset" && action != "short") throw std::invalid_argument("Fault must be reset or short");
        const auto opcode = number(token(in), 10, 255);
        endArguments(in);
        machine.injectSdFault(action == "reset", static_cast<std::uint8_t>(opcode));
    } else if (name == "sd-import" || name == "sd-import-p65") {
        const auto target = token(in);
        const auto bytes = readFile(remainingPath(in), p65::Board::exramSize);
        const auto base = std::string_view(target).substr(target.starts_with('/') ? 1 : 0);
        if (name == "sd-import-p65") {
            p65::parseP65(bytes);
            if (!base.ends_with(".P65")) throw std::invalid_argument("Expected a .P65 name.");
        }
        const auto dot = base.find('.');
        if (!target.starts_with('/') || dot == std::string_view::npos || dot < 1 || dot > 12
            || base.size() - dot < 2 || base.size() - dot > 4
            || std::string_view(base).find_first_not_of(
                "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.") != std::string_view::npos
            || base.find('.', dot + 1) != std::string_view::npos)
            throw std::invalid_argument("Expected a root FAT path such as /GAME.P65.");
        machine.addVolatileSdFile(target, bytes);
        out << ",\"bytes_written\":" << bytes.size();
    } else if (name == "nor") {
        const auto action = token(in);
        const auto cs = static_cast<unsigned>(number(token(in), 10, p65::SpiBus::devices - 1));
        if (action == "attach") machine.spi().attach(cs, remainingPath(in));
        else if (action == "detach") { endArguments(in); machine.spi().detach(cs); }
        else throw std::invalid_argument("Expected nor attach CS PATH|detach CS");
    } else if (name == "fdc") {
        const auto action = token(in);
        if (action == "on" || action == "off") {
            endArguments(in);
            machine.fdc().connect(action == "on");
        } else if (action == "insert") {
            auto image = readFile(remainingPath(in), p65::Fdc82077::imageSize);
            machine.fdc().insert(std::move(image));
        } else if (action == "eject") {
            endArguments(in);
            machine.fdc().insert({});
        } else if (action == "wp") {
            const auto value = number(token(in), 10, 1);
            endArguments(in);
            machine.fdc().setWriteProtected(value != 0);
        } else if (action == "save") {
            const auto path = remainingPath(in);
            const auto& image = machine.fdc().image();
            if (image.empty()) throw std::runtime_error("No floppy inserted");
            std::ofstream file(path,std::ios::binary|std::ios::trunc);
            file.write(reinterpret_cast<const char*>(image.data()),static_cast<std::streamsize>(image.size()));
            if (!file) throw std::runtime_error("Cannot save floppy image");
        } else if (action == "double-step") {
            const auto enabled = number(token(in), 10, 1);
            endArguments(in);
            machine.fdc().setDoubleStep(enabled != 0);
        } else if (action == "empty-mode") {
            const auto mode = number(token(in), 10, 3);
            endArguments(in);
            machine.fdc().setEmptyMode(mode);
        } else if (action == "fail" || action == "fail-missing" || action == "fail-write") {
            const auto lba = number(token(in), 10, 2879);
            const auto count = number(token(in), 10, 255);
            endArguments(in);
            if (action != "fail-write") machine.fdc().failReads(static_cast<std::uint32_t>(lba), static_cast<unsigned>(count), action == "fail-missing");
            else machine.fdc().failWrites(static_cast<std::uint32_t>(lba), static_cast<unsigned>(count));
        } else throw std::invalid_argument("Expected fdc on|off|insert PATH|save PATH|eject|wp 0|1|double-step 0|1|empty-mode 0|1|2|3|fail LBA COUNT|fail-missing LBA COUNT|fail-write LBA COUNT");
    } else if (name == "read-bank") {
        if (!machine.exramEnabled()) throw std::invalid_argument("EXRAM is not enabled.");
        const auto bank = number(token(in), 10, p65::Board::exramBankCount - 1);
        const auto address = number(token(in), 16, 0xbfff);
        const auto count = number(token(in), 10, 4096);
        endArguments(in);
        if (!count || address < 0x8000 || address + count > 0xc000)
            throw std::invalid_argument("Read must fit inside one EXRAM bank.");
        // Banks above the installed capacity mirror, as on the hardware.
        const auto offset = (bank * p65::Board::exramBankSize + address - 0x8000) % machine.exram().size();
        out << ",\"bank\":" << bank << ",\"address\":" << address << ",\"physical\":" << offset
            << ",\"hex\":" << jsonString(hexString(machine.exram().subspan(offset, count)));
    } else if (name == "load-bin") {
        const auto address = number(token(in), 16, 0xffff);
        const auto bytes = readFile(remainingPath(in), machine.ramSize());
        writeRam(machine, static_cast<std::uint16_t>(address), bytes);
        out << ",\"bytes_written\":" << bytes.size();
    } else if (name == "load-hex") {
        const auto bytes = readFile(remainingPath(in), 1024 * 1024);
        const std::string text(bytes.begin(), bytes.end());
        const auto image = p65::parseIntelHex(text);
        for (const auto& segment : image.segments) {
            if (static_cast<std::size_t>(segment.address) + segment.bytes.size() > machine.ramSize())
                throw std::invalid_argument("Intel HEX data must fit within the selected board's internal RAM.");
        }
        std::size_t count = 0;
        for (const auto& segment : image.segments) {
            writeRam(machine, segment.address, segment.bytes);
            count += segment.bytes.size();
        }
        out << ",\"bytes_written\":" << count << ",\"entry\":";
        if (image.entry) out << *image.entry; else out << "null";
    } else if (name == "serial-send") {
        const auto bytes = hexBytes(token(in), 65536);
        endArguments(in);
        machine.sendSerial(bytes);
        out << ",\"queued\":" << bytes.size();
    } else if (name == "serial-read") {
        const auto count = number(token(in), 10, 65536);
        endArguments(in);
        if (!count) throw std::invalid_argument("Read count must be positive");
        std::vector<std::uint8_t> bytes(static_cast<std::size_t>(count));
        bytes.resize(machine.receiveSerial(bytes));
        out << ",\"hex\":" << jsonString(hexString(bytes));
    } else if (name == "video-log") {
        const auto state = token(in);
        endArguments(in);
        if (state == "fences") { // values written to the PicoVGA $C0FF register
            std::vector<std::uint8_t> values;
            for (const auto& write : machine.videoLog(p65::Machine::videoLogCapacity))
                if ((write.address & 15) == 15) values.push_back(write.value);
            out << ",\"hex\":" << jsonString(hexString(values));
        } else {
            if (state != "on" && state != "off")
                throw std::invalid_argument("Video log state must be on, off, or fences");
            machine.enableVideoLog(state == "on");
        }
    } else if (name == "sprite-log") {
        const auto limit = number(token(in), 10, p65::Machine::spriteLogCapacity);
        endArguments(in);
        out << ",\"sprites\":[";
        bool first = true;
        for (const auto& event : machine.spriteLog(limit)) {
            if (!first) out << ',';
            first = false;
            out << "{\"opcode\":" << unsigned(event.opcode) << ",\"id\":" << unsigned(event.sprite)
                << ",\"status\":" << unsigned(event.status) << ",\"x\":" << event.x
                << ",\"y\":" << unsigned(event.y) << ",\"color\":" << unsigned(event.color)
                << ",\"visible\":" << unsigned(event.visible)
                << ",\"bitmap_hex\":" << jsonString(hexString(std::span(event.bitmap).first(event.bitmapLength)))
                << '}';
        }
        out << ']';
    } else if (name == "text80") {
        endArguments(in);
        machine.enableVideoText80();
    } else if (name == "video") {
        endArguments(in);
        out << ",\"width\":" << machine.videoColumns() << ",\"height\":25,\"characters_hex\":" << jsonString(hexString(machine.videoCharacters()))
            << ",\"attributes_hex\":" << jsonString(hexString(machine.videoAttributes()));
    } else if (name == "disassemble") {
        const auto address = number(token(in), 16, 0xffff);
        endArguments(in);
        const auto instruction = p65::disassemble(machine, static_cast<std::uint16_t>(address));
        out << ",\"address\":" << address << ",\"length\":" << instruction.length
            << ",\"mnemonic\":" << jsonString(instruction.mnemonic)
            << ",\"operand\":" << jsonString(instruction.operand) << ",\"target\":";
        if (instruction.target) out << *instruction.target; else out << "null";
    } else {
        throw std::invalid_argument("Unknown command");
    }
    return out.str() + "}";
}
}

int runCliSession(p65::Machine& machine, std::istream& input, std::ostream& output) {
    std::string line;
    bool quit = false;
    while (!quit) {
        line.clear();
        bool oversized = false;
        bool received = false;
        char ch;
        while (input.get(ch)) {
            received = true;
            if (ch == '\n') break;
            if (line.size() < 131100) line.push_back(ch);
            else oversized = true;
        }
        if (!received) break;
        try {
            if (oversized) throw std::invalid_argument("Command exceeds size limit");
            output << command(machine, line, quit) << '\n';
        } catch (const std::exception& e) {
            output << "{\"ok\":false,\"error\":" << jsonString(e.what()) << "}\n";
        }
        output.flush();
        if (!output) return 1;
    }
    return input.bad() ? 1 : 0;
}
