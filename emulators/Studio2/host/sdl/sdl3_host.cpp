#include "sdl/sdl3_host.hpp"

#include <SDL3/SDL.h>

namespace studio2 {

Sdl3Host::Sdl3Host() = default;

Sdl3Host::~Sdl3Host() {
    if (initialized_)
        SDL_Quit();
}

bool Sdl3Host::initialize() {
    if (initialized_)
        return true;
    initialized_ = SDL_Init(SDL_INIT_EVENTS) == 0;
    return initialized_;
}

void Sdl3Host::pump(InputManager& input) {
    if (!initialized_)
        return;
    SDL_Event event;
    while (SDL_PollEvent(&event)) {
        if (event.type == SDL_EVENT_KEY_DOWN)
            input.setKey(event.key.key, true);
        else if (event.type == SDL_EVENT_KEY_UP)
            input.setKey(event.key.key, false);
    }
}

}
