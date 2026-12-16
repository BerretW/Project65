# Project65 Studio2

Studio2 is an independent, modular C++20 emulation platform. It does not link
or depend on the original `/studio` implementation at build or runtime.

## Build

On Windows, install CMake, Visual Studio C++ tools, and vcpkg. Set
`VCPKG_ROOT` to the vcpkg checkout, then run:

```bat
Studio2\build.bat
```

To stage the desktop executable with its Qt runtime and platform plugins:

```bat
cmake --install build-studio2 --config Release --prefix build-studio2\desktop
```

The installed app can be launched as `build-studio2\desktop\bin\p65studio2.exe`.
Pass `--smoke` to verify startup and close automatically.

The `gui` and `sdl` vcpkg features are optional. For a headless build, configure
without them:

```bat
cmake -S Studio2 -B build-studio2 -G Ninja -DCMAKE_TOOLCHAIN_FILE="%VCPKG_ROOT%\scripts\buildsystems\vcpkg.cmake" -DSTUDIO2_BUILD_GUI=OFF
cmake --build build-studio2 --config Release --parallel
ctest --test-dir build-studio2 -C Release --output-on-failure
```

The CLI target is `p65studio2-cli`. Qt and SDL remain optional for the core and
CLI; `Studio2\build.bat` enables both desktop features.

## Desktop workspace

The Qt app loads BigBoard V10/V11 profiles and ROM images, then provides
run/pause/step/reset controls, breakpoints, CPU registers, disassembly, editable
RAM, serial terminal, VIA inspection and a PicoVGA view. The profile editor can
add/remove virtual-device declarations and saves validated JSON. Lua packages
can be mapped to the CPU bus from the Device Manager or a profile `devices`
entry such as
`{"instance":"joy1","type":"p65.lua_device","package":"p65.joystick","base":"0xC030","size":1}`.
V11 uses free CS3–CS14 slots (`$C030`–`$C0EF`); V10 supports expansion pages
`$CD00` and `$CE00` (the `$CF00` PicoVGA window remains reserved). Lua `read`,
`write`, `peek`, and
`reset` handlers run synchronously on the emulation thread with instruction and
memory quotas; callback failures pause execution and are reported. Other
virtual-device declarations remain descriptive, and Lua signal/IRQ routing,
the full profile designer, and the signal analyzer still need integration.

## Headless CLI example

```text
p65studio2-cli --interactive Studio2/boards/BigBoard-V11/machine.json
{"command":"machine.status"}
{"command":"memory.write","address":4660,"value":66}
{"command":"memory.read","address":4660,"count":1}
{"command":"quit"}
```
