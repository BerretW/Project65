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
  A soft `RESET` (`$FF00`) and `OS_SHELL` keep the owners. The hardware reset
  clears them; it does not clear EXRAM.
- Not for interrupt handlers, like the other EXRAM calls.

**Not enforced yet:** `OS_EXRAM_SELECT`/`WRITE`, `OS_BANK_CALL`, the P65 loader
(which still writes from bank 0 upwards) and `XTEST` do not consult the table.
`XTEST` keeps the owners but destroys the data in their banks.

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
