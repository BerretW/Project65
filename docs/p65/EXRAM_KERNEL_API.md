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
length, crosses bank boundaries automatically and never writes to I/O. There
is no general public block-copy or clear call in this ROM profile.

`XTEST` requires `Y`, invalidates any loaded program, probes the card and
performs three write/verify passes over all detected banks (low address/data,
page address, bank). Code runs in ROM and exits with bank 0 selected. The
contents are destroyed. P65 images requiring more than the detected number of
banks are rejected before the image is written.
