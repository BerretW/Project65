# Project65 V11 firmware

The active firmware targets BigBoard 11-2-1/11-2-2 (with the V11 hardware map
shared with 11-1-1). The previous firmware tree,
including V10-specific tests, builds and release artifacts, is preserved in
[`archive/10_2_1/Firmware_v10_2_1/`](../archive/10_2_1/Firmware_v10_2_1/).
For a shareable application and game programming reference, see the
[Project65 developer guide](docs/GAME_DEVELOPER_GUIDE.md).

## Builds

Install cc65 (`cc65`, `ca65`, `ld65`) on `PATH`, then run from the repository root:

```bat
build_minimal.bat
build_appartus.bat
```

The scripts resolve their sources and outputs relative to the repository root,
not the caller's directory.

Both produce a 16 KiB image for one 39SF010 bank. The linker places firmware
from `$C100`; the first `$100` bytes are `$FF` because `$C000-$C0FF` is the I/O
page:

- `output/firmware/MIN_ROM.bin`: ACIA bootloader, EWOZ monitor and Intel HEX loader.
The AppartusOS build menu selects exact feature sets (no environment variables
needed). For unattended builds, pass the profile letter:

| Profile | EXRAM/P65 | BASIC | Shell | VFS | PACK | ROM filename |
|---|---|---|---|---|---|---|
| A | No | ROM | ROM | Read | ROM command | `APPARTUS_OS.bin` |
| B | Yes | ROM | ROM | No | No | `APPARTUS_OS_EXRAM_COMPACT.bin` |
| C/D | Yes | ROM | ROM | Read | No | `APPARTUS_OS_EXRAM.bin` |
| E | Yes | P65 | ROM | Read/write + providers | RDPACK.P65 | `APPARTUS_OS_EXRAM_EXTERNAL_BASIC.bin` |
| F | Yes | P65 | P65 + recovery monitor | Read/write + providers | RDPACK.P65 | `APPARTUS_OS_EXRAM_EXTERNAL_SHELL.bin` |
| R | Yes | ROM | ROM | No | RDPACK.P65 | `APPARTUS_OS_EXRAM_RDPACK.bin` |

D is the historical alias of C. E/F include IRQD/IRQA and stuck IRQ
containment. FDC and FAT12 remain separately loaded P65 modules.
For the current EXRAM machine, choose F (see the
[external shell guide](../docs/p65/EXTERNAL_SHELL.md)).

```bat
build_appartus.bat F
build_appartus.bat E 2
build_appartus.bat F 4 --config
build_appartus.bat --list
```

The interactive clock selection defaults to 4 MHz after eight seconds.
Named profiles ignore inherited feature/clock flags; optionally supply
2, 4 or 8 MHz as the second argument. C/D fit only at 2 or 4 MHz.
The 2/8 MHz filenames include a suffix so they cannot overwrite the 4 MHz
ROM. Every successful build writes a matching `.build.txt` configuration,
`.map` file and separate listing directory under `output/firmware/appartus/`.
The `--config` option prints the effective parameters without building.
For deliberately custom legacy environment flags, use `build_appartus.bat ENV`.
Non-interactive CI without arguments also retains that compatibility mode.
AppartusOS also uses the space between its fixed jump table and the interrupt
vectors; jump-table additions must leave room for the `ROMTAIL` segment.

## Optional ROM features

`P65_ENABLE_VFS` and `P65_ENABLE_PACK` accept `0` or `1`. They default to `1`
in the standard profile and `0` in the EXRAM profile. Disabling VFS preserves
its fixed jump-table addresses; its calls return carry set rather than shifting
later entries. VFS covers the `OS_FOPEN` descriptor calls and the
[`OS_VFS`](../docs/p65/VFS_ABI.md) read API for `SD:/` and `RAM:/` paths.
`XLOAD SD:/…` works with or without it. `P65_ENABLE_PACK` adds the `PACK` shell command in the standard
profile. In the EXRAM profile there is no command; instead the ROM exports the
[`OS_RD_MAINT`](../docs/p65/EXRAM_KERNEL_API.md#ramdisk-maintenance) service
used by [`RDPACK.P65`](../examples/p65/README.md#rdpackp65-compact-the-ramdisk).

BASIC `AUTO` and `RENUM` are not in any ROM. They are provided by the
`BASICEXT.P65` [BASIC extension](../docs/p65/BASIC_EXTENSION_ABI.md), which
needs an EXRAM card and EXRAM firmware. `VCLS`, `VCOLOR`, `VLOCATE`, `VPUT`
and `VPRINT` are also provided by that package and require the resident
`PICOVGA.P65` text-graphics provider.

All options fit together in the standard profile. In the legacy EXRAM profile `PACK`
and VFS no longer fit together, so profile D is the same as C. E/F support both.
Every successful `build_appartus.bat` build automatically reports free ROM
using [rom_report.py](../tools/rom_report.py) and saves the same report in
the profile's `.build.txt` manifest. Python 3.9+ on PATH is required.
The report verifies the gaps against the linked binary and distinguishes
`main` (space below $FF00 available to normal code/data) from `tail`
(fixed ABI/vector area; not normal code space). `free` is their sum.
The reserved I/O page $C000-$C0FF is excluded. It also reports BSS and
zero-page usage. `--config` does not build or report a ROM budget.
Historical numbers are in the [memory budget](../docs/p65/EXRAM_MEMORY_MANAGEMENT.md#budget).
See the [VFS 2.0 ABI and rollout](../docs/p65/VFS_ABI.md) for what is
implemented and the next storage phases.

The PicoVGA card is detected through its API ID register (`$C0FF` = `$A4`-`$A6`).
For an old card without that register, assemble `picovga.asm` with
`-D P65_PICOVGA_ASSUME=1`.

`tests/test_feature_profiles.py` checks that `AUTO` and `RENUM` are absent,
`PACK` is disabled and VFS returns its error stubs; supply a separately built
ROM for each profile.

JP10 statically selects the flash address bits A14-A16. With all three grounded,
these images target bank 0. The 39SF010 has 128 KiB total, but only one 16 KiB
bank is visible to the CPU at a time; these builds produce one full bank, not a
full-chip image, and do not switch banks at runtime. The V11 Studio profile
accepts these 16 KiB bank images (and continues to support legacy 8 KiB images).
The active builds target IC10 (39SF010). IC11 (28C256) shares its ROM select,
read-enable and data bus in the schematic; do not populate both devices together.

## V11 hardware map

| Address | Device |
|---|---|
| `$0000-$7FFF` | 32 KiB internal RAM |
| `$8000-$BFFF` | MMU windows; the optional EXRAM profile uses this window |
| `$C000-$C00F` | R6551 ACIA |
| `$C010-$C01F` | Single W65C22 VIA (IRQ1, parallel port) |
| `$C020-$C02F` | IRQ status latch |
| `$C030-$C03F` | CS3: joystick input on 11-2-1 |
| `$C040-$C04F` | CS4: seven-segment display write on 11-2-1 |
| `$C050-$C07F` | CS5-CS7 decoder outputs are unconnected in the schematic |
| `$C080-$C0FF` | ISA CS8-CS15 expansion windows |
| `$C100-$FFFF` | Selected 39SF010 ROM bank |

## EXRAM and P65

The compact EXRAM profile retains BASIC, Intel HEX, RAMDisk and native SD
commands. Use `build_appartus.bat B` for compact P65, C for legacy VFS,
or E/F for the newer kernel with external BASIC.
All firmware profiles use the Rockwell R6551 at 19200 baud,
8N1. The driver polls TDRE before writing each byte.

Up to eight P65 version 2 modules stay resident, each in its own banks:
applications, and [drivers, libraries and services](../docs/p65/P65_MODULE_GUIDE.md)
with interfaces and dependencies:

| Command | Effect |
|---|---|
| `XLOAD filename.P65`, `XLOAD SD:/dir/file.P65`, `XLOAD SERIAL` | load from the A5/A6 SD service or XMODEM-CRC into a free slot and run init |
| `XLIST` | ID, type, bank count and name of every module |
| `XRUN [id\|name]` | run an application (default: the last loaded); it stays resident |
| `XDEL id\|name\|ALL` | shut down and remove one or all modules; `?IN USE` while another module needs it |
| `XINFO [id\|name]` | current and detected bank count, then the list or one module in detail with its interfaces |
| `XMAP` | capacity, current bank, free and used counts and the [owner of every bank](../docs/p65/EXRAM_KERNEL_API.md#bank-map-xmap) |
| `XBANK n` | select a bank (decimal, 0–7 or 0–31) |
| `XTEST` | erase and test all banks; refused with `?EXRAM IN USE` while any bank is owned |

Loading never replaces a resident module; see the
[lifecycle](../docs/p65/P65_APPLICATION_ABI.md#lifecycle) for errors and reset
behaviour. `XINFO` shows the bank numbers in hexadecimal, for example `00/08`
for 128 KiB or `00/20` for 512 KiB; a count of `00` means the probe failed.
`XTEST` erases only after `Y`, and `N` cancels. The confirmation ignores CR/LF,
and any other key repeats the prompt. If the test fails after confirmation,
check that EXRAM is attached. The EXRAM profile lists these commands in `HELP`
(also `?`) and probes at boot; the reversible probe is not a full memory test.
A soft `RESET` or `OS_SHELL` keeps resident modules; the RESET button removes
them. See the [EXRAM API](../docs/p65/EXRAM_KERNEL_API.md),
[P65 format](../docs/p65/P65_FILE_FORMAT.md),
[application ABI](../docs/p65/P65_APPLICATION_ABI.md) and
[serial guide](../docs/p65/P65_SERIAL_UPLOAD.md).

At 4 MHz, all AppartusOS images are 16 KiB. The standard build leaves 5485
bytes between the end of RODATA and the jump table at `$FF00`. The compact
EXRAM build leaves 981 bytes there and profiles C and D only 4. The EXRAM jump table
ends at `$FFAD`. EXRAM profile BSS ends at `$154C` (compact) or `$1596`
(profile D), below application working RAM at `$1800`. No new zero-page
locations are reserved; the loader borrows shell pointers while it owns the
command. Calls into modules use the page-1 stack, not the software stack. Bank
ownership is cooperative: `POKE`, the monitor and direct hardware access bypass
it. The [acceptance procedure](../docs/p65/EXRAM_ACCEPTANCE.md) lists the manual
board tests and all known limitations.

## 11.2 hardware revision

The 11.2.1 schematic and 11.2.2 layout add a joystick input, DMA bus
signals, a 7-segment display and an IRQ/status LED. CS3 and CS4 are not
connected to the ISA slots, but a card decoding those addresses from the
bus can conflict with the joystick or display. The firmware retains its ACIA,
VIA and IRQ-latch addresses. See the [hardware system manuals](../hardware/README.md#manuály-systémů).

Compared with 11.1.1, 11.2.1/11.2.2 uses a fixed 4 MHz system clock instead of
the 32 MHz source and 16/8/4/2 MHz jumper selection. Firmware builds must
continue to use the matching `P65_CPU_MHZ` setting. Studio retains the
`V11_1_1`/`11-1-1` compatibility profile name for the unchanged V11 bus model;
it does not emulate the 11.2 display, joystick or DMA additions.

PicoVGA is assigned to CS15, with its base registers at `$C0F0-$C0F7`;
PGA2350 A5 adds registers through `$C0FF`. Both builds
initialize it during startup, and the minimal build's EWOZ mirrors output to the display. AppartusOS
keeps its serial shell on ACIA and additionally exposes the write-only `PICO`
file device and PicoVGA jump-table calls.

The V11 board has no VIA-generated NMI source. `ROM_NMI_INIT` remains as a
compatibility no-op; the NMI vector is still available to external sources.
Intel HEX data records and AppartusOS RAMDisk save/run operations are checked
against internal RAM. The loader accepts only zero-based Intel HEX type 02/04
records; non-zero extended bases are rejected. The MMU windows are deliberately
not treated as RAM.

### Running a game larger than the RAMDisk

At the AppartusOS prompt, use `LOAD` to receive Intel HEX, then `GO 1800`
to call the entry point at `$1800` (hex, no `$` prefix). `GO` accepts
`$1800–$5DFF` (`$1800–$7DFF` in an EXRAM build with a card) and returns to the
shell on `RTS`. It does not validate the code at that address. Use it only after
a successful transfer.

Keep the image and working data inside this 17,920-byte window (26,112 bytes
with a card), above OS variables and below the reserved software stack. This
reuses BASIC program and array memory: save BASIC work before uploading. `LOAD`
itself is not restricted to the game window. No copy is made in the RAMDisk
data area, so `DIR` does not list the game. See the [SHMUP demo](../examples/shmup/README.md).

## AppartusOS IRQ timing

AppartusOS reserves the VIA's T1 timer and uses its IRQ1 in free-running mode:
one interrupt per nominal 10 ms system tick (100 Hz). An 8 MHz build needs two
interrupts per tick because T1 has only 16 bits. The build's `P65_CPU_MHZ` must match the actual CPU/VIA
clock. This interval has been tested in Studio, not measured on real hardware.
The minimal build does not provide this tick. Existing `ROM_DELAY` software
delays and polling I/O are unchanged.

Assembly programs can call `OS_TICK_READ` (`$FF6C`, defined in
`src/kernel_api.inc`) to read the 16-bit count atomically: A returns the low
byte and X the high byte; Y and the caller's interrupt mask are preserved.
The count wraps modulo 65536, approximately every 655.36 seconds. For example,
this busy-waits for at least 20 ticks (about 200 ms), provided the loop is
polled at least once every 20 ticks:

```asm
    JSR OS_TICK_READ
    STA start_tick
wait_tick:
    JSR OS_TICK_READ
    SEC
    SBC start_tick
    CMP #20
    BCC wait_tick
    ; ... continue ...

start_tick: .res 1
```

In normal game loops, compare elapsed time and update when due instead of
busy-waiting. For longer intervals, subtract the full 16-bit values modulo
65536 and poll before the counter wraps.

The ISR saves registers and only acknowledges VIA T1. Programs must not
reconfigure or use T1, and must leave CPU IRQs enabled for the clock to run.
The OS disables T1's PB7 output mode; the remaining VIA functions are not
reserved by the tick.
Timer expirations can coalesce while IRQs are masked or delayed, so long
critical sections lose ticks; this is not a calibrated wall clock. Other IRQ
sources are not serviced by AppartusOS: enabling them or asserting an
expansion IRQ without a suitable handler can prevent foreground execution.

From the repository root, run the timer integration test against a built
Studio CLI and any AppartusOS ROM:

```powershell
python .\Firmware\tests\test_irq_tick.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS.bin --mhz 4
```

Use the `--mhz` value the ROM was built for.
For a serial test on the board, see the
[`irq_tick_test` example](../examples/irq_tick_test/README.md).

## Shell utilities

- `SAVE` creates or replaces a file. The last file grows and shrinks in place and
  its space is released when it is deleted; other files keep their block when the
  new data fits and otherwise move behind the last file. Nothing changes on the
  disk when a check fails. A file held open by a descriptor cannot be replaced or
  deleted (`?CLOSE FILES FIRST`).
- `RUN` refuses `[DAT]` files, damaged entries and programs that would not fit in
  `$1800-$5FFF` (`$1800-$7EEF` in an EXRAM build with a card).
- `PACK` compacts live RAMDisk files and reclaims the remaining gaps. Close all open RAMDisk file descriptors first.
  The command validates directory extents before moving data and rejects
  corrupt or overlapping entries without modifying the disk. EXRAM builds have
  no `PACK` command; ROMs built with `P65_ENABLE_VFS=0` and `P65_ENABLE_PACK=1` use
  [`RDPACK.P65`](../examples/p65/README.md#rdpackp65-compact-the-ramdisk),
  also on a board without a card, where it answers `?NO PACK SERVICE` and
  packing is not available.
- `DUMP start end` displays an inclusive range in hex and ASCII, 16 bytes per
  row. Both arguments are one to four hexadecimal digits. Only internal RAM
  `$0000-$7FFF` or ROM `$C100-$FFFF` may be read, avoiding I/O side effects.
- AppartusOS does not include WozMon. It remains available in the minimal build.

The RAMDisk remains volatile. `PACK` is not a backup and cannot recover data
from overlapping or otherwise invalid entries.

EXRAM builds with a detected card keep the files in EXRAM banks (up to 128 or
512 KiB, 16 files, allocated on demand). The commands are the same, but a
hardware reset empties the disk, and BASIC and native programs get the 8 KiB of
internal RAM: the BASIC program area grows from 12,032 to 20,224 bytes. See
[RAMDisk in EXRAM](../docs/p65/EXRAM_MEMORY_MANAGEMENT.md#ramdisk-in-exram).
Without a card the 8 KiB internal RAMDisk described here is used; EXRAM builds
keep its directory at `$7EF0` instead of `$6000`, with the same 7,920-byte
capacity.

## PicoVGA SD card

The following shell commands use the PGA2350 API A6 SD interface with its
[ordering fence](../hardware/picovga/PGA2350-SD.md#ordering-fence-required-by-project65).
**SD access needs PicoVGA firmware with the fence.** A5 and older A6 firmware
still works as a display, but every SD operation reports `?SD ERROR`; there is no
unfenced fallback. Each SD byte costs several fenced register exchanges, so
transfers are noticeably slower than before. `DIR`,
`SAVE`, `RUN` and other existing commands still address the RAMDisk.

- `SDDIR` lists the SD root; `SDDIR /GAMES` lists that directory. Entries are
  prefixed `F` or `D`. Navigate by specifying absolute paths.
- `SDRUN /GAMES/HELLO.BAS` loads and runs a numbered ASCII BASIC source file.
  CR, LF and CRLF line endings are accepted; a line may contain at most 80
  characters including its number. As with interactive BASIC input, lowercase
  letters, including those in strings, are converted to uppercase. After the
  program ends, `BYE` returns from BASIC to the shell. Loading replaces the
  BASIC program in memory; a failed load can leave it partially replaced.
- `SDLOAD /GAMES/HELLO.BAS` loads the same kind of source without running it
  and enters the BASIC prompt. In BASIC, `SDLOAD "/GAMES/HELLO.BAS"` loads a
  program into the editor; `SDSAVE "/GAMES/HELLO.BAS"` writes its numbered
  listing as CRLF text. `SDSAVE` asks before replacing an existing file; only
  `Y` confirms. A replacement deletes the old file before creating the new
  one, so it is not atomic. Shell `SDSAVE /GAMES/HELLO.BAS` saves the current
  BASIC editor program; enter BASIC, then `BYE`, before using that shell form.
  Shell and BASIC `LOAD`/`SAVE` retain their existing Intel HEX/RAMDisk
  behavior.

The shell accepts at most 63 characters per command including its path. A longer
line is refused with `?LINE TOO LONG` and is not run. The shell adds a missing
leading `/`; paths contain no spaces and follow the PicoVGA FAT 8.3 rules.
The routines mount the card only if its SD service is idle and unowned, then
unmount it after use. Errors are reported as `?SD ERROR`, and as
`?SD ERROR ?NO DEVICE` when no A5 or A6 card answers. A timed-out operation
is not cancelled; do not remove or reuse the card while it may still be busy.
Once it finishes, an assembly program can call `OS_SD_IO` with A=1 to attempt
cleanup; a reset may be needed if recovery fails. Back up the card before testing.

AppartusOS does not currently load bitmap images from SD. Image loading is
deferred until a future PicoVGA firmware can read and display the image itself.

### SD calls for assembly programs

`src/kernel_api.inc` defines `OS_SD_COMMAND`, `OS_SD_OPEN` and `OS_SD_IO` in
the fixed jump table. `OS_SD_OPEN` opens an absolute file or directory path;
`OS_SD_IO` reads up to 128 file bytes into an OS-owned buffer or closes the
session. `OS_SD_COMMAND` exposes the underlying packet protocol, including
directory iteration and metadata. The include documents arguments, error
returns, result acknowledgement and buffer lifetime. `OS_SD_OPEN` and `OS_SD_IO`
fence their own accesses; the packet and response registers are otherwise
unfenced, so a caller of `OS_SD_COMMAND` must run the fence before it reads them.
These routines are
exclusive and non-reentrant; do not mix another SD owner or unacknowledged
commands into a session. The OS zero-page ABI `$40–$53` is fixed by the linker.

SD operations have been tested with a software device model; this does not
establish real-hardware bus timing or reliability.

## AppartusOS BASIC

P65 BASIC supports decimal, `$`-hex and `0b`-binary literals, one- and
two-letter numeric variables, bitwise `AND` / `OR`, `CHR$`, `INT`, `RND` and
non-blocking `GET A$`. It has no graphics statements; EXRAM builds can add
statements with [BASIC extensions](../docs/p65/BASIC_EXTENSION_ABI.md). The
language subset is documented in the [BASIC manual](docs/basic.md). The former
[Space Defender](reference/space_defender.bas) example needs the removed `V*`
commands and is kept as reference.

`WAIT n` waits for `n` nominal 10 ms ticks (`0..32767`); `TICKS()` reads the
16-bit tick counter. BASIC values are signed, so tick values `$8000-$FFFF`
appear negative. Subtraction wraps modulo 65536. The timer must remain enabled
and its hardware timing has not been measured on the board.

After building AppartusOS, run these checks from the repository root with
Python and the built Studio CLI:

```powershell
python .\Firmware\tests\test_sprite_game.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS.bin
python .\Firmware\tests\test_sprites256.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS.bin --map .\output\firmware\appartus_os.map --listing .\output\firmware\appartus\standard\appartus_basic.lst
python .\Firmware\tests\test_os_extensions.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS.bin --map .\output\firmware\appartus_os.map --tick-listing .\output\firmware\appartus\standard\appartus_tick.lst
python .\Firmware\tests\test_ramdisk.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS.bin
python .\Firmware\tests\test_kernel.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS.bin
```

After an EXRAM build, the banked RAMDisk and the BASIC extensions are checked
with:

```powershell
python .\Firmware\tests\test_ramdisk_banked.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS_EXRAM.bin --map .\output\firmware\appartus_os_exram.map --listing .\output\firmware\appartus\exram\appartus_ramdisk.lst
python .\Firmware\tests\test_basic_ext.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS_EXRAM.bin --map .\output\firmware\appartus_os_exram.map --listing .\output\firmware\appartus\exram\appartus_p65.lst
```

The second test (`test_sprites256.py`) runs the unmodified `sprites256.bas`
example and checks every
sprite packet, including IDs 0–255. Displaying all 256 sprites requires the
experimental PicoVGA 256-sprite firmware; the standard firmware and Studio's
sprite model support only 16. The test verifies CPU writes, not physical
display timing or the rendering of 256 sprites.

## Firmware contents

The active tree contains only the two V11 builds, their shared runtime,
PicoVGA/ACIA/HEX support, AppartusOS modules and the two linker configurations.
Legacy V10 chip tests, RAM tests, unused linker configurations, build output
and release packages are archived rather than included in the active firmware.
