#pragma once

#include "studio2/signal_net.hpp"
#include "studio2/system_bus.hpp"
#include "lua_runtime.hpp"
#include <cstdint>
#include <string>

namespace studio2 {

class LuaTestBench {
public:
    explicit LuaTestBench(LuaRuntime& runtime);
    LuaResult writeRegister(std::uint32_t offset, std::uint8_t value);
    LuaResult readRegister(std::uint32_t offset, std::uint8_t& value);
    LuaResult reset();

private:
    LuaRuntime& runtime_;
};

}
