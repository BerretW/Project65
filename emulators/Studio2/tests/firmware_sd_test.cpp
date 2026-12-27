#include "p65/pga_sd_service.hpp"
#include "p65/w65c02.hpp"
#include "pga_fat_volume.hpp"
#include "ff.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <deque>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <iterator>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
void check(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

class PicoTestDevice {
public:
    p65::PgaSdService sd{131072};
    std::uint8_t bank = 0;
    std::uint8_t sdOp = 0, sdLength = 0;
    std::uint8_t apiId = 0xa6; // 0xA5 models firmware without the ordering fence
    unsigned state = 0;
    std::vector<std::uint8_t> sdPayload;
    bool failNextMount = false, loseOwnerOnRead = false;
    bool holdMountBusy = false;

    void put(std::uint8_t value) {
        switch (state) {
        case 0: if (value == 27) state = 1; break;
        case 1: state = value == 10 ? 5 : 0; break;
        case 5: sdOp = value; state = 6; break;
        case 6:
            sdLength = value;
            sdPayload.clear();
            if (sdLength == 0) {
                if (sdOp == 32 && failNextMount) {
                    sdPayload.push_back(1);
                    failNextMount = false;
                }
                sd.submit(sdOp, sdPayload);
                state = 0;
            }
            else state = 7;
            break;
        case 7:
            sdPayload.push_back(value);
            if (sdPayload.size() == sdLength) {
                if (sdOp == 37 && loseOwnerOnRead) {
                    sd.reset();
                    loseOwnerOnRead = false;
                }
                if (sdOp == 37 && sdPayload.size() == 2 &&
                    sdPayload[1] == 0 && sdPayload[0] > 31)
                    sdPayload[0] = 31;
                sd.submit(sdOp, sdPayload);
                state = 0;
            }
            break;
        }
    }

    std::uint8_t read(std::uint16_t offset) {
        if (offset == 15) return apiId;
        if (offset == 14) {
            if (bank >= 4 && bank <= 6) {
                if (!(bank == 4 && holdMountBusy && (sd.response(4) & 3) == 1))
                    sd.poll();
                return sd.response(bank);
            }
            return 255;
        }
        return 0x80;
    }

    void write(std::uint16_t offset, std::uint8_t value) {
        if (offset == 0) put(value);
        else if (offset == 14) bank = value;
        else if (offset == 15 && (apiId == 0xa6 || apiId >= 0xf0) && value >= 0xf0 && value <= 0xf2)
            apiId = value == 0xf2 ? 0xa6 : value;
    }
};

void addFile(p65::PgaFatVolume& volume, const char* path,
             const std::vector<std::uint8_t>& data) {
    check(volume.open(path, p65::PgaFatVolume::OpenMode::Create) == 0, "create failed");
    std::uint16_t count = 0;
    check(volume.write(data, count) == 0 && count == data.size(), "write failed");
    check(volume.close() == 0, "close failed");
}

class TestBus : public p65::CpuBus {
public:
    std::array<std::uint8_t, 65536> memory{};
    std::deque<std::uint8_t> input;
    std::string output;
    PicoTestDevice pico;

    std::uint8_t read(std::uint16_t address) override {
        if (address == 0xc001) return static_cast<std::uint8_t>(0x10 | (input.empty() ? 0 : 8));
        if (address == 0xc000) {
            if (input.empty()) return 0;
            const auto value = input.front();
            input.pop_front();
            return value;
        }
        if (address >= 0xc0f0 && address <= 0xc0ff) return pico.read(address - 0xc0f0);
        return memory[address];
    }

    void write(std::uint16_t address, std::uint8_t value) override {
        if (address == 0xc000) output.push_back(static_cast<char>(value));
        else if (address >= 0xc0f0 && address <= 0xc0ff) pico.write(address - 0xc0f0, value);
        else if (address < 0xc100) memory[address] = value;
    }
};

std::string run(TestBus& bus, p65::W65C02& cpu, std::string input, std::uint64_t limit) {
    bus.input.insert(bus.input.end(), input.begin(), input.end());
    bus.output.clear();
    for (std::uint64_t i = 0; i < limit; ++i) {
        cpu.step(bus);
        if ((i & 4095) != 0) continue;
        if (bus.output.ends_with("\r\n> ")) return bus.output;
    }
    throw std::runtime_error("firmware timed out: " + bus.output);
}

std::string runBasic(TestBus& bus, p65::W65C02& cpu, std::string input, std::uint64_t limit) {
    bus.input.insert(bus.input.end(), input.begin(), input.end());
    bus.output.clear();
    for (std::uint64_t i = 0; i < limit; ++i) {
        cpu.step(bus);
        if ((i & 4095) == 0 && bus.output.ends_with("\r\nBASIC> ")) return bus.output;
    }
    throw std::runtime_error("BASIC firmware timed out: " + bus.output);
}

void testPublicApi(TestBus& bus, p65::W65C02& cpu) {
    // Open, reject a second open, read the first block, close, reject double close.
    const std::vector<std::uint8_t> program{
        0xa9,0x00,0x85,0x42,0xa9,0x31,0x85,0x43,
        0xa9,0x22,0xa2,0x09,0x20,0x72,0xff,0x08,0x68,0x8d,0x00,0x32,
        0xa9,0x22,0xa2,0x09,0x20,0x72,0xff,0x08,0x68,0x8d,0x01,0x32,
        0xa9,0x00,0x20,0x75,0xff,0x08,0x68,0x8d,0x02,0x32,0x8e,0x03,0x32,
        0xa0,0x00,0xb1,0x42,0x8d,0x04,0x32,
        0xa9,0x01,0x20,0x75,0xff,0x08,0x68,0x8d,0x05,0x32,
        0xa9,0x01,0x20,0x75,0xff,0x08,0x68,0x8d,0x06,0x32,0x60};
    std::copy(program.begin(), program.end(), bus.memory.begin() + 0x3000);
    std::copy_n("/TEST.BAS", 9, bus.memory.begin() + 0x3100);
    std::ostringstream commands;
    commands << "SAVE APITEST 3000 " << std::uppercase << std::hex
             << std::setw(4) << std::setfill('0') << program.size() << "\rRUN APITEST\r";
    auto output = run(bus, cpu, commands.str(), 5000000);
    check(output.find("Done.") != std::string::npos, "API test program did not return");
    if ((bus.memory[0x3200] & 1) || !(bus.memory[0x3201] & 1) ||
        (bus.memory[0x3202] & 1) || bus.memory[0x3203] != 128 ||
        bus.memory[0x3204] != '1' || (bus.memory[0x3205] & 1) ||
        !(bus.memory[0x3206] & 1)) {
        for (auto i = 0x3200; i <= 0x3206; ++i)
            std::cerr << int(bus.memory[i]) << ' ';
        throw std::runtime_error("public SD API result incorrect");
    }
}
}

int main(int argc, char** argv) {
    try {
        check(argc == 2, "expected ROM path");
        std::ifstream file(argv[1], std::ios::binary);
        check(bool(file), "cannot open ROM");
        std::vector<std::uint8_t> rom{std::istreambuf_iterator<char>(file), {}};
        TestBus bus;
        auto& pico = bus.pico;
        std::string basic;
        {
            p65::PgaFatVolume volume(pico.sd.image());
            check(volume.format() == 0, "format failed");
            bool unsupported = false;
            check(volume.mount(unsupported) == 0 && !unsupported, "mount failed");
            check(f_mkdir("0:/GAMES") == FR_OK, "directory creation failed");
            basic = "10 PRINT 123\r\n";
            for (int i = 20; i < 120; i += 10)
                basic += std::to_string(i) + " REM THIS LINE CROSSES AN SD BLOCK\r\n";
            basic += "120 END";
            addFile(volume, "/TEST.BAS", {basic.begin(), basic.end()});
            addFile(volume, "/GAMES/TEST.BAS", {basic.begin(), basic.end()});
            const std::string badBasic = "10 " + std::string(80, 'A') + "\r\n";
            addFile(volume, "/BAD.BAS", {badBasic.begin(), badBasic.end()});
            check(volume.unmount() == 0, "unmount failed");
        }
        check(rom.size() == 16384, "invalid ROM size");
        std::copy(rom.begin(), rom.end(), bus.memory.begin() + 0xc000);
        p65::W65C02 cpu;
        cpu.reset(bus);
        check(run(bus, cpu, "", 2000000).find("AppartusOS") != std::string::npos, "boot failed");
        auto out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("F TEST.BAS") != std::string::npos, "directory missing file");
        check(out.find("D GAMES") != std::string::npos, "directory missing subdirectory");
        out = run(bus, cpu, "SDDIR /GAMES\r", 5000000);
        check(out.find("F TEST.BAS") != std::string::npos, "subdirectory listing failed");
        testPublicApi(bus, cpu);
        pico.apiId = 0xa6;
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("F TEST.BAS") != std::string::npos, "A6 directory listing failed");
        out = run(bus, cpu, "SDRUN /GAMES/TEST.BAS\rBYE\r", 20000000);
        check(out.find("\r\n123\r\nReady.") != std::string::npos, "A6 BASIC run failed");
        pico.apiId = 0xa7;
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("?SD ERROR") != std::string::npos &&
              (pico.sd.response(4) & 0x0f) == 0, "unsupported API accepted");
        pico.apiId = 0xa5; // no ordering fence: SD must fail closed
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("?SD ERROR") != std::string::npos &&
              (pico.sd.response(4) & 0x0f) == 0, "unfenced firmware accepted");
        pico.apiId = 0xa6;
        auto basicOut = runBasic(bus, cpu, "BASIC\r", 2000000);
        check(basicOut.find("P65 BASIC") != std::string::npos, "BASIC entry failed");
        basicOut = runBasic(bus, cpu, "SDLOAD /TEST.BAS\r", 20000000);
        check(basicOut.find("Loaded from SD.") != std::string::npos, "BASIC SDLOAD failed");
        basicOut = runBasic(bus, cpu, "LIST\r", 2000000);
        check(basicOut.find("10 PRINT 123") != std::string::npos, "SDLOAD did not populate editor");
        basicOut = runBasic(bus, cpu, "SDSAVE /SAVED.BAS\r", 30000000);
        if (basicOut.find("Saved to SD.") == std::string::npos) {
            throw std::runtime_error("BASIC SDSAVE create failed: " + basicOut);
        }
        basicOut = runBasic(bus, cpu, "10 PRINT 456\rSDSAVE /SAVED.BAS\rY\r", 30000000);
        check(basicOut.find("File exists. Replace?") != std::string::npos &&
              basicOut.find("Saved to SD.") != std::string::npos,
              ("BASIC SDSAVE replace failed: " + basicOut).c_str());
        basicOut = runBasic(bus, cpu, "10 PRINT 789\rSDSAVE /SAVED.BAS\rN\r", 30000000);
        check(basicOut.find("Cancelled.") != std::string::npos, "BASIC SDSAVE cancel failed");
        run(bus, cpu, "BYE\r", 2000000);
        basicOut = runBasic(bus, cpu, "SDLOAD /GAMES/TEST.BAS\r", 20000000);
        check(basicOut.find("Loaded from SD.") != std::string::npos, "shell SDLOAD failed");
        run(bus, cpu, "BYE\rSDSAVE /SAVED.BAS\rY\r", 30000000);
        {
            p65::PgaFatVolume volume(pico.sd.image());
            bool unsupported = false;
            check(volume.mount(unsupported) == 0 && !unsupported, "saved file remount failed");
            check(volume.open("/SAVED.BAS", p65::PgaFatVolume::OpenMode::Read) == 0,
                  "saved file missing");
            std::array<std::uint8_t, 128> buffer{};
            std::string saved;
            std::uint16_t count = 0;
            bool eof = false;
            do {
                check(volume.read(buffer, count, eof) == 0, "saved file read failed");
                saved.append(reinterpret_cast<const char*>(buffer.data()), count);
            } while (!eof);
            check(volume.close() == 0 && volume.unmount() == 0, "saved file close failed");
            if (saved != basic + "\r\n") {
                std::size_t mismatch = 0;
                const auto expected = basic + "\r\n";
                while (mismatch < saved.size() && mismatch < expected.size() &&
                       saved[mismatch] == expected[mismatch])
                    ++mismatch;
                throw std::runtime_error("saved BASIC listing differs at byte " +
                    std::to_string(mismatch) + " (saved " + std::to_string(saved.size()) +
                    ", expected " + std::to_string(expected.size()) + ")");
            }
        }
        pico.sd.submit(17, {});
        pico.sd.poll();
        pico.sd.submit(0, {});
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("?SD ERROR") != std::string::npos &&
              (pico.sd.response(4) & 0x0f) == 4, "foreign RAW owner disturbed");
        pico.sd.submit(18, {});
        pico.sd.poll();
        pico.sd.submit(0, {});
        pico.failNextMount = true;
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("?SD ERROR") != std::string::npos, "mount failure not reported");
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("F TEST.BAS") != std::string::npos, "failed mount blocked subsequent use");
        pico.loseOwnerOnRead = true;
        out = run(bus, cpu, "SDRUN /TEST.BAS\r", 10000000);
        check(out.find("?SD ERROR") != std::string::npos, "lost ownership not reported");
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("F TEST.BAS") != std::string::npos, "lost ownership blocked subsequent use");
        pico.holdMountBusy = true;
        out = run(bus, cpu, "SDDIR /\r", 500000000);
        check(out.find("?SD ERROR") != std::string::npos &&
              (pico.sd.response(4) & 3) == 1, "mount timeout failed");
        pico.holdMountBusy = false;
        const std::array<std::uint8_t, 6> closeProgram{0xa9, 0x01, 0x20, 0x75, 0xff, 0x60};
        std::copy(closeProgram.begin(), closeProgram.end(), bus.memory.begin() + 0x3000);
        run(bus, cpu, "SAVE RECOVER 3000 0006\rRUN RECOVER\r", 5000000);
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("F TEST.BAS") != std::string::npos, "timed-out mount not recoverable");
        out = run(bus, cpu, "SDRUN /MISSING.BAS\r", 5000000);
        check(out.find("?SD ERROR") != std::string::npos, "missing file not reported");
        out = run(bus, cpu, "SDRUN /BAD.BAS\r", 20000000);
        check(out.find("?SD ERROR") != std::string::npos, "long BASIC line accepted");
        out = run(bus, cpu, "SDDIR /\r", 5000000);
        check(out.find("F TEST.BAS") != std::string::npos, "failed load left SD busy");
        out = run(bus, cpu, "SDRUN /GAMES/TEST.BAS\rBYE\r", 20000000);
        check(out.find("\r\n123\r\nReady.") != std::string::npos, "BASIC run failed");
        std::cout << "SD firmware checks passed\n";
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
