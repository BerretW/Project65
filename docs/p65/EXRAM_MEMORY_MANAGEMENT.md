# EXRAM memory management

**Status: implemented are the ownership table with ALLOC, FREE, CLAIM and COUNT
(Phase 3A, [bank ownership](EXRAM_KERNEL_API.md#bank-ownership)),
`OS_BANK_COPY` (Phase 3B, [block copy](EXRAM_KERNEL_API.md#block-copy)), the
P65 program lifecycle with `XDEL` and a guarded `XTEST`
(Phase 3C, [lifecycle](EXRAM_KERNEL_API.md#p65-program-lifecycle)), the
`XMAP` bank map with an ownership check in `XRUN`
(Phase 3D, [XMAP](EXRAM_KERNEL_API.md#bank-map-xmap)), the
[RAMDisk in EXRAM](#ramdisk-in-exram) (Phase 4A) and the reclaimed
[internal RAM](#internal-ram) (Phase 4B). BankBASIC is still design.**
The page fixes the ownership rules and the API that BankBASIC, the RAMDisk and P65
programs share.

## Memory

| Range | Size | Owner |
|---|---:|---|
| `$0000-$7FFF` | 32 KiB | Fixed internal RAM, always visible |
| `$8000-$BFFF` | 16 KiB | Window onto one EXRAM bank |
| EXRAM | 512 KiB | 32 banks of 16 KiB (8 banks on the 128 KiB card) |

A write to `$C080 + bank` (`$C080-$C09F`) selects the bank; the data byte is ignored.
Reading these addresses returns nothing useful, so the kernel keeps the selected bank
in `_ex_bank` in internal RAM. The ROM is not banked.

## What exists today

- `OS_EXRAM_SELECT`, `OS_EXRAM_BANK`, `OS_EXRAM_READ`, `OS_EXRAM_WRITE`,
  `OS_EXRAM_INFO`, `OS_BANK_CALL`, `OS_BANK_COPY` and the ownership calls; see
  [EXRAM kernel API](EXRAM_KERNEL_API.md).
- The kernel claims banks for a loaded P65 program and for RAMDisk files, and
  `XTEST` refuses to run while any bank is owned. BASIC does not use EXRAM.
- No IRQ or NMI handler of the OS changes the bank.

## Rules for the allocator

1. **All allocation data is in internal RAM.** It must survive bank switching, `XTEST`
   and programs that fill their banks. The table is one byte per bank (32 bytes):
   `$00` free, otherwise the owner.
2. **Owners** are small numbers: `$01` kernel, `$02` P65 program, `$03` BankBASIC,
   `$04` RAMDisk, `$10-$FF` free for applications.
3. **Only the owner frees a bank.** The kernel frees everything owned by `$02` before it
   loads another P65 image.
4. **Code that switches banks runs from ROM or internal RAM** and restores the previous
   bank before it returns, also on error.
5. **Interrupt handlers do not select banks.** A handler that must do so later has to save
   and restore `_ex_bank` together with the hardware selection.
6. **Every call is limited to the detected count**, so the same code serves 8 and 32 banks
   and a repeated probe never rewrites the table.

## Calls

The jump table continues behind `OS_EXRAM_INFO` (`$FF87-$FF89`); the movable `ROMTAIL`
segment follows it. Every call returns C=0 on success.

| Address | Call | In | Out |
|---|---|---|---|
| `$FF8A` | `OS_BANK_ALLOC` | A=owner | A=bank; C=1 none free |
| `$FF8D` | `OS_BANK_FREE` | X=bank, A=owner | C=1 not owned by A |
| `$FF90` | `OS_BANK_CLAIM` | X=bank, A=owner | C=1 already used; for fixed layouts such as P65 |
| `$FF93` | `OS_BANK_COUNT` | A=owner, 0 for free banks | A=number of banks |
| `$FF96` | `OS_BANK_COPY` | A=owner, X=source bank, Y=destination bank, offsets and length in `$49-$4E` | A=0, or C=1 and A=error |

`OS_BANK_COPY` writes only to a bank owned by the caller and reads from any bank. Between
banks it stages 128 bytes in its own internal RAM buffer
([details](EXRAM_KERNEL_API.md#block-copy)).

## P65 images

The P65 format numbers its banks from 0 and programs call each other by physical bank
number. Relocating an image would need a new format. The loader therefore claims banks
0 to n-1 **before** writing the first byte and refuses the load with `?EXRAM/P65 ERROR`
when any of them has another owner
([lifecycle](EXRAM_KERNEL_API.md#p65-program-lifecycle)). The RAMDisk allocates
from the highest bank downwards, and BankBASIC should too.

## RAMDisk in EXRAM

EXRAM builds store RAMDisk files in EXRAM when a card is detected. Without a card
they use an internal disk of the same 7920 bytes as before, and the standard
firmware is unchanged. The choice is made once, after a hardware reset. A full
EXRAM disk never spills into internal RAM. Source:
[appartus_rdbank.inc](../../Firmware/src/os/appartus_rdbank.inc).

### Layout

- In EXRAM builds the 16-byte header and the 16-entry directory are at
  `$7EF0-$7FFF` (272 bytes). The signature is `AP2X`, the internal disk uses
  `AP2S`; the standard firmware keeps `APOS` at `$6000`.
- File data lives on a logical disk of 256-byte pages. The entry's storage field
  (`RDE_STOR`) and the header's free pointer are 16-bit **page numbers**, not
  addresses. Sizes are still bytes.
- Logical bank `n` holds pages `64n` to `64n+63`. A 32-byte map in kernel RAM
  translates it to a physical bank. Files share banks and may cross them.
- Every file starts on a page boundary, so up to 255 bytes per file are unused.
- Without a card the internal disk keeps file data at `$6000-$7EEF`, with the
  free pointer and `RDE_STOR` holding addresses as before.

### Internal RAM

With a card the internal disk area is free, so BASIC and native programs get it.
The kernel decides this from the detected card (`mem_top`), not from the build.

| | Standard build, or EXRAM build without a card | EXRAM build with a card |
|---|---|---|
| BASIC program | `$2000-$4EFF`, 12032 bytes | `$2000-$6EFF`, 20224 bytes |
| BASIC arrays and strings | `$5000-$5DFF`, 3584 bytes | `$7000-$7DFF`, 3584 bytes |
| `GO` entry points | `$1800-$5DFF` | `$1800-$7DFF` |
| `RUN` load range | `$1800-$5FFF` | `$1800-$7EEF` |
| RAMDisk header and directory | `$6000-$610F` (standard), `$7EF0-$7FFF` (EXRAM build) | `$7EF0-$7FFF` |

The program size includes the two-byte end marker. `$7E00-$7EEF` stays unused by
BASIC. `SAVE` may read any internal RAM below `$8000`, and Intel HEX `LOAD`
writes anywhere below `$8000` as before, so a transfer into `$7EF0-$7FFF`
destroys the directory. A BASIC program larger than 12032 bytes can be loaded
only with the card: without it `LOAD` answers `?BAD FILE`.

### Allocation policy

- Banks are taken lazily with owner `$04`, highest free bank first. An empty disk
  owns no bank.
- The disk holds exactly `ceil(free pointer / 64)` banks. Deleting or shrinking
  the last file lowers the free pointer and releases the banks behind it.
- A gap in the middle stays allocated until `PACK` (profiles with
  `P65_ENABLE_PACK`; the standard image and profile D). Without `PACK`, delete the
  files behind the gap or `FORMAT`.
- `SAVE` checks the name, source range, directory slot, bank map and the number of
  free banks before it writes or allocates anything. A refused `SAVE` therefore
  leaves files, directory and ownership table unchanged.
- Every command that reads, writes or releases disk banks first checks the map:
  the bank count matches the free pointer and does not exceed the detected count,
  and every mapped bank is in range, owned by `$04` and listed only once.
  `DEL` also refuses a damaged map, so no bank is released through it.
- P65 programs need banks 0 to n-1. A load that meets a RAMDisk bank is refused,
  and RAMDisk never takes a bank of another owner. `FULL512.P65` needs an empty
  disk and no other owner.
- `XDEL` does not touch RAMDisk banks. `FORMAT` releases **all** `$04` banks,
  including any that an application claimed with that reserved owner, and no
  other bank.

### Limits and `FREE`

| | Value |
|---|---|
| Files | 16, names up to 8 characters |
| Total data | 128 KiB (8 banks) or 512 KiB (32 banks), shared with other owners |
| File size field | 16 bits |
| File size through `SAVE` | at most 32 KiB: the source must be internal RAM below `$8000` |

`FREE` prints six hexadecimal digits: (free banks + RAMDisk banks) × 16 KiB minus
the pages below the free pointer. Banks of other owners are not counted, so the
value changes when a program is loaded or removed. Gaps awaiting `PACK` count as
used. An empty 512 KiB card shows `Free: $080000`.

### Reset

| Event | Result |
|---|---|
| Soft `RESET` (`$FF00`), `OS_SHELL` | Files and `$04` banks are kept. The disk is formatted only if header, map and ownership table no longer agree. |
| Hardware RESET button or power-on, card present | The ownership table is cleared, so the disk is **always formatted** (`RAMDisk init...`). Old SRAM contents are not trusted. |
| Hardware reset, no card | A valid internal disk is kept, as before. |

On a machine with a card, files therefore no longer survive the RESET button. The
internal disk did.

Updating an EXRAM firmware that kept the header at `$6000` (or switching from the
standard firmware) formats the disk once: the old header is not at `$7EF0`, and
the signature differs.

### Interfaces

Shell, BASIC `SAVE`/`LOAD`, `RUN`, `PACK` and file descriptors work as before.
Assembly programs must not read file data through `RDE_STOR`; use `OS_RD_RUN`, or
`OS_FOPEN`/`OS_FGETC` in VFS builds. Every kernel access restores the selected
bank (`_ex_bank`). The SAVE source and RUN target are internal RAM; the file name
may be anywhere visible to the caller. A `$04` bank map that does not match makes
commands answer `?INVALID RAMDISK`; `FORMAT` recovers.

### Cost

Including the Phase 4B memory reclaim and map checks:

| Profile | ROM | BSS | Zero page |
|---|---:|---:|---:|
| Standard (A), minimal | 0 (standard image byte-identical) | 0 | 0 |
| Compact EXRAM (B) | +823 | +46 | 0 |
| EXRAM + VFS (C) | +859 | +46 | 0 |
| EXRAM, all options (D) | +1008 | +48 | 0 |

Phase 4B alone adds 78 bytes of ROM (74 in D) and 2 bytes of BSS.

## Budget

The four ownership calls take 118 bytes of ROM and 32 bytes of internal RAM
([details](EXRAM_KERNEL_API.md#cost)). `OS_BANK_COPY` adds 200 bytes of ROM and 131 bytes
of internal RAM ([details](EXRAM_KERNEL_API.md#cost-1)). The P65 lifecycle adds 137 bytes
of ROM and no internal RAM ([details](EXRAM_KERNEL_API.md#cost-2)). `XMAP` and the `XRUN`
owner check add 192 bytes of ROM and no internal RAM
([details](EXRAM_KERNEL_API.md#cost-3)). None of them uses new zero page.

Totals per profile (linker maps, 4 MHz; free ROM counts every unused region of
the 16 KiB image):

| Profile | Free ROM | BSS | Zero page |
|---|---:|---:|---:|
| Minimal (`build_minimal.bat`) | 13810 | 8 (+41 DATA) | 46 |
| Standard (A) | 5589 | 4017 | 74 |
| Compact EXRAM (B) | 3572 | 4422 | 74 |
| EXRAM + VFS (C) | 2977 | 4482 | 74 |
| EXRAM, all options (D) | 840 | 4545 | 74 |

The limits of cooperative ownership are listed with the
[manual hardware tests](EXRAM_ACCEPTANCE.md#known-limitations).
