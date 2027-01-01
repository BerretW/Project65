# Project65 Studio2

Studio2 is an independent, modular C++20 emulation platform. It does not link
or depend on the [original Studio](../studio/README.md) at build or runtime.

## Build

On Windows, install CMake, Ninja, Visual Studio C++ tools, and vcpkg. In a
Developer Command Prompt set `VCPKG_ROOT` to the vcpkg checkout, then run
from the repository root:

```bat
build_studio2.bat
```

The script stages the desktop executable with its Qt runtime and platform
plugins in `output\studio2\bin\p65studio2.exe`. The script checks startup
without Qt on `PATH`. Pass `--smoke` to
verify startup and close automatically. Additional arguments to the script
are passed to CMake at configure time.

The `gui` and `sdl` vcpkg features are optional. For a headless build, configure
without them:

```bat
cmake -S emulators\Studio2 -B output\studio2-headless -G Ninja -DCMAKE_TOOLCHAIN_FILE="%VCPKG_ROOT%\scripts\buildsystems\vcpkg.cmake" -DCMAKE_BUILD_TYPE=Release -DSTUDIO2_BUILD_GUI=OFF
cmake --build output\studio2-headless --parallel
```

The desktop build's CLI is `output\studio2\build\p65studio2-cli.exe`. Qt and SDL
remain optional for the core and CLI. For the device boot tests, first run
`build_minimal.bat` and `build_appartus.bat`, then run CTest against the build
directory, for example `ctest --test-dir output\studio2\build --output-on-failure`.
Studio2 desktop exposes EXRAM under the Machine menu. The CLI accepts
`--exram` for V11 profiles; the 512 KiB card maps 32 banks at `$8000-$BFFF`
and is selected by writes to `$C080-$C09F`.
**Machine → Attach EE0 flash image…** (CLI `--ee0 FILE`) attaches an SPI NOR
image used by [AppartusOS V12](../../docs/p65/V12_KERNEL.md#studio).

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
The serial terminal accepts keyboard input directly in its output area. Enter
sends CR, printable characters are sent as UTF-8, and arrow keys send ANSI
cursor sequences; Ctrl+C/Z/D and clipboard paste are supported.
P65 terminal-service applications can enter an 80x24 ANSI alternate screen;
colors, inverse, cursor movement, screen/line erase and scrolling are supported.
F1–F12 and navigation keys send ANSI sequences. The serial transcript is
retained separately and the Return to serial transcript button restores it
if the target program fails to exit its full-screen session.
Use **File → Upload program to emulator…** (Ctrl+U) to load program data into
emulated RAM. It accepts 8 KiB bootloader `.bin` images (loaded at `$6000`),
Intel HEX, Motorola S-record, and PRG files. The program entry address is used
when present; otherwise the first loaded address becomes the CPU PC. Uploading
pauses emulation. This direct RAM loader is separate from the serial uploader.

For a physical computer, open **View → Serial terminal**, select **Serial
hardware**, refresh and select its COM port, and press **Connect** (19200 baud,
8N1). The terminal and uploader share that connection; **TCP** is also available
for compatible serial bridges. Choose **Upload program…** to send `.bin`,
`.hex`/`.ihex`, or `.bas` using the target firmware. The target must already be
at the appropriate prompt: the minimal bootloader for an exactly 8192-byte BIN,
the AppartusOS shell for HEX and BASIC-to-RAMDisk, or the BASIC prompt for
character-by-character BASIC entry. Binary transmission is not acknowledged by
the bootloader; use **Start $6000** after it is queued. HEX can optionally be
saved and run from RAMDisk. In **BASIC: save to RAMDisk from shell** mode,
BASIC is saved as a data file and verified with `DIR`; enter `BASIC` and
`LOAD name` to use it. If the computer is already at `BASIC>`, enter `BYE`
first to return to the shell. **BASIC: enter text at BASIC prompt** only enters
the program in memory; use `SAVE name` at the BASIC prompt to create a file.
Do not use the uploader with untrusted TCP bridges: its connection is not encrypted.

The active physical board family is BigBoard 11-2-1/11-2-2. Studio2 and Studio
still expose the compatibility name `11-1-1`/`V11_1_1` because the V11 bus and
address profile is shared by 11.1.1 and 11.2. The emulator does not model the
11.2 7-segment display, joystick/DMA routing or IRQ LED.

## Headless CLI example

```text
output\studio2\build\p65studio2-cli.exe --interactive emulators\Studio2\boards\BigBoard-V11\machine.json
{"command":"machine.status"}
{"command":"memory.write","address":4660,"value":66}
{"command":"memory.read","address":4660,"count":1}
{"command":"quit"}
```

`--interactive` above operates on an empty generic bus, not a running machine.
To run firmware and exchange bytes with its ACIA, use the separate mode:

```text
output\studio2\build\p65studio2-cli.exe --machine-interactive emulators\Studio2\boards\BigBoard-V11-2-1\machine.json output\firmware\APPARTUS_OS.bin --pico-slot 15
{"command":"cpu.run","steps":500000}
{"command":"serial.send","bytes":[66,65,83,73,67,13]}
{"command":"cpu.run","steps":1000000}
{"command":"serial.read","count":65536}
{"command":"quit"}
```

This mode supports the built-in V10, V11 and V11-2-1 profile IDs; it selects
the corresponding native board, not arbitrary devices described in a profile.
PicoVGA on V11 is optional and must be assigned explicitly using CS3–CS15.
The ROM must match the selected board. Commands and responses are JSON lines:

| Command | Fields | Effect |
|---|---|---|
| `machine.status` | — | Report registers, cycles and halt/wait state |
| `machine.reset` | — | Reset CPU and video using the loaded ROM |
| `cpu.run` | `steps` 0–10000000 | Run up to that many steps; report `limit` or `halted` |
| `memory.read` | `address`, `count` 0–4096 | Inspect bytes without I/O read side effects; unmapped bytes are `null` |
| `memory.write` | `address`, `value` | Write one byte to internal RAM |
| `serial.send` | `bytes` | Queue up to 65536 byte values for ACIA input |
| `serial.read` | `count` 0–65536 | Consume up to that many ACIA output bytes |
| `quit` | — | Exit the session |

Addresses are decimal 0–65535 and byte values are 0–255. Invalid requests
return `{"ok":false,"error":"..."}` without terminating the session. A reset
does not promise to clear RAM or serial queues.

For SD protocol experiments, add `--pga-sd-volatile` together with
`--pico-slot`. This selects an PGA2350 A6 SD model with a freshly
formatted 64 MiB in-memory card. All card contents are lost when the process
exits; there is no host-directory synchronization. Reset releases SD ownership
but retains the in-memory sectors. The video model is shared with Studio and supports the A7-1024Tiles firmware
(API ID `$A6`): 1024 tiles (32 KiB), two 64×64 scrolling maps with 10-bit tile
IDs, 16 palettes, bitmap modes, 256 sprites and HUD. Graphics registers and
fences work without an SD image as well. The 320×240 preview is logical, not a
physical VGA timing model; hardware audio, full direct sprite-register access
and native 640-pixel preview are not emulated.

Studio2 also provides the dedicated profile
`boards/BigBoard-V11-2-1/machine.json`. It models the 4 MHz W65C02 V11 bus
and keeps the 11.1.1 profile as `boards/BigBoard-V11/machine.json` for
compatibility.
