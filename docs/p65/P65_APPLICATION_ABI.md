# P65 application ABI, version 3

Kernel ABI 3 keeps up to eight modules resident: applications, drivers,
libraries and services. This page covers the [module lifecycle](#lifecycle),
[entry and return](#entry-and-return), [calls between banks](#calls-between-banks),
[memory rules](#memory-rules), the [loader source interface](#loader-sources)
and [module types](#module-types). Interfaces, dependencies, init/shutdown and
the block device contract are in the [module guide](P65_MODULE_GUIDE.md); the
image layout is in [P65_FILE_FORMAT.md](P65_FILE_FORMAT.md).

## Lifecycle

Each loaded program is a **module** in one of 8 slots. Its **module ID** is the
slot number 1–8 and stays the same until it is removed. The registry in internal
RAM holds, per slot, the state, type, bank count, logical entry bank, entry
address, required hardware and the image CRC32. Names stay in the image header.

| State | Meaning |
|---|---|
| free | no module |
| loading | banks claimed, data still arriving |
| ready | loaded and verified |
| running | the foreground application |

The module owns its banks with owner `$08 + slot - 1`
([ownership](EXRAM_KERNEL_API.md#bank-ownership)). Its logical bank *L* is the
*L*-th lowest physical bank with that owner, so no bank map is stored and the
banks need not be contiguous.

| Shell command | Effect |
|---|---|
| `XLOAD SERIAL`, `XLOAD /GAME.P65` | load into a free slot and run its init; prints `n TYPE bb NAME` and `EXRAM OK` |
| `XLIST` | one line per module: ID, type (`APP`, `DRV`, `LIB`, `SVC`), bank count (hex), name |
| `XRUN [id\|name]` | run an application; without an argument the most recently loaded one |
| `XDEL id\|name\|ALL` | run shutdown and remove one module, or all of them |
| `XINFO [id\|name]` | selected/detected banks and the list, or one module in detail with its `EXP` and `REQ` interfaces |
| `XMAP` | owner of every physical bank |

A name is matched without regard to case. If several modules have it, the
command answers `?AMBIGUOUS NAME`; use the ID. An unknown ID or name answers
`?NO SUCH P65`.

Loading never replaces or moves a resident module. It is refused, before
anything changes, when the header is invalid, the hardware is missing
(`?EXRAM/P65 ERROR`), all slots are used (`?NO FREE SLOT`), there are not
enough free banks (`?NOT ENOUGH BANKS`) or the image is version 1
(`?OLD P65 (V1)`). A transfer that fails later (cancel, timeout, read error,
early end, wrong CRC) releases only the banks claimed for it. The entry, init,
shutdown and extension table addresses are checked once the image is stored;
then the loader checks interfaces and
[BASIC keywords](BASIC_EXTENSION_ABI.md) (`?CONFLICT`, `?MISSING IFACE`) and calls
init (`?INIT FAILED`). Every failure removes only the new module. In every case
the selected bank is restored.

`XRUN` refuses a module whose banks or header changed since the load (missing
bank, different magic or CRC field) and removes it, without calling shutdown.
It does not recompute the CRC of the code, so a program that writes its own
banks keeps its changes: they are its persistent data. A module whose hardware
has since disappeared is refused but kept. Drivers, libraries, BASIC extensions
and services are refused by `XRUN`.

`XDEL` refuses a module that is running or on the call chain, or that another
resident module requires (`?IN USE`), and a shutdown that returns C=1
(`?REFUSED`). `XDEL ALL` removes users before providers, asks each shutdown
once and keeps what refused (and everything it requires); it then prints
`?REFUSED`.

### Reset

| Event | Effect |
|---|---|
| Soft `RESET` (`$FF00`), `OS_SHELL` | ready and running modules stay; a running one becomes ready; an unfinished load (also one still in init) is removed; scratch banks (`$02`) are freed; bank 0 is selected. No shutdown is called |
| Hardware RESET button, power-on | the registry and the ownership table are cleared; no module survives and no shutdown is called |

The SRAM keeps its contents, but after a hardware reset the kernel treats all of
it as free.

## Entry and return

`XRUN` calls the entry point of the header as a subroutine, through the same
gate as [`OS_MOD_CALL`](#calls-between-banks):

| | On entry |
|---|---|
| Bank | the module's logical entry bank is selected |
| A | module ID |
| X, Y | 0 |
| C | clear; D is clear and interrupts are enabled |

End with a balanced `RTS`. The program stays resident; the shell's `EXRAM OK`
only means that it was started and returned, so print your own result. The
program's registers and flags are not reported. The shell restores its interrupt
mask and decimal mode and frees the `$02` scratch banks. Leaving through
`OS_SHELL` or `RESET` keeps the module resident too.

Only one program runs at a time; there is no multitasking. A program may call
resident modules (including itself) with `OS_MOD_CALL`.

Init and shutdown routines are entered the same way (bank 0, `A` = module ID);
see the [module guide](P65_MODULE_GUIDE.md#init-and-shutdown).

## Calls between banks

### `OS_MOD_CALL` (`$FF99`)

```asm
    JSR OS_MOD_CALL
    .byte 0, 1              ; module (0 = the running one), logical bank
    .addr routine           ; $8000-$BFFF
    ; execution continues here, in the caller's bank
```

| | Contract |
|---|---|
| Parameters in | A, X, Y and the flags reach the target unchanged. Further arguments go in fixed internal RAM (or the private zero page) agreed by caller and target. |
| Return | the target ends with `RTS`; its A, X, Y and flags reach the caller. C is the usual success/error flag. |
| Current module | while the target runs, "0 = current" means the called module; it is restored on return |
| Bank | the caller's bank is selected again on return, also from fixed RAM |
| Nesting | allowed, including calls back into the caller; each level uses 6 bytes of stack plus the target's own |
| Refusal | the target is not entered; C=1, A = `MOD_ERR_ID` (`$F0`), `MOD_ERR_BANK` (`$F1`) or `MOD_ERR_ENTRY` (`$F2`); X and Y unchanged |
| Clobbers | `OS_ZP_OSPTR` |
| Restrictions | not for interrupt or NMI handlers; D is cleared on return |

The four bytes after the `JSR` are read while the caller's bank is selected, so
the call may be made from the EXRAM window. A target must not remove the module
that is calling it.

### `OS_MOD_BANK` (`$FF9C`)

X = module ID (0 = current), A = logical bank. Returns C=0, A = physical bank,
X = owner; or C=1, A = `MOD_ERR_*`. Y is preserved. Use it for
`OS_EXRAM_READ`/`WRITE`, `OS_BANK_COPY` or the bank register:

```asm
    LDX #0                  ; this program
    LDA #1                  ; its second bank
    JSR OS_MOD_BANK         ; A = physical bank, X = owner
```

`OS_MOD_CURRENT` (`$FFA2`) returns the running module ID in A (0 = none).

`OS_BANK_CALL` still calls a **physical** bank and `OS_ZP_OSPTR` target; it is
meant for banks a program allocated itself. Never assume that logical bank *n*
is physical bank *n*.

### Interfaces and unloading

| Entry | Contract |
|---|---|
| `OS_IFACE_FIND` (`$FFA5`) | A = interface ID, Y = minimum version → C=0, X = module ID, A = version; C=1, A = `MOD_ERR_IFACE` |
| `OS_IFACE_CALL` (`$FFA8`) | `JSR` + `.byte id, minimum version`; like `OS_MOD_CALL` into the current provider |
| `OS_MOD_UNLOAD` (`$FFAB`) | X = module ID; shutdown and remove → C=0, or C=1 and A = `MOD_ERR_*` |
| `OS_BASIC_EXT` (`$FFAE`) | interpreter services for the running [BASIC extension](BASIC_EXTENSION_ABI.md) |
| `OS_RD_MAINT` (`$FFB1`) | [RAMDisk maintenance](EXRAM_KERNEL_API.md#ramdisk-maintenance) for `RDPACK.P65` |

Details and examples are in the [module guide](P65_MODULE_GUIDE.md).

## Memory rules

- Keep persistent data in the module's own banks. They are untouched by other
  programs, the RAMDisk and the kernel until the module is removed.
- Fixed RAM and zero page `$80–$FF` are **not** preserved between runs or across
  calls to other modules: initialize working data on every entry. Use
  `$1800–$5DFF` for application working data (overlaps BASIC program storage).
  The hardware stack lives in page 1. Do not use `$5E00–$5FFF`, OS BSS or the
  RAMDisk as scratch memory; EXRAM firmware with a card also leaves
  `$5E00–$7EEF` unused by the RAMDisk, but a program relying on it will not run
  without that firmware and card.
- Extra banks come from `OS_BANK_ALLOC`. Owner `$02` marks foreground scratch
  and is freed when `XRUN` returns or on reset. Owners `$10–$FF` survive until
  the program or a reset frees them. The module owners `$08–$0F` are refused.

Native code is **not sandboxed**: any program can write any bank, the registry
or the ownership table. Ownership is a cooperative convention, and the image CRC
detects corruption, not authorship. Run only code you trust.

## Loader sources

Serial XMODEM, SD and other storage share one loader, `OS_P65_LOAD` (`$FF9F`).
A/X points to a source table in internal RAM or ROM (not in the EXRAM window):

```asm
source: .byte flags             ; 0 or P65_SOURCE_PADDED
        .word open, read, close
```

| Routine | Contract |
|---|---|
| `open` | prepare the stream; C=1 refuses (`close` is then not called) |
| `read` | C=0: `OS_ZP_RDSRC` = data, A = length 1–255, A=0 = end. C=1: error. The first block must hold at least the 64-byte header. |
| `close` | C=0 on entry commits, C=1 aborts; return C=1 on failure |

`read` may use any memory outside the window and need not preserve the selected
bank. `P65_SOURCE_PADDED` ignores bytes beyond the declared size (XMODEM pads);
otherwise the stream length must match it exactly. The call returns C=0 and the
new module ID in A, or C=1 and `P65_ERR_IMAGE` (1), `P65_ERR_LEGACY` (2),
`P65_ERR_SLOTS` (3), `P65_ERR_BANKS` (4), `P65_ERR_CONFLICT` (5),
`P65_ERR_DEPEND` (6), `P65_ERR_INIT` (7) or `P65_ERR_BUSY` (8). The
[floppy loader](../../examples/p65/p65_fdc_loader.asm) is a working example. The
loader is not reentrant: init, shutdown and source routines cannot load or
unload (`P65_ERR_BUSY`, `MOD_ERR_BUSY`).

## Module types

| Type | ID | Use |
|---|---:|---|
| `APP` | 1 | foreground application, started by `XRUN` |
| `DRIVER` | 2 | hardware driver exporting a device interface |
| `LIBRARY` | 3 | shared routines |
| `BASIC_EXT` | 4 | [AppartusBASIC statements](BASIC_EXTENSION_ABI.md) |
| `SERVICE` | 5 | resident system service |

`DRIVER`, `LIBRARY` and `SERVICE` behave the same; the type only tells the
user what a module is for. Any type may export and require interfaces and have
init and shutdown.

Not implemented: autoloading modules at boot and interrupt service entries
(`OS_MOD_CALL` is not usable from an ISR). The system stays usable with only the
serial terminal; no module is required to boot.

The EXRAM hardware bit describes a requirement for writable expansion memory,
not a mandatory encoding for the P65 format. Images without it can be prepared
for a future cartridge, but this firmware only runs RAM-backed images.
