# EXRAM memory management

**Status: implemented are the ownership table with ALLOC, FREE, CLAIM and COUNT
(Phase 3A, [bank ownership](EXRAM_KERNEL_API.md#bank-ownership)),
`OS_BANK_COPY` (Phase 3B, [block copy](EXRAM_KERNEL_API.md#block-copy)), the
P65 program lifecycle with `XDEL` and a guarded `XTEST`
(Phase 3C, [lifecycle](EXRAM_KERNEL_API.md#p65-program-lifecycle)) and the
`XMAP` bank map with an ownership check in `XRUN`
(Phase 3D, [XMAP](EXRAM_KERNEL_API.md#bank-map-xmap)). BankBASIC and the RAMDisk
in EXRAM are still design.** The page fixes the ownership rules and the API that BankBASIC, a
RAMDisk in EXRAM and P65 programs are meant to share.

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
- The kernel claims banks only for a loaded P65 program, and `XTEST` refuses to run
  while any bank is owned. BASIC and the RAMDisk do not use EXRAM.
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
([lifecycle](EXRAM_KERNEL_API.md#p65-program-lifecycle)). BankBASIC and the RAMDisk
should allocate from the highest bank downwards.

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
| Compact EXRAM (B) | 4395 | 4376 | 74 |
| EXRAM + VFS (C) | 3836 | 4436 | 74 |
| EXRAM, all options (D) | 1848 | 4497 | 74 |

The limits of cooperative ownership are listed with the
[manual hardware tests](EXRAM_ACCEPTANCE.md#known-limitations).
