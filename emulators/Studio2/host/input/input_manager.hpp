#pragma once

#include <cstdint>
#include <string>
#include <unordered_map>

namespace studio2 {

struct KeyboardState {
    std::unordered_map<std::uint32_t, bool> keys;
};

struct GamepadState {
    std::uint32_t buttons = 0;
    std::int16_t leftX = 0, leftY = 0, rightX = 0, rightY = 0;
};

class InputManager {
public:
    void setKey(std::uint32_t code, bool pressed);
    bool keyPressed(std::uint32_t code) const;
    void injectGamepad(std::uint32_t buttons,
                       std::int16_t leftX = 0,
                       std::int16_t leftY = 0,
                       std::int16_t rightX = 0,
                       std::int16_t rightY = 0);
    GamepadState gamepad(std::uint32_t controller = 0) const;

private:
    KeyboardState keyboard_;
    std::unordered_map<std::uint32_t, GamepadState> gamepads_;
};

}
