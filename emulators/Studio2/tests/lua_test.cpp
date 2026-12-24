#include "lua_runtime.hpp"
#include "device_manager.hpp"

#include <iostream>
#include <string>

int main() {
    studio2::DeviceManager manager;
    studio2::DevicePackageInfo package;
    package.id = "p65.joystick";
    package.runtime = "lua";
    std::string error;
    const char* script =
        "local value=0\n"
        "local device={}\n"
        "function device.reset() value=0 end\n"
        "function device.read(offset) return value end\n"
        "function device.write(offset, valueArg) value=valueArg end\n"
        "return device\n";
    if (!manager.addLuaInstance("joy1", package, script, error))
        return 6;
    if (manager.reloadLuaInstance("joy1", "function", error) ||
        manager.findLuaRuntime("joy1") == nullptr)
        return 7;
    if (!manager.reloadLuaInstance("joy1", script, error))
        return 8;
    if (!manager.removeInstance("joy1"))
        return 9;

    studio2::LuaRuntime runtime;
    const auto syntax = runtime.load("local device = {}\nfunction device");
    if (syntax.ok)
        return 1;

    studio2::LuaRuntime joystick;
    joystick.setInstructionLimit(10000);
    const auto loaded = joystick.load(
        "local buttons = 0\n"
        "local device = {}\n"
        "function device.reset() buttons = 0 end\n"
        "function device.read(offset) return buttons end\n"
        "function device.write(offset, value) buttons = value end\n"
        "return device\n");
    if (!loaded.ok)
        return 2;

    if (!joystick.callReset().ok)
        return 3;
    if (!joystick.callWrite(0, 0x10).ok)
        return 4;
    std::uint8_t value = 0;
    if (!joystick.callRead(0, value).ok || value != 0x10)
        return 5;

    studio2::LuaRuntime mappedRuntime;
    const auto mappedLoad = mappedRuntime.load(
        "local device = {}\n"
        "function device.read(offset) return offset == 0 and 254 or 256 end\n"
        "function device.peek(offset) return offset == 0 and 253 or nil end\n"
        "return device\n");
    if (!mappedLoad.ok)
        return 11;
    if (!mappedRuntime.callRead(0, value).ok || value != 254)
        return 12;
    if (mappedRuntime.callRead(1, value).ok)
        return 13;
    std::optional<std::uint8_t> peeked;
    if (!mappedRuntime.callPeek(0, peeked).ok ||
        peeked != std::optional<std::uint8_t>{253})
        return 14;
    if (!mappedRuntime.callPeek(1, peeked).ok || peeked)
        return 15;
    if (mappedRuntime.callRead(1, value).ok)
        return 16;

    studio2::LuaRuntime bounded;
    bounded.setMemoryLimit(1024 * 1024);
    const auto exhausted = bounded.load(
        "local payload = string.rep('x', 2 * 1024 * 1024)\n"
        "return {}\n");
    if (exhausted.ok || bounded.memoryUsed() > bounded.memoryLimit())
        return 10;

    std::cout << "Studio2 isolated Lua device tests passed\n";
    return 0;
}
