#pragma once

#include <cstdint>
#include <cstddef>
#include <optional>
#include <string>
#include <string_view>

struct lua_State;

namespace studio2 {

struct LuaResult {
    bool ok = false;
    std::string error;
};

class LuaRuntime {
public:
    LuaRuntime();
    ~LuaRuntime();
    LuaRuntime(const LuaRuntime&) = delete;
    LuaRuntime& operator=(const LuaRuntime&) = delete;

    LuaResult load(std::string_view script);
    LuaResult callReset();
    LuaResult callRead(std::uint32_t offset, std::uint8_t& value);
    LuaResult callPeek(std::uint32_t offset, std::optional<std::uint8_t>& value);
    LuaResult callWrite(std::uint32_t offset, std::uint8_t value);

    void setInstructionLimit(std::uint64_t limit);
    std::uint64_t instructionsExecuted() const;
    void setMemoryLimit(std::size_t limit);
    std::size_t memoryUsed() const;
    std::size_t memoryLimit() const;

private:
    static void* allocator(void* userData, void* pointer,
                           std::size_t oldSize, std::size_t newSize);
    std::size_t memoryLimit_;
    std::size_t memoryUsed_;
    lua_State* state_;
    std::uint64_t instructionLimit_;
    std::uint64_t instructions_;
};

}
