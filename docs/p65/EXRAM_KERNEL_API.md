# EXRAM kernel API

The supported cards expose either 8 or 32 banks of 16 KiB through
`$8000–$BFFF`. A write to `$C080 + bank` selects a bank regardless of the data
byte. Reads are open bus and do not select a bank. Reset selects bank 0 without
clearing SRAM.

The optional EXRAM build of AppartusOS adds these calls (see
[kernel_api.inc](../../Firmware/src/kernel_api.inc)):

| Routine | Inputs and results |
|---|---|
| `OS_EXRAM_SELECT` | A=bank; C=1 if outside the detected bank count; clobbers X |
| `OS_EXRAM_BANK` | A=software bank mirror |
| `OS_EXRAM_READ` | X=bank, `OS_ZP_OSPTR`=window address; returns A=byte, C=1 invalid |
| `OS_EXRAM_WRITE` | X=bank, `OS_ZP_OSPTR`=window address, A=byte; C=1 invalid |
| `OS_EXRAM_INFO` | C=1 if probe passed; A=8 or 32 banks, or 0 on failure; X=64 256-byte pages per bank |
| `OS_BANK_CALL` | A=bank, `OS_ZP_OSPTR`=target; see [application ABI](P65_APPLICATION_ABI.md) |
| `OS_BANK_COPY` | A=owner, X=source bank, Y=destination bank, offsets and length in `$49-$4E`; see [block copy](#block-copy) |

The EXRAM firmware probes at startup, on `XINFO`, `XTEST`, and before loading
or running a P65 image. `OS_EXRAM_INFO` also reprobes; select and access calls
use the last detected count. A probe temporarily writes distinct signatures at
`$8000` in banks 0 and 8, then restores both bytes and the selected bank. It
assumes a working 8-bank card mirrors bank 8 to bank 0, while a working 32-bank
card has independent banks. Other sizes and arbitrary decoder faults are not
identified reliably; use the destructive `XTEST` to check all detected banks.
An absent or unresponsive card reports zero. The probe is not appropriate for
another device mapped to the EXRAM window.

Read and write preserve the selected bank and clobber X/Y. No IRQ handler
uses EXRAM; do not call these routines from an ISR. Reprobe after changing
hardware; the API does not continuously detect card removal.

Direct hardware writes bypass the bank mirror. If an application uses them
from fixed memory, resynchronize it with `OS_EXRAM_SELECT` before making
kernel calls or returning. Never switch out the bank containing the next
instruction. The loader's private streaming copy uses a 24-bit remaining
length, crosses bank boundaries automatically and never writes to I/O. The
public [block copy](#block-copy) stays inside one bank at each end. There is
no clear call.

`XTEST` is refused with `?EXRAM IN USE` while any bank has an
[owner](#bank-ownership); run `XDEL` first to release a loaded P65 program.
Otherwise it requires `Y`, probes the card and performs three write/verify
passes over all detected banks (low address/data, page address, bank). Code
runs in ROM and exits with bank 0 selected. The contents are destroyed. P65
images requiring more than the detected number of banks are rejected before the
image is written.

## Bank ownership

A table of 32 bytes in internal RAM records one owner per bank (`$00` = free).
These calls only change that table: they never select a bank or touch EXRAM.

| Address | Routine | In | Out | Clobbers | C=1 (nothing changes) |
|---|---|---|---|---|---|
| `$FF8A` | `OS_BANK_ALLOC` | A=owner | A=bank | X, Y | invalid owner or no free bank; A is kept |
| `$FF8D` | `OS_BANK_FREE` | X=bank, A=owner | — | — | invalid argument, free bank or another owner |
| `$FF90` | `OS_BANK_CLAIM` | X=bank, A=owner | — | Y | invalid argument or bank already owned, also by A |
| `$FF93` | `OS_BANK_COUNT` | A=owner, 0=free | A=number of banks | X, Y | invalid owner; A=0 |

- Call with `JSR`; C=0 means success. Other flags are undefined.
- **Owners:** `$01` kernel, `$02` P65 program, `$03` BankBASIC, `$04` RAMDisk,
  `$10-$FF` applications. `$00` and `$05-$0F` are refused. Constants are in
  [kernel_api.inc](../../Firmware/src/kernel_api.inc). Callers are not
  authenticated: an owner ID is a convention, not protection.
- **Banks:** 0 to detected count − 1, i.e. 0–7 or 0–31. `OS_BANK_ALLOC` returns
  the highest free one. Without a card ALLOC, FREE and CLAIM fail and COUNT
  returns 0.
- **Lifetime:** a probe (`OS_EXRAM_INFO`, `XINFO`, `XTEST`, P65 commands) never
  changes the table; while the count is 0 the calls refuse but the owners stay.
  A soft `RESET` (`$FF00`) and `OS_SHELL` release the `$02` banks together with
  the [P65 program](#p65-program-lifecycle) and keep all other owners. The
  hardware reset clears the whole table; it does not clear EXRAM.
- Not for interrupt handlers, like the other EXRAM calls.

**Not enforced:** ownership is cooperative software management, not hardware
protection. [`OS_BANK_COPY`](#block-copy), the P65 loader and `XTEST` consult
the table before they write. `OS_EXRAM_SELECT`/`WRITE`, `OS_BANK_CALL` and
direct hardware access do not.

### Cost

Measured from the linker maps against the previous build, compact and full
EXRAM profile alike:

| Resource | Cost |
|---|---:|
| ROM | 118 bytes (106 code, 12 jump table) |
| Internal RAM (BSS) | 32 bytes |
| Zero page | 0 bytes |

Free ROM went from 5042 to 4924 bytes (compact) and from 2495 to 2377 bytes
(all options). The standard ROM without EXRAM is byte-identical. Worst case with
32 banks, counted from instruction timings: about 400 cycles for ALLOC and 530
for COUNT (0.13 ms at 4 MHz); FREE and CLAIM take constant time.

### Tests

[test_exram_bank.py](../../Firmware/tests/test_exram_bank.py) calls the four
entries from RAM and checks results, preserved registers and the table:

```text
python Firmware/tests/test_exram_bank.py --cli output/studio-ci/Release/p65studio-cli.exe --rom output/firmware/APPARTUS_OS_EXRAM.bin --map output/firmware/appartus_os_exram.map
```

| Configuration | Result |
|---|---|
| 32 banks, compact and all-options ROM | pass |
| 8 banks, count forced in RAM (runs in CI) | pass |
| 8 banks, real probe with a mirroring CLI (`--cli128`, local) | pass |
| No card | pass |

Studio models only the 32-bank card. The `--cli128` run used a temporary CLI
build that decodes three bank bits. The allocator has not been run on the
physical board.

## Block copy

`OS_BANK_COPY` (`$FF96`) copies 0 to 16384 bytes from one EXRAM location to
another, in the same bank or between two banks.

| Argument | Where | Values |
|---|---|---|
| Owner of the destination bank | A | `$01-$04`, `$10-$FF` |
| Source bank | X | below the detected count |
| Destination bank | Y | below the detected count |
| Source offset | `OS_ZP_RDSRC` (`$49-$4A`) | `$0000-$3FFF` |
| Destination offset | `OS_ZP_RDDST` (`$4B-$4C`) | `$0000-$3FFF` |
| Length | `OS_ZP_SIZELO/HI` (`$4D-$4E`) | `$0000-$4000` |

Offsets count from the start of the bank: offset `$0000` is `$8000` in the
window. A window address is refused. Both ends must satisfy
`offset + length <= $4000`, checked without 16-bit wrap-around.

| Result | A | Meaning |
|---|---:|---|
| C=0 | 0 | copied |
| C=1 | 1 `BANK_ERR_OWNER` | A was not a valid owner |
| C=1 | 2 `BANK_ERR_BANK` | source or destination bank not detected |
| C=1 | 3 `BANK_ERR_ACCESS` | destination bank is free or has another owner |
| C=1 | 4 `BANK_ERR_RANGE` | one of the ranges leaves its bank |

```asm
    LDA #<$0100
    STA OS_ZP_RDSRC
    LDA #>$0100
    STA OS_ZP_RDSRC+1
    STZ OS_ZP_RDDST
    STZ OS_ZP_RDDST+1
    STZ OS_ZP_SIZELO
    LDA #>$0400
    STA OS_ZP_SIZEHI
    LDA #BANK_OWNER_APP     ; must own bank 7
    LDX #2                  ; from bank 2, offset $0100
    LDY #7                  ; to bank 7, offset $0000
    JSR OS_BANK_COPY
    BCS copy_failed         ; A = BANK_ERR_*
```

- **Checks come first.** A refused call changes no memory, no bank selection and
  none of the zero-page arguments. The checks run in the order of the error
  codes, also when the length is 0.
- **Ownership:** only the destination needs to belong to the caller. The source
  may be free or belong to anybody, since it is only read. Claim or allocate the
  destination first.
- **Zero length** copies nothing and succeeds if all other arguments are valid.
  An offset of `$4000` is accepted only with length 0.
- **Overlap:** ranges in the same bank may overlap in either direction.
- **Bank selection:** on return the hardware selects the bank recorded in the
  software mirror, as before the call. The routine never changes the mirror, so
  resynchronize first after direct writes to `$C080-$C09F`.
- **Registers:** clobbers A, X, Y. A successful call also consumes `$49-$4E`.
- **Callers** may run from fixed RAM or from the EXRAM window (the code is in
  ROM). Overwriting the caller's own code or data is not prevented.
- Not reentrant and not for interrupt handlers. Interrupts stay enabled; no OS
  handler changes the bank.

A copy inside one bank uses the kernel's overlap-safe memory move directly. A
copy between banks goes through a private 128-byte buffer in internal RAM, with
two bank writes per 128 bytes. The SD and XMODEM buffers are not used.

### Speed

CPU cycles from `JSR OS_BANK_COPY` to its return, interrupts disabled, measured
in Studio; time at 4 MHz. Setting up the arguments is not included. "Forward"
and "backward" are chosen by address order: backward when the destination offset
is higher than the source offset, whether or not the ranges overlap.

| Bytes | Same bank, forward | Same bank, backward | Between banks |
|---:|---:|---:|---:|
| 16 | 586 (0.146 ms) | 564 (0.141 ms) | 804 (0.201 ms) |
| 128 | 2938 (0.735 ms) | 2580 (0.645 ms) | 4169 (1.042 ms) |
| 1024 | 16688 (4.172 ms) | 18766 (4.691 ms) | 31866 (7.966 ms) |
| 16384 | 263298 (65.825 ms) | — | 506536 (126.634 ms) |

The table is the compact build. Offsets in these runs: forward `$2000`→`$0000`,
backward `$0000`→`$2000`, between banks `$0000`→`$0000`; 16 KiB in one bank is
`$0000` onto itself. Page crossings add a little, both at other offsets and
when the link places the staging buffer across a page boundary: in the build
with all options, 16 KiB between banks takes 521767 cycles (130.442 ms). The
physical board has not been timed.

### Cost

| Resource | Cost |
|---|---:|
| ROM | 200 bytes (197 code, 3 jump table) |
| Internal RAM (BSS) | 131 bytes (128-byte buffer, 3 bytes of state) |
| Zero page | 0 bytes (arguments use the existing OS slots) |

Free ROM went from 4924 to 4724 bytes (compact) and from 2377 to 2177 bytes
(all options). The standard ROM without EXRAM is byte-identical.

### Tests

[test_exram_copy.py](../../Firmware/tests/test_exram_copy.py) fills all 512 KiB
with random bytes, repeats every copy in a model and compares all 32 banks byte
for byte after each call. It also prints the table above.

```text
python Firmware/tests/test_exram_copy.py --cli output/studio-ci/Release/p65studio-cli.exe --rom output/firmware/APPARTUS_OS_EXRAM.bin --map output/firmware/appartus_os_exram.map
```

Covered: sizes 0, 1, 127, 128, 129, 255, 256, 257 and 16384 within and between
banks, overlap in both directions, refused banks, owners, offsets, lengths and
wrap-around, unchanged owner table, bank selection, RAMDisk and program RAM, a
caller running from EXRAM, and 32, 8 and 0 banks. The 8-bank and `--cli128`
arrangements are the same as for bank ownership. The copy has not been run on
the physical board.

## P65 program lifecycle

At most one P65 program is loaded. It owns banks 0 to n-1 as owner `$02`, where
n is the bank count in its header. `XLOAD` from serial and from SD behave the
same way.
1. **Checks, before anything changes:** header, required hardware, detected bank
   count and ownership of banks 0 to n-1. Each of them must be free or `$02`.
   Any other owner refuses the load with `?EXRAM/P65 ERROR`; the table, EXRAM
   and the previous program stay as they were.
2. **Reservation:** all `$02` banks are released, banks 0 to n-1 are claimed and
   the previous program stops being valid. Data is written only after this.
3. **Success:** the CRC-32 matches and the new program becomes valid.
4. **Failure after step 2** (cancel, timeout, too many bad blocks, early end,
   read error, wrong CRC): no program is loaded and no bank has owner `$02`. The
   previous program is gone, because it was being overwritten.

`XDEL` unloads the program: it releases every `$02` bank and selects bank 0.
`XINFO` then shows `NO P65` and `XRUN` is refused. EXRAM is not cleared. `XDEL`
prints `EXRAM OK` also when nothing is loaded or the card does not answer.

The same cleanup runs on soft `RESET` and `OS_SHELL` (also when a program
returns through it). A program that ends with `RTS` stays loaded and can be run
again.

`XRUN` runs the program only while every bank 0 to n-1 still has owner `$02`
and bank 0 still holds the loaded header. If a bank was released or given to
another owner, `XRUN` prints `?EXRAM/P65 ERROR`, does not enter the program and
unloads it. Only `$02` banks are released; other owners keep their banks and
contents. `XINFO` keeps showing the program until `XRUN` or another cleanup.
A missing card refuses `XRUN` without unloading.

Owner `$02` belongs to the loader. A program that claims additional banks as
`$02` gets them released with itself; use `$10-$FF` for banks that must survive.
The shell has no command that releases other owners, so after a program leaves
such banks behind, only their owner or a hardware reset can free them.

### Cost

Measured from the linker maps against Phase 3B, compact and all-options profile
alike:

| Resource | Cost |
|---|---:|
| ROM | 137 bytes (123 code, 19 data, 5 fewer in ROMTAIL) |
| Internal RAM (BSS) | 0 bytes |
| Zero page | 0 bytes |

Free ROM went from 4724 to 4587 bytes (compact) and from 2177 to 2040 bytes
(all options). The standard ROM without EXRAM is byte-identical. The public
jump table did not change.

### Tests

[test_p65_lifecycle.py](../../Firmware/tests/test_p65_lifecycle.py) loads over
XMODEM and SD and compares both the owner table and the bytes in the banks:
full 512 KiB images, smaller and larger replacements, conflicts with each kind
of owner, every way of failing before and after the first write, `XDEL`, soft
`RESET`, `OS_SHELL` and the `XTEST` refusal.

```text
python Firmware/tests/test_p65_lifecycle.py --cli output/studio-ci/Release/p65studio-cli.exe --rom output/firmware/APPARTUS_OS_EXRAM.bin --map output/firmware/appartus_os_exram.map
```

It passes in Studio on the 32-bank card. The lifecycle has not been run on the
physical board.

## Bank map: XMAP

The `XMAP` shell command lists the owner of every detected bank:

```text
> XMAP
EXRAM: 512 KiB
BANK: 00 FREE: 1C USED: 04
00:02 01:02 02:02 03:02
04:00 05:00 06:00 07:00
08:00 09:00 0A:00 0B:00
0C:00 0D:00 0E:00 0F:00
10:00 11:00 12:00 13:00
14:00 15:00 16:00 17:00
18:00 19:00 1A:00 1B:00
1C:00 1D:00 1E:00 1F:00
```

- `EXRAM:` is 0, 128 or 512 KiB, i.e. 0, 8 or 32 detected banks.
- `BANK:` is the selected bank; `FREE:` and `USED:` count banks. All numbers
  except the capacity are hexadecimal.
- Each entry is `bank:owner` with the [owner IDs](#bank-ownership): `00` free,
  `01` kernel, `02` P65 program, `03` BankBASIC, `04` RAMDisk, `10`-`FF`
  applications.
- Without a card it prints the two header lines with 0 KiB and no entries.

`XMAP` probes the card like `XINFO`, so banks 0 and 8 are written and restored.
It changes no EXRAM content, owner, bank selection or P65 program state. It does
not check the program; a lost `$02` bank shows up here and `XRUN` acts on it.

### Cost

Measured from the linker maps against Phase 3C, compact and all-options profile
alike:

| Resource | `XMAP` | `XRUN` owner check | Total |
|---|---:|---:|---:|
| ROM | 179 bytes | 13 bytes | 192 bytes |
| Internal RAM (BSS) | 0 | 0 | 0 |
| Zero page | 0 | 0 | 0 |

Free ROM went from 4587 to 4395 bytes (compact) and from 2040 to 1848 bytes
(all options). The standard ROM without EXRAM is byte-identical. The public
jump table did not change.

### Tests

[test_p65_lifecycle.py](../../Firmware/tests/test_p65_lifecycle.py) compares the
whole `XMAP` output with the owner table and checks that table, selection,
program state and the probed banks are unchanged: empty and full EXRAM, several
owners, before and after `XLOAD` and `XDEL`, and no card. It also removes or
reassigns banks of a loaded program and checks that `XRUN` refuses it. The
8-bank case runs on a ROM copy whose probe reports 8 banks, or with `--cli128`
on a mirroring CLI. `XMAP` has not been run on the physical board.
