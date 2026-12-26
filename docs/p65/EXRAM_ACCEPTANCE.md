# EXRAM manual hardware acceptance

**Status: not yet performed on physical hardware.** The expected output below was
captured in Studio, including its 8-bank (128 KiB) mirroring model. It does not
verify bus timing, signal integrity or a physical SD card. Start with an empty
RAMDisk (`FORMAT`, or the RESET button).

## Preparation

1. Set `P65_CPU_MHZ` to the clock jumper (2, 4 or 8; default 4) and build the
   full EXRAM profile with `build_appartus.bat D`. It writes
   `output/firmware/APPARTUS_OS_EXRAM.bin`. Flash it as usual. Profile B (compact
   EXRAM) also runs everything except `HWTEST.P65`, which needs VFS (C or D).
2. Run `build_p65_examples.bat`. It writes `EXRTEST.P65`, `HWTEST.P65` and
   `FULL512.P65` to `output/examples/p65`.
3. Connect a 19200 8N1 terminal that can send files with XMODEM-CRC.
4. For SD tests, copy the three `.P65` files to the root of the card and create
   `HWTEST.TXT` there with exactly 11 bytes: `P65-SD-OK` and CR LF.
5. Record the board revision, clock, firmware profile, fitted cards and the
   terminal log.

After power-on or the RESET button the terminal shows:

```text
RAMDisk init...
AppartusOS v2.1
HELP for help.
```

"Serial load" means: type `XLOAD SERIAL`, send the file with XMODEM-CRC and wait
for `EXRAM OK`. XTEST and EXRTEST read one `Y` or `N` key without Enter.

## Expected values by card

| Card | `XINFO` (nothing loaded) | `XMAP` header |
|---|---|---|
| none | `00/00 NO P65` | `EXRAM: 0 KiB` / `BANK: 00 FREE: 00 USED: 00` |
| 128 KiB | `00/08 NO P65` | `EXRAM: 128 KiB` / `BANK: 00 FREE: 08 USED: 00` |
| 512 KiB | `00/20 NO P65` | `EXRAM: 512 KiB` / `BANK: 00 FREE: 20 USED: 00` |

`XMAP` then lists `bank:owner` pairs, four per line. Owner `00` is free and `02`
is the loaded P65 program. All counts are hexadecimal.

## 1. Without EXRAM

| Command | Expected |
|---|---|
| `XINFO`, `XMAP` | the "none" row above, no bank list |
| `XLOAD SERIAL` (start the transfer) | `?EXRAM/P65 ERROR` |
| `XTEST`, then `Y` | `ERASE ALL EXRAM? Y/N`, then `?EXRAM/P65 ERROR` |
| `XDEL` | `EXRAM OK` |
| `XRUN` | `?EXRAM/P65 ERROR` |

Then do the BASIC and RAMDisk checks in section 6 (leave out the `XMAP` and
`XINFO` steps).

## 2. 512 KiB card, serial loading

1. `XINFO` and `XMAP`: the 512 KiB row, every bank `:00`.
2. Serial load `EXRTEST.P65`.
3. `XMAP`:

   ```text
   EXRAM: 512 KiB
   BANK: 00 FREE: 1F USED: 01
   00:02 01:00 02:00 03:00
   04:00 05:00 06:00 07:00
   08:00 09:00 0A:00 0B:00
   0C:00 0D:00 0E:00 0F:00
   10:00 11:00 12:00 13:00
   14:00 15:00 16:00 17:00
   18:00 19:00 1A:00 1B:00
   1C:00 1D:00 1E:00 1F:00
   ```

4. `XINFO` starts with `00/20 EXRTEST 01` (bank/count, name, number of banks);
   the size and entry bytes that follow depend on the build.
5. `XTEST` answers `?EXRAM IN USE` and asks nothing.
6. `XRUN`, then `N`: `Cancelled, nothing was changed`.
7. `XRUN`, then `Y`. **This overwrites all free banks.**

   ```text
   P65 EXRAM ACCEPTANCE TEST
   Detected banks: $20
   Free banks: $1F
   Free EXRAM banks will be OVERWRITTEN. Continue? (Y/N) Y
   PASS: capacity, allocation, exhaustion, reuse
   PASS: claims and ownership conflicts
   PASS: bank-to-bank copies
   PASS: same-bank overlapping copies
   PASS: bank call and restore
   PASS: other owners' banks unchanged
   Temporary banks released
   ALL EXRAM TESTS PASSED
   EXRAM OK
   ```

   `EXRAM OK` only means that the program started and returned. The verdict is
   the line above it; any `FAIL:` or `EXRAM TEST FAILED` is a failure.
8. `XMAP`: still `FREE: 1F USED: 01`, so the temporary banks were released.
9. `XDEL`: `EXRAM OK`. `XMAP`: `FREE: 20 USED: 00`, every bank `:00`.
   `XINFO`: `00/20 NO P65`. `XRUN`: `?EXRAM/P65 ERROR`.
10. `XTEST`, then `N`: `ERASE ALL EXRAM? Y/N` and `Cancel.`
11. `XTEST`, then `Y`. **This erases the whole card.** Expected: `EXRAM OK`.
12. Serial load `FULL512.P65`. `XINFO` starts with `00/20 FULL512 20`; `XMAP`
    shows `FREE: 00 USED: 20`, every bank `:02`. `XTEST` answers
    `?EXRAM IN USE`. `XRUN` prints `HELLO FROM P65` and `EXRAM OK`.
13. Type `RESET`. `XMAP` shows every bank free again and `XINFO` shows
    `NO P65`.

## 3. 128 KiB card

Repeat steps 1–11 of section 2. `XMAP` lists only banks `00`–`07`; the values are:

| Step | Expected |
|---|---|
| empty card | `FREE: 08 USED: 00` |
| program loaded | `FREE: 07 USED: 01`, `00:02` |
| `XINFO` | `00/08 EXRTEST 01 ...` |
| EXRTEST | `Detected banks: $08`, `Free banks: $07`, the same PASS lines |

Then, with `EXRTEST.P65` loaded, try to load `FULL512.P65` (serial or SD). It
must answer `?EXRAM/P65 ERROR`, and `XINFO` and `XMAP` must still show the
unchanged EXRTEST program.

## 4. SD loading (SD-capable PicoVGA)

| Command | Expected |
|---|---|
| `SDDIR` | lists `F EXRTEST.P65`, `F HWTEST.P65`, `F FULL512.P65` |
| `XLOAD /EXRTEST.P65` | `EXRAM OK`; then `XMAP` shows `00:02` |
| `XLOAD /FULL512.P65` (512 KiB) | `EXRAM OK`; `XMAP` shows `USED: 20`; `XRUN` prints `HELLO FROM P65` |
| `XDEL`, `XMAP` | `EXRAM OK`, every bank free |
| `XLOAD /HWTEST.P65`, `XRUN` | see section 5 |

Without PicoVGA (or with a terminal-only setup), `XLOAD /EXRTEST.P65` answers
`?EXRAM/P65 ERROR`, `SDDIR` answers `?SD ERROR ?NO DEVICE`, and a program that
was already loaded stays loaded. Serial loading and sections 2, 3 and 6 work the
same with and without PicoVGA.

## 5. System test (`HWTEST.P65`)

This test replaces the RAMDisk file `HWTEST` and **overwrites all free EXRAM
banks**. Load it by serial or SD, run `XRUN`, and enter `K` when asked:

```text
P65 REAL-HARDWARE TEST
WARNING: replaces RAMDisk file HWTEST
WARNING: overwrites all free EXRAM banks
Type K then Enter to test R6551 input: K
PASS: R6551 input/output
TEST: IRQ tick
PASS: IRQ tick advances
TEST: RAMDisk save/replace/readback
PASS: RAMDisk 1/255/255/256/257/1 bytes
TEST: EXRAM kernel API
Detected banks: $20
$1E $1D $1C ... $03 $02 $01
PASS: bank 0 tail and all free banks
TEST: optional SD /HWTEST.TXT
SKIP: no SD-capable PicoVGA
SKIP: optional PicoVGA absent
ALL REQUIRED P65 TESTS PASSED
EXRAM OK
```

A 128 KiB card reports `$08` and `$06` down to `$01`; with 512 KiB the list runs
from `$1E`. The file `HWTEST` keeps the highest bank. With an SD-capable PicoVGA
the SD and PicoVGA lines become `PASS: SD file bytes and EOF` and
`PASS: PicoVGA output (visual check required)`; check the screen. Without the
`/HWTEST.TXT` fixture it reports `FAIL: SD open error` and `P65 TEST FAILED`.
Finish with `XDEL` and `DEL HWTEST`; `XMAP` must show every bank free.

## 6. BASIC and RAMDisk regression

These commands replace the RAMDisk files `T1` and `T2`. With a card, start with
`EXRTEST.P65` loaded.

| Command | Expected |
|---|---|
| `SAVE T1 1800 16 HELLO` | `Saved.` |
| `DIR` | a line `T1 0016 @1800 [RUN]` |
| `DEL T1` | `Deleted.` |
| `BASIC` | banner and `BASIC>` |
| `10 PRINT "OK"`, `SAVE T2` | `Saved.` |
| `NEW`, `LOAD T2` | `OK`, `Loaded.` |
| `LIST`, `RUN` | the line, then `OK` and `Ready.` |
| `BYE`, `DEL T2` | shell prompt, `Deleted.` |
| `XMAP` | unchanged: `FREE: 1F USED: 01` (`07` on 128 KiB) |
| `RESET`, `XMAP`, `XINFO` | every bank free, `NO P65` |

With PicoVGA, also run at the BASIC prompt and check the screen:

```basic
VCLS:VCOLOR 7,0:VLOCATE 2,2:VPRINT "PICO VGA OK":VPUT 2,3,65
```

Without PicoVGA the same line reports `?NO DEVICE`.

## 7. Banked RAMDisk (512 KiB card)

The RAMDisk must be empty when sections 2 and 3 run `XTEST`, load `FULL512.P65`
or expect every bank free: use `FORMAT` first.

`SAVE name 1800 size DATA` stores a copy of internal RAM, so no upload is needed.
**This erases the RAMDisk.**

| Step | Command | Expected |
|---|---|---|
| 1 | press the RESET button, `DIR`, `FREE`, `XMAP` | `RAMDisk init...`, no files, `Free: $080000`, every bank `:00` |
| 2 | `SAVE A 1800 4000 DATA`, the same for `B`, `C`, `D`; `SAVE E 1800 3F00 DATA` | `Saved.` five times |
| 3 | `FREE`, `XMAP` | `Free: $06C100`, banks `1B`-`1F` show `:04` |
| 4 | `BASIC`; enter a few lines ending with `PRINT "BANKED OK"`; `SAVE T`, `NEW`, `LOAD T`, `RUN`, `BYE` | `BANKED OK` |
| 5 | `RESET`, `DIR` | the same six files |
| 6 | `XTEST` | `?EXRAM IN USE`, no question |
| 7 | serial load `FULL512.P65` | `?EXRAM/P65 ERROR` |
| 8 | serial load `EXRTEST.P65`, `XDEL`, `DIR` | `EXRAM OK`, the same six files |
| 9 | `DEL B`, `PACK` (profile D), `FREE` | `Deleted.`, `RAMDisk packed.`, `FREE` grows by `$4000` after `PACK` |
| 10 | `FORMAT`, `Y`, `FREE`, `XMAP` | `Free: $080000`, every bank `:00` |
| 11 | `SAVE F 1800 100 DATA`, press the RESET button, `DIR`, `XMAP` | disk empty, every bank free |

On a 128 KiB card `FREE` shows `$020000` empty and `$00C100` after step 3, with
banks `03`-`07` owned by `04`. The other steps are the same.

## 8. Reclaimed internal RAM (Phase 4B)

Flash the new EXRAM image; the first start may print `RAMDisk init...` once.

| Step | Command | Expected |
|---|---|---|
| 1 | press the RESET button, `DIR`, `XMAP` | disk empty, every bank free |
| 2 | `BASIC`; `10 DIM A(1790)`, `20 A(1790)=12345`, `30 PRINT A(1790)`, `RUN` | `12345` |
| 3 | upload a BASIC program larger than 12032 bytes with Studio (**BASIC: enter text at BASIC prompt**), `RUN`, `SAVE BIG`, `NEW`, `LOAD BIG`, `LIST`, `RUN`, `BYE` | the program runs identically after `LOAD` |
| 4 | `GO 7E00` | `?Args.` |
| 5 | serial-load a small program linked at `$7000` with `LOAD`, `GO 7000` | it runs and returns with `Done.` |
| 6 | `SAVE HI 7000 100`, `RUN HI`, `DIR` | `Saved.`, the program runs, `HI` listed |
| 7 | `SAVE X 6000 1000 DATA`, `DEL X`, `FORMAT`, `Y` | `Saved.`, `Deleted.`, disk empty |

Without the card (power off first): `FORMAT`, `Y`, `FREE` shows `Free: $1EF0`,
`GO 5E00` answers `?Args.`, and a BASIC program stops accepting lines with
`?PROG FULL` near 12 KiB.

## Known limitations

- **Ownership is cooperative.** Nothing in hardware protects a bank. `POKE` and
  `PEEK`, the monitor, or any code writing `$8000–$BFFF` or the bank register
  `$C080–$C09F` directly bypasses the table. `XTEST` protects only *owned* banks,
  not data written without allocating them.
- The ownership table lives in internal RAM. The RESET button clears it, so old
  data may still be in SRAM but is then treated as free.
- A soft `RESET` releases only P65 banks. Banks that an application allocated
  with another owner stay reserved until that application frees them or the
  RESET button is pressed. After a crashed EXRTEST run, `XMAP` may show owner
  `EF`; press the RESET button.
- `XRUN` reports loading and ownership errors, not the program's result.
- The 128 KiB card mirrors banks 8–31 onto 0–7. The kernel calls refuse bank
  numbers 8 and higher, but direct register writes reach the mirrored memory.
- Interrupt handlers must not leave another bank selected.
