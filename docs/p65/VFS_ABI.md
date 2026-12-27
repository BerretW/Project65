# AppartusOS VFS 2.0 — ABI and rollout

Tracked by [issue #14](https://github.com/BerretW/Project65/issues/14).
Phase 5E-B1 implements native read access (section 3.1). Everything else
here is still a design contract, not a claim about the current ROM. Existing
ABI 3 calls remain as documented in
[kernel_api.inc](../../Firmware/src/kernel_api.inc).

## 1. Scope and layering

SD is the primary storage and must be usable immediately after reset, without
EXRAM or a dynamically loaded PicoVGA text driver. The existing native SD
packet/mount/read/write routines stay in ROM. No CPU-side SPI is assumed:
the SD card is accessed through PicoVGA. Native RAMDisk remains accessible
on computers without any add-on card.

ROM will dispatch a common file API to native SD/RAM backends or to resident
P65 filesystem providers. A filesystem provider can call a *separate* block
driver through the existing interface gate. For example, FAT12 uses FDC's
block device interface $10; FDC.P65 alone does not provide a filesystem.
IDE and its filesystem are future external modules, not built-in devices.

The existing read-only file-descriptor implementation in
[appartus_fileio.asm](../../Firmware/src/os/appartus_fileio.asm) is the
migration starting point, not a second API to keep in parallel. Use the same
descriptor namespace. Legacy OS_FOPEN/FCLOSE/FGETC/FPUTC addresses and semantics
are retained as wrappers where enabled; the VFS-off legacy stubs remain
predictable until profile configuration is deliberately changed.

## 2. Paths and volumes

Canonical absolute paths: `SD:/PROGRAM.BAS`, `RAM:/PROGRAM.BAS`,
`FD0:/PROGRAM.BAS`, `IDE0:/PROGRAM.BAS`. The colon is required on a qualified
path; a slash immediately follows it. A maximum of 95 ASCII bytes plus NUL
includes the device prefix; reject overflow, invalid/empty components,
backslashes, repeated separators, `.` and `..`; root is legal for directory
operations only. Path pointers and all buffers must be in fixed RAM
($0200–$7FFF), wholly inside that region; no wrap or EXRAM pointers.
The device prefix is case insensitive. Backend case handling is independent
(FAT and RAMDisk may normalize ASCII case). No silent path truncation.
Spaces inside a component may be supported by a backend; BASIC must not
silently strip them while parsing a quoted path.

An unqualified legacy filename can mean RAM:/name; that preserves existing
SAVE/LOAD and terminal-only usage. The underlying OS defaults do not have to
probe SD just to open a legacy RAM name. XLOAD SERIAL remains special;
the existing SD path shorthand can be retained during migration. The
canonical path is the common interface for all new operations.

Native RAM initially supports a flat root with 8.3 names (up to 8 base bytes
and 3 extension bytes). The current 8-byte names and 16-byte directory
entries cannot store PROGRAM.BAS as-is. Design a versioned RAMDisk layout
and an explicit migration or FORMAT policy before enabling 8.3; reject
an incompatible header rather than treating it as the new layout. No
subdirectories are promised on RAM until they are implemented. Keep the
no-EXRAM RAMDisk useful and preserve its metadata/data boundary.

### 2.1 RAMDisk 8.3 migration plan (next phase, not implemented)

- **Layout.** Keep the 16-byte header and the sixteen 16-byte directory
  entries, and add a table of sixteen 3-byte extensions (48 bytes), indexed
  like the directory and null padded. The data area shrinks by 48 bytes. In
  EXRAM builds the metadata starts 48 bytes lower, so `mem_top` and every
  limit derived from it move with it.
- **Version.** New header signatures replace `APOS` and `APOX`, so an old ROM
  and a new ROM refuse each other's disk.
- **Policy.** No in-place conversion, because a full disk has no room for the
  table. A new ROM reports an old disk as such and never formats it on its
  own: save the files to SD or a PC with the old ROM, then `FORMAT`.
- **Names.** At most 8 base and 3 extension characters, one dot; `NAME` and
  `NAME.` are the same file. Everything else is rejected, never truncated.
- **Affected code.** Find, save, delete, list, run, pack, `OS_RD_MAINT` and
  `RDPACK.P65`, VFS path checks, shell and BASIC parsing, tests.
- **Prerequisite.** Profile D has 13 free ROM bytes, so ROM has to be
  freed before this can be built.

For the first external providers use a compact fixed namespace proposal:
FD0..FD7 map to filesystem interface IDs $30..$37; IDE0..IDE7 map to
$38..$3F. This is separate from block interface IDs $10..$1F, text $20,
and test/library $40. Only actually installed/mounted providers are
visible. These IDs are proposed reservations, not implemented exports.
A later named-volume registry may be added if needed; avoid a string-heavy
registry in the 16 KiB ROM.

## 3. Application ABI

One versioned dispatch entry, OS_VFS = $FFB4 (`JMP`), followed by the version
byte at $FFB7. The version of this request format is 1. A caller checks that
$FFB4 holds $4C and $FFB7 holds 1. A ROM built without VFS has 0 at $FFB7 and
refuses every operation with error 10. The entry does not change
P65_KERNEL_ABI. Operations other than those in section 3.1 return error 10.

### 3.1 Implemented in version 1 (Phase 5E-B1)

OPEN (flags=1 only), READ, CLOSE and ABORT for `SD:` and `RAM:`. Constants
are the `VFS_*` names in [kernel_api.inc](../../Firmware/src/kernel_api.inc).

```
        LDA #<path          ; request is VFS_REQ_SIZE zeroed bytes
        STA REQ+VFS_REQ_PATH
        LDA #>path
        STA REQ+VFS_REQ_PATH+1
        LDA #VFS_OPEN_READ
        STA REQ+VFS_REQ_FLAGS
        LDX #VFS_OP_OPEN
        LDA #<REQ
        LDY #>REQ
        JSR OS_VFS          ; C=0: REQ+VFS_REQ_FD is the descriptor
```

- **Memory.** The request and the path must start in $0200–$7EFF, so that
  their maximum length stays in fixed RAM. A READ buffer
  [buffer, buffer+count) must lie in $0200–$7FFF; it is checked even when
  count is 0. Kernel variables are not protected from a bad pointer.
- **Fields.** OPEN writes `fd` only on success. Only READ writes `done`, on
  every return after the request itself was accepted, including errors.
- **Sizes.** READ accepts any count that fits the buffer range. There is no
  128-byte limit for SD: the kernel transfers byte by byte through its
  existing SD buffer. End of file is C=0, done=0; short reads occur only at
  the end of the file.
- **Descriptors.** The three user descriptors 3–5 are shared with OS_FOPEN.
  The SD card has one session: a second SD OPEN, or an SD OPEN while another
  SD operation holds the card, returns 4. RAMDisk files can be open at the
  same time. A RAMDisk file that is open cannot be replaced, deleted or
  packed.
- **Cleanup.** A failed OPEN leaves no descriptor. If an SD read fails, the
  session is released, READ returns 9 with the valid prefix in `done`, and
  the descriptor stays until CLOSE or ABORT (further reads return 11). If
  CLOSE cannot release the card it returns 9 and keeps the descriptor for a
  retry. RESET, FORMAT and OS_FIO_INIT release all descriptors and the card.
- **Legacy calls.** OS_FCLOSE closes a VFS descriptor and OS_FGETC reads it.

| A | OPEN failure in version 1 |
|---:|---|
| 1 | bad request, pointer, flags or path (too long, empty, not a RAM name); FatFs invalid name |
| 2 | unknown volume (`FD0:`, `IDE0:` are reserved), or no SD card interface |
| 3 | SD media not ready |
| 4 | SD session in use, or no free descriptor |
| 5 | file or directory not found |
| 9 | any other SD failure, including a card that rejects the request and PicoVGA firmware without the [ordering fence](../../hardware/picovga/PGA2350-SD.md#ordering-fence-required-by-project65) |
| 10 | write flags or unimplemented operation |
| 12 | damaged RAMDisk metadata, or no FAT filesystem on the card |

READ returns 1 (buffer), 9 (SD failure) or 11 (not an open file); CLOSE and
ABORT return 11 or 9. To keep the ROM in budget, XLOAD and OPEN no longer
print the PicoVGA packet diagnostic for SD errors.

**Paths.** `SD:/…` is passed to the card as `/…`, where the PicoVGA firmware
validates the components; unlike section 2, the kernel does not check them
itself. `RAM:/NAME` and a bare `NAME` take 1–8 characters, case sensitive (the
shell upper-cases its input). Longer names, and `/` or `.` after `RAM:/`, are
rejected rather than truncated or read as an extension. A bare name keeps any
other character the RAMDisk already allows; a bare name containing `:` is an
unknown volume.

**XLOAD.** `XLOAD SD:/TOOLS/HELLO.P65` uses the same classifier and the
existing streaming P65 loader. `XLOAD TOOLS/HELLO.P65`,
`XLOAD /TOOLS/HELLO.P65` and `XLOAD SERIAL` are unchanged. Loading a P65
from `RAM:` is not implemented: it needs about 65 bytes of ROM and profile D
does not have them.

### 3.1a Experimental native SD writes (external BASIC kernel)

ABI version remains 1. The BASIC-free EXRAM kernel (build with
`P65_EXTERNAL_BASIC=1`) additionally implements WRITE (operation 3)
and two OPEN modes for SD only:

- `$06 = WRITE | CREATE`: create a new file, error 6 if it exists. Never
  erase an existing file in this mode.
- `$0E = WRITE | CREATE | TRUNCATE`: create or explicitly replace a file.
  This uses the existing native delete/create mechanism and is not atomic.
- RAMDisk writes and other write modes are still unsupported (error 10).
  The standard and legacy EXRAM ROMs remain byte-identical.
- WRITE validates the fixed-RAM span, accepts zero length, and transfers
  blocks of at most 128 bytes via the existing SD transport. Every successful
  call flushes its blocks; `done` reports the confirmed bytes including
  a confirmed short final block. A communication failure may leave an
  unconfirmed partial block on media. It returns error 9; the failed block
  is never automatically retried and further writes on the descriptor fail.
- CLOSE syncs and closes a write descriptor. ABORT releases the session
  without flushing; it does not undo bytes already committed to the card.
  A reset or interruption can leave an incomplete file. A successful
  CLOSE is needed before considering the file saved.
- Read and write descriptors share the same slots and one SD session.
  A READ on a write descriptor or WRITE on a read descriptor fails with
  error 11 and done=0. Descriptor 0–2 are not accepted.
- Legacy `OS_FCLOSE` finishes a VFS write descriptor; `OS_FPUTC` on
  a file descriptor is not supported. BASIC.P65 still uses its existing
  native SD write ABI until migration to unified VFS write is complete.

Hardware smoke test: copy VFSWRITE.P65 to SD, load it with XLOAD SD:/VFSWRITE.P65
and XRUN VFSWRITE. It creates SD:/VFSWR.BIN (must not exist), verifies
600 bytes, and prints PASS. On repeat without deleting the test file from
the SD card, it must report error $06 without overwriting it.

Dedicated emulator tests cover multi-block transfers, invalid descriptors
and buffers, exclusive access, create-vs-replace, exact readback, empty files,
ABORT, short write and card reset faults, and bank restoration.

### 3.2 Request format

Calling convention: X = operation, A/Y = low/high address of a 16-byte
request in fixed RAM. C=0, A=0 on success; C=1, A=VFS_ERR_* on failure.
A/X/Y and scratch OS zero page may be clobbered. Preserve the caller's
EXRAM selection and interrupt state. Calls are foreground only and
non-reentrant; nested calls from a filesystem provider to its block
driver use the existing module gate, not recursive VFS entry.

| Offset | Field | Meaning |
|---:|---|---|
| 0 | fd | Descriptor (output from OPEN/OPENDIR; input otherwise) |
| 1 | flags | OPEN mode/creation flags |
| 2 | path (word) | NUL-terminated absolute qualified path |
| 4 | buffer (word) | Input/output buffer, operation dependent |
| 6 | count (word) | Requested bytes or buffer capacity |
| 8 | done (word) | Actual bytes transferred (output, including partial I/O) |
| 10 | offset (dword) | Absolute byte position for SEEK |
| 14 | aux | Operation-specific output, initially reserved |
| 15 | reserved | Must be zero |

All multi-byte fields are little endian. Unused fields are zero on input.
Set done=0 on entry to transfer operations; do not report more bytes than
count. For a transfer that fails after moving bytes, C=1 and done records
the valid prefix. The caller must not mistake partial write for success.
The request and buffers must not overlap. Validate all used paths and
buffer spans before switching banks or touching a medium. Start with a
bounded transferable chunk (1..128 bytes for SD, up to 512 for other
backends if supported); no full-file buffer in ROM or fixed RAM is required.
A zero-length READ/WRITE is a successful no-op. READ reports EOF as C=0,
done=0 for nonzero count. Errors are never silently reported as EOF.
Short nonzero reads are valid. Writes must return all requested bytes
or report an error with the actual count.

| X | Operation | Contract |
|---:|---|---|
| 0 | OPEN | path, flags → fd |
| 1 | CLOSE | fd; flush pending writes, release descriptor on successful close |
| 2 | READ | fd, buffer, count → done |
| 3 | WRITE | fd, buffer, count → done |
| 4 | SEEK | fd, offset (absolute); refuse unsupported seeks |
| 5 | OPENDIR | path → directory fd |
| 6 | READDIR | fd, buffer, count → one entry or done=0 |
| 7 | STAT | path, buffer, count → metadata |
| 8 | DELETE | path |
| 9 | RENAME | path and second NUL path at buffer, count including NUL; same volume |
| 10 | MOUNT | path naming volume root |
| 11 | UNMOUNT | path naming volume root |
| 12 | ABORT | fd; attempt best-effort close without flush, release when safe |

OPEN flags: READ=$01, WRITE=$02, CREATE=$04, TRUNCATE=$08. At least
READ or WRITE is required; CREATE/TRUNCATE require WRITE. Reject unknown
bits. Existing-file replacement must be explicitly requested by higher-level
code. CREATE without TRUNCATE must not erase existing contents. Atomic
replacement across media/power loss is not promised; document media-specific
failure behavior. Initially support only absolute SEEK; unsupported
operations return a defined error, not a pretend success.

READDIR/STAT record proposal: minimum buffer count 102; byte 0 attributes
(bit 0 directory, bit 1 read-only), byte 1 name length 0..95, bytes 2..5
32-bit byte size, bytes 6..101 NUL-terminated basename in a 96-byte field.
READDIR returns done=102 for a record, done=0 for end. STAT uses the same
record; path root may have a zero-length name. Reserve remaining attribute
bits until specified.

| A on failure | Meaning |
|---:|---|
| 1 | invalid request, path, mode or range |
| 2 | unknown/unmounted volume |
| 3 | no media |
| 4 | busy / no available descriptor |
| 5 | not found |
| 6 | already exists |
| 7 | read-only / permission |
| 8 | full |
| 9 | I/O error |
| 10 | unsupported operation |
| 11 | invalid descriptor or kind |
| 12 | corrupt filesystem |

Keep descriptor slots 0–2 for standard input/output/error, and start with
3–5 for user files/directories. Expand only if RAM/ROM budget and tests
justify it. VFS descriptors differ from FD0: volume prefixes. Internally,
a descriptor records owner, volume/provider, provider handle, kind, access
mode and any necessary native position. Provider-local handle need not be
a VFS descriptor. SD's native session is currently exclusive: a second
open may return BUSY, including a same-volume COPY. No data loss to support
an artificial multiple-file promise.

## 4. P65 provider contract and lifetime

Filesystem provider is a resident DRIVER or SERVICE with a filesystem
interface export version 1. The kernel resolves the provider by ID and
version using the module system. Dynamic dispatch must use the existing
ROM gate/resolver, not self-modifying ROM or cached raw bank pointers.

Use the same bounded request layout/operation numbers in a kernel-owned
fixed-RAM scratch request: VFS translates fd to the provider-local handle
and strips the volume prefix; the provider sees an absolute backend path
starting with slash, not a full qualified path. On OPEN/OPENDIR the provider
returns its handle in fd. The kernel commits a descriptor only after success;
if allocation fails after provider open, close/abort the provider handle.
A provider must validate its request and enforce its mode and bounds.
An external provider calls block interfaces separately, e.g. IFACE_FLOPPY;
P65 module dependency declarations must name its required block providers.

An open descriptor pins both the filesystem module and its declared
dependencies. XDEL/XDEL ALL must refuse an unload while a descriptor
still references the provider (even if it is not currently executing).
Mount/unmount must not invalidate open descriptors. A refused CLOSE
retains the descriptor until retry or ABORT releases it safely. Document
SD timeout cleanup and ensure that a failed operation never leaves a
new, unreachable handle. Soft RESET must close/abort files before
discarding descriptor state; providers must support recovery if media
vanishes. Hardware reset clears all volatile ownership. Validate stale
module identity/owners before dispatch; never call a recycled slot.
Do not add new IRQ VFS calls.

## 5. Clients and migration

BASIC has one generic SAVE/LOAD, not device-specific SDLOAD/SDSAVE parsers.
Reuse the kernel VFS; optional BASIC file commands remain in BASICEXT.P65.
SAVE must preserve the current program and execution state when used in
a stored BASIC program. LOAD initially remains direct-only. Both use a
common textual BASIC representation for qualified files, with checked
line lengths, input validation and explicit replacement semantics; retain
legacy RAMDisk program format only during a documented migration.
SD-specific kernel transport stays in ROM, including initial XLOAD from SD.
Shell DIR/XLOAD must accept the same path grammar; optional COPY/RENAME
utilities can be modules. Shell-only SD BASIC aliases should not keep
duplicate BASIC implementation in ROM.

## 6. Implementation and acceptance gates

1. A: publish this draft and add reproducible ROM budgets for all four profiles.
2. B: native generic read/write/close/directory services for SD and RAM.
   Keep the existing SD bootstrap intact until VFS XLOAD has equivalent tests.
   B1 (read access, section 3.1) is done.
3. C: migrate BASIC SAVE/LOAD, retire SD-specific BASIC routines, version
   RAMDisk filename layout. Test no-EXRAM RAM/SD and running SAVE.
4. D: mock filesystem provider then FAT12 over FDC. Prove load, unload,
   dependency rejection and bank restoration.
5. E: generic COPY, DIR, DEL, RENAME, STAT and external utilities.

CI reports actual free ROM in A (standard), B (compact EXRAM), C (EXRAM+VFS)
and D (all options), including separately the main ROM gap and jump-table
tail, BSS and zero page. A linked ROM is always exactly 16 KiB; I/O page
and pinned code are not spare bytes. Record baseline and delta before
publishing ABI addresses, and move optional code rather than enlarging
or bank-switching ROM. Use `python tools/rom_report.py BUILD.map --image
BUILD.bin --profile D` for one build and the existing two-map comparison
for old/new deltas. Profile C is measured independently of D.

Acceptance: 0/8/32 EXRAM banks, serial-only, missing hardware/media,
RAM/SD file round trips, 8.3 names, path limits, no silent truncation,
read/write/EOF/error distinctions, disk full and partial transfers,
descriptor exhaustion, nested filesystem-to-block calls, unload while
open, reset cleanup, bank restoration, serial BAS/HEX and XLOAD from
SD. FAT12 must be tested with actual disk image and real hardware.
