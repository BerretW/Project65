#include "p65/picovga.hpp"
#include "p65/machine.hpp"

#include <array>
#include <cstdint>
#include <iostream>
#include <fstream>
#include <iterator>
#include <string>
#include <stdexcept>

namespace {
using p65::BoardPicoVga;
void check(bool value, const char* message) {
    if (!value) throw std::runtime_error(message);
}
void bytes(BoardPicoVga& pico, std::initializer_list<std::uint8_t> data) {
    for (auto byte : data) pico.write(0, byte);
}
void header(BoardPicoVga& pico, std::uint8_t op, std::uint8_t len) {
    bytes(pico, {27, 8, op, len});
}
void seek(BoardPicoVga& pico, std::uint8_t target, unsigned offset) {
    header(pico, 3, 4);
    bytes(pico, {target, std::uint8_t(offset), std::uint8_t(offset >> 8), std::uint8_t(offset >> 16)});
}
std::uint8_t response(BoardPicoVga& pico, std::uint8_t bank) {
    pico.write(14, bank);
    return pico.read(14);
}
void status(BoardPicoVga& pico, unsigned expected = 0) {
    check(response(pico, 1) == expected, "unexpected graphics status");
}
void readByte(BoardPicoVga& pico, unsigned expected) {
    header(pico, 5, 0); status(pico);
    check(response(pico, 2) == expected, "tile/map readback mismatch");
}
std::uint8_t signature(unsigned id, unsigned offset) {
    if (offset == 0) return std::uint8_t(id);
    if (offset == 1) return std::uint8_t(0xa0 | (id >> 8));
    return std::uint8_t(id * 37 + (id >> 8) * 19 + offset * 23);
}
void tile(BoardPicoVga& pico, unsigned id, std::uint8_t pattern) {
    seek(pico, 3, id * 32); header(pico, 4, 32);
    for (int i = 0; i < 32; ++i) pico.write(0, pattern);
    status(pico);
}
void cell(BoardPicoVga& pico, std::uint8_t target, unsigned offset, unsigned id, unsigned palette = 0) {
    seek(pico, target, offset); header(pico, 4, 2);
    bytes(pico, {std::uint8_t(id), std::uint8_t(((id >> 8) << 4) | palette)});
    status(pico);
}
void mode(BoardPicoVga& pico, std::uint8_t mode, std::uint8_t mask) {
    header(pico, 0, 3); bytes(pico, {mode, mask, 0}); status(pico);
    header(pico, 2, 0); status(pico);
}
void testAtlas() {
    BoardPicoVga pico;
    check(pico.read(15) == 0xa6, "A6 API without SD");
    pico.write(15, 0xf0); check(pico.read(15) == 0xf0, "direct fence");
    pico.write(15, 0xf1); check(pico.read(15) == 0xf1, "alternating fence");
    pico.write(15, 0xf2); check(pico.read(15) == 0xa6, "restore API ID");
    // Test aliasing by uploading every tile before reading any of them.
    for (unsigned id = 0; id < 1024; ++id) {
        seek(pico, 3, id * 32); status(pico);
        header(pico, 4, 32);
        for (unsigned j = 0; j < 32; ++j) pico.write(0, signature(id, j));
        status(pico);
    }
    seek(pico, 3, 0);
    for (unsigned id = 0; id < 1024; ++id)
        for (unsigned j = 0; j < 32; ++j) readByte(pico, signature(id, j));
    header(pico, 5, 0); status(pico, 2);
    seek(pico, 3, 32767); status(pico);
    seek(pico, 3, 32768); status(pico, 2);
    header(pico, 4, 2); bytes(pico, {0xaa, 0xbb}); status(pico, 2);
    header(pico, 4, 1); bytes(pico, {0xab}); status(pico);
    seek(pico, 3, 32767); readByte(pico, 0xab);
    // Transparent pixels and tile ID 0 are distinct concepts. Check all banks
    // and both map layers, including palette and scroll across tile boundaries.
    tile(pico, 0, 0x11); tile(pico, 256, 0x22); tile(pico, 512, 0x33);
    tile(pico, 768, 0x44); tile(pico, 1023, 0x50); tile(pico, 1, 0x00);
    const std::array<unsigned, 5> ids{0, 256, 512, 768, 1023};
    for (unsigned bg = 1; bg <= 2; ++bg) {
        for (unsigned i = 0; i < ids.size(); ++i) {
            cell(pico, bg, i * 2, ids[i], 15);
            seek(pico, bg, i * 2);
            readByte(pico, ids[i] & 255); readByte(pico, ((ids[i] >> 8) << 4) | 15);
        }
        seek(pico, bg, 0); header(pico, 4, 4);
        bytes(pico, {1, 0, 0, 0x40}); status(pico, 2);
        readByte(pico, 0); readByte(pico, 15); // invalid block was atomic
        seek(pico, bg, 1); header(pico, 4, 2); bytes(pico, {0, 0}); status(pico, 2);
        seek(pico, bg, 8192); status(pico, 2);
    }
    bytes(pico, {27, 6, 15, 5, 0x07, 0x00}); // palette 15 ink 5 = blue
    std::array<std::uint32_t, 320 * 240> frame{};
    for (auto mask : {2, 4}) {
        mode(pico, 1, std::uint8_t(mask)); p65::renderPicoVga(pico, frame);
        check(frame[0] == 0xff0000 && frame[8] == 0x00ff00 && frame[16] == 0xffff00 &&
              frame[24] == 0x0000ff && frame[32] == 0x0000ff && frame[33] == 0,
              "10-bit tile ID/palette/transparency render");
    }
    cell(pico, 2, 0, 1023); cell(pico, 2, 2, 1);
    mode(pico, 1, 6); p65::renderPicoVga(pico, frame);
    check(frame[0] == 0xff00ff && frame[1] == 0xff0000 && frame[8] == 0x00ff00,
          "BG1 transparent ink must preserve BG0");
    header(pico, 1, 5); bytes(pico, {0, 7, 0, 0, 0}); header(pico, 2, 0);
    mode(pico, 1, 2); p65::renderPicoVga(pico, frame);
    check(frame[0] == 0xff0000 && frame[1] == 0x00ff00, "sub-tile scroll");
    mode(pico, 0, 0); check(!pico.pgaGraphicsEnabled(), "return to terminal");
    // ESC logical register window works without SD (read does not advance VRAM).
    bytes(pico, {27, 13, 14, 1, 27, 14, 14});
    check(pico.read(3) == 0 && pico.read(3) == 0 && pico.address == 0,
          "graphics status register window");
    pico.write(1, 0); check(pico.peek(3) == ' ', "window closes on VRAM address write");
    // Sprite payload may contain ESC. Check that the shared parser consumes it.
    bytes(pico, {27, 1, 255, 27, 0, 0, 2});
    for (int i = 0; i < 32; ++i) pico.write(0, 27);
    pico.write(0, 1);
    check(pico.sprites[255].enabled && pico.sprites[255].x == 27 &&
          pico.sprites[255].bitmap[31] == 27, "binary sprite upload desynchronised");
    pico.reset(); check(pico.read(15) == 0xa6 && pico.read(14) == 255, "reset API/bank");
    seek(pico, 3, 32767); readByte(pico, 0x50); // reset must not erase the atlas
}
void testSdFence() {
    BoardPicoVga pico;
    pico.enablePgaSd(131072);
    seek(pico, 3, 32767); header(pico, 4, 1); bytes(pico, {0xcd});
    seek(pico, 3, 32767); header(pico, 5, 0);
    pico.write(14, 2); pico.write(15, 0xf0);
    for (int i = 0; i < 1000 && pico.peek(15) != 0xf0; ++i) pico.tick();
    check(pico.peek(15) == 0xf0 && pico.peek(14) == 0xcd, "SD-attached atlas fence");
}
// Run the actual PicoVGA regression program under the real P65 BASIC ROM.
// This optional integration path is compiled against BOTH Machine classes.
void testBasic(const char* romPath, const char* basicPath, bool sd) {
    std::ifstream romFile(romPath, std::ios::binary), basFile(basicPath);
    check(bool(romFile) && bool(basFile), "ROM or BASIC fixture missing");
    const std::vector<std::uint8_t> rom{std::istreambuf_iterator<char>(romFile), {}};
    std::string program{std::istreambuf_iterator<char>(basFile), {}};
    std::string input;
    for (char c : program) { if (c != '\r') input += c == '\n' ? '\r' : c; }
    auto machine = std::make_unique<p65::Machine>(p65::BoardRevision::V11_1_1);
    machine->configureBoard(p65::BoardRevision::V11_1_1, 15);
    if (sd) machine->enableVolatilePgaSd();
    machine->loadRom(rom); machine->reset();
    auto send = [&](const std::string& text) {
        machine->sendSerial(std::span(reinterpret_cast<const std::uint8_t*>(text.data()), text.size()));
    };
    auto waitFor = [&](const std::string& marker, unsigned limit) {
        std::string output;
        std::array<std::uint8_t, 4096> data{};
        for (unsigned i = 0; i < limit; i += 50000) {
            for (int j = 0; j < 50000; ++j) machine->step();
            auto size = machine->receiveSerial(data);
            output.append(reinterpret_cast<const char*>(data.data()), size);
            if (output.find(marker) != std::string::npos) return output;
        }
        throw std::runtime_error("BASIC did not reach " + marker + ": " + output.substr(output.size() > 1500 ? output.size()-1500 : 0));
    };
    waitFor("> ", 2000000); send("BASIC\r"); waitFor("BASIC>", 2000000);
    send(input + "RUN\r");
    auto output = waitFor("\r\n? ", 40000000);
    check(output.find("\r\nPASS: TILE READBACK AFTER ALL UPLOADS.\r\n") != std::string::npos,
          "BASIC atlas data readback failed");
    check(output.find("\r\nENTER A NUMBER TO SHOW BG0.\r\n") != std::string::npos, "BASIC did not prepare maps");
    send("1\r"); waitFor("\r\n? ", 5000000);
    std::array<std::uint32_t, 320 * 240> frame{};
    machine->renderVideo(frame);
    constexpr std::array<std::uint32_t, 8> expected{0xff0000, 0x00ff00, 0xffff00, 0x0000ff,
        0xff00ff, 0x00ffff, 0xffffff, 0xffffff};
    for (unsigned y : {0, 120, 239}) for (unsigned b = 0; b < 8; ++b)
        check(frame[y * 320 + b*40] == expected[b], "BASIC BG0 band mismatch");
    check(frame[281] == 0xff0000, "BASIC BG0 final striped tile");
    send("1\r"); waitFor("\r\n? ", 5000000); machine->renderVideo(frame);
    for (unsigned y : {0, 120, 239}) for (unsigned b = 0; b < 8; ++b)
        check(frame[y * 320 + b*40] == expected[7-b], "BASIC BG1 band mismatch");
    check(frame[1] == 0xff0000, "BASIC BG1 first striped tile");
    send("1\r"); output = waitFor("\r\nDONE\r\nReady.", 5000000);
    check(machine->peek(0xc0ff) == 0xa6, "BASIC did not restore API ID");
    auto memory = machine->videoMemory();
    std::string terminal(memory.characters.begin(), memory.characters.end());
    check(terminal.find("TEST DONE") != std::string::npos, "BASIC did not restore terminal output");
    std::cout << "P65 BASIC atlas passed (SD " << (sd ? "attached" : "absent") << ")\n";
}

}
int main(int argc, char** argv) {
    try {
        testAtlas(); testSdFence(); std::cout << "PicoVGA atlas tests passed\n";
        if (argc == 3) { testBasic(argv[1], argv[2], false); testBasic(argv[1], argv[2], true); }
    }
    catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
