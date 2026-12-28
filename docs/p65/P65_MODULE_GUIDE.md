# P65 system modules

Kernel ABI 3 loads drivers, libraries and services next to applications. Modules
publish numbered **interfaces**, other modules and programs call them without
knowing which slot or bank they are in, and the kernel tracks who depends on
whom. The calling convention, shell commands and lifecycle are in the
[application ABI](P65_APPLICATION_ABI.md); the image layout is in the
[file format](P65_FILE_FORMAT.md). This needs the EXRAM firmware.

## Extension table

Header `$3E` points to a table in logical bank 0 (0 = the module has none). The
kernel reads it from the module's bank whenever it needs it; nothing is copied to
fixed RAM.

```asm
    .byte 1, E, R               ; table version 1, 0-8 exports, 0-8 requirements
    ; E exports, ascending by ID
    .byte id, version, bank     ; bank = logical bank of the routine
    .addr routine               ; $8000-$BFFF
    ; R requirements, ascending by ID
    .byte id, minimum_version
```

IDs are `$01-$FE`, versions are non-zero and IDs within one list must ascend.
An invalid table, or a routine outside the image, refuses the load.

| Rule | Result of breaking it |
|---|---|
| One resident provider per interface ID | `?CONFLICT`, the new module is removed |
| Every requirement has a resident provider with at least that version | `?MISSING IFACE`: load providers first |

Because providers must be loaded first, dependency cycles cannot occur. A
module may require and export nothing.

| Interface IDs | Use |
|---|---|
| `$10-$1F` | [block devices](#block-device-interface-version-1); `$10` = floppy drive 0 (`FDC.P65`), `$11` = floppy-specific control, `$1F` = the test driver `TESTDRV.P65` |
| `$40` | the example library `TESTLIB.P65` |

## Calling an interface

```asm
    JSR OS_IFACE_CALL           ; $FFA8
    .byte $40, 1                ; interface ID, minimum version
    ; execution continues here, in the caller's bank
```

A, X, Y and the flags pass to the provider routine and back, with the same
stack, bank and nesting rules as [`OS_MOD_CALL`](P65_APPLICATION_ABI.md#calls-between-banks).
The provider is looked up **on every call**, so there is no handle that could go
stale after `XDEL` and reload. With no suitable provider the call returns C=1,
A = `MOD_ERR_IFACE` (`$F3`), X and Y unchanged.

`OS_IFACE_FIND` (`$FFA5`): A = ID, Y = minimum version → C=0, X = module ID,
A = version of the provider; C=1, A = `MOD_ERR_IFACE`.

The provider runs with its own banks mapped, so it cannot see the caller's
EXRAM window. Pass data in registers or in fixed RAM. Do not call interfaces
from interrupt handlers.

`OS_MOD_UNLOAD` (`$FFAB`): X = module ID → C=0, or C=1 with `MOD_ERR_ID`
(`$F0`), `MOD_ERR_INUSE` (`$F4`, running or on the call chain),
`MOD_ERR_DEPEND` (`$F5`, required by another module), `MOD_ERR_SHUTDOWN`
(`$F6`) or `MOD_ERR_BUSY` (`$F7`, called during init, shutdown or a load).

## Init and shutdown

Header `$3A` (init) and `$3C` (shutdown) are routines in logical bank 0;
0 = none. Both are entered with A = module ID, X = Y = 0, C = 0, bank 0 and
must end with `RTS`.

| Routine | When | C=1 means |
|---|---|---|
| init | after the image is loaded and verified, before the module is published | the load fails with `?INIT FAILED` and the module is removed |
| shutdown | on `XDEL` / `OS_MOD_UNLOAD`, after all checks | the module stays (`?REFUSED`) |

- Init runs once per load, not after a soft reset: module RAM keeps its state,
  and a driver should recover if its hardware was reset.
- A module's own interfaces are not visible during its init. It may call
  interfaces of other modules (declare them as requirements).
- Init and shutdown cannot load or unload modules.
- Shutdown should release scratch banks it allocated with its own owner and put
  the hardware into a safe state. It is not called on reset, after a damaged
  image, or when the hardware RESET button is used.

A module keeps private data in its own banks (writable SRAM). It persists until
the module is removed.

## Block device interface, version 1

Interface IDs `$10-$1F`, one per device (constants in
[`kernel_api.inc`](../../Firmware/src/kernel_api.inc)). Call with X = function
and A/Y = address of a 10-byte request in fixed RAM.

| Offset | Field |
|---:|---|
| 0 | unit |
| 1 | status (output of `BLK_STATUS`) |
| 2 | LBA, 32 bit |
| 6 | sector count |
| 7 | buffer address |
| 9 | flags: bit 0 `BLK_F_KEEP` = keep the motor on for a following request |

| X | Function | Effect |
|---:|---|---|
| 0 | `BLK_INFO` | buffer ← sector size (word), sector count (dword), flags (`BLK_INFO_RO`, `BLK_INFO_REMOVABLE`), 0 |
| 1 | `BLK_READ` | read `count` sectors from `LBA` into the buffer |
| 2 | `BLK_WRITE` | write sectors (optional; may return unsupported) |
| 3 | `BLK_STATUS` | request status byte ← `BLK_ST_READY`, `BLK_ST_MEDIA`, `BLK_ST_WP` |
| 4 | `BLK_RESET` | reset the device and recalibrate |

C=0, A=0 on success; C=1, A = error:

| A | Error |
|---:|---|
| 1 | bad function, count or address |
| 2 | unsupported |
| 3 | no media |
| 4 | timeout |
| 5 | read error (CRC, missing sector) |
| 6 | LBA range |
| 7 | write protected |
| 8 | no such unit |

The request and the buffer must lie in `$0200-$7FFF` (not in the EXRAM
window). The provider may change the request. `OS_ZP_OSPTR` is clobbered. A
status of C=0 with no media bit is not an error.

```asm
request: .byte 0, 0             ; unit, status
         .dword 0               ; LBA 0
         .byte 1                ; one sector
         .word $1A00            ; buffer
         .byte 0

    ; copy the request to fixed RAM first, e.g. $1800
    LDA #<$1800
    LDY #>$1800
    LDX #BLK_READ
    JSR OS_IFACE_CALL
    .byte IFACE_FLOPPY, 1
    BCS error                   ; A = BLK_ERR_* or MOD_ERR_IFACE
```

## Floppy driver FDC.P65

[`fdc.asm`](../../examples/p65/fdc.asm) is a `DRIVER` exporting interface `$10`
version 1 for drive 0 of an [82077AA card](../../hardware/Karty/FDC_82077AA.md)
at `$C0E0`. **FDC.P65** now auto-selects standard PC geometry on STATUS or
a fresh LBA-0 read, and exports floppy-specific control `$11` v1. The block
ABI `$10` v1 is unchanged. The fixed-profile drivers remain available as
fallbacks for explicit/raw media; the universal driver supports these
same profiles:

| File | Medium | Cylinders × heads × sectors | Rate | Access |
|---|---|---|---|---|
| FDC1440.P65 | 3.5" HD 1440 KiB | 80 × 2 × 18 | 500 kb/s | read/write |
| FDC720.P65 | 3.5" DD 720 KiB | 80 × 2 × 9 | 250 kb/s | read/write |
| FDC360.P65 | 5.25" DD 360 KiB in 300 RPM DD drive | 40 × 2 × 9 | 250 kb/s | read/write |
| FDC1200.P65 | 5.25" HD 1200 KiB | 80 × 2 × 15 | 500 kb/s | read/write |
| FDC360HD.P65 | 5.25" DD 360 KiB in 360 RPM HD drive | 40 × 2 × 9 (double step) | 300 kb/s | read-only |

All filenames install the same internal module **FDC** and interfaces; install
only one at a time. Auto detection probes MFM at 500/300/250 kb/s, matches
geometry fields of the first 512-byte sector's BPB, verifies sampled sector
IDs on both heads and checks physical track 2. Double-step media remain
read-only because HD heads write narrower tracks than DD heads. FAT12.P65
independently checks the complete supported BPB against the capacity.

The universal driver intentionally does not guess the capacity of blank,
non-PC, corrupted or unknown media. INFO reports no media until STATUS or
an LBA-0 read selects a profile; it does not probe by itself. A usable
disk-change signal (DIR bit 7, sampled with the motor selected) invalidates
the current selection when media changes instead of silently switching
geometry mid-file. Some 5.25-inch drives do not supply that signal: do not
exchange disks with open files. The next fresh LBA-0 read re-probes.
Maximum cylinder count is inferred from the BPB, not by seeking beyond
a potentially 40-track drive's limits.
The old FDC.hex and FDCLOAD.P65 readers retain their original 1.44 MB scope;
use qualified XLOAD through FAT12 for other formats.

- **Read/write:** `BLK_WRITE` transfers 512-byte sectors via WRITE DATA.
  `BLK_INFO` reports `BLK_INFO_REMOVABLE` (plus RO for FDC360HD) and the selected capacity in 512-byte sectors.
  Write protection returns `BLK_ERR_PROTECTED`. An abnormal read or write
  probes READ ID on the addressed head: a readable ID preserves the read/write
  error (5/9), while no usable ID or ST0 not-ready returns `BLK_ERR_NO_MEDIA` (3).
  An empty drive and a wholly unreadable track cannot always be distinguished.
  Controller communication failures remain TIMEOUT (4). Failed writes are not
  automatically retried.
- **Init** only resets the controller and checks the `$90` version byte. It does
  not touch the disk, so it loads with an empty drive. Without a controller it
  fails (`?INIT FAILED`).
- `BLK_READ` takes 1-63 sectors. A CRC or missing-sector error is tried up to
  three times, recalibrating between attempts. Every wait has a timeout; a stuck
  controller is reset.
- Polled, non-DMA; CPU interrupts are masked during the reset/SENSE sequence
  because a transient reset IRQ can otherwise stall physical hardware. The
  original CPU interrupt state is restored on return. Sector transfer masks IRQ
  (about 8–17 ms, depending on data rate). FORMAT TRACK masks IRQ while
  feeding CHRN for the current track; it can take a full revolution.
- The motor stops after each request unless `BLK_F_KEEP` is set. `XDEL` turns it
  off.

With the new kernel and driver resident, run `FDCINFO` directly in the
shell. The standalone [`FDCINFO.P65`](../../examples/p65/fdcinfo.asm) also
calls the control interface when present, otherwise uses the shared raw
diagnostic code and refuses to interfere with older resident FDC drivers.
Close any active floppy files first: the diagnostic resets the controller
and invalidates the automatic selection.

```text
XLOAD SD:/FDC.P65
FDCINFO
```

It probes drive 0 at 500, 300 and 250 kb/s with MFM, falling back to FM
when MFM yields no IDs. It prints the controller VERSION, raw ST3 and DIR,
CHRN and status results for both heads, sampled sector IDs, and raw BPB
fields when a conventional first 512-byte sector is readable. A driver
candidate is a hint from the BPB and rate, not proof of geometry. Physical
tracks 1 and 2 provide independent evidence for single/double stepping.
All values except rates are hex. ST3/DIR flags depend on wiring; an empty,
blank or unreadable disk cannot always be distinguished, and neither drive
model, physical size nor maximum track count is guaranteed detectable.
No write/format commands are issued; all polling is bounded, and the motor
is switched off at completion. FM probes are hardware-only; the current
emulator models PC MFM media. This diagnostic is not a mount or filesystem
validator.

### Format a floppy

Use the **new external-BASIC kernel** (legacy ROMs only format RAMDisk),
a backed-up, expendable disk and the universal FDC.P65. Close all
floppy files and unload FAT12 before formatting to prevent stale metadata:

```text
XDEL FAT12
FORMAT FD0: 360K
```

Other accepted profiles are `720K`, `1200K`, and `1440K`. The driver
prints the selected geometry and asks for Y/N; N cancels without writing.
If a recognizable existing disk has a different profile, the operation
refuses. Double-step formatting is not supported. Blank media cannot be
auto-identified; the operator must select the correct native drive/media
profile. Do not exchange the disk during the operation.

The driver issues MFM FORMAT TRACK ($4D), supplying CHRN for every sector
of each head/cylinder, filling with E5. It constructs both FATs and the
empty root, writes the boot sector last, reads each metadata sector back,
then re-detects the geometry. A failed operation may leave a partially
formatted disk; no automatic retry is attempted. On failure, `FORMAT DIAG` reports hexadecimal phase (01 setup, 02 write-protect check, 03 seek, 04 track format, 05 FAT/root write, 06 FAT/root readback, 07 boot write, 08 boot readback, 09 re-probe), last track/head, LBA and command CHR, cached/target cylinder and MSR captured before reset. `LAST ST0/1/2` and CHRN are the last result bytes and may be stale or partial after a timeout. This is not a full
surface scan. The standalone `FORMAT` command with no arguments still
formats RAMDisk only.

```text
FDCINFO
XLOAD SD:/FAT12.P65
DIR FD0:/
COPY SD:/HELLO.P65 FD0:/HELLO.P65
XLOAD FD0:/HELLO.P65
XRUN HELLO
```

Control interface v1 ($11), X=0 diagnostic, X=1 format with A=profile
(0=1440K, 1=360K, 2=720K, 3=1200K). The driver prompts on serial before
any write. C=1 / A=block error for failures; C=0 when done or cancelled.
No new ROM jump-table slot or block ABI version is needed.

[`fdctest.asm`](../../examples/p65/fdctest.asm) (`FDCTEST.P65`, requires `$10`)
is a read-only check: it prints the driver module, status and sector count, reads
LBA 0, 18 and the final LBA reported by BLK_INFO, compares a repeated read, checks three error cases, that the
selected bank and the module list are unchanged, and ends with
`FDCTEST PASSED`. It never writes to the disk.

```text
XLOAD SERIAL        ; FDC.P65     -> 1 DRV 01 FDC
XLIST
XINFO FDC           ; EXP 10 01
XLOAD SERIAL        ; FDCTEST.P65
XRUN FDCTEST        ; ... FDCTEST PASSED
XDEL FDC            ; ?IN USE, FDCTEST needs it
XDEL FDCTEST
XDEL FDC
XMAP                ; all banks free again
```

`FDCLOAD.P65` is the separate [floppy P65 loader](../../examples/p65/README.md#floppy-loader-82077aa);
it requires `FDC.P65` and reads the disk through the block interface.

The new automatic detection and FORMAT TRACK path are tested against the
82077AA model in Studio (`fdc on`, `fdc insert disk.img` in the CLI).
Real hardware testing of these new paths remains required.

## Writing a module

1. Reserve the 64-byte header (`.segment "HEADER"`, `.res 64`) and link bank 0
   with [`p65_bank0.cfg`](../../Firmware/config/p65_bank0.cfg).
2. Put the extension table and routines in bank 0.
3. Pack it, giving the type and addresses:

```powershell
python .\tools\p65pack.py --name MYLIB --type library --entry-bank 0 `
  --entry-address 0x8040 --init-address 0x8043 --shutdown-address 0x8046 `
  --extension-table 0x8049 .\MYLIB.P65 .\mylib.bin
```

A module (any type) still needs a valid entry address; libraries point it at a
routine that returns C=1. The packer sets the minimum kernel ABI to 3 for
everything except a plain application.

Reference modules built by
[`build_examples.py`](../../examples/p65/build_examples.py):

| Image | Type | Shows |
|---|---|---|
| [`TESTLIB.P65`](../../examples/p65/testlib.asm) | LIBRARY | export `$40`, init, private state |
| [`MODCLIENT.P65`](../../examples/p65/modclient.asm) | APP | requirement `$40`, `OS_IFACE_FIND`/`CALL`, optional `$1F` |
| [`TESTDRV.P65`](../../examples/p65/testdrv.asm) | DRIVER | block interface `$1F` without hardware |
| [`FDC.P65`](../../examples/p65/fdc.asm) | DRIVER | floppy driver, `$10` |

Modules are native code with full access to the machine; load only code you
trust.

BASIC extensions (type `BASIC_EXT`) have their own
[ABI](BASIC_EXTENSION_ABI.md).

### Optional expansion interrupts (external BASIC kernel)

Check the five-byte signatures at `OS_IRQ_SIG` (`IRQD\x01`) and
`OS_IRQ_ACK_SIG` (`IRQA\x01`) before calling their respective entries.
IRQ2–6 are exclusive per module. The legacy mask-register registration
is unchanged. For hardware requiring a dedicated ACK sequence, use
`OS_IRQ_BIND_ACK` with A/Y pointing at 32 bytes of position-independent
code in the currently selected module bank and X = IRQ line. The code
is copied to fixed RAM and runs with IRQ masked, A=0 to acknowledge or
A=1 to quiesce before removal, Y=line. Return via RTS, carry clear on
success. No OS calls, shared zero page, bank switching or CLI; only
access registers belonging to the device and keep execution bounded.
The IRQ handler must not wait for a kernel tick. Use `OS_IRQ_TAKE`
for deferred foreground work. Events coalesce.

`IRQ` and `IRQ ON` expose fault containment; see
[IRQ hardware and recovery](../../hardware/systemy/IRQ.md).
FDC remains polling until its IRQ acknowledgement is verified on hardware.
