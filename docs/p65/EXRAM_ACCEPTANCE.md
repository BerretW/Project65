# EXRAM manual hardware acceptance

> **Historical procedure (before V12):** it uses the old ROM profiles, SD and
> `XTEST`. See [AppartusOS V12](V12_KERNEL.md) for the current system.

**Status: not yet performed on physical hardware.** The expected output below was
captured in Studio, including its 8-bank (128 KiB) mirroring model. It does not
verify bus timing, signal integrity or a physical SD card. Start with an empty
RAMDisk (`FORMAT`, or the RESET button).

## Preparation

1. Set `P65_CPU_MHZ` to the clock jumper (2, 4 or 8; default 4) and build the
   full EXRAM profile with `build_appartus.bat D`. It writes
   `output/firmware/APPARTUS_OS_EXRAM.bin`. Flash it as usual. Profile B (compact
   EXRAM) also runs everything except `HWTEST.P65`, which needs VFS (C or D).
2. Run `build_p65_examples.bat`. It writes `COUNTER.P65`, `BANKDEMO.P65`,
   `HELLO.P65`, `EXRTEST.P65`, `HWTEST.P65`, `FULL512.P65`, `BASICEXT.P65`,
   `RDPACK.P65`, `RDPACK.hex` and
   the module examples to `output/examples/p65`. Images from before kernel ABI 2
   are refused with `?OLD P65 (V1)`. System modules (sections 10 and 11) need
   kernel ABI 3, and BASIC extensions (section 12) a Phase 5C ROM.
3. Connect a 19200 8N1 terminal that can send files with XMODEM-CRC.
4. For SD tests, copy the `.P65` files to the root of the card and create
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
for `n APP bb NAME` (module ID, bank count) and `EXRAM OK`. XTEST and EXRTEST
read one `Y` or `N` key without Enter.

## Expected values by card

| Card | `XINFO` (nothing loaded) | `XMAP` header |
|---|---|---|
| none | `00/00 NO P65` | `EXRAM: 0 KiB` / `BANK: 00 FREE: 00 USED: 00` |
| 128 KiB | `00/08 NO P65` | `EXRAM: 128 KiB` / `BANK: 00 FREE: 08 USED: 00` |
| 512 KiB | `00/20 NO P65` | `EXRAM: 512 KiB` / `BANK: 00 FREE: 20 USED: 00` |

`XMAP` then lists `bank:owner` pairs, four per line. Owner `00` is free, `02` is
foreground scratch, `04` is the RAMDisk and `08`-`0F` are modules 1-8. All
counts are hexadecimal.

## 1. Without EXRAM

| Command | Expected |
|---|---|
| `XINFO`, `XMAP` | the "none" row above, no bank list |
| `XLIST` | `NO P65` |
| `XLOAD SERIAL` (start the transfer) | `?EXRAM/P65 ERROR` |
| `XTEST`, then `Y` | `ERASE ALL EXRAM? Y/N`, then `?EXRAM/P65 ERROR` |
| `XDEL ALL` | `EXRAM OK` |
| `XRUN` | `?EXRAM/P65 ERROR` |

Then do the BASIC and RAMDisk checks in section 7 (leave out the `XMAP` and
`XLIST` steps).

## 2. 512 KiB card, one application

1. `XINFO` and `XMAP`: the 512 KiB row, every bank `:00`.
2. Serial load `EXRTEST.P65`: `1 APP 01 EXRTEST`, `EXRAM OK`.
3. `XMAP`:

   ```text
   EXRAM: 512 KiB
   BANK: 00 FREE: 1F USED: 01
   00:08 01:00 02:00 03:00
   04:00 05:00 06:00 07:00
   08:00 09:00 0A:00 0B:00
   0C:00 0D:00 0E:00 0F:00
   10:00 11:00 12:00 13:00
   14:00 15:00 16:00 17:00
   18:00 19:00 1A:00 1B:00
   1C:00 1D:00 1E:00 1F:00
   ```

4. `XINFO` shows `00/20` and the line `1 APP 01 EXRTEST`. `XINFO EXRTEST` adds
   the bank count, size, entry (`00 40 80`), ABI, hardware byte and `@ 00`; the
   size bytes depend on the build.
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
9. `XDEL EXRTEST`: `EXRAM OK`. `XMAP`: `FREE: 20 USED: 00`, every bank `:00`.
   `XINFO`: `00/20 NO P65`. `XRUN`: `?EXRAM/P65 ERROR`. `XDEL` alone: `?Args.`
10. `XTEST`, then `N`: `ERASE ALL EXRAM? Y/N` and `Cancel.`
11. `XTEST`, then `Y`. **This erases the whole card.** Expected: `EXRAM OK`.
12. Serial load `FULL512.P65`: `1 APP 20 FULL512`. `XMAP` shows
    `FREE: 00 USED: 20`, every bank `:08`. `XTEST` answers `?EXRAM IN USE`.
    Loading `HELLO.P65` answers `?NOT ENOUGH BANKS`. `XRUN` prints
    `HELLO FROM P65` and `EXRAM OK`.
13. Type `RESET`. `XLIST` still shows `FULL512`. `XDEL ALL`: `XMAP` shows every
    bank free.

## 3. Resident applications

Start with no module loaded. On a 512 KiB card:

| Step | Command | Expected |
|---|---|---|
| 1 | serial load `COUNTER.P65`, `BANKDEMO.P65`, `HELLO.P65` | IDs 1, 2 and 3 |
| 2 | `XLIST` | `1 APP 01 COUNTER`, `2 APP 02 BANKDEMO`, `3 APP 01 HELLO` |
| 3 | `XMAP` | `FREE: 1C USED: 04`, banks `00:08 01:09 02:09 03:0A` |
| 4 | `XINFO BANKDEMO` | ends with `@ 01 02` |
| 5 | `XRUN COUNTER`, `XRUN COUNTER` | `RUN COUNT: $01`, then `$02` |
| 6 | `XRUN BANKDEMO` | `HELLO FROM BANK 1`, `RETURNED TO BANK 0` |
| 7 | `XRUN HELLO`, `XRUN COUNTER` | `HELLO FROM P65`, `RUN COUNT: $03` |
| 8 | `XDEL 2`, `XLIST` | modules 1 and 3 |
| 9 | `XMAP` | `FREE: 1E USED: 02`, banks `00:08 01:00 02:00 03:0A` |
| 10 | serial load `EXRTEST.P65` | ID 2; `XMAP` shows `01:09` |
| 11 | `XRUN EXRTEST`, `Y` | `Free banks: $1D`, `ALL EXRAM TESTS PASSED` |
| 12 | `XRUN COUNTER` | `RUN COUNT: $04`: the resident data survived |
| 13 | serial load `COUNTER.P65` again, `XRUN COUNTER` | ID 4; `?AMBIGUOUS NAME` |
| 14 | `XRUN 4`, `XRUN 1` | `RUN COUNT: $01`, then `$05` |
| 15 | `RESET`, `XLIST` | all four modules; `XRUN 1` prints `$06` |
| 16 | press the RESET button, `XLIST`, `XMAP` | `NO P65`, every bank free |

## 4. 128 KiB card

Repeat sections 2 (steps 1–11) and 3. `XMAP` lists only banks `00`–`07`; the
values are:

| Step | Expected |
|---|---|
| empty card | `FREE: 08 USED: 00` |
| EXRTEST alone | `FREE: 07 USED: 01`, `00:08`, `XINFO` `00/08` |
| EXRTEST alone, run | `Detected banks: $08`, `Free banks: $07`, the same PASS lines |
| section 3 steps 3 and 9 | `FREE: 04 USED: 04`, then `FREE: 06 USED: 02` |
| section 3 step 11 | `Free banks: $05` |

With modules loaded, try to load `FULL512.P65` (serial or SD). It must answer
`?NOT ENOUGH BANKS`, and `XLIST` and `XMAP` must be unchanged.

## 5. SD loading (SD-capable PicoVGA)

| Command | Expected |
|---|---|
| `SDDIR` | lists the copied `.P65` files |
| `XLOAD /EXRTEST.P65` | `1 APP 01 EXRTEST`, `EXRAM OK`; `XMAP` shows `00:08` |
| `XLOAD /COUNTER.P65` | ID 2; EXRTEST stays in `XLIST` |
| `XRUN COUNTER` | `RUN COUNT: $01` |
| `XDEL ALL`, `XLOAD /FULL512.P65` (512 KiB) | `1 APP 20 FULL512`; `XRUN` prints `HELLO FROM P65` |
| `XDEL ALL`, `XMAP` | `EXRAM OK`, every bank free |
| `XLOAD /HWTEST.P65`, `XRUN` | see section 6 |

Without PicoVGA (or with a terminal-only setup), `XLOAD /EXRTEST.P65` answers
`?EXRAM/P65 ERROR`, `SDDIR` answers `?SD ERROR ?NO DEVICE`, and resident modules
stay loaded. Serial loading and sections 2, 3 and 7 work the same with and
without PicoVGA.

## 6. System test (`HWTEST.P65`)

This test replaces the RAMDisk file `HWTEST` and **overwrites all free EXRAM
banks**. Start with no module loaded, load it by serial or SD, run `XRUN`, and
enter `K` when asked:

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
PASS: own bank tail and all free banks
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
Finish with `XDEL ALL` and `DEL HWTEST`; `XMAP` must show every bank free.

## 7. BASIC and RAMDisk regression

These commands replace the RAMDisk files `T1` and `T2`. With a card, start with
only `EXRTEST.P65` loaded.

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
| `RESET`, `XLIST`, `XMAP` | `1 APP 01 EXRTEST`, unchanged |
| `XDEL ALL`, `XMAP` | every bank free |

The ROM has no graphics statements: `VCLS` answers `?SYNTAX ERROR`, and BASIC
`PRINT` goes to the serial terminal only. PicoVGA output is checked in section 6.

## 8. Banked RAMDisk (512 KiB card)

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
| 7 | serial load `FULL512.P65` | `?NOT ENOUGH BANKS` |
| 8 | serial load `EXRTEST.P65`, `XDEL ALL`, `DIR` | `EXRAM OK`, the same six files |
| 9 | RDPACK ROM of section 13 only: `DEL B`, `XLOAD SERIAL` (send `RDPACK.P65`), `XRUN RDPACK`, `FREE`, `XDEL RDPACK`, `FREE` | `Deleted.`, `RAMDisk packed.`, `Free: $06C000` (one bank is held by `RDPACK`), after `XDEL` `Free: $070000` |
| 10 | `FORMAT`, `Y`, `FREE`, `XMAP` | `Free: $080000`, every bank `:00` |
| 11 | `SAVE F 1800 100 DATA`, press the RESET button, `DIR`, `XMAP` | disk empty, every bank free |

On a 128 KiB card `FREE` shows `$020000` empty and `$00C100` after step 3, with
banks `03`-`07` owned by `04`; step 9 shows `$00C000` and then `$010000`. The
other steps are the same.

## 9. Reclaimed internal RAM (Phase 4B)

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

## 10. System modules (Phase 5B)

Needs a 512 KiB card and the profile D ROM. Build the examples with
`build_p65_examples.bat` (`TESTLIB.P65`, `MODCLIENT.P65`, `TESTDRV.P65`). Press
the RESET button first. "Load X" means `XLOAD SERIAL` and send `X.P65`. The size
bytes in `XINFO` depend on the build.

| Step | Command | Expected |
|---|---|---|
| 1 | load `MODCLIENT` | `?MISSING IFACE` |
| 2 | load `TESTLIB`, `MODCLIENT`, `TESTDRV` | `1 LIB 01 TESTLIB`, `2 APP 01 MODCLIENT`, `3 DRV 01 TESTDRV`, each with `EXRAM OK` |
| 3 | `XLIST` | the same three lines |

4. `XINFO MODCLIENT`:

   ```text
   00/20
   2 APP 01 MODCLIENT
    01 9B 01 00 00 00 40 80 03 00 @ 01
   REQ 40 01 @1
   ```

5. `XRUN MODCLIENT`:

   ```text
   TESTLIB MODULE 01 VERSION 01 BANK 00
   02+03=05 CALL 01
   10+20=30 CALL 02
   TESTDRV SECTOR 03: 03 02 01 00
   EXRAM OK
   ```

6. `XDEL TESTLIB`: `?IN USE`. `XDEL TESTDRV`: `EXRAM OK`.
7. `XRUN MODCLIENT`:

   ```text
   TESTLIB MODULE 01 VERSION 01 BANK 00
   02+03=05 CALL 03
   10+20=30 CALL 04
   TESTDRV NOT LOADED
   EXRAM OK
   ```

8. `RESET`, `XLIST`: `1 LIB 01 TESTLIB` and `2 APP 01 MODCLIENT`. `XRUN
   MODCLIENT` continues with `CALL 05` and `CALL 06` (init did not run again).
9. `XDEL ALL`: `EXRAM OK`. `XMAP`: `FREE: 20 USED: 00`, every bank `:00`.

## 11. Floppy driver (real 82077AA card)

**Never run on physical hardware yet; the output below is from Studio's model.**
Fit the [FDC card](../../hardware/Karty/FDC_82077AA.md) at `$C0E0` (with the
fixes of its section 4), a 3.5" HD drive as unit 0 and a 4 MHz clock, together
with the 512 KiB EXRAM card. Prepare a 1.44 MB FAT12 floppy (formatted on a PC,
so sector 0 ends in `55 AA`) with `TESTLIB.P65` as the only `.P65` file in the
root directory. Nothing writes to the disk.

1. Without the FDC card (or with it removed, power off): load `FDC` answers
   `?INIT FAILED` and `XLIST` shows `NO P65`.
2. With the card and an empty drive, press the RESET button, load `FDC`:
   `1 DRV 01 FDC`, `EXRAM OK`. `XINFO FDC`:

   ```text
   00/20
   1 DRV 01 FDC
    01 C3 04 00 00 00 40 80 03 01 @ 00
   EXP 10 01
   ```

3. Load `FDCTEST` (`2 APP 01 FDCTEST`), `XRUN FDCTEST`, drive still empty:

   ```text
   FDCTEST READ ONLY
   DRIVER MODULE 01 VERSION 01
   STATUS 01 NO MEDIA
   SECTOR 0200 COUNT 00000B40
   RECALIBRATE OK
   NO MEDIA READ 03
   ERRORS 06 08 01
   BANK RESTORED
   OTHER MODULES UNCHANGED
   FDCTEST PASSED
   EXRAM OK
   ```

4. Insert the prepared disk (not write protected), `XRUN FDCTEST`:

   ```text
   FDCTEST READ ONLY
   DRIVER MODULE 01 VERSION 01
   STATUS 03 MEDIA
   SECTOR 0200 COUNT 00000B40
   RECALIBRATE OK
   READ 0000 OK SIGNATURE 55AA
   READ 0012 OK
   READ 0B3F OK
   REPEAT 0000 IDENTICAL
   ERRORS 06 08 01
   BANK RESTORED
   OTHER MODULES UNCHANGED
   FDCTEST PASSED
   EXRAM OK
   ```

5. Write protect the disk, `XRUN FDCTEST`: the same, but
   `STATUS 07 MEDIA WRITE PROTECTED`. Remove the protection.
6. The motor and drive LED must be off after every run.
7. `XDEL FDC`: `?IN USE`. `XDEL FDCTEST`, `XDEL FDC`: `EXRAM OK` each. `XMAP`:
   every bank free.
8. Load `FDC`, `FDCLOAD`, then `XRUN FDCLOAD`:

   ```text
   P65 FLOPPY LOADER
    # NAME          SIZE (HEX)
   1 TESTLIB .P65 0000006B
   SELECT 1-9, 0=EXIT:
   ```

   Type `1`: `CRC OK - LOADED. MODULE 3` and `EXRAM OK`. The size depends on the
   build.
9. `XLIST`: `1 DRV 01 FDC`, `2 APP 01 FDCLOAD`, `3 LIB 01 TESTLIB`.
   `XDEL ALL`: `EXRAM OK`.
10. Repeat steps 4 and 8 several times, also with other disks. Record every
    `READ ... ERROR nn` or `FDC ERROR: nn` line; the prototype showed CRC errors
    with EXRAM fitted (section 8 of the FDC document).

## 12. BASIC extensions (Phase 5C)

Serial only; needs an EXRAM card and any EXRAM ROM (B, C or D). Press the RESET
button first. The [BASIC extension ABI](BASIC_EXTENSION_ABI.md) describes the
behaviour.

| Step | Command | Expected |
|---|---|---|
| 1 | `BASIC`, `AUTO`, `BYE` | `?SYNTAX ERROR` |
| 2 | `XLOAD SERIAL`, send `BASICEXT.P65` | `1 EXT 01 BASICEXT`, `EXRAM OK` |
| 3 | `XLIST` | `1 EXT 01 BASICEXT` |
| 4 | `XRUN BASICEXT` | `?EXRAM/P65 ERROR` |
| 5 | `BASIC` | `P65 BASIC v1.5` |
| 6 | `AUTO 100,10`, type `PRINT "A"`, then `GOTO 100`, press `ESC` | prompts `100`, `110`, `120`, then `BASIC>` |
| 7 | `RENUM 10` | `Ready.` |
| 8 | `LIST` | `10 PRINT "A"`, `20 GOTO 10` |
| 9 | `BYE`, `RESET`, `XLIST` | `1 EXT 01 BASICEXT` is still there |
| 10 | `XDEL BASICEXT`, `BASIC`, `AUTO` | `EXRAM OK`, then `?SYNTAX ERROR` |

`XINFO BASICEXT` after step 3 shows `00/20` (or `00/08`), the module line and a
line ending `00 60 80 03 00 @ 00`; the size bytes before it depend on the build.

## 13. RDPACK (Phase 5E-B0)

Needs a 512 KiB card, an EXRAM ROM built with `P65_ENABLE_VFS=0` and
`P65_ENABLE_PACK=1` (no profile has PACK; see
[RDPACK.P65](../../examples/p65/README.md#rdpackp65-compact-the-ramdisk)), and
`RDPACK.P65` and `RDPACK.hex` from
`build_p65_examples.bat`. **Erases the RAMDisk.** "Paste" means: send the three
lines after `LOAD` and wait for `iHEX OK.`.

The signature records (first `LOAD`):

```text
:10210000605041434B2D5349474E41545552452150
:102200005345434F4E442D504147452D4F4B2121BF
:00000001FF
```

The clearing records (second `LOAD`):

```text
:1021000000000000000000000000000000000000CF
:1022000000000000000000000000000000000000CE
:00000001FF
```

| Step | Command | Expected |
|---|---|---|
| 1 | press the RESET button, `FORMAT`, `Y`, `XDEL ALL` | `Done.`, `EXRAM OK` |
| 2 | `LOAD`, paste the signature records | `iHEX OK.` |
| 3 | `SAVE GAP 1800 100 DATA`, `SAVE KEEP 1800 3E00 DATA`, `SAVE SIG 2100 200`, `SAVE BIG 1800 4000 DATA` | `Saved.` four times; `SIG` crosses a bank boundary |
| 4 | `BASIC`, `10 PRINT "PACK OK"`, `SAVE PROG`, `BYE` | `Saved.` |
| 5 | `SAVE GAP2 1800 4000 DATA`, `SAVE LAST 1800 100 DATA` | `Saved.` twice |
| 6 | `DUMP 2100 210F`, `DUMP 2200 220F` | `PACK-SIGNATURE!` (after `` ` ``), `SECOND-PAGE-OK!!` |
| 7 | `DIR`, `FREE`, `XMAP` | 7 files, `Free: $073D00`, banks `1C`-`1F` are `:04` |
| 8 | `DEL GAP`, `DEL GAP2`, `FREE` | `Deleted.` twice, still `Free: $073D00` |
| 9 | `XLOAD SERIAL` (send `RDPACK.P65`), `FREE` | `1 APP 01 RDPACK`, `EXRAM OK`, `Free: $06FD00` |
| 10 | `XRUN RDPACK`, `FREE`, `XMAP` | `RAMDisk packed.`, `Free: $073E00`, bank `00:08`, `1C:00`, `1D`-`1F` `:04` |
| 11 | `XRUN RDPACK`, `XDEL RDPACK`, `FREE` | `RAMDisk packed.`, `EXRAM OK`, `Free: $077E00` |
| 12 | `DIR` | `KEEP`, `SIG`, `BIG`, `PROG`, `LAST` with the same sizes, load addresses and types as in step 7 |
| 13 | `LOAD`, paste the clearing records; `RUN SIG`, `DUMP 2100 210F`, `DUMP 2200 220F` | `Done.`, the same bytes as in step 6 |
| 14 | `BASIC`, `LOAD PROG`, `LIST`, `RUN`, `BYE` | `10 PRINT "PACK OK"`, `PACK OK` |
| 15 | `DEL KEEP`, `LOAD` (send `RDPACK.hex`), `GO 1800`, `FREE`, `DIR` | `RAMDisk packed.`, `Done.`, `Free: $07BC00`, four files |
| 16 | SD card: copy `RDPACK.P65` to `/TOOLS`, `XLOAD /TOOLS/RDPACK.P65`, `XRUN RDPACK`, `XDEL RDPACK` | `EXRAM OK`, `RAMDisk packed.`, `EXRAM OK` |
| 17 | `PACK` | `?Cmd: PACK` |

Without the card (power off first), with the same ROM:

| Step | Command | Expected |
|---|---|---|
| 1 | `XLOAD SERIAL`, send `RDPACK.P65` | the transfer is cancelled with `?EXRAM/P65 ERROR` |
| 2 | `LOAD` (send `RDPACK.hex`), `GO 1800` | `?NO PACK SERVICE`, `Done.` |
| 3 | `FORMAT`, `Y`; `SAVE A 1800 100 DATA`, `DIR`, `DEL A` | the internal RAMDisk works as before |
| 4 | section 1 | passes |

On a standard ROM (profile A), for the built-in `PACK`:

| Step | Command | Expected |
|---|---|---|
| 1 | `FORMAT`, `Y`; `LOAD`, paste the signature records | `Done.`, `iHEX OK.` |
| 2 | `SAVE GAP 1800 100 DATA`, `SAVE KEEP 1800 800 DATA`, `SAVE SIG 2100 200`, `SAVE GAP2 1800 800 DATA`, `SAVE LAST 1800 100 DATA` | `Saved.` five times |
| 3 | `DEL GAP`, `DEL GAP2`, `FREE` | `Free: $0AF0` |
| 4 | `PACK`, `FREE`, `DIR` | `RAMDisk packed.`, `Free: $13F0`, `KEEP`, `SIG`, `LAST` |
| 5 | `LOAD`, paste the clearing records; `RUN SIG`, `DUMP 2100 210F`, `DUMP 2200 220F` | `Done.`, the signature bytes again |

## 14. SD ordering fence

Needs RP2350 PicoVGA firmware with the
[fence](../../hardware/picovga/PGA2350-SD.md#ordering-fence-required-by-project65)
(picovga branch `fix/sd-response-synchronization`), a FAT card, the profile C or
D ROM and a 4 MHz clock. Copy `VFSTEST.P65` and `VFSFIX.BIN` from
`build_p65_examples.bat` to the card root. **Writes to the card.** Any hang,
wrong byte or unexplained SD error fails the test.

| Step | Command | Expected |
|---|---|---|
| 1 | reset, `SDDIR` ten times | the same complete names and sizes each time, without `?SD ERROR` |
| 2 | `XLOAD SD:/VFSTEST.P65`, `XRUN`, then `XRUN` again | both runs: 100 dotted passes, `SIZE 05DC CRC 79C6` for RAM and SD, `VFSTEST PASS` |
| 3 | `XDEL ALL`, `XLOAD SD:/VFSTEST.P65`, ten times | `EXRAM OK` every time |
| 4 | `SAVE W 1800 300 DATA`, `SDSAVE /W.BIN 1800 300`, `SDLOAD /W.BIN 2800`, `DUMP` both ranges; repeat with other lengths, e.g. 81 and 101 | identical bytes; `SDDIR` shows the exact size |
| 5 | press RESET during `SDDIR` and during `XRUN`, then `SDDIR` | the card works again |
| 6 | the PicoVGA diagnostics of the RP2350 firmware (bank 8) | stall count 0 |
| 7 | older PicoVGA firmware without the fence: `SDDIR` | `?SD ERROR` after a short pause; console and graphics still work |
| 8 | without PicoVGA: `SDDIR` | `?SD ERROR ?NO DEVICE` |

Also repeat the steps 4 and 8 of section 1 and the `VFSTEST` steps of the
[examples README](../../examples/p65/README.md#vfstestp65-native-vfs-reading).
Transfers are slower than before the fence.

## Known limitations

- **`RDPACK` is not power-fail safe.** A reset while it moves a file can corrupt
  that file, and the directory cannot tell.
- **Ownership is cooperative and code is not sandboxed.** Nothing in hardware
  protects a bank. `POKE` and `PEEK`, the monitor, or any code writing
  `$8000–$BFFF` or the bank register `$C080–$C09F` directly bypasses the table.
  `XTEST` protects only *owned* banks, not data written without allocating them.
- The ownership table and module registry live in internal RAM. The RESET button
  clears them, so old data may still be in SRAM but is then treated as free.
- A soft `RESET` keeps modules and frees only `$02` scratch banks. Banks that an
  application allocated with another owner stay reserved until that application
  frees them or the RESET button is pressed. After a crashed EXRTEST run, `XMAP`
  may show owner `EF`; press the RESET button.
- `XRUN` checks bank ownership and the header, not the CRC of the whole image,
  and reports only loading errors, not the program's result.
- At most eight modules are resident. Only one program runs at a time.
- The 128 KiB card mirrors banks 8–31 onto 0–7. The kernel calls refuse bank
  numbers 8 and higher, but direct register writes reach the mirrored memory.
- Interrupt handlers must not leave another bank selected.
- Modules run with full access to the machine. Their shutdown routine does not
  run on the RESET button.
- The module system, BASIC extensions and the FDC driver have only been
  verified in Studio.
