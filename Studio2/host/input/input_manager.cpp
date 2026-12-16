#include "input_manager.hpp"

namespace studio2 {

void InputManager::setKey(std::uint32_t code, bool pressed) {
    keyboard_.keys[code] = pressed;
}

bool InputManager::keyPressed(std::uint32_t code) const {
    const auto it = keyboard_.keys.find(code);
    return it != keyboard_.keys.end() && it->second;
}

void InputManager::injectGamepad(std::uint32_t buttons,
                                 std::int16_t leftX,
                                 std::int16_t leftY,
                                 std::int16_t rightX,
                                 std::int16_t rightY) {
    gamepads_[0] = {buttons, leftX, leftY, rightX, rightY};
}

GamepadState InputManager::gamepad(std::uint32_t controller) const {
    const auto it = gamepads_.find(controller);
    return it == gamepads_.end() ? GamepadState{} : it->second;
}

}
