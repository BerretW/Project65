# AppartusOS kernel refactor report

> **Historical** (before [V12](../../docs/p65/V12_KERNEL.md)); the tests and
> benchmarks named here were removed.

State of branch `refactor/appartusos-kernel` after phase 2. The baseline is `master` at
`c38cc13`. Everything was measured in the emulator; **nothing has been tested on a real
Project65 yet**.

This report replaces the phase 1 version, which claimed results that had not been verified.

## 1. Result

| Free ROM, 4 MHz build | master | Now | Gained |
|---|---:|---:|---:|
| EXRAM profile | 469 B | 5,042 B | **+4,573 B** |
| Standard profile | 1,058 B | 5,589 B | +4,531 B |

The target was 1 KiB, preferably 2 KiB. In the EXRAM profile the largest contiguous free
block grew from 469 to 4,960 bytes. The ROM image is still exactly 16,384 bytes, and the
jump table, its addresses and the vectors have not moved.

All optional features now fit in one EXRAM image (AUTO, RENUM, VFS and PACK); that build
has 2,495 bytes free. On `master` the build script had to forbid this combination.

## 2. What was wrong

Defects of phase 1, all fixed:

| Defect | Effect |
|---|---|
| `_rd_save` used size and address variables after the copy had consumed them | Replacing a file stored wrong lengths and copied from wrong addresses |
| Replacement always cleared the program flag | A replaced program could no longer be run |
| The directory was checked for a free slot before looking for the old file | No replacement on a full directory |
| The shared line editor lived in the ACIA driver and used AppartusOS zero page | The minimal ROM did not link |
| The CAN after a cancelled XMODEM transfer was no longer ignored | The next command failed |
| The SD error helper cleared the carry | Errors of the card were lost |
| The CI workflow still used the old listing path | The CI job failed |

Defects that `master` has as well, also fixed:

- `build_appartus.bat` always enabled EXRAM, so CI tested the wrong ROM and failed.
- Standard + RENUM overflowed the ROM by 3 bytes. `test_sprites256.py` needs that build and
  could not pass.
- `RUN` started data files.
- BASIC silently cut lines after 80 characters and ran or stored the rest.
- `BYE` after the shell command `SDLOAD` restarted the OS instead of returning to the shell.
- After `SDLOAD` from the shell the random generator could start at 0 and stay there.

## 3. Architecture

| Layer | Module | Responsibility |
|---|---|---|
| Drivers | `acia.asm`, `picovga.asm`, `appartus_sd.asm`, `appartus_tick.asm`, `appartus_exram.asm` | Device registers and protocols |
| Kernel | `appartus_console.asm` | Line editor, output routing (serial, PicoVGA, SD file), shared messages |
| | `appartus_mem.asm` | Overlap-safe copy, clear |
| | `appartus_ramdisk.asm`, `appartus_fileio.asm` | The only code that reads or writes RAMDisk metadata |
| | `appartus_p65.asm`, `ihex.asm` | Loaders |
| Shell | `appartus_shell.asm` | Commands and arguments |
| BASIC | `appartus_basic.asm` and three include files | The language |

There is no direct hardware access left in BASIC or the shell except `PEEK` and `POKE`.
Inputs, outputs, clobbered registers and buffer ownership are documented at each routine.

- **Files.** `_rd_save` creates and replaces through one path. It completes every check before
  it copies the first byte, so a refused save leaves the disk unchanged.
- **Errors.** RAMDisk calls return the message to print in X; SD calls return a code in A. A
  BASIC error prints its message and resets the stack in one place.
- **Optional hardware.** The PicoVGA card is identified by its API ID on every call, so a card
  that starts slowly is still found. Without a card BASIC reports `?NO DEVICE` and the SD
  commands report `?SD ERROR ?NO DEVICE`.

## 4. Removed duplicates

| Before | Now |
|---|---|
| Two line editors | `_con_getline` |
| RAMDisk save and range checks in BASIC and in the kernel | `_rd_save`, `_rd_open` |
| SD write protocol and a second 128-byte buffer in BASIC | `_sd_create`, `_sd_putc`, `_sd_finish` |
| Forward copy plus three hand-written block moves in BASIC | `_mem_move` |
| Three hex digit decoders | `_hex_nib` |
| Two multiplications, one of them for fractions of `RND` | `_bas_mul16`, 32-bit product |
| Two name parsers, two command scanners, two `RUN` implementations | One of each |
| Code to print a message at every error | Message offset and a jump |

## 5. Changed behaviour

- `RND(N)` returns 0 to N-1 for every positive N. **`INT(RND(1)*N)` now always returns 0**; use
  `RND(N)`. `INT` is still accepted. `space_defender.bas` has been converted.
- Every BASIC error stops the program. Several used to print a message and continue.
- `?NESTING` replaces three overflow messages. File errors use the kernel messages; see the
  [BASIC manual](basic.md#7-chyby-a-hlášky).
- Lines that are too long are refused in the shell and in BASIC. ESC discards a shell line.
- Line number 0 is refused; it damaged the program.
- `RUN` in the shell accepts only targets in `$1800-$5FFF`. Lower addresses belong to the OS and
  higher ones to the RAMDisk. The uploaders still offer to run images from `$0200` upwards; those
  below `$1800` are now refused. All examples in this repository start at `$1800` or above.
- `RUN` in BASIC clears the variables, as the manual already said.
- New: `FOR`, `READ` and `INPUT` accept two-letter variables and array elements, `READ` accepts
  negative numbers, and `WHILE` works on one line.

## 6. ROM and RAM

EXRAM profile, from the two linker maps:

| Segment | Old range | New range | Old | New | Change |
|---|---|---|---:|---:|---:|
| STARTUP | `$C100-$C113` | `$C100-$C113` | 20 | 20 | 0 |
| CODE | `$C114-$F81A` | `$C114-$E5F0` | 14,087 | 9,437 | -4,650 |
| RODATA | `$F81B-$FD2A` | `$E5F1-$EB9F` | 1,296 | 1,455 | +159 |
| *free* | `$FD2B-$FEFF` | `$EBA0-$FEFF` | 469 | 4,960 | +4,491 |
| JMPTBL | `$FF00-$FF89` | `$FF00-$FF89` | 138 | 138 | 0 |
| ROMTAIL | `$FF8A-$FFF9` | `$FF8A-$FFA7` | 112 | 30 | -82 |
| *free* | - | `$FFA8-$FFF9` | 0 | 82 | +82 |
| VECTORS | `$FFFA-$FFFF` | `$FFFA-$FFFF` | 6 | 6 | 0 |
| DATA | - | - | 0 | 0 | 0 |
| BSS (RAM) | `$0400-$152A` | `$0400-$1474` | 4,395 | 4,213 | -182 |
| Zero page | | | 76 | 74 | -2 |

The EXRAM entries `$FF78-$FF89` are part of the jump table and are not counted as free.

| Module | ROM old | ROM new | Change | BSS old | BSS new |
|---|---:|---:|---:|---:|---:|
| appartus_basic | 9,301 | 4,851 | -4,450 | 3,852 | 3,678 |
| appartus_shell | 2,294 | 1,697 | -597 | 104 | 85 |
| appartus_ramdisk | 939 | 811 | -128 | 3 | 9 |
| ihex | 345 | 244 | -101 | 10 | 8 |
| appartus_tick | 81 | 65 | -16 | 3 | 2 |
| appartus_p65 | 1,068 | 1,055 | -13 | 275 | 275 |
| appartus_console (new) | 0 | 375 | +375 | 0 | 2 |
| appartus_sd | 800 | 986 | +186 | 142 | 148 |
| appartus_mem (new) | 0 | 105 | +105 | 0 | 0 |
| picovga | 53 | 91 | +38 | 0 | 0 |
| utils | 87 | 111 | +24 | 0 | 0 |
| acia | 101 | 105 | +4 | 0 | 0 |
| unchanged modules | 590 | 590 | 0 | 6 | 6 |
| **total** | **15,659** | **11,086** | **-4,573** | **4,395** | **4,213** |

Modules that grew took over work from BASIC and the shell.

## 7. CPU cycles

BASIC in the EXRAM profile. The counts include input, echo and IRQs, not UART time.

| `benchmark_basic.py` | master | Now | Change |
|---|---:|---:|---:|
| `NEW` | 33,395 | 32,962 | -1 % |
| 100 increments of A | 330,362 | 254,971 | -23 % |
| 100 increments of AA | 459,807 | 376,991 | -18 % |
| 50 decimal prints | 293,825 | 280,901 | -4 % |
| 50 iterations near the program end | 711,207 | 607,546 | -15 % |
| Append a line | 11,398 | 11,290 | -1 % |
| Replace a line | 14,882 | 12,035 | -19 % |
| Delete a line | 10,229 | 9,871 | -3 % |
| `LIST` | 91,142 | 91,457 | 0 % |
| Run the edited program | 376,241 | 333,213 | -11 % |
| Unordered lines and `GOSUB` | 30,099 | 44,024 | **+46 %** |

The last case is a very short program. The increase comes from `RUN`, which now also clears
the scalar variables. It costs about 14,000 cycles (3.5 ms) once per `RUN`.

| `benchmark_kernel.py` | master | Now |
|---|---:|---:|
| Copy 16 / 256 / 1,024 bytes | 363 / 4,140 / 16,479 | 382 / 4,154 / 16,484 |
| Save a new file of 1,000 bytes | 17,773 | 19,900 |
| Find a file | 171 | 169 |
| Print a character | 34 | 34 |
| PicoVGA character | 21 | 50 |
| Read the tick | 32 | 32 |

Two calls became slower on purpose: saving looks for an existing file and validates more, and
each PicoVGA character checks that the card is there. The timer interrupt runs 100 times per
second instead of 200 at 2 and 4 MHz.

## 8. Tests

All of these pass on the final ROMs:

| Test | Standard | EXRAM |
|---|---|---|
| `test_ramdisk.py` (new, 8 tests) | yes | yes |
| `test_kernel.py` (new, 6 tests) | yes | yes |
| `test_os_extensions.py` | yes | not applicable |
| `test_sprite_game.py` | yes | yes |
| `test_sprites256.py` (needs AUTO and RENUM) | yes | not run |
| `test_irq_tick.py` | 2, 4, 8 MHz | 4 MHz |
| `test_p65.py --full`, 512 KiB | not applicable | yes |
| `test_p65.py`, 128 KiB card (emulator built with 8 mirrored banks) | not applicable | yes |
| `test_studio2_basic.py`, `studio2_firmware_sd_tests` | yes | yes |
| `test_feature_profiles.py` | yes | not applicable |

The minimal ROM builds. The native emulator tests, `test_p65_format.py` and `test_uploader.py`
pass as well.

- `test_ramdisk.py` compares stored bytes for 1, 255, 256 and 257 bytes, smaller, equal and larger
  replacements, a full directory, a full disk, damaged metadata, programs, repeated BASIC
  `SAVE`/`LOAD` and open files. All 8 tests fail on the phase 1 ROM.
- `test_kernel.py` covers the line editor, a machine with only the serial terminal, the SD driver,
  overlapping copies, the distribution of `RND` and the BASIC language.
- One existing test was changed: `test_single_hit` in `test_sprite_game.py` fired after a fixed
  number of instructions. The faster interpreter had already let the enemy reach the player by
  then, so the test now waits for the score line. The checked result is the same.

CI builds the minimal, standard, standard + RENUM, EXRAM and full EXRAM images and runs the tests
that use Studio. The Studio2 tests and the 128 KiB variant are not in CI and were run locally.

## 9. Reproducing the measurements

```powershell
git worktree add ..\p65-master c38cc13
$env:P65_ENABLE_EXRAM = '1'
..\p65-master\build_appartus.bat
.\build_appartus.bat
$old = '..\p65-master\output\firmware'; $new = 'output\firmware'
python tools\rom_report.py $old\appartus_os.map $new\appartus_os_exram.map --bin-old $old\APPARTUS_OS.bin --bin-new $new\APPARTUS_OS_EXRAM.bin
python Firmware\tests\benchmark_kernel.py --cli <p65studio-cli> --rom $new\APPARTUS_OS_EXRAM.bin
python Firmware\tests\benchmark_basic.py --cli <p65studio-cli> --rom $new\APPARTUS_OS_EXRAM.bin --map $new\appartus_os_exram.map --listing $new\appartus\exram\appartus_basic.lst
```

`rom_report.py` takes free space only from the gaps between linker segments, and checks that these
gaps contain nothing but the fill byte.

## 10. Memory map and ABI

| Range | Use |
|---|---|
| `$0040-$0053` | Fixed OS zero page |
| `$0400-$1474` | OS and BASIC variables (EXRAM profile) |
| `$1800-$5DFF` | Programs; BASIC uses `$2000-$5DFF` |
| `$6000-$7FFF` | RAMDisk |
| `$8000-$BFFF` | EXRAM bank window |
| `$C000-$C0FF` | I/O |
| `$C100-$FEFF` | Kernel, shell and BASIC |
| `$FF00-$FF89` | Jump table |

The public ABI is [kernel_api.inc](../src/kernel_api.inc). No address changed. The list of calls with
stricter or extended behaviour is at the start of its part 2.

The planned bank allocator is described in
[EXRAM memory management](../../docs/p65/EXRAM_MEMORY_MANAGEMENT.md). It is not implemented.

## 11. Remaining risks

- Real hardware: PicoVGA detection, SD timing, the 100 Hz timer setting and XMODEM at 19200 Bd.
- BASIC was largely rewritten. The tests cover each statement, but older programs that relied on
  continuing after an error or on `RND(1)` will behave differently.
- Cards without an API ID register need a build with `P65_PICOVGA_ASSUME`.
- `LOAD` of Intel HEX may still write anywhere in `$0000-$7FFF`, including OS variables.
- An SD card that never finishes an operation blocks for the full driver timeout, which is
  unchanged and runs to more than a minute at 4 MHz.
- Replacing a file on the SD card deletes the old one first.

## 12. Recommendations for phase 3

1. Test this version on the board before building on it.
2. Implement the bank allocator and let the P65 loader claim its banks.
3. Move the RAMDisk to EXRAM behind the existing `_rd_*` calls, or give BankBASIC its program
   storage there. The language core already reaches program text only through `bas_ip` and `bas_lp`.
4. Keep about 1 KiB of ROM in reserve and check it with `rom_report.py` in each step.
