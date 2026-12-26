# AppartusOS Refactor Report

## 1. Original state

The baseline EXRAM build was linked in the `master` tree before changes and preserved at
`appartus_os.map` and `APPARTUS_OS.bin` in the session artifact store. The baseline ROM
was exactly 16,384 bytes. The linker reported:

| Module | CODE/RODATA bytes (baseline) |
|---|---:|
| RAMDisk | 824 |
| Shell | 1,681 + RODATA 613 |
| BASIC | 8,667 + RODATA 560 |
| SD driver | 800 |
| P65/EXRAM | 1,063 + RODATA 7 |
| ACIA/ihex/utils/PicoVGA/support | 1,567 |

The original build script forced `P65_ENABLE_EXRAM=1`; BASIC directly knew RAMDisk directory
structures and free pointers, `_bas_save` reimplemented file replacement, `_bas_load`
validated RAMDisk ranges locally, `_bas_getline` duplicated shell line editing, and BASIC
contained direct SD response-register access. `_rd_run` did not check `RDF_RUN`.

## 2. New architecture

The kernel now owns replacement of RAMDisk files: `_rd_save` finds an existing entry,
reuses a fitting storage block, appends a larger replacement, and updates metadata.
BASIC only prepares source data and calls `_rd_save`. `_rd_run` now rejects entries without
`RDF_RUN` and validates the target and source ranges before execution.

A common line editor `_acia_getline` receives an output pointer, maximum length and uppercase
mode. Both shell `_getline` and BASIC `_bas_getline` are thin wrappers. It preserves CR/LF,
ESC, BS/DEL, echo, overflow and backspace behavior.

PicoVGA initialization now detects API IDs `$A4`, `$A5` or `$A6`; missing cards leave output
calls as explicit unavailable errors instead of assuming open-bus behavior. SD terminal
metadata access moved behind `_sd_meta`, removing the BASIC `$C0FE` direct read.

## 3. Duplicate and changed behavior

Removed or consolidated:

- BASIC RAMDisk replacement and free-pointer metadata logic.
- Duplicate shell/BASIC line-editor implementations.
- BASIC direct read of the PicoVGA SD response register.
- Direct BASIC PicoVGA color-register read in `VCOLOR`.
- Forced EXRAM enablement in the AppartusOS build script.

No complete tokenization or POSIX/VFS expansion was introduced; those changes would increase
ROM rather than provide a measured benefit for the 16 KiB image.

## 4. Module size comparison

Measured with the supplied cc65 linker maps.

| Module | Baseline EXRAM | Refactored EXRAM | Delta |
|---|---:|---:|---:|
| ACIA | 101 bytes CODE | 210 bytes CODE | +109 |
| PicoVGA | 53 bytes CODE | 123 bytes CODE | +70 |
| RAMDisk | 823 bytes CODE | 1,073 bytes CODE | +250 |
| Shell | 1,673 bytes CODE | 1,612 bytes CODE | -61 |
| BASIC | 8,667 bytes CODE | 8,646 bytes CODE | -21 |
| SD | 800 bytes CODE | 800 bytes CODE | 0 |

The measured linker total from `$C114` to the last refactored ROM area is still bounded by
the exact 16 KiB output. ROM tail space changed from `$FF8A-$FFF9` (112 bytes) to
`$FF78-$FFF2` (123 bytes). Individual module reductions are measured directly from the
linker maps; no aggregate ROM saving is claimed beyond linker evidence.

## 5. RAM and zero page

The EXRAM build increased BSS from 0x112B (4,395 bytes) to 0x112D (4,397 bytes),
an increase of 2 bytes, because the PicoVGA status and refactor scratch layout changed.
Zero page remained 56 bytes.

No unverified reduction of BASIC working RAM or external RAM is claimed.

## 6. Benchmark and tests

Verified builds:

- Standard profile: exactly 16,384 bytes.
- EXRAM/P65 profile: exactly 16,384 bytes.
- P65 format test: 6 tests passed.

Focused pytest integration tests requiring Studio2 fixtures could not run in this checkout
because no `cli` fixture or conftest was present. The direct P65 format tests passed.

## 7. Memory map

The linker memory map remains:

- `$0000-$003F`: cc65 and existing shared ZP.
- `$0040-$0053`: AppartusOS ZP.
- `$0200-$5FFF`: general working RAM.
- `$6000-$7FFF`: RAMDisk.
- `$8000-$BFFF`: EXRAM bank window.
- `$C000-$C0FF`: I/O page.
- `$C100-$FEFF`: firmware.
- `$FF00-$FFF9`: fixed ABI and ROM tail.
- `$FFFA-$FFFF`: vectors.

## 8. ABI

`kernel_api.inc` remains authoritative. Existing fixed entry addresses are unchanged.
The implementation adds no public entry; `_acia_getline`, `_rd_save` replacement behavior,
`_sd_meta` and `_picovga_available` are internal kernel routines. Existing public
RAMDisk/SD/EXRAM ABI conventions remain in place.

## 9. Remaining work

- Add and run Studio2 fixture integration tests.
- Measure CPU-cycle benchmarks before and after in the emulator.
- Implement full RAMDisk compaction when replacing larger files.
- Extend `_rd_save` and P65 loaders with a collision-safe EXRAM ownership API.
- Simplify fractional RND only after distribution testing.
- Verify BankBASIC and P65 loading on physical hardware.
