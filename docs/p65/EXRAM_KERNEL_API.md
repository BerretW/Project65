# EXRAM kernel API

> The API is current. `XTEST`, ROM profiles and the linked Studio tests belong
> to releases before [AppartusOS V12](V12_KERNEL.md); current tests are listed
> there.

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
| `OS_BANK_CALL` | A=physical bank, `OS_ZP_OSPTR`=target; clobbers A/X/Y, C=1 invalid |
| `OS_BANK_COPY` | A=owner, X=source bank, Y=destination bank, offsets and length in `$49-$4E`; see [block copy](#block-copy) |
| `OS_MOD_CALL` (`$FF99`) | call into a module's logical bank; see [call gate](P65_APPLICATION_ABI.md#calls-between-banks) |
| `OS_MOD_BANK` (`$FF9C`) | X=module (0=current), A=logical bank; A=physical bank, X=owner |
| `OS_P65_LOAD` (`$FF9F`) | A/X=[source table](P65_APPLICATION_ABI.md#loader-sources); A=module ID |
| `OS_MOD_CURRENT` (`$FFA2`) | A=running module ID, 0=none |
| `OS_IFACE_FIND` (`$FFA5`), `OS_IFACE_CALL` (`$FFA8`) | find or call the provider of an [interface](P65_MODULE_GUIDE.md#calling-an-interface) |
| `OS_MOD_UNLOAD` (`$FFAB`) | X=module; shutdown and remove it |
| `OS_RD_MAINT` (`$FFB1`) | A=`RD_MAINT_*`; [RAMDisk maintenance](#ramdisk-maintenance), ROMs with `P65_ENABLE_PACK` |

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
[owner](#bank-ownership); run `XDEL ALL` first to remove resident modules.
Otherwise it requires `Y`, probes the card and performs three write/verify
passes over all detected banks (low address/data, page address, bank). Code
runs in ROM and exits with bank 0 selected. The contents are destroyed. P65
images requiring more than the free banks are rejected before the image is
written.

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
- **Owners:** `$01` kernel, `$02` foreground scratch, `$03` BankBASIC, `$04`
  RAMDisk, `$10-$FF` applications. `$08-$0F` belong to resident modules (module
  ID n owns `$08 + n - 1`) and only the loader changes them. `$00` and `$05-$0F`
  are refused by ALLOC, FREE, CLAIM and COUNT. Constants are in
  [kernel_api.inc](../../Firmware/src/kernel_api.inc). Callers are not
  authenticated: an owner ID is a convention, not protection.
- **Banks:** 0 to detected count − 1, i.e. 0–7 or 0–31. `OS_BANK_ALLOC` returns
  the highest free one; the module loader takes the lowest, so the two usually
  grow towards each other. Without a card ALLOC, FREE and CLAIM fail and COUNT
  returns 0.
- **Lifetime:** a probe (`OS_EXRAM_INFO`, `XINFO`, `XTEST`, P65 commands) never
  changes the table; while the count is 0 the calls refuse but the owners stay.
  `$02` banks are freed when `XRUN` returns and on soft `RESET` (`$FF00`) and
  `OS_SHELL`; [resident modules](#resident-modules) and all other owners keep
  their banks. The hardware reset clears the whole table; it does not clear
  EXRAM.
- The [RAMDisk](EXRAM_MEMORY_MANAGEMENT.md#ramdisk-in-exram) owns `$04`:
  `FORMAT` releases every `$04` bank, so applications must not use that owner.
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

`test_exram_bank.py` calls the four
entries from RAM and checks results, preserved registers and the table:

```text
python Firmware/tests/test_exram_bank.py --cli output/studio-ci/Release/p65studio-cli.exe --rom output/firmware/APPARTUS_OS_EXRAM.bin --map output/firmware/appartus_os_exram.map
```

| Configuration | Result |
|---|---|
| 32 banks, compact and all-options ROM | pass |
| 8 banks, mirroring Studio card (`--exram-banks 8`), real probe | pass |
| No card | pass |

All three run in CI on both EXRAM profiles. The allocator has not been run on the
physical board.

## Block copy

`OS_BANK_COPY` (`$FF96`) copies 0 to 16384 bytes from one EXRAM location to
another, in the same bank or between two banks.

| Argument | Where | Values |
|---|---|---|
| Owner of the destination bank | A | `$01-$04`, `$08-$FF` (not `$05-$07`); a module gets its own with `OS_MOD_BANK` |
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

`test_exram_copy.py` fills the whole
card with random bytes, repeats every copy in a model and compares all physical
banks byte for byte after each call. It also prints the table above.

```text
python Firmware/tests/test_exram_copy.py --cli output/studio-ci/Release/p65studio-cli.exe --rom output/firmware/APPARTUS_OS_EXRAM.bin --map output/firmware/appartus_os_exram.map
```

Covered: sizes 0, 1, 127, 128, 129, 255, 256, 257 and 16384 within and between
banks, overlap in both directions, refused banks, owners, offsets, lengths and
wrap-around, unchanged owner table, bank selection, RAMDisk and program RAM, a
caller running from EXRAM, and 32, 8 (mirroring card) and 0 banks. The copy has
not been run on the physical board.

## RAMDisk maintenance

`OS_RD_MAINT` (`$FFB1`) is the ROM part of
[`RDPACK.P65`](../../examples/p65/README.md#rdpackp65-compact-the-ramdisk). It
exists in EXRAM ROMs built with `P65_ENABLE_PACK` and `P65_ENABLE_VFS=0`;
profile D dropped it when the fenced SD transport was added. Older ROMs hold
other code at `$FFB1`, so check that the byte there is `$4C` (`JMP`) before the
first call. An EXRAM ROM without PACK returns C=1 and leaves A unchanged.

| A | Result (C=0) | Refused (C=1) |
|---|---|---|
| `RD_MAINT_CHECK` (0) | A = banks used by the disk | A = `RD_MAINT_ERR_*` |
| `RD_MAINT_BANK` (1), X = logical bank | A = physical bank; keeps X | logical bank not in use |
| `RD_MAINT_COMMIT` (2) | free page lowered to the end of the last file, unused banks released; A = banks | A = `RD_MAINT_ERR_*` |

Errors: `0` no EXRAM RAMDisk or unknown function, `1` damaged header, bank map
or ownership, `2` a RAMDisk file is open (VFS builds).

The caller owns the directory changes:

1. `CHECK`, then validate **every** directory entry at `RD_EXRAM_DIR` (`$7F00`)
   before changing anything: the number of valid entries equals `RDH_COUNT`, no
   entry is empty, none extends past the free page `RDH_FREE` and none overlaps
   another. The kernel does not check the entries in `CHECK`.
2. `RDE_STOR` is a **logical page**: page *p* is page `p & 63` of logical bank
   `p / 64`. Copy data with `OS_BANK_COPY` (owner `BANK_OWNER_RAMDISK`), with the
   physical banks from `BANK`. Moving a file toward lower pages one page at a
   time in ascending order is safe even when source and destination overlap.
3. Change only `RDE_STOR`, after all pages of that file have been copied.
4. `COMMIT`, then compare `RDH_FREE` with the expected end. `COMMIT` keeps the
   old free page if any entry is damaged.

`CHECK` and `COMMIT` clobber X, Y, `OS_ZP_RDPTR`, `OS_ZP_RDSRC` and
`OS_ZP_SIZELO/HI`; all calls keep the selected bank. Not for interrupt handlers.
The kernel never gives the RAMDisk a bank of another owner, and `COMMIT` only
releases `$04` banks from the disk's map, so module banks, including the
caller's own, are never touched.

A reset or power failure in the middle of a move can leave one file partially
copied over another; `CHECK` cannot detect that. Do not reset the board while
`RDPACK` runs.

### Cost

57 bytes of ROM (3-byte jump table entry, 54 bytes of code), no RAM, BSS or zero
page. The check and reclaim routines are the ones `DEL` and `SAVE` already use.
Removing the built-in `PACK` from profile D saves 565 bytes; the net gain is 508
bytes (free ROM 11 → 519 bytes).

## Resident modules

Up to eight P65 programs stay loaded at once. The loader gives each the lowest
free banks, which need not be contiguous, and never moves or replaces a resident
one. Module ID n owns its banks as `$08 + n - 1`; its logical bank *L* is the
*L*-th lowest of them. The lifecycle, shell commands, reset behaviour, call gate
and loader interface are in the
[application ABI](P65_APPLICATION_ABI.md#lifecycle).

`XDEL id` frees only that module's banks; `XDEL ALL` frees every module and the
`$02` scratch banks. EXRAM is not cleared. The shell has no command that
releases `$10-$FF` banks a program left allocated; only their owner or a
hardware reset can free them.

`test_resident.py` checks the registry,
ownership table and bank contents: several modules, calls between banks with
physical ≠ logical, nesting, deletion and reuse, fragmentation, a full table,
rejected, interrupted and corrupted images from XMODEM, SD and a custom source,
RAMDisk coexistence, reset, 0, 8 and 32 banks and the floppy loader.
`test_p65_lifecycle.py` checks
`XMAP`, the `XRUN` ownership checks and the hardware-test examples.

```text
python Firmware/tests/test_resident.py --cli output/studio-ci/Release/p65studio-cli.exe --rom output/firmware/APPARTUS_OS_EXRAM.bin --map output/firmware/appartus_os_exram.map --listing output/firmware/appartus/exram/appartus_p65.lst
```

Both run in Studio only; resident modules have not been run on the physical
board.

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
  `01` kernel, `02` scratch, `03` BankBASIC, `04` RAMDisk, `08`-`0F` modules 1-8,
  `10`-`FF` applications.
- Without a card it prints the two header lines with 0 KiB and no entries.

`XMAP` probes the card like `XINFO`, so banks 0 and 8 are written and restored.
It changes no EXRAM content, owner, bank selection or module state. It does not
check the modules; a lost bank shows up here and `XRUN` acts on it. It has not
been run on the physical board.
