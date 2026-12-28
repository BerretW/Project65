#include "p65/board.hpp"
#include "p65/machine.hpp"
#include "pga_fat_volume.hpp"
#include <array>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
void require(bool ok, const char* message) { if (!ok) throw std::runtime_error(message); }

void mapsAndRom() {
    p65::Board v10;
    require(v10.revision() == p65::BoardRevision::V10_2_1 && v10.romImage().empty(), "defaults");
    std::vector<std::uint8_t> small(0x2000, 0x42), bank(0x4000);
    for (std::size_t i=0; i<bank.size(); ++i) bank[i] = static_cast<std::uint8_t>(i >> 8);
    require(!v10.loadRom(bank) && v10.loadRom(small), "v10 ROM size");
    require(v10.romImage().size() == small.size() && v10.read(0xfffc) == 0x42, "v10 ROM export");
    v10.write(0xbfff, 0x12); v10.write(0xe000, 0x13);
    require(v10.read(0xbfff) == 0x12 && v10.read(0xe000) == 0x42, "v10 map");
    require(!v10.peek(0xc000) && !v10.peek(0xcd00) && !v10.peek(0xce00)
        && v10.read(0xd000) == 0xff, "v10 unmapped expansion bus");

    p65::Board v11(p65::BoardRevision::V11_1_1);
    require(v11.loadRom(bank) && v11.read(0xc100) == 1 && v11.read(0xfffa) == 0x3f, "v11 ROM bank");
    require(v11.romImage().size() == 0x4000 && v11.romImage()[0] == 0, "bank export");
    require(v11.loadRom(small) && v11.read(0xc100) == 0xff && v11.read(0xe000) == 0x42, "v11 legacy ROM");
    require(!v11.loadRom(std::span<const std::uint8_t>(bank.data(), 0x3000))
        && v11.romImage().size() == 0x2000 && v11.romImage()[0] == 0x42, "invalid load preserves image");
    std::array<std::uint8_t, 2> bytes{9, 8};
    require(v11.loadRam(0x7ffe, bytes) && v11.read(0x7fff) == 8, "RAM load");
    require(!v11.loadRam(0x7fff, bytes) && v11.read(0x7fff) == 8, "RAM load atomic");
    v11.write(0x8000, 5);
    require(!v11.peek(0x8000) && v11.read(0xbfff) == 0xff && !v11.peek(0xc030), "MMU and empty CS");

    p65::Board v11_2(p65::BoardRevision::V11_2_1);
    require(v11_2.loadRom(bank) && v11_2.read(0xc100) == 1, "v11-2-1 ROM bank");
    require(p65::isV11Revision(v11_2.revision()) && v11_2.loadRam(0x7ffe, std::span{bytes}),
        "v11-2-1 RAM and profile");
}
void profileBoundaries() {
    using enum p65::BoardRevision;
    const std::array<std::uint8_t, 2> bytes{0x55, 0xaa};
    for (const auto revision : {V10_2_1, V11_1_1, V11_2_1}) {
        p65::Board board(revision);
        const std::uint16_t limit = revision == V10_2_1 ? 0xc000 : 0x8000;
        require(board.loadRam(limit - 2, bytes) && board.read(limit - 1) == 0xaa,
            "RAM load can end on the final byte");
        require(!board.loadRam(limit - 1, bytes) && board.read(limit - 1) == 0xaa,
            "crossing the RAM boundary must not overwrite the final byte");
        require(board.writeRam(limit - 1, 0x42) && !board.writeRam(limit, 0x43),
            "RAM editor respects the selected profile's boundary");
        if (revision == V10_2_1) {
            require(!board.assignPicoVgaSlot(15) && board.picoVgaBase() == 0xcf00,
                "V10 uses fixed PicoVGA decoding");
        } else {
            require(board.assignPicoVgaSlot(15) && board.picoVgaBase() == 0xc0f0,
                "V11 maps CS15 to $C0F0");
            board.write(0xc0f0, 'A');
            require(board.assignPicoVgaSlot(3), "move PicoVGA to CS3");
            board.write(0xc0f0, 'X');
            board.write(0xc030, 'B');
            require(board.picoVga().characters[0] == 'A' && board.picoVga().characters[1] == 'B',
                "only the newly selected PicoVGA address accepts writes after remapping");
        }
    }
}
void programmableGalMap() {
    p65::Board board(p65::BoardRevision::V11_1_1);
    require(board.galConfigName() == "Project65", "default GAL configuration is embedded");
    std::string source(board.galConfigSource());
    const auto replaceEquation = [&source](const std::string& name, const std::string& equation) {
    const auto start = source.find(name + " = ");
    if (start == std::string::npos) throw std::runtime_error("missing equation in default GAL source");
    const auto end = source.find(';', start);
    if (end == std::string::npos) throw std::runtime_error("unterminated equation in default GAL source");
    source.replace(start, end - start + 1, equation);
    };
    replaceEquation("ROM_CS", "ROM_CS = A15 & A14 & A13;");
    replaceEquation("IO_CS",
    "IO_CS = A15 & A14 & !A13 & A12 & !A11 & !A10 & !A9 & !A8;");

    std::array<std::uint8_t, 0x4000> rom{};
    rom[0x2000] = 0xa5;
    require(board.loadRom(rom) && board.assignPicoVgaSlot(3), "prepare GAL remap test");
    board.loadGalConfig(source);
    require(board.galConfigName() == "Project65"
        && board.peek(0xe000) == 0xa5 && !board.peek(0xc100),
        "GAL equations remap the ROM window");
    board.write(0xd030, 'G');
    require(board.picoVga().characters[0] == 'G' && !board.peek(0xc030),
        "GAL equations relocate the I/O and PicoVGA selects");
    board.write(0xd003, 15);
    board.write(0xd002, 2);
    board.write(0xd000, 0x55);
    std::array<std::uint8_t, 1> tx{};
    require(board.receiveSerial(tx) == 1 && tx[0] == 0x55,
        "GAL equations relocate the ACIA within the I/O page");

    std::string blockedSource = source;
    const auto replaceStrobe = [&blockedSource](const std::string& name, const std::string& equation) {
        const auto start = blockedSource.find(name + " = ");
        if (start == std::string::npos) throw std::runtime_error("missing strobe equation in GAL source");
        const auto end = blockedSource.find(';', start);
        if (end == std::string::npos) throw std::runtime_error("unterminated strobe equation in GAL source");
        blockedSource.replace(start, end - start + 1, equation);
    };
    replaceStrobe("MEMR", "MEMR = 0;");
    replaceStrobe("MEMW", "MEMW = 0;");
    board.loadGalConfig(blockedSource);
    board.write(0xd000, 0x66);
    require(board.read(0xd000) == 0xff && board.receiveSerial(tx) == 0,
        "GAL memory strobes gate bus reads and writes");

    bool invalidRejected = false;
    try { board.loadGalConfig("NAME Broken;"); }
    catch (const std::invalid_argument&) { invalidRejected = true; }
    require(invalidRejected && board.peek(0xe000) == 0xa5,
        "invalid GAL input leaves the active configuration unchanged");
}
void editableIoDeviceMap() {
    p65::Board board(p65::BoardRevision::V11_1_1);
    p65::IoDeviceMap map{5, 6, 7, 8};
    require(board.assignIoDeviceMap(map) && board.picoVgaBase() == 0xc080,
        "assign all devices to configurable I/O chip selects");
    board.write(0xc050, 0x55);
    std::array<std::uint8_t, 1> tx{};
    require(board.receiveSerial(tx) == 1 && tx[0] == 0x55,
        "ACIA follows its configured chip select");
    board.write(0xc061, 0xa5);
    require(board.via2().ora == 0xa5, "VIA follows its configured chip select");
    require(board.peek(0xc070) == 0x0e, "IRQ latch follows its configured chip select");
    board.write(0xc080, 'M');
    require(board.picoVga().characters[0] == 'M', "PicoVGA follows its configured chip select");

    auto collision = map;
    collision.picoVgaSlot = collision.irqLatchSlot;
    require(!board.assignIoDeviceMap(collision) && board.picoVgaBase() == 0xc080,
        "reject colliding device chip selects without changing the map");
    auto outOfRange = map;
    outOfRange.picoVgaSlot = 16;
    require(!board.assignIoDeviceMap(outOfRange), "reject chip selects outside CS0-CS15");
}
void volatilePgaSd() {
    p65::Machine machine(p65::BoardRevision::V11_1_1);
    bool rejected = false;
    try { machine.enableVolatilePgaSd(); }
    catch (const std::invalid_argument&) { rejected = true; }
    require(rejected, "volatile SD requires a mapped V11 PicoVGA");
    machine.configureBoard(p65::BoardRevision::V11_1_1, 15);
    machine.enableVolatilePgaSd();
    require(machine.peek(0xc0ff) == 0xa6, "volatile SD API ID");

    bool duplicateRejected = false;
    try { machine.enableVolatilePgaSd(); }
    catch (const std::logic_error&) { duplicateRejected = true; }
    require(duplicateRejected, "volatile SD cannot be attached twice");

    p65::Board board(p65::BoardRevision::V11_1_1);
    require(board.assignPicoVgaSlot(15), "map PicoVGA for SD command test");
    auto service = std::make_unique<p65::PgaSdService>(131072);
    {
        p65::PgaFatVolume volume(service->image());
        require(volume.format() == 0, "format SD command test image");
    }
    board.picoVga().attachPgaSd(std::move(service));
    const auto settle = [&board] { for (int i = 0; i < 512; ++i) board.tick(1); };
    board.write(0xc0fe, 4);
    require(board.read(0xc0fe) == 0xff, "writes are queued and the response cache lags");
    board.write(0xc0ff, 0xf0);
    require(board.peek(0xc0ff) == 0xa6, "fence echo waits for earlier writes");
    settle();
    require(board.read(0xc0ff) == 0xf0 && board.read(0xc0fe) == 0, "volatile SD starts idle");
    for (const auto byte : {0x1b, 10, 32, 0})
        board.write(0xc0f0, static_cast<std::uint8_t>(byte));
    board.write(0xc0ff, 0xf2);
    settle();
    const auto status = board.read(0xc0fe);
    require(board.read(0xc0ff) == 0xa6 && status == 10, ("PicoVGA SD mount command response: " +
        std::to_string(status)).c_str());
}
void exram512() {
    p65::Board board(p65::BoardRevision::V11_1_1);
    require(board.exram().empty() && !board.exramEnabled(),
        "EXRAM is unallocated and disabled by default");
    require(board.enableExram() && board.exramEnabled(), "enable V11 EXRAM model");
    require(board.exram().size() == 0x80000, "EXRAM model allocates exactly 512 KiB");
    require(!board.peek(0xc080), "bank register is not readable through peek");
    board.write(0x8000, 0x10);
    require(board.peek(0x8000) == 0x10, "bank zero maps at $8000");

    for (std::uint8_t bank = 0; bank < p65::Board::exramBankCount; ++bank) {
        board.write(static_cast<std::uint16_t>(0xc080 + bank), 0xff);
        require(board.exramBank() == bank, "bank selected by register address");
        board.write(0x8000, bank);
        board.write(0xbfff, static_cast<std::uint8_t>(~bank));
    }
    for (std::uint8_t bank = 0; bank < p65::Board::exramBankCount; ++bank) {
        board.write(static_cast<std::uint16_t>(0xc080 + bank), 0);
        require(board.read(0x8000) == bank
            && board.read(0xbfff) == static_cast<std::uint8_t>(~bank),
            "all 32 EXRAM banks remain isolated through both window edges");
    }
    board.write(0xc09f, 0);
    require(board.exramBank() == 31, "bank register ignores its data value");
    require(board.read(0xc09f) == 0xff && board.exramBank() == 31,
        "reading bank register neither selects nor reports a bank");
    board.write(0xc07f, 5);
    board.write(0xc0a0, 6);
    require(board.exramBank() == 31, "writes outside bank register range are ignored");
    board.write(0x8000, 0x5a);
    require(board.read(0x8000) == 0x5a, "bank 31 last window tested");
    board.resetExramBank();
    require(board.exramBank() == 0 && board.read(0x8000) == 0,
        "reset restores bank zero without clearing its contents");

    std::vector<std::uint8_t> image(p65::Board::exramSize, 0xa5);
    require(board.loadExram(image) && board.exram().back() == 0xa5,
        "load a full-capacity EXRAM image");
    image.push_back(0);
    require(!board.loadExram(image) && board.exram().back() == 0xa5,
        "reject oversized EXRAM image without modifying memory");

    auto conflict = p65::IoDeviceMap{0, 1, 2, 8};
    require(!board.assignIoDeviceMap(conflict), "reject device map colliding with EXRAM registers");
    require(board.enableExram(false) && board.assignIoDeviceMap(conflict),
        "release register chip selects when EXRAM is disabled");
    p65::Board v10;
    require(!v10.enableExram(), "EXRAM model is V11-only");
}
void exram128() {
    p65::Board board(p65::BoardRevision::V11_1_1);
    require(!board.enableExram(true, 16) && !board.exramEnabled(), "only 8 or 32 EXRAM banks exist");
    require(board.enableExram(true, 8) && board.exram().size() == 0x20000,
        "EXRAM model allocates exactly 128 KiB");
    for (std::uint8_t bank = 0; bank < 8; ++bank) {
        board.write(static_cast<std::uint16_t>(0xc080 + bank), 0);
        board.write(0x8000, bank);
    }
    for (std::uint8_t bank = 8; bank < p65::Board::exramBankCount; ++bank) {
        board.write(static_cast<std::uint16_t>(0xc080 + bank), 0);
        require(board.exramBank() == bank && board.read(0x8000) == (bank & 7)
            && board.peek(0x8000) == (bank & 7), "banks 8-31 mirror banks 0-7");
        board.write(0x9000, bank);
        board.write(static_cast<std::uint16_t>(0xc080 + (bank & 7)), 0);
        require(board.read(0x9000) == bank, "a mirrored write reaches the physical bank");
    }
    const std::vector<std::uint8_t> image(0x20001, 0xa5);
    require(!board.loadExram(image) && board.loadExram(std::span(image).first(0x20000)),
        "EXRAM images are limited to the installed capacity");
    require(board.enableExram() && board.exram().size() == 0x80000 && board.exramBank() == 0,
        "changing the capacity resets the card");
}
void peripherals() {
    p65::Board b;
    b.write(0xcc8e, 0xc0); b.write(0xcc84, 0); b.write(0xcc85, 0);
    auto lines = b.tick(1);
    require(lines.irq && !lines.nmi && b.read(0xc480) == 0x81, "VIA IRQ");
    require(b.peek(0xcc84).has_value() && (b.peek(0xcc8d).value() & 0x40), "VIA peek");
    b.read(0xcc84); require(!b.tick(0).irq, "VIA read clears");
    b.write(0xcc0e, 0xc0); b.write(0xcc04, 0); b.write(0xcc05, 0);
    require(b.tick(1).nmi, "v10 VIA NMI");
    require(b.setIrqLine(7, true) && b.setIrqLine(4, true) && b.read(0xc480) == 0x84, "IRQ priority");
    b.write(0xc400, 4); require(b.read(0xc480) == 0x87, "IRQ acknowledge");
    require(!b.setIrqLine(8, true), "IRQ range");
    b.setIrqLine(7, false);

    b.write(0xc803, 15); b.write(0xc802, 2);
    const std::array<std::uint8_t, 1> rx{0x5a}; b.sendSerial(rx);
    lines = b.tick(52);
    require(!lines.irq && b.peek(0xc800) == 0x5a && (b.peek(0xc801).value() & 8),
            "ACIA receive with RX IRQ disabled");
    b.write(0xc802, 0);
    require(b.tick(0).irq && (b.peek(0xc801).value() & 0x80),
            "enabling ACIA RX IRQ asserts for pending data");
    require(b.peek(0xc800) == 0x5a && (b.peek(0xc801).value() & 8), "ACIA peek");
    require(b.read(0xc800) == 0x5a && !(b.peek(0xc801).value() & 8)
            && !b.tick(0).irq, "ACIA consume clears RX IRQ");
    b.write(0xc800, 0x77); std::array<std::uint8_t, 2> tx{};
    require(b.receiveSerial(tx) == 1 && tx[0] == 0x77, "ACIA transmit");

    p65::Board v11(p65::BoardRevision::V11_1_1);
    v11.write(0xc01e, 0xc0); v11.write(0xc014, 0); v11.write(0xc015, 0);
    lines = v11.tick(1);
    require(lines.irq && !lines.nmi && v11.read(0xc020) == 0x02, "v11 VIA IRQ");
}
void viaBehavior() {
    p65::BoardVia via;
    via.setPortAInput(0xa5);
    require(via.peek(1) == 0xa5, "VIA input pins read while DDR is input");
    via.write(3, 0x0f);
    via.write(1, 0x0c);
    require(via.peek(1) == 0xac, "VIA mixed input and output pins");

    via.write(12, 0x01);
    via.write(11, 0x01);
    via.setCa1(false);
    via.setPortAInput(0x5a);
    via.setCa1(true);
    via.setPortAInput(0xa5);
    via.write(3, 0);
    require(via.peek(1) == 0x5a, "CA1 edge latches port A input");
    via.read(15);
    require(via.peek(13) & 0x02, "ORA no-handshake read preserves CA1 flag");
    via.read(1);
    require(!(via.peek(13) & 0x02), "ORA read clears CA1 flag");

    via.write(12, 0x08);
    via.write(1, 0x33);
    require(!via.ca2Pin(), "CA2 handshake output asserts on ORA access");
    via.setCa1(false);
    require(via.ca2Pin(), "CA1 active edge releases CA2 handshake");
    via.write(12, 0x0a);
    via.write(1, 0x44);
    require(!via.ca2Pin(), "CA2 pulse output asserts on ORA access");
    via.tick(1);
    require(via.ca2Pin(), "CA2 pulse output releases after one cycle");

    p65::BoardVia timer;
    timer.write(14, 0xc0);
    timer.write(4, 1);
    timer.write(5, 0);
    timer.tick(1);
    require(!(timer.peek(13) & 0x40), "T1 does not underflow early");
    timer.tick(1);
    require((timer.peek(13) & 0xc0) == 0xc0 && timer.tick(0), "T1 underflow raises enabled IRQ");
    timer.read(4);
    require(!(timer.peek(13) & 0xc0), "T1 low-counter read clears its IRQ");

    timer.write(2, 0x80);
    timer.write(11, 0xc0);
    timer.write(4, 1);
    timer.write(5, 0);
    timer.tick(2);
    require(timer.peek(0) & 0x80, "T1 free-run drives PB7 high on underflow");
    timer.tick(2);
    require(!(timer.peek(0) & 0x80), "T1 free-run toggles PB7 at the next underflow");

    p65::BoardVia pulseTimer;
    pulseTimer.write(14, 0xa0);
    pulseTimer.write(8, 0);
    pulseTimer.write(9, 0);
    pulseTimer.tick(1);
    require((pulseTimer.peek(13) & 0xa0) == 0xa0, "T2 timed underflow raises enabled IRQ");

    p65::BoardVia pulseCounter;
    pulseCounter.write(11, 0x20);
    pulseCounter.write(8, 1);
    pulseCounter.write(9, 0);
    pulseCounter.setPortBInput(0xbf);
    require(!(pulseCounter.peek(13) & 0x20) && pulseCounter.peek(8) == 0,
            "T2 pulse-count mode decrements on PB6 falling edges");
    pulseCounter.setPortBInput(0xff);
    pulseCounter.setPortBInput(0xbf);
    require(pulseCounter.peek(13) & 0x20, "T2 pulse-count underflow");

    p65::BoardVia shifter;
    shifter.write(11, 0x08);
    shifter.setCb2(false);
    shifter.write(10, 0);
    shifter.tick(8);
    require(shifter.peek(13) & 0x04, "VIA shifts serial input on phi2");
    shifter.read(10);
    require(!(shifter.peek(13) & 0x04), "shift-register read clears its IRQ flag");
    shifter.write(11, 0x18);
    shifter.write(10, 0xa5);
    require(shifter.cb2Pin(), "VIA shift output starts at the most significant bit");
    shifter.tick(1);
    require(!shifter.cb2Pin(), "VIA shift output advances on phi2");
    shifter.tick(7);
    require(shifter.peek(13) & 0x04, "eight serial bits complete a shift");

    p65::BoardVia timerShifter;
    timerShifter.write(8, 0);
    timerShifter.write(9, 0);
    timerShifter.write(11, 0x04);
    timerShifter.setCb2(true);
    timerShifter.write(10, 0);
    timerShifter.tick(2);
    require(timerShifter.peek(10) == 1, "T2-clocked shift input");

    p65::BoardVia externalShifter;
    externalShifter.write(11, 0x0c);
    externalShifter.setCb2(true);
    externalShifter.write(10, 0);
    externalShifter.setCb1(false);
    require(externalShifter.peek(10) == 1, "externally clocked shift input");
    externalShifter.write(11, 0x1c);
    externalShifter.write(10, 0x80);
    require(externalShifter.cb2Pin(), "external shift output starts on MSB");
    externalShifter.setCb1(true);
    externalShifter.setCb1(false);
    require(!externalShifter.cb2Pin(), "externally clocked shift output");

    p65::BoardVia cb2Direction;
    cb2Direction.write(12, 0xe0);
    require(cb2Direction.cb2OutputEnabled(), "PCR configures CB2 output");
    cb2Direction.write(11, 0x08);
    require(!cb2Direction.cb2OutputEnabled(), "shift input overrides CB2 PCR direction");
    cb2Direction.setCb2(false);
    require(!cb2Direction.cb2Pin(), "CB2 input follows external level in shift input mode");
    cb2Direction.write(11, 0x18);
    require(cb2Direction.cb2OutputEnabled(), "shift output overrides CB2 PCR direction");

    p65::BoardVia independent;
    independent.write(12, 0x02);
    independent.setCa2(false);
    independent.read(1);
    require(independent.peek(13) & 0x01, "independent CA2 interrupt survives ORA access");
    independent.write(13, 0x01);
    require(!(independent.peek(13) & 0x01), "IFR write-one-to-clear");
}
void videoAndPicoVga() {
    p65::Board b(p65::BoardRevision::V11_1_1);
    require(b.assignPicoVgaSlot(3) && b.picoVgaSlot() == 3, "PicoVGA slot assignment");
    require(!b.assignPicoVgaSlot(2) && !b.assignPicoVgaSlot(16)
        && b.picoVgaSlot() == 3, "reject invalid PicoVGA slots");
    require(b.peek(0xc03f) == 0xa4 && b.peek(0xc03e) == 255,
        "PGA2350 API ID and maximum sprite bank");
    for (const auto value : {27, 8, 3, 4, 0, 0, 0, 0, 27, 8, 4, 1, 0xaa})
        b.write(0xc030, static_cast<std::uint8_t>(value));
    b.write(0xc03e, 1);
    require(b.peek(0xc03e) == 2, "reject bitmap writes until a bitmap mode is prepared");
    b.write(0xc03e, 0);
    require(!b.peek(0xc040) && !b.peek(0xc041), "unemulated cards remain open bus");
    b.enableVideoLog(true); b.tick(7);
    b.write(0xc038, 'A'); require(b.picoVga().characters[0] == 'A', "Pico mirror");
    b.write(0xc031, 0); b.write(0xc032, 0);
    require(b.peek(0xc033) == 'A' && b.peek(0xc031) == 0, "Pico side effect free peek");
    require(b.read(0xc033) == 'A' && b.peek(0xc031) == 1, "Pico read advances");
    b.write(0xc030, 0x1b); b.write(0xc030, 0xfe);
    require(b.spriteLog().size() == 1 && b.spriteLog().back().status == 2
        && b.spriteLog().back().cycles == 7 && b.videoLog().back().address == 0xc030, "video logging");
    for (auto v : {0x1b, 1, 0, 12, 0, 15, 2}) b.write(0xc030, static_cast<std::uint8_t>(v));
    for (int i=0; i<32; ++i) b.write(0xc030, 0xff);
    b.write(0xc030, 1);
    require(b.picoVga().sprites[0].enabled && b.picoVga().sprites[0].x == 12
        && b.spriteLog().back().status == 1 && b.spriteLog().back().bitmapLength == 32, "sprite packet");
    b.resetVideo();
    require(b.picoVga().characters[0] == ' ', "PicoVGA reset");
}
void cpuIntegration() {
    p65::Board board;
    std::vector<std::uint8_t> rom(0x2000, 0xea);
    rom[0] = 0xa9; rom[1] = 'Z'; // LDA #'Z'
    rom[2] = 0x8d; rom[3] = 0; rom[4] = 0xcf; // STA $CF00
    rom[0x1ffc] = 0; rom[0x1ffd] = 0xe0;
    require(board.loadRom(rom), "CPU ROM");
    p65::W65C02 cpu; cpu.reset(board); cpu.step(board); cpu.step(board);
    require(board.picoVga().characters[0] == 'Z', "CPU bus integration");
}
}
int main() {
    try {
        mapsAndRom();
        profileBoundaries();
        programmableGalMap();
        editableIoDeviceMap();
        volatilePgaSd();
        exram512();
        exram128();
        peripherals();
        viaBehavior();
        videoAndPicoVga();
        cpuIntegration();
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
