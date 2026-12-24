#include "test_bench.hpp"

namespace studio2 {

LuaTestBench::LuaTestBench(LuaRuntime& runtime) : runtime_(runtime) {}

LuaResult LuaTestBench::writeRegister(std::uint32_t offset, std::uint8_t value) {
    return runtime_.callWrite(offset, value);
}

LuaResult LuaTestBench::readRegister(std::uint32_t offset, std::uint8_t& value) {
    return runtime_.callRead(offset, value);
}

LuaResult LuaTestBench::reset() {
    return runtime_.callReset();
}

}
