# EXRAM-512 kernel API

The card exposes 32 banks of 16 KiB through `$8000–$BFFF`. A write to
`$C080 + bank` selects a bank regardless of the data byte. Reads are open bus
and do not select a bank. Reset selects bank 0 without clearing SRAM.

The optional EXRAM build of AppartusOS adds these calls (see
[kernel_api.inc](../../Firmware/src/kernel_api.inc)):

| Routine | Inputs and results |
|---|---|
| `OS_EXRAM_SELECT` | A=bank; C=1 if outside 0–31; clobbers X |
| `OS_EXRAM_BANK` | A=software bank mirror |
| `OS_EXRAM_READ` | X=bank, `OS_ZP_OSPTR`=window address; returns A=byte, C=1 invalid |
| `OS_EXRAM_WRITE` | X=bank, `OS_ZP_OSPTR`=window address, A=byte; C=1 invalid |
| `OS_EXRAM_INFO` | C=1 if reversible probe passed; A=32 banks, X=64 256-byte pages per bank |
| `OS_BANK_CALL` | A=bank, `OS_ZP_OSPTR`=target; see [application ABI](P65_APPLICATION_ABI.md) |

Select is not a detection operation. The probe temporarily writes distinct
signatures to banks 0 and 31, then restores the original bytes and selected
bank. It is not a substitute for the complete destructive `XTEST`. Read and
write preserve the selected bank; they require an installed card and clobber
X/Y. No IRQ handler uses EXRAM; do not call these routines from an ISR.

Direct hardware writes bypass the bank mirror. If an application uses them
from fixed memory, resynchronize it with `OS_EXRAM_SELECT` before making
kernel calls or returning. Never switch out the bank containing the next
instruction. The loader's private streaming copy uses a 24-bit remaining
length, crosses bank boundaries automatically and never writes to I/O. There
is no general public block-copy or clear call in this ROM profile.

`XTEST` requires `Y`, invalidates any loaded program and performs three
whole-card write/verify passes (low address/data, page address, bank). Code
runs in ROM and exits with bank 0 selected. The contents are destroyed.
