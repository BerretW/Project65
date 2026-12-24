# Project65 — SBC 65C02 IRQ BigBoard

A fully custom **W65C02-based single-board computer** with an 8-priority-level IRQ subsystem, three ISA-8 expansion slots, RS-232 serial, and an interactive firmware stack with a RAM-disk filesystem. The active hardware is BigBoard 11-2-1 (schematic) / 11-2-2 (layout); the emulator still uses the compatible V11 profile and also supports legacy BigBoard 10-2-1.

---

## Features

- **CPU:** W65C02S @ 4 MHz on the 11.2 board (11.1.1 allowed 16/8/4/2 MHz from a 32 MHz oscillator)
- **Memory:** 32 KB internal RAM, MMU expansion windows and banked ROM
- **Serial:** R6551 ACIA with a 1.8432 MHz crystal for accurate baud rates
- **Parallel I/O:** Single W65C22S VIA at `$C010`
- **Interrupt system:** 74HC148 priority encoder + 74HC574 latch — 8 prioritized IRQ lines
- **Video:** PicoVGA text adapter on ISA slot CS15 (`$C0F0`)
- **Expansion:** 3× ISA-8 slots with CS3–CS15 decode
- **Firmware:** Minimal bootloader and full AppartusOS builds for V11
- **Studio:** Qt/C++ emulator, debugger, serial terminal, program uploader and JSON-line CLI

---

## Repository Structure

```text
Project65/
├── Eagle/              # PCB schematics and board layouts (Eagle CAD)
│   ├── SBC_65C02_IRQ_BigBoard_v11-2-1.sch
│   ├── SBC_65C02_IRQ_BigBoard_v11-2-2.brd
│   ├── EXP_TMS9918A_V1.*
│   └── EXP_GameDuino_V1.*
├── Firmware/           # Current V11 firmware (cc65 / ca65 toolchain)
│   ├── src/            # Assembly + C sources (drivers, OS, shell, EWOZ)
│   │   └── os/         # AppartusOS modules
│   ├── config/         # ld65 linker configurations
│   ├── output/         # Build artifacts (*.bin, *.map)
│   ├── build_minimal.bat
│   └── build_appartus.bat
├── studio/             # C++20 emulator, Qt debugger, uploader and automation CLI
├── tools/
│   └── uploader.py     # Python/tkinter firmware uploader (COM or TCP)
├── archive/
│   └── Firmware_v10_2_1/ # Archived legacy firmware and V10 tools
└── CLAUDE.md           # Historical V10.2.1 hardware/firmware reference
```

---

## Hardware Overview

| Reference | Part | Description |
| --------- | ---- | ----------- |
| IC4 | W65C02SP | Main CPU (CMOS 65C02, DIP-40) |
| IC5 | 74AC244 | Data bus buffer |
| IC6 | 62256 | 32 KB internal SRAM (`$0000–$7FFF`) |
| IC7 | AS6C1008 | SRAM for the V11 MMU/memory subsystem |
| IC8 | DS1233 | Power-on reset supervisor |
| IC10 | 39SF010 | 128 KB flash; JP10 selects one 16 KB bank |
| IC11 | 28C256 | 32 KB EEPROM; not used by active V11 builds |
| IC15 | GAL22V10 | Main address decoder |
| IC16 | W65C22S6TP | Single VIA (`$C010`) — parallel port JP8, **IRQ1** |
| IC19 | R6551 | ACIA serial (`$C000`) |
| U$1 | MCP2221A | USB-C ↔ UART/I²C bridge |
| IC18/IC20 | 74HC138 | ISA expansion chip-select decoders |
| IC17 | 74HC148N | 8→3 priority IRQ encoder |
| IC27 | 74HC574N | IRQ status latch (readable at `$C020`) |
| QG1 | 4 MHz | 11.2.1/11.2.2 system clock; 11.1.1 used 32 MHz with clock-selection jumpers |
| Q1 | 1.8432 MHz | ACIA baud-rate crystal |
| X1–X3 | ISA-8 slots | Three 8-bit ISA expansion slots |
| DISP1 | 7-segment display | Added on the 11.2 board; not modeled by current firmware or Studio |
| IRQ_LED | LED | 11.2 IRQ/status indication |

### ISA Expansion Cards

| Card | Description |
| ---- | ----------- |
| PicoVGA | Functional text video adapter; current firmware uses CS15 |
| `EXP_TMS9918A_V1`, `EXP_GameDuino_V1` | Legacy expansion projects; not current V11 video drivers |

### BigBoard 11-2-1 / 11-2-2 changes from 11-1-1

- The clock is documented as a fixed **4 MHz** source in 11.2.1/11.2.2; the 11.1.1
  schematic exposed 32 MHz plus jumper-selected 16/8/4/2 MHz clock options.
- The layout is a new 11.2.2 revision: key logic and decoders move to SMD
  packages, and the board adds a 7-segment display (`DISP1`) and IRQ LED.
- The 11.2 schematic adds dedicated routing for joystick inputs/selection,
  DMA request/acknowledge/hold signals, IRQ chip-select control and additional
  ISA bus address/LED signals. These additions do not change the current
  firmware's `$C000–$FFFF` I/O map.
- The legacy 11.1.1 Eagle files remain in
  [`archive/11_1_1/Eagle/`](archive/11_1_1/Eagle/). Studio profiles still use
  the internal compatibility name `V11_1_1`; this is an implementation label
  for the shared V11 bus model, not an indication that Studio models the
  11.2.1/11.2.2 hardware additions.

---

## Address Map

```text
$0000–$7FFF   32 KB internal RAM
$8000–$BFFF   MMU windows (not modeled as RAM by Studio)
$C000–$C00F   ACIA R6551
$C010–$C01F   VIA (IC16), IRQ1 and parallel port
$C020–$C02F   IRQ status latch
$C030–$C0FF   ISA expansion CS3–CS15 (CS15 = PicoVGA at $C0F0)
$C100–$FFFF   Banked ROM
```

### IRQ Priority Table

| Level | Signal | Source |
| ----- | ------ | ------ |
| 0 (highest) | IRQ0 | R6551 ACIA |
| 1 | IRQ1 | VIA (IC16, `$C010`) |
| 2–6 | IRQ2–6 | ISA slots |
| 7 (lowest) | IRQ7 | Button S1 |
| — | **NMI** | External NMI input; no VIA timer source |

---

## Firmware

Pro herní a aplikační vývoj je připravený samostatný
[návod pro vývojáře Project65](Firmware/GAME_DEVELOPER_GUIDE.md) s limity RAM,
adresní mapou, jump table a postupem nahrání hry.

### Prerequisites

- [cc65](https://cc65.github.io/) toolchain (`cc65`, `ca65`, `ld65`) on `PATH`

### Minimal Build

ACIA serial + EWOZ (WozMon) monitor + raw/Intel HEX loaders. EWOZ output is
mirrored to the PicoVGA adapter on CS15 (`$C0F0`).

```bat
cd Firmware
build_minimal.bat
```

Output: `Firmware/output/MIN_ROM.bin` (16 KB 39SF010 bank image; firmware at `$C100`)

### AppartusOS Build

Full OS: ACIA + Intel HEX loader + interactive shell + BASIC + RAM-disk FS.
WozMon remains available in the minimal build.

```bat
cd Firmware
build_appartus.bat
```

Output: `Firmware/output/APPARTUS_OS.bin` (16 KB 39SF010 bank image; firmware at `$C100`)

AppartusOS 1.8 IRQ uses VIA T1 on IRQ1 for a nominal 10 ms system tick.
The build defaults to 4 MHz; set `P65_CPU_MHZ` to `2` or `8` before building
for those CPU/VIA clocks. The tick API, timer reservation and interrupt
limitations are documented in the [firmware guide](Firmware/README.md).

### PicoVGA output

Both builds initialize the PicoVGA text adapter at boot. The minimal build mirrors
EWOZ characters to it. AppartusOS offers the write-only `PICO` VFS device and the
`PICO_PUTC`, `PICO_CLEAR`, `PICO_COLOR` and `PICO_CURSOR` jump-table calls.
Their calling conventions and register constants are in
[`kernel_api.inc`](Firmware/src/kernel_api.inc); the card's register and
control-code reference is in the [PicoVGA application guide](PicoVGA-aplikacni-prirucka.pdf).

PicoVGA is assigned to ISA CS15, so its register base is `$C0F0`. Each
`OS_FPUTC` sends one byte there and `OS_FGETC` returns EOF. The serial console
and BASIC `PRINT` remain on ACIA. BASIC can access the card with `POKE`, as
shown in the [BASIC manual](basid.md#413-poke).

The driver cannot detect whether the card is present, and a successful write
means only that the CPU issued the bus write. It does not poll READY or add
pacing: READY is not a handshake and safe write timing has not been verified.
P65 BASIC `VPRINT`, `VCLS`, `VCOLOR`, `VLOCATE` and `VPUT` provide text-cell
helpers; see the [BASIC manual](basid.md#415-picovga-textove-prikazy) and the
[V11 PicoVGA Space Defender example](Firmware/examples/space_defender.bas).
PicoVGA supports four 16×16 sprites using its own protocol, but has no bitmap
screen mode or sound; C64 VIC-II/SID programs must be ported. See the
[PicoVGA application guide](PicoVGA-aplikacni-prirucka.pdf).
Real-hardware validation (user-confirmed): BASIC programs upload quickly, and
the PicoVGA Space Defender sprite game runs on BigBoard 11-1-1. This confirms
the tested game path, not arbitrary PicoVGA write timing or workloads.
If PicoVGA control bit 2 is set,
CR advances the row, so sending CR followed by LF advances it twice.

The extended jump-table addresses previously published in `kernel_api.inc`
were one entry too low; programs assembled with those old constants must be
rebuilt using the corrected include file.

### AppartusOS Shell Commands

```text
HELP / ?                   — help
VER                        — OS version
DIR                        — list RAM-disk files
FREE                       — show free space
FORMAT                     — reinitialize RAM disk (requires Y confirmation)
LOAD                       — receive Intel HEX via ACIA
SAVE <name> <addr> <size> [DATA] — save RAM to RAM disk (hex addresses)
DEL  <name>                — delete file
RUN  <name>                — execute file (program can RTS back to shell)
BASIC                      — start the BASIC interpreter
RESET                      — soft reset ($FF00)
```

### RAM Disk Layout (`$6000–$7FFF`, 8 KB)

```text
$6000–$600F   Header: "APOS" + num_files + free_ptr
$6010–$610F   Directory: 16 entries × 16 bytes
              +0 name[8]  +8 load_addr  +10 size  +12 flags  +13 stor_addr
$6110–$7FFF   File data (7920 bytes)
```

### Firmware Memory Map (ROM bank, `$C000–$FFFF`)

```text
ZP:      $0000–$00FF   (zero page; cc65 $00–$1F, EWOZ $24–$30, ihex $36–$3F, OS/VFS $40–$53, BASIC $54–$66)
RAM:     $0200–$5FFF   (working RAM; stack at $5FFF growing down)
ROM:     $C000–$FFFF   (16 KiB 39SF010 bank image)
         $C000–$C0FF   (FF prefix; hardware I/O overlays this range)
         $C100–$FFFF   (firmware load region, including jump table and vectors)
JMPTBL:  $FF00         (BIOS-style jump table)
VECTORS: $FFFA         (NMI / RESET / IRQ vectors)
```

---

## Emulator & Debug Studio

The C++/Qt application in [studio/](studio) is the only emulator. It includes
an integrated program uploader and serial terminal, plus `p65studio-cli` for
scripted and AI-driven workflows. It runs the C++ W65C02 with modeled board
peripherals; timing is instruction-level, not bus-cycle accurate.

On Windows, install CMake, Visual Studio C++ build tools and Qt 6.4+ with
Widgets, Network and SerialPort. Build and launch:

```powershell
.\studio\build.bat C:\Qt\6.8.3\msvc2022_64
.\studio\output\p65studio.exe
```

In the Studio toolbar, select BigBoard 10-2-1 or 11-1-1. The 11-1-1 menu name
is the compatibility label for the shared V11 profile used with 11-2-1/11-2-2.
For V11, the Studio defaults PicoVGA to CS15 to match the current firmware;
verify this in **Board → Edit I/O device map...** if the map was changed. The Studio does not
emulate TMS9918A or SAA1099, and their unassigned chip-selects remain open bus.
The v11 profile models 32 KiB internal RAM, open-bus MMU windows at
`$8000–$BFFF`, ACIA at `$C000`, VIA at `$C010`, IRQ latch at `$C020`,
expansion registers at `$C030–$C0FF`, and ROM at `$C100–$FFFF`. Current firmware
builds emit a padded 16 KiB bank image for the 39SF010; the Studio also accepts
legacy 8 KiB ROMs mapped at `$E000–$FFFF`. The v10 profile remains the default.

`p65studio-cli --interactive ROM.bin` provides a persistent JSON-lines
automation session. Select v11 and PicoVGA on CS15 with:

```powershell
.\studio\output\p65studio-cli.exe --board v11-2-1 --pico-slot 15 --interactive ROM.bin
```

See [studio/README.md](studio/README.md) for CLI commands, build and test
details, hardware upload, and emulation limitations.

### EXRAM-512 and P65 images

Studio's V11 CLI can optionally model the 512 KiB, 32-bank EXRAM card. Enable
it with `--exram`; the bank window is `$8000-$BFFF` and writes to `$C080-$C09F`
select banks 0–31. This reserves expansion selects CS8 and CS9, so other mapped
devices cannot use those slots while EXRAM is enabled.

```powershell
.\studio\output\p65studio-cli.exe --board v11-2-1 --exram --interactive Firmware\output\APPARTUS_OS.bin
```

The standalone Python packer creates and validates P65 v1 images and can also
export a `$FF`-padded 512 KiB flash image:

```powershell
python .\tools\p65pack.py --name HELLO --entry-bank 0 --entry-address 0x8040 `
  .\HELLO.P65 .\build\bank00.bin
```

See [P65_FILE_FORMAT.md](P65_FILE_FORMAT.md) for the header, CRC, bank-file
layout and packer usage. The optional [EXRAM AppartusOS build](Firmware/README.md#exram-512-and-p65)
loads P65 from SD or serial and runs applications with `XRUN`. See the
[banked game examples](P65_GAME_DEVELOPMENT.md) and
[serial upload guide](P65_SERIAL_UPLOAD.md).

---

## Tools

### Emulator & Debug Studio

The Studio ACIA panel includes program upload and a terminal for its internal
emulator, a 19200-baud serial-connected board, or TCP. BIN, Intel HEX and
BASIC transfers are supported. See [studio/README.md](studio/README.md) for
setup, target firmware requirements and transfer limitations. Its CLI also
supports a persistent, JSON-line automation session for AI and other tools.

### tools/uploader.py

Optional Python/tkinter GUI for uploading firmware to real hardware. Studio
already includes an uploader and terminal for both the emulator and hardware.
The window can be resized; use **A-** and **A+** below the terminal to adjust
the interface and terminal font from 8 to 20 pt.

**Dependencies:**

```sh
pip install pyserial
```

**Connection modes:**

- **COM port** — real hardware (19200 Bd, 8N1)
- **TCP** — compatible serial bridge (`127.0.0.1:6551`)

**BASIC source upload:** Start `BASIC` from the AppartusOS shell, select a
`.bas` file and click **Nahrát BASIC** while the interpreter is at its prompt.
Files must contain numbered program lines in printable ASCII, at most 80
characters per line; empty lines are ignored. The uploader waits for character
echoes and the BASIC prompt. BASIC uppercases all input, including strings.
The uploader does not clear the existing program or run the
uploaded one: use `NEW` before uploading if desired, then `LIST` or `RUN`.
An interrupted transfer may leave a partially updated program.

**Intel HEX upload:** Leave AppartusOS at its `>` shell prompt, select a `.hex`
file and click **Nahrát a spustit**. The uploader sends `LOAD`, waits for
the iHEX prompt, transfers the records, and checks for the firmware's `iHEX OK.`
response. It does not send the bootloader's `h` command. For a contiguous
program image in `$0200–$5FFF`, it then saves the loaded region to the RAMDisk
using the filename (up to 8 characters) and runs it. If that name already
exists, it selects a free suffixed name. Non-contiguous or out-of-range HEX is
loaded but not automatically saved or run. Each saved program uses a RAMDisk
entry and space; use `DIR` and `FREE` to inspect it.

**Bootloader protocol** (for bootloader sessions; not used by the AppartusOS
Intel HEX upload button):

| Command | Action |
| ------- | ------ |
| `w` | Raw binary upload — exactly 8192 bytes → `$6000–$7FFF` |
| `h` | Intel HEX upload (internal RAM `$0000–$7FFF`) |
| `s` | Jump to `$6000` (run program) |
| `m` | Enter EWOZ / WozMon monitor |
| `^R` (`$12`) | Soft-restart bootloader |

---

## Typical Workflow

```sh
# 1. Build firmware
cd Firmware && build_appartus.bat

# 2. Start the Studio and open Firmware/output/APPARTUS_OS.bin
studio\output\p65studio.exe

# 3. Keep AppartusOS at its shell prompt, select a .hex file in uploader.py,
#    and click "Nahrát a spustit" (it sends LOAD, SAVE, and RUN automatically)

# 4. The uploader saves the program to RAMDisk and starts it automatically.
```

---

## Known Issues

| # | Status | Description |
| - | ------ | ----------- |
V11 MMU windows (`$8000–$BFFF`) are not used by the firmware or modeled as RAM
in Studio. RAMDisk and Intel HEX writes are restricted to the internal
`$0000–$7FFF` region. The firmware does not configure a VIA-driven NMI; the
NMI vector remains available for external sources.

---

## Hardware Files

| File | Description |
| ---- | ----------- |
| `Eagle/SBC_65C02_IRQ_BigBoard_v11-2-1.sch` | Current 11.2.1 schematic |
| `Eagle/SBC_65C02_IRQ_BigBoard_v11-2-2.brd` | Current 11.2.2 PCB layout |
| `archive/11_1_1/Eagle/SBC_65C02_IRQ_BigBoard_v11-1-1.sch/.brd` | Legacy 11.1.1 Eagle sources |
| `GAL/gal.pld` | V11 GAL decoder |
| `archive/Firmware_v10_2_1/` | Archived V10 firmware and tools |
| `Eagle/EXP_TMS9918A_V1.sch/.brd` | Legacy TMS9918A ISA video card |
| `Eagle/EXP_GameDuino_V1.sch/.brd` | GameDuino ISA graphics card |

Full hardware documentation (address decoding logic, IC cross-reference, IRQ system) is in [`CLAUDE.md`](CLAUDE.md).

---

## License

See [`Firmware/LICENSE`](Firmware/LICENSE).
