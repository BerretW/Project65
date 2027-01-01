# Project65 Studio

## CLI for automation

`p65studio-cli --interactive ROM.bin` starts a separate emulated machine. It
does not control an already running Studio window or physical hardware. The
process owns the machine until `quit` or stdin EOF. Select hardware profiles
and expansion slots before the ROM path, for example:

```powershell
.\p65studio-cli.exe --board v11-2-1 --pico-slot 15 --interactive ROM.bin
```

Add `--ee0 FILE` (V11) to attach an SPI NOR image on VIA PORTB `/CS0`, as used
by [AppartusOS V12](../../docs/p65/V12_KERNEL.md); a missing file is created
erased and writes are stored in it. `nor attach CS PATH` / `nor detach CS`
manage `/CS0`-`/CS4` in an interactive session. In Qt, use **Board → Attach EE0
flash image...**.

`--board` accepts `v10` (default), `v11` (11-1-1 compatibility), or
`v11-2-1` (BigBoard 11-2-1); the v11 options `--pico-slot`
assigns PicoVGA to CS3–CS15. Other expansion slots are open bus.
Add `--exram` to enable the optional V11 EXRAM model. It provides 32
16 KiB banks in `$8000-$BFFF`; writes to `$C080-$C09F` select a bank by address.
That register range reserves CS8 and CS9 and conflicts with any device mapped
there. The model is disabled by default. `--exram-banks 8` (CLI only,
implies `--exram`) models the 128 KiB card instead: only bank bits 0-2 reach
the SRAM, so banks 8-31 mirror banks 0-7, as with
[`hardware/CPLD/exram_cpld.v`](../../hardware/CPLD/exram_cpld.v). In Qt, use **Board → Attach
EXRAM** and **Inspect EXRAM bank...**. **File → Import P65 into EXRAM...**
validates and copies a version 2 image into physical banks 0 to n-1 without
registering it with the firmware's module manager, so `XRUN` and `XLIST` do not
see it and it overwrites whatever those banks held. Its optional raw debug jump
does not set up a firmware return frame. For normal launch, send a `.p65`
through the uploader and click **Run P65 (XRUN)** on an EXRAM AppartusOS ROM;
that runs the most recently loaded module.
**Set EXRAM bank breakpoint...** stops only when both the selected bank
and logical address match. **Export P65 copy / flash
image...** makes an unpadded SD copy or an `$FF`-padded flash image.
Add `--pga-sd-volatile` with a V11 board and `--pico-slot` to attach a blank,
formatted in-memory SD image to PicoVGA. Its files survive CPU reset but are
lost when the process exits or the board is reconfigured. Host-directory
synchronization is not implemented. The model includes the card's bus behaviour:
a write to `$C0FE` is applied a few instructions later, so an immediate read
returns the old value, and the `$C0FF`
[ordering fence](../../hardware/picovga/PGA2350-SD.md#ordering-fence-required-by-project65)
forces it. `--pga-sd-legacy` models card firmware without the fence.
For V11, `--gal-config PATH` loads a CUPL `.pld` source before emulation;
without it, the current [GAL decoder](../../hardware/GAL/gal.pld) is embedded as the default. The `status`
response also reports the active GAL configuration name.
The `status` response includes the selected board and its internal RAM size.
RAM writes and loaders are bounded by that profile (`$0000–$BFFF` on v10,
`$0000–$7FFF` on v11).
Send one command per line to stdin and read one JSON object per line from
stdout. Each response is flushed immediately. Successful responses have
`"ok":true`; errors have `"ok":false` and `"error"` and do not end the
session. Startup errors go to stderr with a nonzero exit code.

Addresses and register values are hexadecimal (optionally prefixed with `$`
or `0x`); counts are decimal. Numeric JSON values are decimal. File paths in
`load-bin` and `load-hex` consume the rest of the line, including spaces,
without quotes. Byte strings are contiguous hexadecimal pairs.

| Command | Effect |
|---|---|
| `status` | CPU registers, cycle and instruction counters, halted/waiting flags |
| `reset` | Reset CPU and PicoVGA using the loaded ROM; RAM and other device state remain |
| `step COUNT` | Execute up to COUNT steps, ignoring breakpoints |
| `run COUNT [ADDRESS]` | Execute up to COUNT steps, stopping at a breakpoint or before ADDRESS |
| `break ADDRESS on\|off` | Add or remove an execution breakpoint |
| `break-bank BANK ADDRESS on\|off` | Break at a logical address only when the EXRAM bank matches |
| `set pc\|a\|x\|y\|sp\|p VALUE` | Set a CPU register; PC cannot change while WAI or STP is active |
| `read ADDRESS COUNT` | Non-invasive inspection; up to 4096 bytes as numbers or `null` for unmapped addresses |
| `write ADDRESS HEX` | Write bytes to internal RAM (range depends on board profile) |
| `load-bin ADDRESS PATH` | Load a binary directly into RAM |
| `load-hex PATH` | Validate and load Intel HEX directly into RAM; report its entry point without changing PC |
| `load-p65 PATH` | Validate and copy into EXRAM; report entry without changing PC or firmware metadata |
| `read-bank BANK ADDRESS COUNT` | Inspect a physical bank without switching it |
| `sd-import NAME PATH` | Add a new root file to an idle volatile SD image (`sd-import-p65` also validates the P65) |
| `sd-fault reset\|short OPCODE` | Once, at the next packet with this decimal opcode: reset the PicoVGA, or shorten the transfer |
| `fdc on\|off\|insert PATH\|eject\|save PATH\|wp 0\|1` | Optional polled 82077AA model at `$C0E0` with one read/write 360/720/1200/1440 KiB drive (not cycle accurate). Writes remain in the emulated image until explicitly saved. |
| `fdc fail LBA COUNT\|fail-missing LBA COUNT\|fail-write LBA COUNT` | Inject read CRC, missing sector (readable ID), or write errors. |
| `fdc double-step 0\|1` | Select 360 KiB media in a 1.2 MiB HD drive (300 kb/s, physical double step). |
| `fdc empty-mode 0\|1\|2\|3` | Simulate empty drive: no index/timeout (0), immediate missing ID (1), not-ready (2), or CRC-like sector error with no readable ID (3). |
| `disassemble ADDRESS` | Decode one instruction without I/O read side effects |
| `serial-send HEX` | Queue bytes for the emulated ACIA input |
| `irq LINE 0\|1 [ACK_HEX]` | Test-only V11 IRQ2–7 assertion/deassertion; optional I/O write address clears the asserted line |
| `serial-read COUNT` | Remove up to COUNT bytes of ACIA output; returns `hex` |
| `video` | Return the 40×25 PicoVGA character and attribute memories as `characters_hex` and `attributes_hex` |
| `video-log on\|off\|fences` | Enable or disable capturing PicoVGA events (off by default); `fences` returns the captured `$C0FF` writes as `hex` |
| `sprite-log COUNT` | Inspect up to 256 captured sprite commands, including positions, visibility and bitmap bytes |
| `quit` | Return a response and exit |

`run` and `step` are bounded to 10,000,000 steps per request and return
`steps`, `reason` (`limit`, `breakpoint`, or `halted`) and `registers`.
WAI still advances the machine's timers during these steps. The machine is
otherwise paused between commands: after `serial-send`, run it before reading
its response. Direct RAM loading bypasses the serial bootloader, so it can
overwrite a running OS. HEX records are validated before any RAM write, and
I/O and ROM addresses are rejected. Serial reads are destructive; memory and
video inspection are not. Serial output and screen bytes can contain arbitrary
values and should be treated as data by an AI client.

For example, from PowerShell:

```powershell
@('run 500000', 'serial-read 65536', 'serial-send 5645520D',
  'run 500000', 'serial-read 65536', 'quit') |
  .\output\studio\p65studio-cli.exe --board v11-2-1 --interactive .\output\firmware\APPARTUS_OS.bin
```

`5645520D` is ASCII `VER` followed by carriage return. A client can instead
keep the process open, send the next command after parsing each JSON line,
and use the returned data to decide what to do next. The existing
`p65studio-cli ROM.bin INSTRUCTIONS` one-shot interface is unchanged.

The Qt desktop is the original Project65 Studio; [Studio2](../Studio2/README.md)
has a separate desktop and CLI. The original Studio board toolbar selects
BigBoard 10-2-1 or 11-1-1. The 11-1-1 item is the compatibility label for the
shared V11 bus used by active 11-2-1/11-2-2 hardware. For V11,
**Board → Edit I/O device map...** assigns
the ACIA, onboard VIA, IRQ latch, and PicoVGA to CS0–CS15 within the active I/O
page; PicoVGA defaults to CS15 to match the current firmware. Each slot is a
16-byte register window. Duplicate assignments are rejected.
With PicoVGA mapped, **Board → Enable volatile SD card...** attaches a blank
in-memory FAT image for firmware SD commands. It is not synchronized with host
files and is discarded when the board is reconfigured or Studio exits.
V10 keeps its fixed hardware map. Use **Board → Load GAL PLD source...** to load
an edited V11 decoder without rebuilding the Studio. The source must retain the
BigBoard 11-1-1 physical pin
assignments and the `RAM_CS`, `MMU_A`, `MMU_B`, `ROM_CS`, and `IO_CS` output
signals; the emulator checks that wiring before applying it. The parser
supports combinational CUPL equations using signal names, `!`, `&`, `#`,
parentheses, and `0`/`1`. It loads source equations, not JEDEC fuse files or
GAL timing behavior. `A8`–`A15` and `RW` come from each CPU access; `PHI2` and
`RESET_N` are high, and `WRITE_LOCK` remains asserted. Invalid configurations
leave the active mapping intact.
The selected outputs drive V11 RAM, MMU, ROM, I/O, and read/write-strobe
decoding. Overlapping chip selects are treated as an open bus. Changing `IO_CS`
relocates the selected I/O page; the device map assigns each modeled device to
a distinct 16-byte slot within that page.
TMS9918A and SAA1099 cards are not emulated and their chip-selects are open bus.
It accepts an 8 KiB ROM for v10, and an 8 or
16 KiB ROM for v11. It provides a RAM binary loader, instruction-level
Run/Pause/Step/Reset, live W65C02 registers, a memory view, and a separate
PicoVGA window. RAM bytes can be edited and the selected board's internal RAM
saved as a binary. **File → Save RAM range** exports an inclusive internal-RAM range.
**File → Save ROM** exports the currently loaded ROM image; EEPROM
programming and persistence are not modeled.
The CPU panel counts fetched instructions separately from cycles; WAI idle
and stopped CPU steps do not add instructions. Both counters are cumulative
across CPU resets. It also shows register values in decimal and binary and
the previous distinct value in displayed snapshots (not every instruction).
**Debug → Edit CPU register** pauses execution and edits A, X, Y, SP, P or
PC. The reserved P bit 5 remains set; PC cannot be edited during WAI or STP
without first resetting the CPU.
**Debug → Set CPU flag** pauses execution and changes just one of N, V, D, I,
Z or C, preserving the other current flags.
The positions and visibility of debugger docks and the geometry of the main
and video windows are saved in the current user's Qt settings on exit and
restored on the next launch.
The Memory breakpoints panel stops after the first instruction (or interrupt
entry) containing a selected read or write to an address or inclusive range,
and reports the first matching
address, value and direction. Opcode fetches and I/O accesses count; debugger
inspection and edits do not. This uses the accesses actually modeled by the
instruction-level core, not unimplemented dummy bus cycles. Up to 64 ranges
can overlap; removing one does not remove another.
While running, the CPU panel also reports measured effective cycles per
second over approximately half-second intervals.
Execution runs on a worker thread. The existing Project65 bus and devices
provide the state; the GUI does not invent register or video values.
The Disassembly tab decodes the current W65C02 instruction and subsequent
instructions, follows PC by default, and supports navigating to a hex address.
Select a branch, direct JMP or JSR line and choose **Go to target** to follow
its known destination; indirect targets are not guessed.
**File → Save visible disassembly** exports the current 16 displayed rows.
**Run to cursor** stops before fetching the selected instruction; **Debug →
Run until address** accepts an explicit hexadecimal address. Both leave
persistent breakpoints unchanged and stop early if another breakpoint fires.
**Step over** runs a JSR until its return address and original stack pointer
are reached, respecting other breakpoints. Other instructions, or code
executing from I/O space, use a single step instead. As with the physical
8-bit stack, arbitrary SP manipulation or stack wrap can make call depth ambiguous.
It reads memory without device side effects and marks unavailable bytes as
unknown. Reserved NOP lengths reflect the current emulator's behavior.
The Stack tab shows the real `$0100–$01FF` bytes and current SP; it does not
infer call frames or return addresses.
The PicoVGA memory tab shows the 1000 character and attribute cells without
changing the device's current memory address. **View → Edit PicoVGA cell**
pauses execution and edits both bytes directly, without invoking bus writes
or changing the PicoVGA address register.
The **PicoVGA writes** panel optionally records the latest 2048 CPU writes
to its mirrored register range and displays the newest 256. Each row shows
the address, register, byte and CPU cycle at the start of the instruction.
The panel also retains up to 256 decoded sprite commands, their parameters,
bitmap bytes, model acceptance or rejection, and counts over retained
commands. Command timestamps refer to the instruction writing the final byte.
Recording and clearing are explicit; the logs survive CPU reset. Model
acceptance is not proof of acceptance by physical hardware.
The I/O registers tab displays non-invasive VIA1/IC18, VIA2/IC16, ACIA,
PicoVGA and IRQ-latch values from the current emulated device models.
The **VIA pinout** tab visualizes the selected W65C22's PA/PB pins and CA/CB
control lines. Pins configured as inputs are virtual switches that drive the
emulated external level; output pins are read-only LEDs showing the current
logic level. CA2/CB2 direction follows PCR and, for CB2, the active shift
register mode. Board 10-2-1 offers both VIAs; board 11-1-1 shows its single
VIA at `$C010`.
**Watch bytes** tracks up to 64 hexadecimal addresses using the same
non-invasive access; unmapped addresses display `--`. Expressions and
stop-on-change watches are not yet supported.
Enable **Trace** to record up to 4096 executed instructions; the panel shows
the latest 256, with registers and total cycles after execution. Breakpoints
and WAI idle do not create entries. Trace survives CPU reset until cleared;
**File → Save instruction trace** exports all retained entries as CSV. Cycles
are decimal; PC, opcode and registers are hexadecimal. This is not a
bus-cycle trace or time-travel recording.
The ACIA panel retains connection and upload controls in the main window.
**Open terminal** (also available from **View → Serial terminal**) opens a
separate resizable serial window with scrollback, font-size controls and the
selected target. By default, type directly in its output area; AltGr and the
numeric keypad work as well as Enter (CR), Backspace, Tab, Escape, arrows and
Ctrl+A–Z. Turn off **Send keys immediately** to edit a line and send it with
Enter. **Auto-scroll** follows new output by default; turn it off to read
earlier output. **Encoding** applies to both transmitted and received text: Latin-1 is
the default for compatibility; select UTF-8 for Czech diacritics when the
target supports UTF-8. Existing SBC firmware may only understand ASCII.
Closing the terminal only hides it; the connection, upload and received
output continue, and the window can be reopened without losing its contents.
Its size, position and visibility are saved on exit. This is a plain-text
serial terminal, not a full ANSI/VT terminal emulator. It uses the existing ACIA
model when **Internal emulator** is selected. Select **Serial hardware**,
refresh and choose a COM/serial port, then connect at 19200 baud, 8N1; **TCP**
connects to a separate emulator or serial bridge. The terminal and uploader
share the selected connection; debugger and PicoVGA panels always show the
internal emulator, not the physical device. TCP connects to an external serial
server or bridge, not another Project65 emulator. The host input queue is
limited to 65536 bytes; writes that do not fit are rejected with an error.
**Upload program** supports the uploader's 8192-byte bootloader BIN (`w`,
then use **Start $6000**), AppartusOS Intel HEX (`LOAD`), and numbered BASIC
source. The raw bootloader BIN has no target acknowledgement;
queued bytes do not prove receipt. HEX is validated before sending and
normalized to 16-bit data records; writes to I/O or ROM (`$C000–$FFFF`)
require confirmation because they can change device state or persistent memory.
Other flat BIN files must be linked at `$1800` (maximum 17,920 bytes).
Studio converts them to Intel HEX for AppartusOS. For an exactly 8192-byte
AppartusOS game, select its HEX instead to avoid the raw bootloader protocol.

**Run after LOAD** applies to contiguous images with no start record or a
start record matching the first address. Up to 7920 bytes, Studio uses
DIR/SAVE/RUN as before for `$0200–$5FFF` images. Larger games must fit
`$1800–$5DFF`; Studio waits for each record acknowledgement and sends
`GO` with the first address. Use the updated AppartusOS ROM. These games
replace BASIC workspace, not RAMDisk files, and do not appear in `DIR`.
Uncheck the option to load only. Save BASIC work before uploading.
BASIC offers two modes. **BASIC: convert to RAMDisk from shell** converts the
source on the host, transfers Intel HEX records at the AppartusOS shell prompt,
and saves a uniquely named RAMDisk file. Enter `BASIC` and use `LOAD name`
as reported by Studio; it replaces the program without running it. The transfer
overwrites the working RAM at `$2000`, needs a free directory slot and enough
RAMDisk space (at most 7920 bytes), and requires current firmware. The file is
marked `[DAT]`; use BASIC `LOAD`, not shell `RUN`, which executes machine code.
**BASIC: enter text at BASIC prompt** keeps
the original per-character echo and line-prompt upload; it merges with the
existing program. Both modes uppercase text, including quoted strings.
The main ACIA
panel offers WozMon (`m`) and bootloader restart (Ctrl+R) buttons. During transfer,
terminal input is blocked; cancellation stops further chunks but already
queued bytes can still arrive and the target may need a reset. Uploads require
the target firmware to be running at the corresponding prompt. Real serial
hardware has not yet been tested.
The Execution breakpoints tab supports adding/removing addresses. Run stops
before fetching a matching instruction, including at an interrupt handler.
Use Step to execute a stopped instruction before resuming.

The Speed selector targets 0.1×–10× of a 1 MHz clock, a custom 1–100000000 Hz,
or unlimited execution.
Pacing uses emulated instruction cycles and monotonic wall time; the requested
rate is a target, not a guarantee when the host cannot keep up. The custom
setting controls pacing and does not reconfigure the individual models' clock
assumptions. Long delays
have bounded catch-up. The C++ CPU passes external functional suites, but
instruction timing and device models have not been fully verified; it is not
bus-cycle accurate. V11 evaluates the loaded GAL equations for address decode
and PicoVGA chip-select.
The VIA models ports, handshake/control lines, timers, interrupts and shift
register; host-side board APIs can drive its input pins. The Studio does not
emulate the PS/2 keyboard microcontroller or the TMS9918A/SAA1099 cards.
The shared PicoVGA A7-1024Tiles model (API ID `$A6`) supports 256-color palette
tables, RGB333/RGB332 bitmap, two scrolling 64×64 tilemaps backed by a 32 KiB
atlas of 1024 8×8 tiles, 256 sprites and terminal/HUD layer. Map entries use
tile ID bits 0–7 in the first byte, palette bits 0–3 and ID bits 8–9 in bits
4–5 of the second byte. Tile ID 0 is drawable; pixel index 0 is transparent.
The graphics/response registers and fences work with or without a mounted
emulated SD image. The renderer is shared with Studio2; it is a logical 320×240
preview, not a physical VGA timing model. Audio synthesis and the complete
direct sprite-register interface remain outside the scope of the emulator.

## Requirements

- CMake 3.22+ and a C++20 compiler.
- Qt 6.4+ Widgets, SerialPort and Network for the desktop; no Qt is needed for headless builds.

The Windows build, GUI ROM-load handler, stepping, serial output and video were
tested locally. The native file-selection dialog and Linux build still need
independent verification.
To additionally exercise an 8 KiB V10 AppartusOS ROM fixture through the desktop
serial input, set `P65_TEST_APPARTUS_ROM` to its absolute path before running
CTest. The optional test waits for the shell prompt and sends `VER`.
It also runs a small RAM program calling the ROM's `OS_FOPEN`, `OS_FPUTC`
and `PICO_PUTC` entries and checks the resulting PicoVGA text memory.
Set both `P65_TEST_PICO_HEX` and `P65_TEST_PICO_BIN` to absolute paths of
`pico_stress.hex` and `.bin`, built from the
[archived V10 example](../../archive/pre_v12/examples/vga_test/), to additionally
compare the real `$3100` HEX image against its binary byte-for-byte.
With `P65_TEST_APPARTUS_ROM` and `P65_TEST_PICO_BIN` set, the CTest machine
test also boots the ROM with the C++ CPU and executes the stress binary in
both PicoVGA protocol modes, checking video memory and serial completion.
On Windows, install CMake, Visual Studio C++ build tools, and Qt 6 with
Widgets, Network and SerialPort. From the repository root:

```powershell
.\build_studio.bat C:\Qt\6.8.3\msvc2022_64
.\output\studio\p65studio.exe
```

The Qt directory argument may be omitted when CMake can find Qt (for example
through `CMAKE_PREFIX_PATH`). The script creates a Release build in
`output\studio\build`, places `p65studio.exe` and `p65studio-cli.exe` in
`output\studio`, and deploys their Qt runtime dependencies there. It does not
run the full test suite, but checks that the deployed app starts without Qt on
`PATH`. The Microsoft Visual C++ Redistributable may also be needed to run
the application on another computer.

Alternatively, from a Visual Studio Developer PowerShell with Qt in `CMAKE_PREFIX_PATH`:

```powershell
cmake -S emulators\studio -B output\studio-dev -DCMAKE_PREFIX_PATH=C:\Qt\6.8.3\msvc2022_64
cmake --build output\studio-dev --config Debug
ctest --test-dir output\studio-dev -C Debug --output-on-failure
.\output\studio-dev\Debug\p65studio.exe
```

On the tested Czech-localized MSVC/Ninja setup, CMake detected an incorrectly
encoded include-output prefix, so header changes did not trigger every
dependent rebuild. Use a fresh build directory after changing headers if
incremental dependency tracking is affected.

For Ninja the executable is directly in `output\studio-dev`. Qt runtime DLLs must be
on `PATH`; for example, prepend `C:\Qt\6.8.3\msvc2022_64\bin`. The debugger
accepts 8 KiB ROMs for v10 and 8 or 16 KiB ROMs for v11. Choose **Open ROM**,
then **Run** or **Step**. **Load RAM** loads a binary entirely within the
selected board's internal RAM, optionally setting PC to its load address.
The Memory panel accepts a hexadecimal address and inspects device registers
without read side effects; unmapped locations display `--` in hex and `?` in
the ASCII preview. Non-printable bytes appear as `.`. **Edit RAM byte** pauses execution, and
**Save RAM** writes the complete internal RAM for the selected board.
Close the PicoVGA window without stopping the machine and reopen it using
**PicoVGA**. Use **View** to toggle fullscreen or save the current native
320×240 framebuffer as PNG; F11 and Escape work in the video window. **View →
Integer PicoVGA scaling** uses an integer number of physical display pixels per
framebuffer pixel, preserving aspect ratio and centering the image. When the
window is too small for 1:1 physical pixels, it falls back to proportional
downscaling. **Smooth PicoVGA scaling** optionally enables Qt's smooth filtering.
The default remains proportional nearest-neighbor scaling.
**PicoVGA always on top** requests a topmost video window; actual stacking
depends on the operating system and window manager.
**PicoVGA sprite protocol** switches between the default newer ESC-packet
firmware and the documented text-only firmware. Switching pauses the CPU and
clears sprite state and incomplete packets; the selection survives reset.
Video scaling, filtering, always-on-top and protocol selections are restored
when the desktop is reopened.
**Import/Export PicoVGA memory** transfers a 2000-byte binary image: 1000
character bytes followed by 1000 attribute bytes, each in row-major order.
Import pauses execution and edits memory directly without issuing bus commands
or changing the PicoVGA cursor, address or control registers.

**File → Load Intel HEX** loads addressed data records into RAM without a
restart. Checksums, record lengths, EOF, overlapping records and the
selected board's internal-RAM boundary are validated before any data is written.
Extended segment and linear addresses and start-address records are accepted
only when they resolve to the 16-bit CPU address space; data must fit RAM.
An optional PC change uses the start record, or the first data record when no
start is supplied. Reset a CPU in WAI or STP before changing PC. Input files are
limited to 1 MiB; blank lines and CRLF line endings are accepted.
**File → Load PRG** accepts a nonempty binary prefixed with its 16-bit
little-endian load address. Its payload must fit in RAM; the same optional
PC and WAI/STP restrictions apply.
**File → Load Motorola S-record** accepts S1/S2/S3 data, optional S0 and
S5/S6 records, and an S7/S8/S9 start record. Checksums, record counts,
overlaps and address ranges are validated before writing. Data must fit RAM;
the start address must fit 16 bits. Input is limited to 1 MiB.
Closing the main window stops the application. Reset currently
resets the CPU and PicoVGA, not all other peripherals.

For a Qt-free build use `-DP65_BUILD_GUI=OFF`. The headless executable runs
an exact maximum number of instruction steps and prints actual register state:

```powershell
.\output\studio-dev\Debug\p65studio-cli.exe --board v11-2-1 .\output\firmware\APPARTUS_OS.bin 1000
```

Memory peeks use non-invasive inspection rather than triggering device side
effects. PicoVGA starts blank and follows the behavior and limitations
documented in the [PicoVGA reference](../../hardware/picovga/PicoVGA-dokumentace.md).
`EmulatorCore` contains the C++ W65C02 and
board/peripheral models and is independent of Qt. The CPU models instruction-
level accesses, not dummy bus cycles; reserved NOP behavior and instruction
timing still need independent hardware-level verification.

To build and test just the C++ CPU without Qt:

```powershell
cmake -S emulators\studio -B output\studio-cpu -DP65_CPU_ONLY=ON
cmake --build output\studio-cpu --config Release
ctest --test-dir output\studio-cpu -C Release --output-on-failure
```

## Optional CPU functional tests

The external [Klaus Dormann tests](https://github.com/Klaus2m5/6502_65C02_functional_tests)
are GPL-3.0 and are not bundled. Obtain the upstream 64 KiB
`6502_functional_test.bin` and `65C02_extended_opcodes_test.bin` separately.
The images tested here have SHA-256 hashes, respectively:

```
FA12BFC761E6F9057E4CC01A665A7B800FF01AE91F598AF1E39A1201D01953FD
10A2A07FA240666FA610C46ACCEBE8D42B1000FEEF3AAE619DA15A8D152869B2
```

```powershell
$env:P65_KLAUS_6502_BIN = 'C:\tests\6502_functional_test.bin'
$env:P65_KLAUS_65C02_BIN = 'C:\tests\65C02_extended_opcodes_test.bin'
ctest --test-dir build-cpu -C Release -R '^cpp-cpu$' --output-on-failure
```

The external functional tests use a flat 64 KiB test bus, not the Project65
device map. The provided extended test skips WAI and STP; interrupt timing and
cycle-accurate bus behavior are not established by these tests.

The 82077AA model also accepts native MFM FORMAT TRACK ($4D) for inserted PC
images, checks CHRN and write protection, and exposes the disk-change latch
on DIR bit 7. It does not emulate FM/GCR surfaces or physical head damage.

### Full-screen serial applications

SHELL.P65 terminal ABI applications such as TERMTEST.P65 use an 80x24 ANSI
alternate screen with colors and decoded function/navigation keys. The
original transcript and its encoding/scrollback are kept separately.
The terminal automatically switches views on DEC ?1049h/l; use Return to
serial transcript for local recovery if the program crashes.

The CLI command `text80` enables emulation of the optional RP2350 native text capability (A6 response bank 12). Use before boot with SD enabled; `video` then returns the active width and matching character/attribute buffers. The default CLI and desktop model remain 40 columns.
