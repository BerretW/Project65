#include "p65/pga_sd_service.hpp"
#include "p65/board.hpp"
#include "p65/machine.hpp"
#include "pga_fat_volume.hpp"

#include <algorithm>
#include <array>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <vector>

namespace {
using p65::PgaSdService;

void check(bool value, const char* message) {
    if (!value) throw std::runtime_error(message);
}

void submit(PgaSdService& sd, std::uint8_t op,
            const std::vector<std::uint8_t>& payload = {}) {
    sd.submit(op, payload);
}

void run(PgaSdService& sd, std::uint8_t op,
         const std::vector<std::uint8_t>& payload = {}) {
    submit(sd, op, payload);
    check((sd.response(4) & 3) == 1, "request was not queued");
    sd.poll();
}

void done(PgaSdService& sd) {
    check((sd.response(4) & 3) == 2 && sd.response(5) == 0, "operation failed");
}

void error(PgaSdService& sd, std::uint8_t code) {
    if ((sd.response(4) & 3) != 3 || sd.response(5) != code)
        throw std::runtime_error("unexpected error (status " +
            std::to_string(sd.response(4) & 3) + ", code " +
            std::to_string(sd.response(5)) + ", expected " +
            std::to_string(code) + ")");
}

void ack(PgaSdService& sd) {
    submit(sd, 0);
    check((sd.response(4) & 0x83) == 0 && sd.response(5) == 0 && sd.response(6) == 0,
          "ACK did not clear terminal status");
}

std::vector<std::uint8_t> lba(std::uint32_t value) {
    return {static_cast<std::uint8_t>(value),
            static_cast<std::uint8_t>(value >> 8),
            static_cast<std::uint8_t>(value >> 16),
            static_cast<std::uint8_t>(value >> 24)};
}

void upload(PgaSdService& sd, const std::array<std::uint8_t, 512>& data) {
    run(sd, 24);
    done(sd);
    ack(sd);
    for (unsigned offset = 0; offset < data.size(); offset += 128) {
        std::vector<std::uint8_t> payload{
            static_cast<std::uint8_t>(offset), static_cast<std::uint8_t>(offset >> 8)};
        payload.insert(payload.end(), data.begin() + offset, data.begin() + offset + 128);
        run(sd, 25, payload);
        done(sd);
        ack(sd);
    }
}

void test() {
    PgaSdService sd(131072);
    run(sd, 16);
    done(sd);
    check(sd.response(6) == 0, "wrong capacity low byte");
    submit(sd, 1, {2, 0});
    check(sd.response(6) == 2 && sd.response(6) == 2, "cursor read changed");
    submit(sd, 3, {0});
    check(sd.response(6) == 4, "wrong capacity result length");
    submit(sd, 2);
    check(sd.response(6) == 0, "NEXT did not use the retained cursor");
    submit(sd, 1, {4, 0});
    check(sd.response(4) == 0x82 && sd.response(6) == 0, "invalid cursor changed result");
    submit(sd, 17);
    check(sd.response(4) == 0x82, "terminal request was not rejected");
    ack(sd);

    submit(sd, 17);
    submit(sd, 16);
    check(sd.response(4) == 0x81, "busy request was not rejected");
    sd.poll();
    check(sd.response(4) == 0x86, "claim did not preserve rejection and owner");
    ack(sd);
    check(sd.response(4) == 4, "RAW owner was lost after ACK");

    run(sd, 16);
    error(sd, 2);
    ack(sd);
    run(sd, 19, lba(131072));
    error(sd, 3);
    ack(sd);
    run(sd, 20, lba(1));
    error(sd, 4);
    ack(sd);
    run(sd, 25, {0, 0, 1});
    error(sd, 4);
    ack(sd);

    std::array<std::uint8_t, 512> bytes{};
    for (unsigned i = 0; i < bytes.size(); ++i)
        bytes[i] = static_cast<std::uint8_t>(i);
    upload(sd, bytes);
    run(sd, 25, {255, 1, 7, 8});
    error(sd, 3);
    ack(sd);
    run(sd, 20, lba(1));
    done(sd);
    submit(sd, 3, {3});
    check(sd.response(6) == 2, "wrong raw write count");
    ack(sd);
    run(sd, 20, lba(1));
    error(sd, 4);
    ack(sd);
    run(sd, 19, lba(1));
    done(sd);
    submit(sd, 3, {1});
    check(sd.response(6) == 2, "wrong raw read length");
    for (unsigned i : {0u, 27u, 127u, 128u, 255u, 256u, 511u}) {
        submit(sd, 1, {static_cast<std::uint8_t>(i), static_cast<std::uint8_t>(i >> 8)});
        check(sd.response(6) == bytes[i], "raw read data mismatch");
    }
    submit(sd, 2);
    check(sd.response(4) == 0x86 && sd.response(6) == bytes[511],
          "NEXT advanced past the end");
    ack(sd);

    upload(sd, bytes);
    submit(sd, 20, lba(2));
    check((sd.response(4) & 3) == 1, "write was not pending");
    sd.reset();
    run(sd, 17);
    done(sd);
    ack(sd);
    run(sd, 19, lba(2));
    done(sd);
    submit(sd, 1, {27, 0});
    check(sd.response(6) == 0, "reset did not cancel pending write");
    ack(sd);
    run(sd, 19, lba(1));
    done(sd);
    submit(sd, 1, {27, 0});
    check(sd.response(6) == 27, "reset discarded committed data");
    ack(sd);
    run(sd, 18);
    done(sd);
    ack(sd);
    check(sd.response(4) == 0, "release did not clear owner");
    run(sd, 16, std::vector<std::uint8_t>(131));
    error(sd, 1);
}

void testPackets() {
    PgaSdService sd(64);
    p65::PgaSdPacketDecoder decoder;
    decoder.begin();
    check(!decoder.receive(17, sd) && sd.response(4) == 0, "partial opcode acted");
    check(decoder.receive(0, sd) && !decoder.active() && sd.response(4) == 1,
          "empty packet was not submitted");
    sd.poll();
    done(sd);
    ack(sd);
    run(sd, 24);
    done(sd);
    ack(sd);

    decoder.begin();
    check(!decoder.receive(25, sd) && !decoder.receive(3, sd), "short header ended packet");
    check(!decoder.receive(0, sd) && !decoder.receive(0, sd), "partial payload acted");
    check(decoder.receive(27, sd), "literal ESC did not finish packet");
    sd.poll();
    done(sd);
    ack(sd);
    run(sd, 20, lba(0));
    error(sd, 4);
    ack(sd);

    decoder.begin();
    decoder.receive(16, sd);
    decoder.receive(255, sd);
    for (unsigned i = 0; i < 254; ++i)
        check(!decoder.receive(27, sd) && sd.response(4) == 4, "oversized packet ended early");
    check(decoder.receive(27, sd) && !decoder.active(), "oversized packet not consumed");
    sd.poll();
    error(sd, 1);
    ack(sd);

    decoder.begin();
    decoder.receive(19, sd);
    decoder.receive(4, sd);
    decoder.receive(0, sd);
    decoder.reset();
    check(!decoder.active() && sd.response(4) == 4, "partial packet reset submitted data");
}

void testImage() {
    p65::PgaSdImage image(3);
    std::array<std::uint8_t, 1024> data{};
    data[0] = 42;
    data[512] = 27;
    check(image.write(1, data), "valid multi-sector write failed");
    data.fill(0);
    check(image.read(1, data) && data[0] == 42 && data[512] == 27,
          "multi-sector data mismatch");
    check(!image.write(2, data) && !image.read(3, data), "out-of-range image access accepted");
    check(!image.read(0, std::span(data).first(511)), "partial sector access accepted");
}

void testFatVolume() {
    p65::PgaSdImage image(131072);
    p65::PgaFatVolume volume(image);
    check(volume.format() == 0, "FAT format failed");
    bool unsupported = false;
    check(volume.mount(unsupported) == 0 && !unsupported, "FAT mount failed");
    check(volume.open("/TEST.TXT", p65::PgaFatVolume::OpenMode::Create) == 0,
          "FAT create failed");
    const std::array<std::uint8_t, 4> data{27, 0, 65, 66};
    std::uint16_t count = 0;
    check(volume.write(data, count) == 0 && count == data.size(), "FAT write failed");
    check(volume.sync() == 0 && volume.close() == 0, "FAT close failed");
    check(volume.open("/TEST.TXT", p65::PgaFatVolume::OpenMode::Create) == 8,
          "FAT create overwrote an existing file");
    check(volume.open("/TEST.TXT", p65::PgaFatVolume::OpenMode::Read) == 0,
          "FAT reopen failed");
    std::array<std::uint8_t, 8> read{};
    bool eof = false;
    check(volume.read(read, count, eof) == 0 && count == 4 && eof &&
          std::equal(data.begin(), data.end(), read.begin()), "FAT readback failed");
    check(volume.close() == 0, "FAT read handle close failed");
    p65::PgaFatEntry item;
    check(volume.stat("/TEST.TXT", item) == 0 && item.name == "TEST.TXT" && item.size == 4,
          "FAT stat failed");
    check(volume.openDirectory("/") == 0, "FAT directory open failed");
    bool end = false;
    check(volume.nextDirectory(item, end) == 0 && !end && item.name == "TEST.TXT",
          "FAT directory entry failed");
    check(volume.nextDirectory(item, end) == 0 && end, "FAT directory did not end");
    check(volume.closeDirectory() == 0 && volume.unmount() == 0, "FAT unmount failed");
    std::array<std::uint8_t, 512> boot{};
    check(image.read(0, boot) && boot[510] == 0x55 && boot[511] == 0xaa,
          "FAT did not update shared sector image");
}

void testFileCommands() {
    PgaSdService sd(131072);
    {
        p65::PgaFatVolume volume(sd.image());
        check(volume.format() == 0, "SD test format failed");
    }
    const std::vector<std::uint8_t> path{'/', 'D', 'E', 'M', 'O', '.', 'T', 'X', 'T'};
    run(sd, 32); done(sd); ack(sd);
    check(sd.response(4) == 8, "mount did not take FILE ownership");
    run(sd, 19, lba(0)); error(sd, 2); ack(sd);
    run(sd, 35, {'/', '.', '.', '/', 'X'}); error(sd, 5); ack(sd);
    run(sd, 35, path); done(sd); ack(sd);
    run(sd, 38, {3, 0}); error(sd, 4); ack(sd);
    run(sd, 24); done(sd); ack(sd);
    run(sd, 25, {0, 0, 65, 27, 66}); done(sd); ack(sd);
    run(sd, 38, {4, 0}); error(sd, 4); ack(sd);
    run(sd, 38, {3, 0}); done(sd); ack(sd);
    run(sd, 40); done(sd); ack(sd);
    run(sd, 41); done(sd); ack(sd);
    run(sd, 35, path); error(sd, 8);
    submit(sd, 3, {5}); check(sd.response(6) == 8, "CREATE lost FR_EXIST"); ack(sd);
    run(sd, 33); done(sd); ack(sd);
    run(sd, 32); done(sd); ack(sd);
    run(sd, 34, path); done(sd); ack(sd);
    run(sd, 37, {4, 0}); done(sd);
    submit(sd, 3, {4}); check(sd.response(6) == 1, "EOF flag missing");
    submit(sd, 1, {1, 0}); check(sd.response(6) == 27, "file readback mismatch");
    ack(sd);
    run(sd, 41); done(sd); ack(sd);
    run(sd, 43, {'/'}); done(sd); ack(sd);
    run(sd, 44); done(sd);
    submit(sd, 1, {5, 0}); check(sd.response(6) == 'D', "directory record missing name");
    ack(sd);
    run(sd, 44); done(sd);
    submit(sd, 3, {4}); check(sd.response(6) == 2, "directory end flag missing");
    ack(sd);
    run(sd, 45); done(sd); ack(sd);
    run(sd, 36, path); done(sd); ack(sd);
    run(sd, 39, lba(0)); error(sd, 3); ack(sd);
    run(sd, 24); done(sd); ack(sd);
    run(sd, 25, {0, 0, 67}); done(sd); ack(sd);
    run(sd, 38, {1, 0}); done(sd); ack(sd);
    run(sd, 41); done(sd); ack(sd);
    run(sd, 33); done(sd); ack(sd);
    run(sd, 17); done(sd); ack(sd);
    run(sd, 19, lba(0)); done(sd);
    submit(sd, 1, {254, 1}); check(sd.response(6) == 0x55, "RAW view lacks FAT signature");
    submit(sd, 2); check(sd.response(6) == 0xaa, "RAW view lacks FAT signature tail");
    ack(sd);
    run(sd, 18); done(sd); ack(sd);
    run(sd, 32); done(sd); ack(sd);
    run(sd, 34, path); done(sd); ack(sd);
    run(sd, 37, {4, 0}); done(sd);
    submit(sd, 1, {3, 0}); check(sd.response(6) == 67, "append did not survive remount");
    ack(sd);
    run(sd, 41); done(sd); ack(sd);
    run(sd, 46, path); done(sd); ack(sd);
    run(sd, 34, path); error(sd, 8);
    submit(sd, 3, {5}); check(sd.response(6) == 4, "REMOVE left the file present"); ack(sd);
    sd.reset();
    check(sd.response(4) == 0, "reset did not release FILE ownership");
}

void testIndependentFatVolumes() {
    PgaSdService first(131072), second(131072);
    {
        p65::PgaFatVolume a(first.image()), b(second.image());
        check(a.format() == 0 && b.format() == 0, "independent format failed");
    }
    const std::vector<std::uint8_t> path{'/', 'O', 'N', 'E', '.', 'T', 'X', 'T'};
    run(first, 32); done(first); ack(first);
    run(second, 32); done(second); ack(second);
    run(first, 35, path); done(first); ack(first);
    run(first, 41); done(first); ack(first);
    run(second, 34, path); error(second, 8);
    submit(second, 3, {5}); check(second.response(6) == 4, "volumes share data");
    ack(second);
    run(first, 33); done(first); ack(first);
    run(second, 33); done(second); ack(second);
}

void testUnsupportedMedia() {
    PgaSdService blank(131072);
    run(blank, 32); error(blank, 8);
    submit(blank, 3, {5}); check(blank.response(6) == 13, "blank image lost FR_NO_FILESYSTEM");
    ack(blank);
    check(blank.response(4) == 0, "failed mount acquired ownership");

    PgaSdService small(2880);
    {
        p65::PgaFatVolume volume(small.image());
        check(volume.format() == 0, "FAT12 format failed");
    }

    run(small, 32); error(small, 9); ack(small);
    check(small.response(4) == 0, "FAT12 mount acquired ownership");
}

void testFat32() {
    PgaSdService sd(131072);
    {
        p65::PgaFatVolume volume(sd.image());
        check(volume.format(true) == 0, "FAT32 format failed");
    }
    run(sd, 32); done(sd); ack(sd);
    run(sd, 35, {'/', 'A', '.', 'T', 'X', 'T'}); done(sd); ack(sd);
    run(sd, 41); done(sd); ack(sd);
    run(sd, 33); done(sd); ack(sd);
}

void testBoardRegisters() {
    p65::Board board(p65::BoardRevision::V11_2_1);
    check(board.assignPicoVgaSlot(15), "could not assign PicoVGA");
    check(board.peek(0xc0ff) == 0xa6, "PGA graphics API must work without SD");
    board.picoVga().enablePgaSd(131072);
    check(board.read(0xc0ff) == 0xa6, "PGA API ID missing");
    // Writes are queued and reads cached; a fence publishes both.
    const auto fence = [&] {
        board.write(0xc0ff, 0xf0);
        board.write(0xc0ff, 0xf2);
        board.write(0xc0f1, 0);
    };
    board.write(0xc0fe, 4); fence();
    check(board.read(0xc0fe) == 0, "SD not initially idle");
    for (auto byte : {27, 10, 17, 0}) board.write(0xc0f0, byte);
    fence();
    check(board.read(0xc0fe) == 1, "SD did not expose BUSY before poll");
    board.tick(1);
    fence();
    check(board.read(0xc0fe) == 6, "SD claim did not finish");
    for (auto byte : {27, 10, 3, 1, 0}) board.write(0xc0f0, byte);
    board.write(0xc0fe, 6); fence();
    check(board.read(0xc0fe) == 4, "SD metadata not readable");
    for (auto byte : {27, 10, 0, 0}) board.write(0xc0f0, byte);
    board.write(0xc0fe, 4); fence();
    check(board.peek(0xc0fe) == 4, "SD ACK lost RAW owner");
    board.resetVideo();
    check(board.read(0xc0ff) == 0xa6 && board.read(0xc0fe) == 255,
          "video reset lost PGA configuration");
    board.write(0xc0fe, 4); fence();
    check(board.read(0xc0fe) == 0, "video reset did not release SD owner");
}

void testMachineConfiguration() {
    p65::Machine machine(p65::BoardRevision::V11_2_1);
    try {
        machine.enableVolatilePgaSd();
        throw std::runtime_error("SD enabled without a selected PicoVGA slot");
    } catch (const std::invalid_argument&) {
    }
    machine.configureBoard(p65::BoardRevision::V11_2_1, 15);
    machine.enableVolatilePgaSd();
    check(machine.peek(0xc0ff) == 0xa6, "machine does not expose PGA ID");
    try {
        machine.enableVolatilePgaSd();
        throw std::runtime_error("existing volatile SD card was replaced");
    } catch (const std::logic_error&) {
    }
    try {
        machine.configureBoard(p65::BoardRevision::V11_2_1, 15);
        throw std::runtime_error("machine reconfiguration discarded SD card");
    } catch (const std::logic_error&) {
    }
}
}

int main() {
    try {
        test();
        testPackets();
        testImage();
        testFatVolume();
        testFileCommands();
        testIndependentFatVolumes();
        testUnsupportedMedia();
        testFat32();
        testBoardRegisters();
        testMachineConfiguration();
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
