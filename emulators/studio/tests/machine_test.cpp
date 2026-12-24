#include "p65/machine.hpp"
#include "p65/disassembler.hpp"
#include "p65/pacing.hpp"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <memory>
#include <stdexcept>
#include <string>
#include <utility>

void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

void cpuBusInterruptTest() {
    p65::Machine source;
    std::array<std::uint8_t, 8192> rom{};
    const std::array<std::uint8_t, 16> program{
        0xa9, 0xc0, 0x8d, 0x0e, 0xcc, // enable VIA1 timer interrupt
        0xa9, 0x10, 0x8d, 0x04, 0xcc,
        0xa9, 0x00, 0x8d, 0x05, 0xcc, 0xcb
    };
    std::copy(program.begin(), program.end(), rom.begin());
    rom[0x1ffc] = 0x00; rom[0x1ffd] = 0xe0;
    rom[0x1ffa] = 0x00; rom[0x1ffb] = 0xe1;
    source.loadRom(rom);
    source.reset();
    p65::Machine machine(std::move(source));
    machine.setBreakpoint(0xe100, true);
    bool waiting = false, interrupted = false;
    for (int i = 0; i < 100; ++i) {
        if (machine.runStep()) { interrupted = true; break; }
        waiting |= machine.registers().waiting;
    }
    const auto state = machine.registers();
    require(waiting && interrupted && state.pc == 0xe100 && !state.waiting
            && state.sp == 0xfa, "C++ CPU receives VIA1 NMI while waiting");
    require(machine.peek(0x01fd) == 0xe0 && machine.peek(0x01fc) == 0x10,
            "NMI pushes return address through device bus");
}

void viaPinInterruptTest() {
    p65::Machine machine;
    std::array<std::uint8_t, 8192> rom{};
    const std::array<std::uint8_t, 7> program{
        0xa9, 0x82, 0x8d, 0x0e, 0xcc, 0xcb, 0xdb
    };
    std::copy(program.begin(), program.end(), rom.begin());
    rom[0x1ffa] = 0x00; rom[0x1ffb] = 0xe1;
    rom[0x1ffc] = 0x00; rom[0x1ffd] = 0xe0;
    machine.setViaPortInput(p65::ViaId::Via1, p65::BoardPort::A, 0x5a);
    require(machine.peek(0xcc01) == 0x5a, "host drives VIA port input pins");
    machine.loadRom(rom);
    machine.reset();
    machine.step();
    machine.step();
    machine.step();
    require(machine.registers().waiting, "CPU waits before external VIA edge");
    machine.setBreakpoint(0xe100, true);
    machine.setViaControlLine(p65::ViaId::Via1, p65::BoardControlLine::CA1, false);
    require(machine.runStep() && machine.registers().pc == 0xe100
            && !machine.registers().waiting, "external CA1 pin drives VIA1 NMI");
}

void boardProfileMachineTest() {
    p65::Machine machine(p65::BoardRevision::V11_1_1);
    require(machine.boardRevision() == p65::BoardRevision::V11_1_1 && machine.ramSize() == 0x8000,
            "v11 machine configuration");
    require(machine.writeRam(0x7fff, 0x5a) && !machine.writeRam(0x8000, 0x12)
            && machine.peek(0x8000) == std::nullopt, "v11 internal RAM and MMU window");
    const std::array<std::uint8_t, 2> overflow{0xaa, 0xbb};
    require(!machine.loadRam(0x7fff, overflow) && machine.peek(0x7fff) == 0x5a,
            "v11 bounded RAM load is atomic");

    std::array<std::uint8_t, 0x4000> bank{};
    bank.fill(0xea);
    const std::array<std::uint8_t, 6> program{0xa9, 'P', 0x8d, 0x30, 0xc0, 0xdb};
    std::copy(program.begin(), program.end(), bank.begin() + 0x100);
    bank[0x3ffc] = 0x00;
    bank[0x3ffd] = 0xc1;
    bool partialRomRejected = false;
    try { machine.loadRom(std::span<const std::uint8_t>(bank.data(), 0x3000)); }
    catch (const std::invalid_argument&) { partialRomRejected = true; }
    require(partialRomRejected, "reject partial v11 ROM");
    machine.configureBoard(p65::BoardRevision::V11_1_1, 3);
    require(machine.picoVgaSlot() == 3, "v11 PicoVGA slot configuration");
    bool invalidSlotRejected = false;
    try { machine.configureBoard(p65::BoardRevision::V11_1_1, 2); }
    catch (const std::invalid_argument&) { invalidSlotRejected = true; }
    require(invalidSlotRejected && machine.picoVgaSlot() == 3,
            "invalid board setup leaves configuration intact");

    machine.loadRom(bank);
    machine.reset();
    require(machine.registers().pc == 0xc100 && machine.peek(0xc100) == 0xa9
            && machine.peek(0xd000) == 0xea, "v11 ROM bank address mapping");
    machine.step();
    machine.step();
    require(machine.videoMemory().characters[0] == 'P', "v11 CPU access reaches assigned PicoVGA");
    require(!machine.writeRam(0xc000, 0), "v11 RAM API rejects I/O");

    bool incompatibleRejected = false;
    try { machine.configureBoard(p65::BoardRevision::V10_2_1); }
    catch (const std::invalid_argument&) { incompatibleRejected = true; }
    require(incompatibleRejected && machine.boardRevision() == p65::BoardRevision::V11_1_1
            && machine.peek(0xc100) == 0xa9, "incompatible profile change preserves machine");

    std::array<std::uint8_t, 0x2000> legacy{};
    legacy[0x1ffc] = 0x00;
    legacy[0x1ffd] = 0xe0;
    machine.loadRom(legacy);
    require(machine.romImage().size() == legacy.size() && machine.peek(0xc100) == 0xff
            && machine.peek(0xe000) == 0, "v11 legacy 8 KiB ROM placement");

    std::string galSource(p65::GalConfiguration::defaultSource());
    const auto replaceEquation = [&galSource](const std::string& name, const std::string& equation) {
        const auto start = galSource.find(name + " = ");
        if (start == std::string::npos) throw std::runtime_error("missing default GAL equation");
        const auto end = galSource.find(';', start);
        if (end == std::string::npos) throw std::runtime_error("unterminated default GAL equation");
        galSource.replace(start, end - start + 1, equation);
    };
    replaceEquation("ROM_CS", "ROM_CS = A15 & A14 & A13;");
    replaceEquation("IO_CS",
        "IO_CS = A15 & A14 & !A13 & A12 & !A11 & !A10 & !A9 & !A8;");
    machine.loadGalConfig(galSource);
    machine.configureBoard(p65::BoardRevision::V10_2_1);
    machine.configureBoard(p65::BoardRevision::V11_1_1, 3);
    require(machine.picoVgaBase() == 0xd030 && machine.peek(0xe000) == 0
            && !machine.peek(0xc100), "custom GAL survives board reconfiguration");
}

void exramResetTest() {
    p65::Machine machine(p65::BoardRevision::V11_1_1);
    require(machine.enableExram(), "enable EXRAM on V11");
    std::array<std::uint8_t, 0x4000> rom{};
    rom.fill(0xea);
    const std::array<std::uint8_t, 5> selectBank{0xa9, 0x00, 0x8d, 0x9f, 0xc0};
    std::copy(selectBank.begin(), selectBank.end(), rom.begin() + 0x100);
    rom[0x3ffc] = 0x00;
    rom[0x3ffd] = 0xc1;
    machine.loadRom(rom);
    machine.reset();
    machine.step();
    machine.step();
    require(machine.exramBank() == 31, "CPU write selects EXRAM bank");
    const std::array<std::uint8_t, 1> nop{0xea};
    require(machine.loadExram(nop), "seed bank zero");
    machine.setBankBreakpoint(31, 0x8000, true);
    require(machine.startExram(0, 0x8000) && !machine.runStep(),
        "bank breakpoint does not trigger in another bank");
    require(machine.startExram(31, 0x8000) && machine.runStep(),
        "bank breakpoint triggers in its bank before executing");
    machine.reset();
    require(machine.exramBank() == 0, "machine reset selects EXRAM bank zero");
}

void realFirmwareTest() {
    const auto* romPath = std::getenv("P65_TEST_APPARTUS_ROM");
    const auto* programPath = std::getenv("P65_TEST_PICO_BIN");
    if (!romPath || !programPath) {
        std::cout << "Optional firmware stress test skipped (ROM and binary required)\n";
        return;
    }
    const auto read = [](const char* path) {
        std::ifstream input(path, std::ios::binary);
        if (!input) throw std::runtime_error(std::string("Cannot open fixture: ") + path);
        return std::vector<std::uint8_t>((std::istreambuf_iterator<char>(input)), {});
    };
    const auto rom = read(romPath);
    const auto program = read(programPath);
    require(rom.size() == 8192 && !program.empty() && program.size() <= 0xc000 - 0x3100,
            "invalid firmware fixtures");
    for (const bool sprites : {false, true}) {
        p65::Machine machine;
        machine.enableSpriteProtocol(sprites);
        machine.loadRom(rom);
        machine.reset();
        std::string serial;
        std::array<std::uint8_t, 1024> output{};
        const auto drain = [&] {
            std::size_t count;
            while ((count = machine.receiveSerial(output)) != 0)
                serial.append(reinterpret_cast<const char*>(output.data()), count);
        };
        bool booted = false;
        for (int i = 0; i < 3'000'000; ++i) {
            machine.step();
            if (i % 1024 == 0) {
                drain();
                if (serial.find("> ") != std::string::npos) { booted = true; break; }
            }
        }
        require(booted, "C++ CPU did not boot AppartusOS");
        for (std::size_t i = 0; i < program.size(); ++i)
            require(machine.writeRam(static_cast<std::uint16_t>(0x3100 + i), program[i]), "load stress program");
        require(machine.setPc(0x3100) && machine.setRegister(p65::Register8::SP, 0xfd)
                && machine.writeRam(0x01fe, 0xfd) && machine.writeRam(0x01ff, 0x02),
                "prepare stress program return");
        bool returned = false;
        for (int i = 0; i < 150'000'000; ++i) {
            if (machine.runStepUntil(0x02fe)) { returned = true; break; }
        }
        require(returned, "C++ CPU stress program did not return");
        drain();
        const auto video = machine.videoMemory();
        constexpr char message[] = "ALL PHASES PASSED";
        require(std::search(video.characters.begin(), video.characters.end(),
                            std::begin(message), std::end(message) - 1) != video.characters.end(),
                "PicoVGA stress summary missing");
        require(serial.find("PicoVGA stress test COMPLETE!") != std::string::npos,
                "PicoVGA stress serial completion missing");
    }
}

int main() {
    try {
        cpuBusInterruptTest();
        viaPinInterruptTest();
        boardProfileMachineTest();
        exramResetTest();
        realFirmwareTest();
        p65::CyclePacer pacer;
        pacer.advance(1'000'000);
        require(pacer.budget() == 1000.0, "1 MHz cycle pacing");
        pacer.consume(4);
        require(pacer.budget() == 996.0, "cycle debit");
        pacer.setPercent(25);
        pacer.advance(1'000'000);
        require(pacer.budget() == 250.0, "quarter speed pacing");
        pacer.setPercent(10);
        pacer.advance(10'000);
        require(pacer.canStep(), "fractional budget reaches an instruction");
        pacer.consume(4);
        require(!pacer.canStep(), "instruction overrun is carried forward");
        pacer.advance(40'000);
        require(pacer.canStep(), "overrun repaid by elapsed time");
        pacer.setFrequencyHz(2'500'000);
        pacer.advance(1'000'000);
        require(pacer.budget() == 2500.0, "custom frequency pacing");
        pacer.setPercent(1000);
        pacer.advance(10'000'000'000ULL);
        require(pacer.budget() == 100000.0, "catch-up limit");
        pacer.setPercent(0);
        require(pacer.unlimited() && pacer.canStep(), "unlimited pacing");
        {
            p65::Machine decoder;
            const std::array<std::uint8_t, 9> code{0xa9, 0x42, 0x80, 0xfc,
                                                   0x0f, 0x10, 0xf9, 0x6c, 0x34};
            for (std::size_t i = 0; i < code.size(); ++i)
                require(decoder.writeRam(static_cast<std::uint16_t>(0x200 + i), code[i]), "write decoder test");
            require(decoder.writeRam(0x209, 0x12), "write indirect address");
            auto d = p65::disassemble(decoder, 0x200);
            require(d.length == 2 && d.mnemonic == "LDA" && d.operand == "#$42", "immediate decode");
            d = p65::disassemble(decoder, 0x202);
            require(d.length == 2 && d.mnemonic == "BRA" && d.operand == "$0200"
                    && d.target == 0x0200, "negative branch decode");
            d = p65::disassemble(decoder, 0x204);
            require(d.length == 3 && d.mnemonic == "BBR0" && d.operand == "$10,$0200", "bit branch decode");
            d = p65::disassemble(decoder, 0x207);
            require(d.length == 3 && d.mnemonic == "JMP" && d.operand == "($1234)"
                    && !d.target, "indirect decode has no static target");
            require(decoder.writeRam(0x20d, 0x20) && decoder.writeRam(0x20e, 0x34)
                    && decoder.writeRam(0x20f, 0x12), "write JSR");
            d = p65::disassemble(decoder, 0x20d);
            require(d.mnemonic == "JSR" && d.target == 0x1234, "direct call target");
            require(decoder.writeRam(0x20a, 0x02) && decoder.writeRam(0x20b, 0x55)
                    && decoder.writeRam(0x20c, 0x00), "write NOP and BRK");
            d = p65::disassemble(decoder, 0x20a);
            require(d.length == 2 && d.mnemonic == "NOP", "two-byte NOP length");
            d = p65::disassemble(decoder, 0x20c);
            require(d.length == 2 && d.mnemonic == "BRK", "BRK padding length");
            std::array<std::uint8_t, 8192> wrapRom{};
            wrapRom.back() = 0x80;
            decoder.loadRom(wrapRom);
            require(decoder.writeRam(0x0000, 0xfc), "write wrapped operand");
            d = p65::disassemble(decoder, 0xffff);
            require(d.mnemonic == "BRA" && d.operand == "$FFFD", "16-bit branch wrap");
            d = p65::disassemble(decoder, 0xce00);
            require(d.length == 1 && d.mnemonic == "???" && !d.bytes[0], "unmapped opcode");
            d = p65::disassemble(decoder, 0xcdff);
            require(d.length == 1 && d.mnemonic == "???" && !d.bytes[0],
                    "unmapped expansion reads as open bus");
        }
        {
            p65::Machine video;
            std::array<std::uint8_t, 8192> videoRom{};
            videoRom[0x1ffc] = 0x00;
            videoRom[0x1ffd] = 0x02;
            video.loadRom(videoRom);
            const std::array<std::uint8_t, 10> code{0xa9, 0x1b, 0x8d, 0x00, 0xcf,
                                                    0xa9, 0x41, 0x8d, 0x00, 0xcf};
            for (std::size_t i = 0; i < code.size(); ++i)
                require(video.writeRam(static_cast<std::uint16_t>(0x200 + i), code[i]), "write video program");
            video.enableSpriteProtocol(false);
            video.reset();
            for (int i = 0; i < 4; ++i) video.step();
            require(video.videoMemory().characters[0] == 'A', "text-only ESC and reset");
            video.enableSpriteProtocol(true);
            video.enableVideoLog(true);
            video.reset();
            for (int i = 0; i < 4; ++i) video.step();
            const auto commands = video.spriteLog(10);
            require(video.videoMemory().characters[0] == ' ' && commands.size() == 1
                    && commands[0].status == p65::SpriteStatus::UnknownOpcode,
                    "sprite protocol consumes invalid ESC packet");
        }
        {
            p65::Machine stepping;
            std::array<std::uint8_t, 8192> rom{};
            rom[0x1ffc] = 0x00;
            rom[0x1ffd] = 0x02;
            stepping.loadRom(rom);
            const std::array<std::uint8_t, 8> recursive{0x20, 0x04, 0x02, 0x60, 0xca, 0xd0, 0xf9, 0x60};
            for (std::size_t i = 0; i < recursive.size(); ++i)
                require(stepping.writeRam(static_cast<std::uint16_t>(0x200 + i), recursive[i]), "write recursive program");
            stepping.reset();
            require(stepping.setRegister(p65::Register8::X, 2), "initialize recursion counter");
            stepping.setBreakpoint(0x0204, true);
            require(!stepping.runStepUntilStack(0x0203, 0xfd), "execute outer JSR");
            require(stepping.runStepUntilStack(0x0203, 0xfd) && stepping.registers().pc == 0x0204,
                    "persistent breakpoint during step over");
            stepping.setBreakpoint(0x0204, false);
            bool sawNestedReturn = false, returned = false;
            for (int i = 0; i < 32; ++i) {
                const auto state = stepping.registers();
                if (state.pc == 0x0203 && state.sp != 0xfd) sawNestedReturn = true;
                if (stepping.runStepUntilStack(0x0203, 0xfd)) { returned = true; break; }
            }
            require(sawNestedReturn && returned && stepping.registers().pc == 0x0203
                    && stepping.registers().sp == 0xfd && stepping.registers().x == 0,
                    "step over ignores recursive return with different stack pointer");
            stepping.reset();
            stepping.setWatchpoint(0x01fd, p65::MemoryAccess::Write);
            require(stepping.runStepUntilStack(0x0203, 0xfd)
                    && stepping.watchHit() && stepping.watchHit()->address == 0x01fd,
                    "memory breakpoint during step over");
        }
        p65::Machine machine;
        std::array<std::uint8_t, 8192> rom{};
        // LDA #$42; STA $0200; STP. Reset vector points at $E000.
        rom[0] = 0xa9; rom[1] = 0x42;
        rom[2] = 0x8d; rom[3] = 0x00; rom[4] = 0x02; rom[5] = 0xdb;
        rom[0x1ffc] = 0x00; rom[0x1ffd] = 0xe0;
        machine.loadRom(rom);
        machine.reset();
        machine.enableTrace(true);
        require(machine.registers().pc == 0xe000, "reset vector");
        machine.setBreakpoint(0xe000, true);
        require(machine.runStep(), "breakpoint before instruction");
        require(machine.trace(10).empty(), "breakpoint does not add trace entry");
        require(machine.registers().pc == 0xe000 && machine.registers().a == 0,
                "breakpoint did not execute instruction");
        require(machine.step() == 2, "LDA cycles");
        machine.setBreakpoint(0xe000, false);
        require(machine.registers().a == 0x42, "LDA value");
        require(machine.runStepUntil(0xe002) && machine.registers().pc == 0xe002,
                "run-until stops before fetch");
        machine.setWatchpointRange(0x01ff, 0x0200, p65::MemoryAccess::Write);
        require(machine.runStep(), "write watchpoint stops after instruction");
        const auto hit = machine.watchHit();
        require(hit && hit->address == 0x0200 && hit->value == 0x42
                && hit->access == p65::MemoryAccess::Write
                && machine.registers().pc == 0xe005, "watchpoint details");
        machine.setWatchpointRange(0x01ff, 0x0200, p65::MemoryAccess::None);
        require(machine.peek(0x0200) == 0x42, "STA memory");
        machine.step();
        require(machine.registers().halted, "STP");
        require(machine.registers().instructions == 3, "instruction count");
        require(machine.step() == 0, "STP must stop execution");
        require(machine.registers().instructions == 3, "halted step does not count as an instruction");
        require(machine.setRegister(p65::Register8::A, 0x5a)
                && machine.registers().a == 0x5a, "edit accumulator");
        require(machine.setRegister(p65::Register8::P, 0)
                && machine.registers().p == 0x20, "reserved status bit remains set");
        const auto trace = machine.trace(2);
        require(trace.size() == 2 && trace[0].pc == 0xe002 && trace[0].opcode == 0x8d
                && trace[1].pc == 0xe005 && trace[1].opcode == 0xdb,
                "trace returns latest executed instructions in order");
        machine.enableTrace(false);
        machine.clearTrace();
        require(machine.trace(10).empty(), "clear trace");
        require(!machine.setPc(0x0200), "STP rejects PC changes");
        require(machine.peek(0xcf03) == 0x20, "non-invasive PicoVGA memory peek");
        require(machine.peek(0xcf01) == 0, "PicoVGA peek must not advance address");
        const auto initialVideoMemory = machine.videoMemory();
        require(initialVideoMemory.characters[0] == 0x20 && initialVideoMemory.attributes[0] == 2,
                "PicoVGA initial memory");
        require(machine.peek(0xcf01) == 0, "PicoVGA memory inspection must not advance address");
        require(!machine.peek(0xce00), "unmapped device");
        require(!machine.writeRam(0xcf00, 0), "reject I/O write through RAM API");
        require(machine.writeRam(0xbfff, 0x5a), "write upper RAM");
        require(machine.peek(0xbfff) == 0x5a, "read upper RAM");
        rom[3] = 0x00; rom[4] = 0xcf;
        machine.loadRom(rom);
        machine.reset();
        machine.enableVideoLog(true);
        machine.step();
        machine.step();
        const auto videoLog = machine.videoLog(10);
        require(videoLog.size() == 1 && videoLog[0].address == 0xcf00
                && videoLog[0].value == 0x42, "PicoVGA write log");
        machine.clearVideoLog();
        require(machine.videoLog(10).empty(), "clear PicoVGA write log");
        machine.enableVideoLog(false);
        {
            p65::Machine spriteMachine;
            std::array<std::uint8_t, 8192> spriteRom{};
            const std::array<std::uint8_t, 7> packet{0x1b, 2, 3, 0x2c, 1, 11, 1};
            std::size_t offset = 0;
            const auto appendWrite = [&](std::uint8_t byte) {
                spriteRom[offset++] = 0xa9; spriteRom[offset++] = byte;
                spriteRom[offset++] = 0x8d; spriteRom[offset++] = 0x00; spriteRom[offset++] = 0xcf;
            };
            for (const auto byte : packet) appendWrite(byte);
            for (const auto byte : std::array<std::uint8_t, 7>{0x1b, 1, 0, 10, 0, 20, 5}) appendWrite(byte);
            for (std::uint8_t i = 0; i < 32; ++i) appendWrite(i);
            appendWrite(1);
            for (const auto byte : std::array<std::uint8_t, 6>{0x1b, 3, 1, 0, 0, 5}) appendWrite(byte);
            for (int i = 0; i < 128; ++i) appendWrite(static_cast<std::uint8_t>(i));
            appendWrite(1);
            for (const auto byte : std::array<std::uint8_t, 6>{0x1b, 3, 15, 0, 0, 5}) appendWrite(byte);
            for (int i = 0; i < 128; ++i) appendWrite(static_cast<std::uint8_t>(i));
            appendWrite(1);
            for (const auto byte : std::array<std::uint8_t, 7>{0x1b, 2, 16, 64, 1, 20, 1}) appendWrite(byte);
            spriteRom[0x1ffc] = 0; spriteRom[0x1ffd] = 0xe0;
            spriteMachine.loadRom(spriteRom);
            spriteMachine.reset();
            spriteMachine.enableVideoLog(true);
            for (std::size_t i = 0; i < (packet.size() + 40 + 135 + 135 + 7) * 2; ++i)
                spriteMachine.step();
            const auto commands = spriteMachine.spriteLog(10);
            require(commands.size() == 5 && commands[0].opcode == 2 && commands[0].sprite == 3
                    && commands[0].x == 300 && commands[0].y == 11
                    && commands[0].status == p65::SpriteStatus::Applied, "sprite command log");
            require(commands[1].bitmapLength == 32 && commands[1].bitmap[31] == 31
                    && commands[1].color == 5, "sprite bitmap parameters");
            require(commands[2].opcode == 3 && commands[2].bitmapLength == 128
                    && commands[2].bitmap[127] == 127, "multicolor sprite bitmap");
            require(commands[3].opcode == 3 && commands[3].sprite == 15
                    && commands[3].status == p65::SpriteStatus::Applied,
                    "legacy sprite IDs remain supported");
            require(commands[4].sprite == 16
                    && commands[4].status == p65::SpriteStatus::InvalidParameters,
                    "reject sprite coordinates outside the display");
        }
        const auto videoMemory = machine.videoMemory();
        require(videoMemory.characters[0] == 0x42 && videoMemory.attributes[0] == 2,
                "PicoVGA writes visible through memory inspection");
        require(machine.editVideoCell(999, 0xa5, 0x17), "edit last PicoVGA cell");
        require(!machine.editVideoCell(1000, 0, 0), "reject out-of-range PicoVGA cell");
        const auto editedVideoMemory = machine.videoMemory();
        require(editedVideoMemory.characters[999] == 0xa5 && editedVideoMemory.attributes[999] == 0x17,
                "PicoVGA edit updates character and attribute");
        require(machine.peek(0xcf01) == 0, "editing PicoVGA memory must not advance address");
        rom[2] = 0x8d; rom[3] = 0x00; rom[4] = 0xc8;
        machine.loadRom(rom);
        machine.reset();
        require(machine.setPc(0xe000), "set PC while running");
        machine.step();
        machine.step();
        std::array<std::uint8_t, 4> serial{};
        require(machine.receiveSerial(serial) == 1 && serial[0] == 0x42,
                "ACIA output");
        require(machine.receiveSerial(serial) == 0, "serial output drained");
        rom.fill(0xea);
        rom[5000] = 0xad; rom[5001] = 0x00; rom[5002] = 0xc8;
        rom[5003] = 0xdb;
        rom[0x1ffc] = 0x00; rom[0x1ffd] = 0xe0;
        machine.loadRom(rom);
        machine.reset();
        serial[0] = 0x5a;
        machine.sendSerial(std::span<const std::uint8_t>(serial.data(), 1));
        for (int i = 0; i < 5001; ++i) machine.step();
        require(machine.registers().a == 0x5a, "ACIA input");
        std::array<std::uint32_t, 320 * 240> pixels{};
        machine.renderVideo(pixels);
        require(pixels[0] == 0, "PicoVGA default border");
        require(machine.editVideoCell(0, 0xd3, 0x41), "set graphics glyph for rendering");
        machine.renderVideo(pixels);
        require(pixels[21 * 320 + 1] == 0xff0000 && pixels[21 * 320] == 0x0000ff,
                "PicoVGA graphics glyph and color rendering");
        bool badFrame = false;
        try { machine.renderVideo(std::span<std::uint32_t>(pixels.data(), 3)); }
        catch (const std::invalid_argument&) { badFrame = true; }
        require(badFrame, "reject incorrectly sized video frame");
        {
            auto pgaMachine = std::make_unique<p65::Machine>(p65::BoardRevision::V11_1_1);
            pgaMachine->configureBoard(p65::BoardRevision::V11_1_1, 3);
            std::array<std::uint8_t, 8192> pgaRom{};
            std::size_t pgaOffset = 0;
            const auto emitByteWrite = [&](std::uint8_t value) {
                pgaRom[pgaOffset++] = 0xa9;
                pgaRom[pgaOffset++] = value;
                pgaRom[pgaOffset++] = 0x8d;
                pgaRom[pgaOffset++] = 0x30;
                pgaRom[pgaOffset++] = 0xc0;
            };
            const auto sendPacket = [&](std::initializer_list<std::uint8_t> bytes) {
                for (const auto value : bytes) emitByteWrite(value);
            };
            sendPacket({27, 8, 0, 3, 1, 2, 0});
            sendPacket({27, 8, 3, 4, 1, 0, 0, 0});
            sendPacket({27, 8, 4, 2, 1, 0});
            sendPacket({27, 8, 3, 4, 3, 32, 0, 0});
            sendPacket({27, 8, 4, 32, 0x10});
            for (int i = 1; i < 32; ++i) emitByteWrite(0);
            sendPacket({27, 8, 3, 4, 1, 0, 0, 0});
            sendPacket({27, 8, 4, 2, 1, 0});
            sendPacket({27, 6, 0, 1, 0x70, 0});
            sendPacket({27, 8, 2, 0});
            sendPacket({27, 8, 0, 3, 1, 18, 0});
            sendPacket({27, 8, 2, 0});
            sendPacket({27, 1, 255, 2, 0, 0, 1, 0x80});
            for (int i = 1; i < 32; ++i) emitByteWrite(0);
            emitByteWrite(1);
            pgaRom[pgaOffset++] = 0xdb;
            pgaRom[0x1ffc] = 0;
            pgaRom[0x1ffd] = 0xe0;
            pgaMachine->loadRom(pgaRom);
            pgaMachine->reset();
            for (std::size_t i = 0; i < pgaOffset; ++i) pgaMachine->step();
            require(pgaMachine->peek(0xc03f) == 0xa4, "PGA2350 graphics API ID");
            pgaMachine->renderVideo(pixels);
            require(pixels[0] == 0x00ff00 && pixels[1] == 0,
                    "A4 tilemap, 4bpp tileset and palette rendering");
            require(pixels[2] == 0x00ff00, "A4 renders sprite ID 255 in its top layer");
        }
        bool rejected = false;
        try { machine.loadRom(std::span<const std::uint8_t>(rom.data(), 3)); }
        catch (const std::invalid_argument&) { rejected = true; }
        require(rejected, "reject short ROM");
        std::cout << "machine tests passed\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
