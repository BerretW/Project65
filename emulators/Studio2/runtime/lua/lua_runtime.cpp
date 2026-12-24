#include "lua_runtime.hpp"

#include <lua.hpp>
#include <algorithm>
#include <cstdlib>
#include <stdexcept>

namespace studio2 {
namespace {
void instructionHook(lua_State* state, lua_Debug*) {
    lua_getfield(state, LUA_REGISTRYINDEX, "_studio2_instruction_count");
    std::uint64_t count = static_cast<std::uint64_t>(lua_tointeger(state, -1));
    lua_pop(state, 1);
    lua_getfield(state, LUA_REGISTRYINDEX, "_studio2_instruction_limit");
    std::uint64_t limit = static_cast<std::uint64_t>(lua_tointeger(state, -1));
    lua_pop(state, 1);
    ++count;
    lua_pushinteger(state, count);
    lua_setfield(state, LUA_REGISTRYINDEX, "_studio2_instruction_count");
    if (limit != 0 && count > limit)
        luaL_error(state, "Lua instruction limit exceeded");
}

bool getDevice(lua_State* state) {
    lua_getfield(state, LUA_REGISTRYINDEX, "_studio2_device");
    return lua_istable(state, -1);
}

void disableUnsafeLibraries(lua_State* state) {
    lua_pushnil(state);
    lua_setglobal(state, "os");
    lua_pushnil(state);
    lua_setglobal(state, "io");
    lua_pushnil(state);
    lua_setglobal(state, "package");
    lua_pushnil(state);
    lua_setglobal(state, "debug");
    lua_pushnil(state);
    lua_setglobal(state, "loadfile");
    lua_pushnil(state);
    lua_setglobal(state, "dofile");
}

void enableHook(lua_State* state) {
    lua_sethook(state, instructionHook, LUA_MASKCOUNT, 1000);
}

void disableHook(lua_State* state) {
    lua_sethook(state, nullptr, 0, 0);
}

std::string popError(lua_State* state) {
    const auto* message = lua_tostring(state, -1);
    const std::string error = message ? message : "Lua callback failed";
    lua_pop(state, 1);
    return error;
}

void updateInstructionCount(lua_State* state, std::uint64_t& instructions) {
    lua_getfield(state, LUA_REGISTRYINDEX, "_studio2_instruction_count");
    instructions = static_cast<std::uint64_t>(lua_tointeger(state, -1));
    lua_pop(state, 1);
}

void storeDevice(lua_State* state) {
    lua_setfield(state, LUA_REGISTRYINDEX, "_studio2_device");
}
}

LuaRuntime::LuaRuntime()
    : memoryLimit_(8 * 1024 * 1024), memoryUsed_(0),
#if LUA_VERSION_NUM >= 505
      state_(lua_newstate(allocator, this, 0)), instructionLimit_(100000), instructions_(0) {
#else
      state_(lua_newstate(allocator, this)), instructionLimit_(100000), instructions_(0) {
#endif
    if (!state_)
        throw std::runtime_error("Cannot create Lua state");
    luaL_openlibs(state_);
    disableUnsafeLibraries(state_);
    lua_pushinteger(state_, instructionLimit_);
    lua_setfield(state_, LUA_REGISTRYINDEX, "_studio2_instruction_limit");
    lua_pushinteger(state_, 0);
    lua_setfield(state_, LUA_REGISTRYINDEX, "_studio2_instruction_count");
}

LuaRuntime::~LuaRuntime() {
    if (state_)
        lua_close(state_);
}

void LuaRuntime::setInstructionLimit(std::uint64_t limit) {
    instructionLimit_ = limit;
    lua_pushinteger(state_, instructionLimit_);
    lua_setfield(state_, LUA_REGISTRYINDEX, "_studio2_instruction_limit");
}

std::uint64_t LuaRuntime::instructionsExecuted() const { return instructions_; }
void LuaRuntime::setMemoryLimit(std::size_t limit) { memoryLimit_ = limit; }
std::size_t LuaRuntime::memoryUsed() const { return memoryUsed_; }
std::size_t LuaRuntime::memoryLimit() const { return memoryLimit_; }

void* LuaRuntime::allocator(void* userData, void* pointer,
                            std::size_t oldSize, std::size_t newSize) {
    auto* runtime = static_cast<LuaRuntime*>(userData);
    const auto oldAllocationSize = pointer ? oldSize : 0;
    if (newSize == 0) {
        std::free(pointer);
        runtime->memoryUsed_ -= std::min(runtime->memoryUsed_, oldAllocationSize);
        return nullptr;
    }

    if (newSize > oldAllocationSize) {
        const auto increase = newSize - oldAllocationSize;
        if (increase > runtime->memoryLimit_ -
                           std::min(runtime->memoryUsed_, runtime->memoryLimit_))
            return nullptr;
    }

    void* replacement = std::realloc(pointer, newSize);
    if (!replacement)
        return nullptr;
    if (newSize >= oldAllocationSize)
        runtime->memoryUsed_ += newSize - oldAllocationSize;
    else
        runtime->memoryUsed_ -= std::min(runtime->memoryUsed_, oldAllocationSize - newSize);
    return replacement;
}

LuaResult LuaRuntime::load(std::string_view script) {
    instructions_ = 0;
    lua_pushinteger(state_, instructionLimit_);
    lua_setfield(state_, LUA_REGISTRYINDEX, "_studio2_instruction_limit");
    lua_pushinteger(state_, 0);
    lua_setfield(state_, LUA_REGISTRYINDEX, "_studio2_instruction_count");
    enableHook(state_);
    if (luaL_loadbuffer(state_, script.data(), script.size(), "device.lua") != LUA_OK) {
        const auto error = popError(state_);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, error};
    }
    if (lua_pcall(state_, 0, 1, 0) != LUA_OK) {
        const auto error = popError(state_);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, error};
    }
    if (!lua_istable(state_, -1)) {
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, "Lua script must return a device table"};
    }
    storeDevice(state_);
    updateInstructionCount(state_, instructions_);
    disableHook(state_);

    if (!getDevice(state_))
        return {false, "Missing Lua device table"};
    lua_pop(state_, 1);
    return {true, {}};
}

LuaResult LuaRuntime::callReset() {
    enableHook(state_);
    if (!getDevice(state_)) {
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, "Missing Lua device table"};
    }
    lua_getfield(state_, -1, "reset");
    if (!lua_isfunction(state_, -1)) {
        lua_pop(state_, 2);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {true, {}};
    }
    lua_pushvalue(state_, -2);
    if (lua_pcall(state_, 1, 0, 0) != LUA_OK) {
        const auto error = popError(state_);
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, error};
    }
    lua_pop(state_, 1);
    disableHook(state_);
    updateInstructionCount(state_, instructions_);
    return {true, {}};
}

LuaResult LuaRuntime::callRead(std::uint32_t offset, std::uint8_t& value) {
    enableHook(state_);
    if (!getDevice(state_)) {
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, "Missing Lua device table"};
    }
    lua_getfield(state_, -1, "read");
    if (!lua_isfunction(state_, -1)) {
        lua_pop(state_, 2);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        value = 0xff;
        return {true, {}};
    }
    lua_pushinteger(state_, offset);
    if (lua_pcall(state_, 1, 1, 0) != LUA_OK) {
        const auto error = popError(state_);
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, error};
    }
    int isInteger = 0;
    const auto result = lua_tointegerx(state_, -1, &isInteger);
    if (!isInteger || result < 0 || result > 0xff) {
        lua_pop(state_, 2);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, "Lua read handler must return an integer from 0 to 255"};
    }
    value = static_cast<std::uint8_t>(result);
    lua_pop(state_, 2);
    disableHook(state_);
    updateInstructionCount(state_, instructions_);
    return {true, {}};
}

LuaResult LuaRuntime::callPeek(std::uint32_t offset,
                               std::optional<std::uint8_t>& value) {
    value.reset();
    enableHook(state_);
    if (!getDevice(state_)) {
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, "Missing Lua device table"};
    }
    lua_getfield(state_, -1, "peek");
    if (!lua_isfunction(state_, -1)) {
        lua_pop(state_, 2);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {true, {}};
    }
    lua_pushinteger(state_, offset);
    if (lua_pcall(state_, 1, 1, 0) != LUA_OK) {
        const auto error = popError(state_);
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, error};
    }
    if (!lua_isnil(state_, -1)) {
        int isInteger = 0;
        const auto result = lua_tointegerx(state_, -1, &isInteger);
        if (!isInteger || result < 0 || result > 0xff) {
            lua_pop(state_, 2);
            disableHook(state_);
            updateInstructionCount(state_, instructions_);
            return {false, "Lua peek handler must return nil or an integer from 0 to 255"};
        }
        value = static_cast<std::uint8_t>(result);
    }
    lua_pop(state_, 2);
    disableHook(state_);
    updateInstructionCount(state_, instructions_);
    return {true, {}};
}

LuaResult LuaRuntime::callWrite(std::uint32_t offset, std::uint8_t value) {
    enableHook(state_);
    if (!getDevice(state_)) {
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, "Missing Lua device table"};
    }
    lua_getfield(state_, -1, "write");
    if (!lua_isfunction(state_, -1)) {
        lua_pop(state_, 2);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {true, {}};
    }
    lua_pushinteger(state_, offset);
    lua_pushinteger(state_, value);
    if (lua_pcall(state_, 2, 0, 0) != LUA_OK) {
        const auto error = popError(state_);
        lua_pop(state_, 1);
        disableHook(state_);
        updateInstructionCount(state_, instructions_);
        return {false, error};
    }
    lua_pop(state_, 1);
    disableHook(state_);
    updateInstructionCount(state_, instructions_);
    return {true, {}};
}

}
