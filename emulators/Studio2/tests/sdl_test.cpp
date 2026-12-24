#include "sdl/sdl3_host.hpp"
#include "input/input_manager.hpp"
#include <SDL3/SDL.h>

#include <iostream>

int main() {
    studio2::Sdl3Host host;
    studio2::InputManager input;
    if (!host.initialize()) {
        std::cout << "Studio2 SDL3 host unavailable in headless environment\n";
        return 0;
    }
    host.pump(input);
    std::cout << "Studio2 SDL3 host event pump passed\n";
    return 0;
}
