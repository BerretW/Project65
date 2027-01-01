# BASIC as a P65 module — experimental firmware

> **Historical.** In [AppartusOS V12](V12_KERNEL.md) `BASIC.P65` is the only
> BASIC.

The interpreter can now run as a foreground P65 application, with no private
ROM link addresses. The standard and legacy EXRAM builds are unchanged.
The experimental EXRAM kernel does not contain BASIC and enables both native
VFS and the RDPACK maintenance ABI. It is not the final release profile yet:
the bank-safe dynamic BASIC extension bridge remains to be implemented.

## Build and try

Use the usual cc65 toolchain on PATH. On Windows, from the repository root:

```powershell
.\build_appartus.bat E
.\build_p65_examples.bat
```

The ROM is `output/firmware/APPARTUS_OS_EXRAM_EXTERNAL_BASIC.bin` (16 KiB).
It does not overwrite the standard or existing EXRAM ROM. Its map is
`appartus_os_exram_external_basic.map`. The interpreter is
`output/examples/p65/BASIC.P65`.

On hardware with EXRAM, optionally with a PicoVGA SD card:

```
> XLOAD SERIAL
# send BASIC.P65 using XMODEM-CRC
> XLIST
> XRUN BASIC
BASIC> AUTO 10,10
10 PRINT "EXTERNAL BASIC"
20 END
30
# press ESC
BASIC> RENUM 100,20
BASIC> RUN
BASIC> SAVE "RAM:/TEST"
BASIC> NEW
BASIC> LOAD "RAM:/TEST"
BASIC> RUN
BASIC> BYE
> XMAP
```

With a working SD card, copy BASIC.P65 onto it and use
`XLOAD SD:/BASIC.P65`. The shell's `BASIC` command is an alias for
`XRUN BASIC`; without a resident interpreter it reports `?NO SUCH P65`.
The module starts with an empty program each time. Save work before BYE.
The experimental shell's BASIC-specific SDRUN, SDLOAD and SDSAVE commands
are removed; SD directory listing and P65 loading remain in the kernel.
Inside BASIC:

```basic
SAVE "SD:/TEST.BAS"
NEW
LOAD "SD:/TEST.BAS"
RUN
```

Legacy BASIC `SAVE NAME` and `LOAD NAME` work for RAMDisk; `SDLOAD "/TEST.BAS"`
and `SDSAVE "/TEST.BAS"` remain aliases for text source on SD. The RAMDisk
uses the existing binary BASIC program format with 12.3 names; SD source uses text. SD overwrite confirmation is retained.
FD0:/ text LOAD and SAVE work with the updated FDC/FAT12 modules ($07 for protected media). IDE0:/ requires a future filesystem provider.
Qualified non-RAM paths use common VFS read/write. SAVE inside a running
program is supported; an existing destination returns $06 without prompting.

## Memory and ABI

The shared implementation lives in `Firmware/src/os/appartus_basic.asm`.
ROM-host imports are explicit in `appartus_basic_host.inc`, and the P65 host
uses only the public jump table and the application's own helpers.
AUTO and RENUM share `basic_edit_tools.inc` with the legacy BASICEXT package;
the latter remains byte-identical to the old build.

| Address | Purpose |
| --- | --- |
| $0080–$00FF | foreground zero page, not persistent |
| $1800–$27FF | interpreter BSS / host workspace |
| $2800–$3FFF | BASIC program (6144 bytes including sentinel) |
| $4100–$4EFF | arrays and strings |
| $4000–$407F | VFS streaming buffer |
| $5000–$67FF | staged binary program, including sentinel |
| $8000–$BFFF | interpreter's resident bank, including P65 header |

The application requires a real EXRAM card. Its fixed RAM workspace is
cooperative and initialized on every entry; no persistent state is promised
between runs. Text LOAD parses bounded chunks into a staged binary program, then closes
the file before committing it. A malformed, oversized or failed read leaves
the previous program intact. RAM binary LOAD also validates the whole
program before modifying it. Text files must have increasing nonzero
16-bit decimal line numbers and nonempty statements.

PEEK is still available. POKE rejects writes into the mapped EXRAM window and
the bank-select register range ($C080–$C09F) to prevent the interpreter
unmapping or overwriting its own code. Native code is not sandboxed.

The BASIC-free kernel exposes VFS version 1 with generic read/write for
supported providers. BASIC.P65 no longer uses the private SD write path.
Legacy profile C supports read but reports an unsupported write; no-ROM
ABI changes are required for native BASIC. Terminal-only operation needs
no PicoVGA to start or use RAMDisk.

## Local verification

With one cc65 toolchain, profiles A/B/C were byte-identical before and after;
D uses the same feature flags as C. Also assembled the entire P65 example
suite and compared the existing BASICEXT payload byte for byte.

| Metric | Legacy EXRAM+VFS (C) | Experimental external BASIC |
| --- | ---: | ---: |
| Free ROM bytes | 13 | 5132 |
| Kernel BSS | 4508 | 824 |
| Kernel zero-page usage (incl. OS) | 75 | 53 |

BASIC.P65 fits in one bank (approximately 7.3 KiB including header). The
kernel's saved BSS does not mean BASIC requires no workspace: when running it
uses the foreground area above.

The emulator acceptance suite covers serial and SD module loads,
integer arithmetic, errors, AUTO/RENUM and GOTO references, bank-latch guard,
RAM and multi-packet SD round trips, SD overwrite/cancel, error paths,
repeat XRUN/BYE, module and RAMDisk integrity and no-card boot.
CI has a separate experimental build and regression step.

## Remaining work before replacing the known-good EXRAM ROM

- Implement bank-safe dynamic BASIC_EXT registration/dispatch. The
  experimental kernel rejects legacy BASIC_EXT images while no active host
  bridge exists; the old OS_BASIC_EXT slot returns C=1.
  The legacy ROM-based implementation remains functional in profiles A/B/C.
  Its direct bank switch would unmap the external interpreter. The new
  gateway must run outside $8000–$BFFF, validate the active interpreter,
  support nested callbacks and restore caller bank/owner even on BASIC
  syntax/math errors. Do not reset the stack past a live kernel gate.
  Transfer pointers must be staged in fixed RAM; unloading must invalidate
  registrations safely.
- Keep graphics in dynamically installable BASIC extensions instead of
  duplicating graphics statements in the core. AUTO/RENUM now belong to
  the interpreter.
- Migrate BASIC legacy binary RAM SAVE/LOAD to generic VFS and wider name
  format without breaking existing programs; native RAM VFS write itself
  is now available to P65 applications.
- Expand source capacity / banked program storage independently of the
  interpreter footprint, including BankBASIC if desired.
- Run the new CI and repeat acceptance on actual hardware. Once green,
  replace the temporary legacy EXRAM profiles with the final two release
  variants: standard ROM BASIC and EXRAM kernel plus BASIC.P65.


## Binary data files (external BASIC)

File channels 1–3 are independent of program LOAD/SAVE and share the kernel's
three user descriptors. A backend may limit simultaneous opens (SD and FAT12
each support one active file/session). OPEN is read-only. Example on profile F:

```basic
10 OPEN 1,"SD:/DATA.BIN"
20 SEEK 1,70000
30 A=GET(1)
40 PRINT A
50 CLOSE 1
60 END
```

- `GET(channel)` returns one byte (0–255), or -1 at end of file; keyboard
  `GET A$` is unchanged. Errors are reported as `?VFS xx`.
- `SEEK channel,offset` accepts an unsigned decimal literal, 0–4294967295.
  For computed positions use `SEEK channel,(low),(high)`, where each word is
  a BASIC 16-bit expression interpreted as unsigned; high defaults to zero.
  Offset = high × 65536 + low. Example: `SEEK 1,(4464),(1)` = 70000.
- Seeking beyond EOF is an error; seeking to EOF is valid. Negative offsets
  and overflowing decimal literals are rejected. Only absolute read seeks
  are supported. SEEK needs profile F ROM; old ROMs return unsupported.
- `CLOSE channel` frees the descriptor; `BYE` closes all open channels.
  `NEW`, `RUN` and `END` do not implicitly close data files.
