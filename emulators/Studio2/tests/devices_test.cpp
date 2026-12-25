#include "p65/board.hpp"
#include "p65/machine.hpp"
#include "lua_runtime.hpp"

#include <array>
#include <fstream>
#include <iterator>
#include <iostream>
#include <stdexcept>
#include <vector>
#include <stdexcept>

int main(int argc, char** argv) {
    if (argc != 3) {
        std::cerr << "Expected the AppartusOS and Minimal ROM paths.\n";
        return 6;
    }
    for (const char* firmwarePath : {argv[1], argv[2]}) {
        std::ifstream firmware(firmwarePath, std::ios::binary);
        if (!firmware) {
            std::cerr << "Could not read firmware: " << firmwarePath << '\n';
            return 6;
        }
        std::vector<std::uint8_t> rom(
            (std::istreambuf_iterator<char>(firmware)),
            std::istreambuf_iterator<char>());
        try {
            p65::Machine machine(p65::BoardRevision::V11_2_1);
            machine.loadRom(rom);
            machine.reset();
            for (std::uint32_t i = 0; i < 100000 && !machine.registers().halted; ++i)
                machine.step();
        } catch (const std::exception& error) {
            std::cout << "Firmware boot check failed for " << firmwarePath
                      << ": " << error.what() << '\n';
            return 7;
        }
    }
    std::cout << "phase=construct\n" << std::flush;
    try {
        p65::Board v10(p65::BoardRevision::V10_2_1);
        p65::Board v11(p65::BoardRevision::V11_1_1);
        v11.acia().write(3, 0x0f);
        v11.acia().write(2, 0x02);
        v11.acia().rx.push_back(0x5a);
        if (v11.tick(100).irq || !(v11.acia().peek(1) & 0x08))
            return 26;
        v11.acia().write(2, 0);
        if (!v11.tick(0).irq || !(v11.acia().peek(1) & 0x80))
            return 27;
        if (v11.acia().read(0) != 0x5a || v11.tick(0).irq)
            return 28;
        std::uint8_t expansionValue = 0;
        p65::MappedIoDevice expansion;
        expansion.instanceId = "lua.v10";
        expansion.baseAddress = 0xcd00;
        expansion.size = 1;
        expansion.read = [&expansionValue](std::uint16_t,
                                            std::uint8_t& value,
                                            std::string&) {
            value = expansionValue;
            return true;
        };
        expansion.write = [&expansionValue](std::uint16_t, std::uint8_t value,
                                             std::string&) {
            expansionValue = value;
            return true;
        };
        if (!v10.mapIoDevice(expansion))
            return 17;
        v10.write(0xcd00, 0x5a);
        if (v10.read(0xcd00) != 0x5a)
            return 18;
        expansion.baseAddress = 0xcf00;
        if (v10.mapIoDevice(expansion))
            return 19;

        p65::Machine mapped(p65::BoardRevision::V11_1_1);
        mapped.configureBoard(p65::BoardRevision::V11_1_1, 15);
        std::uint8_t peripheralValue = 0;
        bool peripheralReset = false;
        p65::MappedIoDevice peripheral;
        peripheral.instanceId = "lua.test";
        peripheral.baseAddress = 0xc030;
        peripheral.size = 1;
        peripheral.read = [&peripheralValue](std::uint16_t offset,
                                              std::uint8_t& value,
                                              std::string&) {
            if (offset != 0) return false;
            value = peripheralValue;
            return true;
        };
        peripheral.write = [&peripheralValue](std::uint16_t offset,
                                               std::uint8_t value,
                                               std::string&) {
            if (offset != 0) return false;
            peripheralValue = value;
            return true;
        };
        peripheral.peek = [&peripheralValue](
                              std::uint16_t offset,
                              std::optional<std::uint8_t>& value,
                              std::string&) {
            if (offset != 0) return false;
            value = peripheralValue;
            return true;
        };
        peripheral.reset = [&peripheralReset](std::string&) {
            peripheralReset = true;
            return true;
        };
        if (!mapped.mapIoDevice(peripheral) ||
            mapped.mapIoDevice(peripheral) ||
            mapped.configureIoDeviceMap({0, 1, 2, 3}))
            return 8;
        p65::Board reservedSlot(p65::BoardRevision::V11_1_1);
        if (!reservedSlot.assignPicoVgaSlot(3) ||
            reservedSlot.mapIoDevice(peripheral))
            return 25;
        mapped.configureBoard(p65::BoardRevision::V11_1_1, 15);
        if (mapped.peek(0xc030) != std::optional<std::uint8_t>{0})
            return 24;
        const std::array<std::uint8_t, 8> mappedProgram{
            0xa9, 0x42, 0x8d, 0x30, 0xc0, 0xad, 0x30, 0xc0
        };
        if (!mapped.loadRam(0x0200, mappedProgram) ||
            !mapped.setPc(0x0200))
            return 9;
        mapped.step();
        mapped.step();
        mapped.step();
        if (mapped.registers().a != 0x42 ||
            mapped.peek(0xc030) != std::optional<std::uint8_t>{0x42})
            return 10;
        p65::MappedIoDevice failingPeripheral;
        failingPeripheral.instanceId = "lua.failure";
        failingPeripheral.baseAddress = 0xc040;
        failingPeripheral.size = 1;
        failingPeripheral.read = [](std::uint16_t, std::uint8_t&, std::string& error) {
            error = "test callback failure";
            return false;
        };
        if (!mapped.mapIoDevice(failingPeripheral))
            return 14;
        const std::array<std::uint8_t, 3> failingProgram{0xad, 0x40, 0xc0};
        if (!mapped.loadRam(0x0300, failingProgram) || !mapped.setPc(0x0300))
            return 15;
        mapped.step();
        const auto deviceError = mapped.takeIoDeviceError();
        if (!deviceError || deviceError->find("test callback failure") == std::string::npos)
            return 16;
        studio2::LuaRuntime luaPeripheral;
        const auto luaLoad = luaPeripheral.load(
            "local value = 0\n"
            "local device = {}\n"
            "function device.reset() value = 0 end\n"
            "function device.read(offset) return value end\n"
            "function device.peek(offset) return value end\n"
            "function device.write(offset, newValue) value = newValue end\n"
            "return device\n");
        if (!luaLoad.ok)
            return 20;
        p65::MappedIoDevice luaDevice;
        luaDevice.instanceId = "lua.script";
        luaDevice.baseAddress = 0xc050;
        luaDevice.size = 1;
        luaDevice.read = [&luaPeripheral](std::uint16_t offset,
                                          std::uint8_t& value,
                                          std::string& error) {
            const auto result = luaPeripheral.callRead(offset, value);
            error = result.error;
            return result.ok;
        };
        luaDevice.write = [&luaPeripheral](std::uint16_t offset,
                                            std::uint8_t value,
                                            std::string& error) {
            const auto result = luaPeripheral.callWrite(offset, value);
            error = result.error;
            return result.ok;
        };
        luaDevice.peek = [&luaPeripheral](
                             std::uint16_t offset,
                             std::optional<std::uint8_t>& value,
                             std::string& error) {
            const auto result = luaPeripheral.callPeek(offset, value);
            error = result.error;
            return result.ok;
        };
        luaDevice.reset = [&luaPeripheral](std::string& error) {
            const auto result = luaPeripheral.callReset();
            error = result.error;
            return result.ok;
        };
        if (!mapped.mapIoDevice(luaDevice))
            return 21;
        const std::array<std::uint8_t, 8> luaProgram{
            0xa9, 0xa6, 0x8d, 0x50, 0xc0, 0xad, 0x50, 0xc0
        };
        if (!mapped.loadRam(0x0400, luaProgram) || !mapped.setPc(0x0400))
            return 22;
        mapped.step();
        mapped.step();
        mapped.step();
        if (mapped.registers().a != 0xa6 ||
            mapped.peek(0xc050) != std::optional<std::uint8_t>{0xa6})
            return 23;
        mapped.reset();
        if (!peripheralReset ||
            mapped.peek(0xc050) != std::optional<std::uint8_t>{0})
            return 11;
        try {
            mapped.configureBoard(p65::BoardRevision::V10_2_1);
            return 12;
        } catch (const std::invalid_argument&) {
        }
        if (mapped.boardRevision() != p65::BoardRevision::V11_1_1 ||
            !mapped.unmapIoDevice("lua.test") ||
            mapped.unmapIoDevice("lua.test") ||
            !mapped.unmapIoDevice("lua.failure") ||
            !mapped.unmapIoDevice("lua.script"))
            return 13;

        std::cout << "phase=rom\n" << std::flush;
        if (!v10.loadRom(std::span<const std::uint8_t>(
                std::array<std::uint8_t, 8192>{}.data(), 8192)))
            return 1;
        if (!v11.loadRom(std::span<const std::uint8_t>(
                std::array<std::uint8_t, 16384>{}.data(), 16384)))
            return 2;

        v10.setIrqLine(0, true);
        v11.setIrqLine(1, true);
        std::cout << "phase=irq\n" << std::flush;

        v10.acia().write(0, 0);
        v11.via1().write(3, 0xff);
        std::cout << "phase=via\n" << std::flush;
        if (v11.via1().ddra != 0xff)
            return 4;

        v11.picoVga().write(0, 'A');
        v10.picoVga().write(0, 'B');

        p65::Board exramBoard(p65::BoardRevision::V11_1_1);
        if (!exramBoard.enableExram() || exramBoard.exram().size() != p65::Board::exramSize)
            return 29;
        exramBoard.write(0x8000, 0x10);
        if (exramBoard.peek(0x8000) != std::optional<std::uint8_t>{0x10})
            return 30;
        for (std::uint8_t bank = 0; bank < p65::Board::exramBankCount; ++bank) {
            exramBoard.write(static_cast<std::uint16_t>(0xc080 + bank), 0xff);
            if (exramBoard.exramBank() != bank)
                return 31;
            exramBoard.write(0x8000, bank);
        }
        exramBoard.write(0xc09f, 0);
        if (exramBoard.exramBank() != 31 || exramBoard.read(0x8000) != 31)
            return 32;
        exramBoard.resetExramBank();
        if (exramBoard.exramBank() != 0 ||
            exramBoard.read(0x8000) != 0)
            return 33;

        p65::Board board112(p65::BoardRevision::V11_2_1);
        board112.setJoystickInput(0x44);
        board112.setSevenSegment(0xf9);
        if (board112.peek(0xc030) != std::optional<std::uint8_t>{0x44} ||
            board112.sevenSegment() != 0xf9)
            return 34;
        board112.write(0xc041, 0x80);
        if (board112.sevenSegment() != 0x80)
            return 35;

        std::cout << "Studio2 native Project65 device tests passed\n";
        return 0;
    } catch (const std::exception& error) {
        std::cout << "phase=exception error=" << error.what() << '\n';
        return 5;
    }
}
