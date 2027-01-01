# EXRAM memory management

> The ownership model is current. References to ROM profiles, `XTEST` and ROM
> BASIC predate [AppartusOS V12](V12_KERNEL.md).

**Status: implemented are the ownership table with ALLOC, FREE, CLAIM and COUNT
(Phase 3A, [bank ownership](EXRAM_KERNEL_API.md#bank-ownership)),
`OS_BANK_COPY` (Phase 3B, [block copy](EXRAM_KERNEL_API.md#block-copy)), the
`XMAP` bank map (Phase 3D, [XMAP](EXRAM_KERNEL_API.md#bank-map-xmap)), the
[RAMDisk in EXRAM](#ramdisk-in-exram) (Phase 4A), the reclaimed
[internal RAM](#internal-ram) (Phase 4B) and
[resident P65 modules](#p65-modules) (Phase 5A) with drivers, libraries and
services ([Phase 5B](P65_MODULE_GUIDE.md)). BankBASIC is still design.**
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
  `OS_EXRAM_INFO`, `OS_BANK_CALL`, `OS_BANK_COPY`, the ownership calls and the
  module calls; see [EXRAM kernel API](EXRAM_KERNEL_API.md).
- The kernel claims banks for resident P65 modules and for RAMDisk files, and
  `XTEST` refuses to run while any bank is owned. BASIC does not use EXRAM.
- No IRQ or NMI handler of the OS changes the bank.

## Rules for the allocator

1. **All allocation data is in internal RAM.** It must survive bank switching, `XTEST`
   and programs that fill their banks. The table is one byte per bank (32 bytes):
   `$00` free, otherwise the owner.
2. **Owners** are small numbers: `$01` kernel, `$02` foreground scratch, `$03`
   BankBASIC, `$04` RAMDisk, `$08-$0F` resident modules 1-8, `$10-$FF` free for
   applications.
3. **Only the owner frees a bank.** The kernel frees `$02` banks when `XRUN`
   returns and on reset, and a module's banks when it is removed.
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
| `$FF90` | `OS_BANK_CLAIM` | X=bank, A=owner | C=1 already used; for fixed layouts |
| `$FF93` | `OS_BANK_COUNT` | A=owner, 0 for free banks | A=number of banks |
| `$FF96` | `OS_BANK_COPY` | A=owner, X=source bank, Y=destination bank, offsets and length in `$49-$4E` | A=0, or C=1 and A=error |
| `$FF99` | `OS_MOD_CALL` | inline module, logical bank and target | [call gate](P65_APPLICATION_ABI.md#calls-between-banks) |
| `$FF9C` | `OS_MOD_BANK` | X=module, A=logical bank | A=physical bank, X=owner |
| `$FF9F` | `OS_P65_LOAD` | A/X=[source table](P65_APPLICATION_ABI.md#loader-sources) | A=module ID, or C=1 and A=error |
| `$FFA2` | `OS_MOD_CURRENT` | — | A=running module ID |
| `$FFA5` | `OS_IFACE_FIND` | A=interface ID, Y=minimum version | X=module ID, A=version, or C=1 |
| `$FFA8` | `OS_IFACE_CALL` | inline interface ID and minimum version | [provider's registers](P65_MODULE_GUIDE.md#calling-an-interface) |
| `$FFAB` | `OS_MOD_UNLOAD` | X=module ID | C=1 and A=error |

`OS_BANK_COPY` writes only to a bank owned by the caller and reads from any bank. Between
banks it stages 128 bytes in its own internal RAM buffer
([details](EXRAM_KERNEL_API.md#block-copy)).

## P65 modules

P65 version 2 numbers banks logically, relative to each program, so the loader
can place them anywhere. Up to eight programs are resident
([lifecycle](P65_APPLICATION_ABI.md#lifecycle)).

- **Allocation:** a module gets the lowest free banks, one per 16 KiB of image,
  and owns them as `$08 + slot - 1`. The RAMDisk allocates from the highest bank
  downwards, and BankBASIC should too.
- **Fragmentation:** banks need not be contiguous; any free bank can be used.
  A load fails only when the total number of free banks is too small. A single
  program is still limited to the free banks, and no bank is ever moved.
- **Mapping:** logical bank *L* is the *L*-th lowest bank with the module's
  owner, so the 32-byte ownership table is the only bank map. A module's banks
  cannot be changed by ALLOC, FREE or CLAIM.
- **Registry:** 90 bytes of internal RAM for 8 slots (state, type, bank count,
  entry bank and address, hardware and CRC32), plus 7 bytes of call gate state.
  Names stay in the image header.
- **Version 1** images used physical bank numbers and are refused before
  anything changes.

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
  The external BASIC kernel uses AP3X/AP3S with a suffix table at
  `$7E70-$7EEF` for 12.3 filenames. It reduces internal data to 7792 bytes
  and banked RUN's upper boundary to $7E70; the banked capacity and page-aligned
  GO/BASIC limit do not change. Sixteen entries and all original field
  offsets remain unchanged.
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
- A gap in the middle stays allocated until it is compacted: the `PACK` command
  in the standard image, [`RDPACK.P65`](../../examples/p65/README.md#rdpackp65-compact-the-ramdisk)
  on EXRAM ROMs built with `P65_ENABLE_PACK` (VFS off), which have no `PACK`
  command. Without either, delete the files behind the gap or `FORMAT`.
- `SAVE` checks the name, source range, directory slot, bank map and the number of
  free banks before it writes or allocates anything. A refused `SAVE` therefore
  leaves files, directory and ownership table unchanged.
- Every command that reads, writes or releases disk banks first checks the map:
  the bank count matches the free pointer and does not exceed the detected count,
  and every mapped bank is in range, owned by `$04` and listed only once.
  `DEL` also refuses a damaged map, so no bank is released through it.
- P65 modules take the lowest free banks and the RAMDisk the highest, so they
  meet only when the card is full. A load without enough free banks is refused,
  and neither ever takes a bank of another owner. `FULL512.P65` needs an empty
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
value changes when a program is loaded or removed. Gaps awaiting compaction
count as used. An empty 512 KiB card shows `Free: $080000`.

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

Shell, BASIC `SAVE`/`LOAD`, `RUN` and file descriptors work as before.
Compaction is `RDPACK.P65` through [`OS_RD_MAINT`](EXRAM_KERNEL_API.md#ramdisk-maintenance).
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
of internal RAM ([details](EXRAM_KERNEL_API.md#cost-1)). None of this uses new zero
page.

The Phase 5A resident module manager replaces the single-program loader. It costs
1219 bytes of ROM in profiles B and C, and BSS shrinks by 17 bytes. Profile D
also drops `RENUM` (1275 bytes, together with 36 bytes of BSS), so its free ROM
grows by 56 bytes and BSS shrinks by 53 bytes. The standard ROM is
byte-identical to the previous release, and zero page is unchanged.

Phase 5B (system modules: interfaces, dependencies, init/shutdown, ABI 3) costs
1040 bytes of ROM and 24 bytes of BSS in profiles B and C; the module system
itself ([`appartus_modsys.asm`](../../Firmware/src/os/appartus_modsys.asm)) is
about 1 KiB. Profile D no longer fits `AUTO` (310 bytes, 13 bytes of BSS) with
it, so its free ROM drops by 730 bytes. The standard ROM is unchanged, and so is
zero page.

Phase 5C (BASIC extensions) removes the built-in graphics statements (235 bytes)
and adds the extension host, about 500 bytes. With 108 bytes of shorter shell
help and messages, profiles B-D grow by 157 bytes, BSS by 5 bytes and zero page
by one. `AUTO` and `RENUM` now live in `BASICEXT.P65`; removing the old `AUTO`
also frees 310 bytes in the standard ROM, which gains 594 bytes in total.

Totals per profile (linker maps; free ROM counts every unused region of the
16 KiB image):

| Profile | Free ROM before 5C | Free ROM | BSS | Zero page |
|---|---:|---:|---:|---:|
| Minimal (`build_minimal.bat`) | 13851 | 13859 | 8 (+41 DATA) | 46 |
| Standard (A) | 5589 | 6183 | 4004 | 74 |
| Compact EXRAM (B) | 1313 | 1156 | 4434 | 75 |
| EXRAM + VFS (C) | 718 | 561 | 4494 | 75 |
| EXRAM, all options (D) | 166 | 9 | 4508 | 75 |

Phase 5E-B0 moves `PACK` of EXRAM ROMs into
[`RDPACK.P65`](../../examples/p65/README.md#rdpackp65-compact-the-ramdisk).
Profile D drops the command, its help text and the compaction code (565 bytes)
and gains the 57-byte [`OS_RD_MAINT`](EXRAM_KERNEL_API.md#ramdisk-maintenance)
service. Profiles B and C also shrink, because the `RAMDisk packed.` message was
in every build. The standard ROM is byte-identical. Measured with
[rom_report.py](../../tools/rom_report.py):

| Profile | Free ROM before | Free ROM | BSS | Zero page |
|---|---:|---:|---:|---:|
| Standard (A) | 6195 | 6195 | 4004 | 74 |
| Compact EXRAM (B) | 1155 | 1170 | 4434 | 75 |
| EXRAM + VFS (C) | 560 | 593 | 4494 | 75 |
| EXRAM, all options (D) | 11 | 519 | 4508 → 4494 | 75 |

The PicoVGA [ordering fence](../../hardware/picovga/PGA2350-SD.md#ordering-fence-required-by-project65)
and the related SD fixes cost about 90 bytes after a few shell and console calls
were merged. VFS (profile C) left only 90 bytes, so profile D no longer includes
`P65_ENABLE_PACK` and cannot run `RDPACK`. Build an EXRAM ROM with
`P65_ENABLE_VFS=0` and `P65_ENABLE_PACK=1` to pack.

| Profile | Free ROM before | Free ROM | BSS before | BSS | Zero page |
|---|---:|---:|---:|---:|---:|
| Standard (A) | 5704 | 5611 | 4019 | 4018 | 74 |
| Compact EXRAM (B) | 1065 | 990 | 4436 | 4435 | 75 |
| EXRAM + VFS (C) | 90 | 13 | 4509 | 4508 | 75 |
| EXRAM, all options (D, before with `RDPACK`) | 16 | 13 | 4509 | 4508 | 75 |

The limits of cooperative ownership are listed with the
[manual hardware tests](../../archive/pre_v12/docs/EXRAM_ACCEPTANCE.md#known-limitations).
