#pragma once

#include "input/input_manager.hpp"

namespace studio2 {

class Sdl3Host {
public:
    Sdl3Host();
    ~Sdl3Host();
    bool initialize();
    void pump(InputManager& input);

private:
    bool initialized_ = false;
};

}
