# AppartusOS VFS 2.0 — ABI and rollout

> Build profiles and the SD backend mentioned here predate
> [AppartusOS V12](V12_KERNEL.md), which provides `RAM:`, `EE0:`–`EE4:` and
> P65 providers.

Tracked by [issue #14](https://github.com/BerretW/Project65/issues/14).
Phase 5E-B1 implements native read access (section 3.1). Everything else
here is still a design contract, not a claim about the current ROM. Existing
ABI 3 calls remain as documented in
[kernel_api.inc](../../Firmware/src/kernel_api.inc).

## 1. Scope and layering

> Storage direction (V11 hardware confirmed, V12+ ROM target): the primary
> storage is now W25Q64 NOR on VIA SPI /CS0. See [P65F1 internal storage](P65F1_SPI_STORAGE.md).
> The resident FLASH provider is the first acceptance step; the existing ROM
> still boots from SD until the native SPI reader and recovery path are validated.
> The SD-primary wording below describes the **current ROM**, not the target.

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

### 2.1 Filename target: 12.3 (RAMDisk, SD and FAT12)

The next migration replaces the earlier 8.3 RAMDisk plan. VFS clients use
a basename of 1–12 ASCII characters and an optional extension of 1–3
characters. The dot is a separator, not one of the twelve base bytes.
Existing 8.3 names remain legal; do not silently truncate or merge distinct
names. Keep the existing 95-byte qualified-path limit and the 16-byte VFS
request ABI. Backend-specific limitations must return an explicit error
until implemented. P65 module identities (as distinct from filenames) are
not enlarged by this change.

- **RAMDisk (external BASIC kernel):** sixteen entries, AP3S/AP3X format,
  128-byte suffix table at $7E70–$7EEF (eight name bytes per entry, stored
  as eight columns of sixteen slots). The original header, directory and
  entry offsets are unchanged. The internal disk has 7792 bytes of data
  ($6000–$7E6F); EXRAM capacity and the $7E00 GO/BASIC high-water mark are
  unchanged. RUN must end at or below $7E70 in banked mode. Names use
  printable FAT short-name-safe ASCII (including tilde aliases, no spaces),
  normalized to uppercase.
  Bare and qualified VFS paths, shell SAVE/DEL/RUN, DIR and BASIC binary
  RAM SAVE/LOAD support the same names. OS_RD_FIND gives the original
  directory entry, not a contiguous 16-byte name; use VFS READDIR for the
  full name. AP2 and APOS recognized on boot are refused without formatting.
  Back up before upgrading and explicitly FORMAT after upgrade; EXRAM's
  volatile ownership/map still cannot survive a hardware reset. Downgrading
  to AP2 is not a supported conversion. Legacy ROM profiles keep AP2/APOS
  and their eight-character behavior unchanged.
- **SD:** PicoVGA and the Studio2 native service use FatFs VFAT support
  on FAT16/FAT32. The 12.3 ASCII basename grammar is shared with RAMDisk.
  Directory entries outside that grammar use their actual 8.3 alias;
  no truncation. New PicoVGA firmware is required for long filenames.
- **FAT12:** the external FAT12 provider validates VFAT ordinals, checksums
  and ASCII UTF-16 names and supports both long names and their SFN aliases.
  Root CREATE and copy-on-write replacement use the external FDC block writer.
  Both remain dynamically loaded P65 modules.
- **Clients:** shell, BASIC, XLOAD and generic VFS operations must not
  shorten names. Expand filename buffers independently of command-token
  buffers and P65 module identifiers; preserve spaces in quoted paths
  according to the backend contract.

Acceptance: identical 12.3 name round trips via the same VFS calls on
each writable backend, existing 8.3 files, two distinct names with an
identical first eight characters, a full 12-character base and 3-character
extension, 13-character base / 4-character extension rejected, no silent
truncation, directory listing and XLOAD with long names, FAT alias access,
old RAMDisk format rejected without data loss, and ROM budget / EXRAM bank
restoration tests. Physical PicoVGA/FDC tests are separate from CI.

External filesystem volumes are named dynamically in the BASIC-free EXRAM
kernel. The old proposed fixed FD/IDE-to-interface-ID mapping is superseded:
no ROM table binds a volume name to a device family. Names are 1–8 ASCII
letters/digits, case-insensitive, e.g. `FD0:`, `IDE0:`, `IEC8:` or `TEST0:`.
`RAM` and `SD` are reserved native names. Up to eight external mounts share
three user file descriptors with native RAM/SD. Registration uses ordinary
module interface exports in the general filesystem range `$60–$7F`, separate
from the block interface range `$10–$1F`. One provider may register multiple
names with the same interface and different unit numbers. Refer to §4.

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
from `RAM:` is not implemented on legacy profiles. The BASIC-free EXRAM
kernel supports all qualified VFS paths via the common loader (section 4.2).

### 3.1a Experimental native SD writes (external BASIC kernel)

ABI version remains 1. The BASIC-free EXRAM kernel (build with
`P65_EXTERNAL_BASIC=1`) additionally implements WRITE (operation 3)
and two OPEN modes for SD and RAM (RAM semantics in §3.1b):

- `$06 = WRITE | CREATE`: create a new file, error 6 if it exists. Never
  erase an existing file in this mode.
- `$0E = WRITE | CREATE | TRUNCATE`: create or explicitly replace a file.
  On SD this uses the existing native delete/create mechanism and is not atomic.
- Other write modes are still unsupported (error 10).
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
  a file descriptor is not supported. BASIC.P65 now uses common VFS block
  writes; the transitional native SD write ABI remains for compatibility.

Hardware smoke test: copy VFSWRITE.P65 to SD, load it with XLOAD SD:/VFSWRITE.P65
and XRUN VFSWRITE. It creates SD:/VFSWR.BIN (must not exist), verifies
600 bytes, and prints PASS. On repeat without deleting the test file from
the SD card, it must report error $06 without overwriting it.

Dedicated emulator tests cover multi-block transfers, invalid descriptors
and buffers, exclusive access, create-vs-replace, exact readback, empty files,
ABORT, short write and card reset faults, and bank restoration.

### 3.1b Native RAMDisk writes (external BASIC kernel)

RAM uses the same WRITE/CREATE and WRITE/CREATE/TRUNCATE flags. The existing
flat 1–8 character name layout remains unchanged; no extensions or directories.
There is one pending RAM writer, independent of SD and provider descriptors.
The writer appends a private extent behind existing files, reserving storage
as it grows. New files are invisible until CLOSE; a replacement leaves the
old data readable. ABORT restores the prior free pointer and releases newly
owned banks. Legacy SAVE, DEL and RDPACK are refused while a writer is active.
If an old-version read descriptor is still open, CLOSE returns BUSY ($04)
and retains the writer for retry or ABORT. Opening a replacement with an
existing reader is also refused.

Each WRITE either transfers all requested bytes or returns an error with
done=0. Capacity/size overflow returns FULL ($08). Sizes remain 16-bit
(maximum 65280 bytes for banked files, subject to available capacity).
Empty files reserve one page in EXRAM or one byte internally, marked by
RDF_EMPTY ($04) in the existing flags byte; unmarked zero sizes remain
corrupt. RDPACK
understands empty files. Replacement is copy-on-write and may leave an old
extent to be reclaimed by packing; it needs spare space even if the new
file is smaller. OS_FIO_INIT aborts an unpublished writer. FORMAT still
discards the disk; hardware reset loses volatile EXRAM contents. The same
external-BASIC kernel supports the smaller internal RAMDisk if EXRAM is
absent. No change to public ABI version, descriptor count or dir-entry layout.

VFS-created files are DATA with load address zero, not runnable legacy
entries. The BASIC legacy binary SAVE/LOAD format remains unchanged.
Generic COPY and full 8.3 filename migration are separate steps.

Hardware smoke: load VFSRAM.P65 via serial or floppy, run XRUN VFSRAM:
expect VFSRAM PASS: 600 BYTES VERIFIED. DIR shows VFSRAM (size $0258).
A repeat returns error $06, not an overwrite; DEL VFSRAM then rerun.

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
| 14 | unit | Kernel-supplied backend unit in provider scratch requests; zero in application requests |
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

Profile F implements SEEK on open read descriptors for RAM, SD and FAT12.
Set flags=0 and the unsigned little-endian 32-bit absolute byte offset at
request bytes 10–13; zero unused input fields. Position 0 is the first
byte, and exactly file size is legal (next READ returns done=0).
Positions beyond EOF return INVALID (1), leaving the old cursor intact.
Writes and directories return BADF (11); older profiles return UNSUPPORTED
(10). SEEK always returns done=0 after request validation. SD uses ST_SEEK
(39) and invalidates the native read-ahead buffer only on success. FAT12
walks the validated cluster chain, invalidates the sector cache and latches
I/O or corrupt-chain failures until CLOSE. There is no sparse extension,
relative seek or read/write mode in this release.

READDIR and STAT record: minimum buffer count 102; byte 0 attributes
(bit 0 directory, bit 1 read-only), byte 1 name length 0..95, bytes 2..5
32-bit byte size, bytes 6..101 NUL-terminated basename in a 96-byte field.
READDIR returns done=102 for a record, done=0 for end. STAT uses the same
record. STAT (profile F) requires flags=0, a valid path and a full fixed-RAM
buffer span; use separate nonoverlapping request, path and buffer storage.
It returns done=102 on success, done=0 on failure after request validation,
without allocating or modifying a public descriptor. Volume root has an
empty name, directory attribute and size 0. SD uses native ST_STAT (42);
RAM uses its directory entry; FAT12 resolves SFNs and validated LFNs.
SD and mounted external providers return BUSY if the volume has an open
descriptor/session. Providers that do not implement operation 7 return
UNSUPPORTED. Legacy profiles including E return UNSUPPORTED for STAT.
Reserve remaining attribute bits until specified.

RENAME (profile F) requires flags=0, a valid source path and a second
NUL-terminated destination in a separate fixed-RAM buffer; count is its
exact length including NUL (maximum 96). Both must resolve to the same
volume, otherwise INVALID. No descriptor is allocated or changed; done=0.
For external providers both paths are passed with the volume prefixes
removed; count includes the stripped destination terminator. An open
session on that volume returns BUSY. Existing targets are refused, including
aliases of the source; only regular writable files are supported.
Unsupported providers return UNSUPPORTED. SD uses ST_RENAME (47), with
a combined stripped-path transport limit of 128 bytes including separator.
Legacy profiles return UNSUPPORTED.

| A on failure | Meaning |
|---:|---|
| 1 | invalid request, path, mode or range |
| 2 | unknown/unmounted volume |
| 3 | no usable media (absent or unreadable) |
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

## 4. P65 provider contract and lifetime (implemented: BASIC-free EXRAM)

### Discovery and registration

`OS_VFS=$FFB4`, VFS request layout version 1 and kernel ABI 3 remain unchanged.
The optional five-byte signature `"VFSP",1` at `OS_VFS_PROVIDER_SIG=$FFC8`
identifies this provider capability; check the entire signature. Legacy ROM
profiles are byte-identical to their pre-provider versions. The existing SD
write ABI at `$FFB8–$FFC7` has not moved.

A resident DRIVER or SERVICE provides an interface ID in `$60–$7F`, minimum
version 1, through its normal P65 extension table. Interface IDs are unique
among resident modules, but are **not assigned to particular device families**.
The kernel accepts registrations from a running provider, including its init
entry. Other modules or the shell cannot claim a volume or somebody else's
registration. The registered volume becomes usable only when its module is
READY. All registrations of a failed init or unloaded module disappear.

To register, call `OS_VFS` with X=`VFS_OP_REGISTER` (13), A/Y=address of this
10-byte record in the currently mapped module bank `$8040–$BFF6` (special
case: unlike file operations, no fixed-RAM request is needed):

```asm
mount0: .byte $60,0,"TEST0",0,0,0
mount1: .byte $60,1,"TEST1",0,0,0
        ; in the module's init entry:
        LDA #<mount0
        LDY #>mount0
        LDX #VFS_OP_REGISTER
        JSR OS_VFS
        BCS init_failed
```

Record byte 0 = own interface ID, byte 1 = provider-defined unit byte,
bytes 2–9 = 1–8 ASCII letters/digits, zero-padded if shorter than eight.
Names are normalized to uppercase. Duplicate names return EXISTS (6),
reserved/invalid names or an interface not exported by the registering
module return INVALID (1), a full registry returns BUSY (4). The kernel copies
metadata into fixed RAM; it stores no raw physical-bank address. To unregister,
use the same record with X=`VFS_OP_UNREGISTER` (14). Only the owning module can
unregister a name; a live descriptor causes BUSY. Shutdown may explicitly
unregister or leave cleanup to the module manager. Missing names return 2.
The hardware driver is independent of the filesystem provider; e.g. a FAT12
provider declares its required FDC block interface `$10` as a P65 dependency.

### File operations

The provider receives X=operation, A/Y=kernel-owned fixed-RAM request address
using the existing 16-byte layout. The kernel strips the volume prefix,
passes the backend path starting with `/`, and writes the registered unit to
byte 14. It translates public fd 3–5 to the provider-local one-byte handle
stored in fd; that handle may be any value (including zero). A provider OPEN
returns its handle in fd only on success. A descriptor is reserved before
calling OPEN and released on failure. The provider must not leave a handle
allocated after a failed OPEN. For READ/WRITE the provider returns done, on
success or failure. A short WRITE with success is converted to error 9;
counts larger than the caller's requested count are rejected with done=0.
Zero-count transfers do not call the backend. The backend validates its
request, flags, path, buffer span and local handle; it must not return an
unconfirmed byte count. The current kernel accepts OPEN READ, WRITE|CREATE
and WRITE|CREATE|TRUNCATE, consistent with the native SD implementation.

Supported here: OPEN, READ, WRITE, CLOSE, ABORT, directory operations,
STAT, DELETE, RENAME and SEEK when implemented by the provider. SEEK is
forwarded with the translated descriptor and all four offset bytes. Explicit
mount/unmount operations remain future work. A driver may
refuse unsupported modes or operations with the existing VFS error codes.
Provider calls use the module gate with owner and interface resolution on
each operation; existing nested `OS_IFACE_CALL` to block drivers is supported.
The provider must not recursively call VFS or legacy file services during a
file operation; the kernel rejects nested OS_VFS and external legacy calls
with BUSY. The module gate restores the selected EXRAM bank, and the kernel
preserves caller I across provider dispatch. Foreground only, never IRQ/NMI.

### Lifetime and compatibility

An open descriptor pins its filesystem module; declared module dependencies
are protected by the existing module manager. XDEL/XDEL ALL refuse removal
while a descriptor references that provider, including after a failed CLOSE
or ABORT. CLOSE/ABORT release the public descriptor only on success.
`OS_FCLOSE` and `OS_FGETC` work on external descriptors; `OS_FPUTC` remains
unsupported for file descriptors (use block WRITE). OS_FIO_INIT/FORMAT and
soft reset attempt ABORT before discarding state. If ABORT refuses, the
external descriptor remains accessible for retry and continues to pin the
module; a hardware reset clears all volatile state. Native RAM/SD behaviour
is unchanged.

Shell DIR is not yet routed to external providers. BASIC.P65 LOAD/SAVE
now use the generic VFS for qualified paths other than legacy RAM.
Qualified XLOAD now uses the common VFS source (section 4.2). MOCKFS.P65 is a volatile diagnostic. FAT12.P65 provides writable FD0:; see §4.1. IDE/IEC remain future providers.

### Acceptance and budget

MOCKFS.P65 exposes TEST0:/DEMO and TEST1:/DEMO through one interface (`$60`)
with distinct units and independent files, with no PicoVGA or storage card.
VFSPTEST.P65 is a repeatable physical-board test that writes only MOCKFS's
volatile EXRAM state. Load both (serial or SD), run `XRUN VFSPTEST` repeatedly,
and expect:

```text
TEST0: WRITE/READ, DRIVER PIN OK
TEST1: INDEPENDENT MOUNT OK
VFSPTEST PASS
```

`XDEL MOCKFS` succeeds after the test closes files; `XRUN VFSPTEST` then fails
with `$F3` (no interface). Reload MOCKFS to repeat. The Python acceptance test
also checks case-insensitive paths, invalid names/flags/buffers, collisions,
failed init rollback, two simultaneous descriptors, EOF, legacy operations,
partial writes, impossible provider counts, refused ABORT, XDEL ALL,
registration cleanup and module-slot reuse on 8 and 32 banks.

Measured locally with ca65/ld65 (16 KiB ROM): free space 4824 → 3527 bytes
(-1297), BSS 825 → 947 (+122 bytes), ZP unchanged (53). Profiles A, B, C/D,
and EXRAM PACK-only have identical binary images. Hardware acceptance passed on the physical P65 (repeated VFSPTEST runs).

### 4.1 FAT12.P65 (floppy filesystem)

Load the universal FDC.P65 (block interface $10 v1) first, then FAT12.P65 (filesystem
interface $61 v1). The latter registers FD0: with unit 0. No disk is accessed
until OPEN; the dependency pins FDC while FAT12 is installed. There is one
open file at a time; other native and external mounts retain their own
descriptors. OPEN supports a case-insensitive root-only 12.3 ASCII name with the portable grammar in §2.1. Standard PC FAT12 layouts for 360, 720, 1200 and 1440 KiB
are accepted (512 bytes/sector, one or two sectors per cluster, fixed
root, two FATs). The complete BPB must match a supported layout and
BLK_INFO capacity before writing. FDC.P65 automatically selects standard
PC geometry by BPB, sampled IDs, rate and step mapping; non-PC boot formats
are not yet accepted. Double-step 360 KiB is read-only; other profiles support
writes on writable media. Fixed-profile variants are optional fallbacks.
Do not swap media while a file is open, particularly on drives without a
usable disk-change signal. FORMAT FD0 and FDCINFO are routed to the separate
floppy control interface $11; see the [module guide](P65_MODULE_GUIDE.md#format-a-floppy).
READ crosses sector and fragmented cluster boundaries, including packed FAT12
entries split across sectors. Loops, bad/reserved/free clusters, premature
end-of-chain and unsupported BPBs return CORRUPT (12), media absence returns
MEDIA (3), including an unreadable disk/track when READ ID fails; a readable
ID with a failed sector transfer and other block failures return IO (9);
partial reads report their confirmed prefix and the failed handle must be closed/aborted. Empty files
and EOF are supported. FDC motor is kept on only for the current provider
operation, then stopped via BLK_INFO.

**Writing:** CREATE and TRUNCATE (explicit replacement) support ordinary
8.3 and 12.3 root files. Long files get unique P65~xxxx SFN aliases and
standards-compliant VFAT entries. A write handle stages new data in free
clusters. Both FAT mirrors must agree; dirty FAT sectors are verified
against the original snapshot, written to both copies, then the SFN
directory entry is published last. Replacement retains the old chain
until the new entry is published, then frees it. ABORT before CLOSE
does not publish metadata. Old read-only FDC and protected media return
$07. A disk with insufficient free space or root slots returns FULL.
Recoverable FAT write errors trigger best-effort rollback; a persistent
I/O error, disk swap or power failure may leave leaked clusters or
divergent mirrors. This is not a journaled filesystem. Back up the disk,
use a disposable disk for hardware acceptance, and close before swapping.
Root DELETE refuses open files and protected media, marks the SFN deleted
first, removes validated LFN slots, then frees the chain in both FATs.
An interrupted delete can leak clusters; it is not journaled.
STAT supports root entries, including subdirectory metadata, but not traversal
of subdirectories. RENAME preserves the original chain and attributes. An LFN change needs free
root slots and uses best-effort rollback; interrupted operations may leak
clusters. No directory creation, automatic repair,
media-swap detection or arbitrary Unicode paths. Dates for newly created
entries default to 1980-01-01 (no RTC).

**Provider workspace extension (operation 15).** X=VFS_OP_WORKSPACE,
no input pointer required, returns C=0 and A/Y = low/high address of 522
bytes of kernel-owned volatile fixed RAM. Only a running DRIVER/SERVICE can
request it; during VFS dispatch only the currently invoked provider may
request it (not a nested block driver). A module may probe the capability
during init; use the memory only inside its provider call, never assume its
contents persist across calls, and do not expose it as an application
buffer. The first 10 bytes can hold a block request and remaining 512 a
sector. On older ROMs operation 15 is refused, so the provider init must
refuse to load. This is additive: provider signature/version 1 and all
existing entry points remain unchanged. No I/O-specific driver code in ROM.
New kernel budget (including shell recall): 3344 free ROM bytes, BSS 1533 bytes, ZP unchanged (53).
The increase of 522 bytes BSS avoids borrowing any application or BASIC RAM.

**Hardware acceptance:** format a 1.44 MB floppy as FAT12, copy the generated
VFSFIX.BIN to its root (no rename). Load FDC.P65, FAT12.P65 and FATTEST.P65
from serial or SD, then run `XRUN FATTEST`; repeat with the same floppy.
Expected `FD0 SIZE 05DC CRC 79C6` and `FATTEST PASS`. FATTEST does not write
the disk or RAMDisk; it uses ordinary foreground working RAM. Test with
empty drive as well (error $03, not PASS), then reinsert and rerun. Unload
FAT12 before FDC. Hardware acceptance passed: two repeated FATTEST runs
returned exact size and CRC, and no-media/missing-file errors were confirmed.
BASIC.P65 can now LOAD a text BASIC program from FD0:; SAVE returns $07.

The emulator regression builds a fragmented 1.44 MB image, tests an entry
crossing a FAT sector boundary, actual nested FDC I/O, errors, driver
dependency, descriptor pinning, bank and IRQ restoration, untouched
application RAM and unchanged disk image.

### 4.2 Generic qualified XLOAD (BASIC-free EXRAM ROM)

All explicitly qualified paths now use OS_VFS OPEN/READ/CLOSE/ABORT and the
existing P65 loader, with no filesystem-specific code in the shell.

```text
XLOAD SD:/HELLO.P65
XLOAD FD0:/HELLO.P65
XLOAD RAM:/HELLO
XLOAD SERIAL
XLOAD /HELLO.P65
```

The native RAMDisk still has flat eight-character names, so save a raw P65
image under a name such as HELLO without a dot. Other registered providers
are dispatched by volume name without a new kernel change. Unqualified paths
and XLOAD SERIAL retain the original fast SD and XMODEM sources; SD:/ is
native to VFS and does not require an EXRAM driver to access SD. Loading
resident modules still requires EXRAM. Older ROM profiles are unchanged.

The adapter uses the existing 128-byte fixed-RAM loader block and one VFS
descriptor; it coalesces short reads and preserves the loader's destination
pointer across backend calls. The same image length, CRC, dependencies,
entry points and bank allocation checks apply as for serial. A successful
CLOSE is needed before activation. On a read, validation or close failure,
ABORT is attempted; if ABORT itself refuses, the public descriptor remains
open and the shell prints `?VFS xx OPEN FD yy` for recovery via OS_VFS or
reset. Hardware reset clears all volatile state. Other source errors print
`?VFS xx`; an invalid P65 image retains the existing P65 error. No silent
truncation, no provider-specific fallback and no file writes.

Hardware smoke test: on a FAT12 floppy put HELLO.P65 and optionally
BANKDEMO.P65 in the root. Load FDC.P65 and FAT12.P65 from serial or SD.
Run XLOAD FD0:/HELLO.P65 then XRUN HELLO (HELLO FROM P65).
Repeat after XDEL HELLO. Test missing file (05), missing media (03) and
reinsertion. BANKDEMO checks bank-to-bank execution; run XRUN BANKDEMO and
expect RETURNED TO BANK 0. No writes to the floppy. Generic DIR remains separate future work.

Emulator regression covers fragmented data, correct execution, corrupt,
truncated and overlong images, mid-read I/O error, busy source,
bank restoration, no allocation leak, native RAM multi-bank loading,
SD and serial compatibility, short-read coalescing and refused cleanup.
ROM budget: 3123 free bytes, BSS 1551, ZP 53 (221 B ROM and 18 B BSS
added relative to the preceding modular kernel).

### 4.3 Generic shell COPY (BASIC-free EXRAM ROM)

    COPY FD0:/HELLO.P65 RAM:/HELLO
    COPY SD:/TEST.BAS RAM:/TEST
    COPY RAM:/TEST SD:/TEST.BAS
    COPY "FD0:/VFSFIX.BIN" "RAM:/VFSFIX"

COPY is a kernel shell client independent of BASIC. It opens the source
READ and the destination WRITE|CREATE, then streams bounded 128-byte chunks
between them until EOF. Short successful reads are accepted. It closes the
source before committing the destination. Legacy ROM COPY never requests
TRUNCATE; external SHELL.P65 accepts an optional final /Y for explicit
replacement. Without /Y, an existing destination returns $06. Two paths
are required; optional
paired quotes allow spaces where the provider supports them. The 63-character
shell input limit applies to the whole command. Bare names select RAM, not SD.

A failure returns ?VFS xx and attempts ABORT on both descriptors. If cleanup
is refused the retained public FD(s) are printed as OPEN FD xx. No success
is reported until both CLOSEs succeed. RAM rollback removes unpublished
data and releases its new banks. SD and external provider abort semantics
are backend-specific; a failed destination may leave a partial file on SD.
The source is never truncated. Same-volume SD COPY is refused with BUSY
($04), since the existing SD transport supports only one session.
FAT12 now supports source and destination on writable media.
Legacy RAMDisk names still have eight characters and no extension;
use explicit destination names as shown. COPY copies bytes, not legacy
load/run metadata; a RAM target is a DATA file.

Hardware smoke: with FDC.P65 and FAT12.P65 resident, copy HELLO.P65 from a
FAT12 diskette using COPY FD0:/HELLO.P65 RAM:/HELLO. Expect Copied., then
DIR shows HELLO. XLOAD RAM:/HELLO and XRUN HELLO must print HELLO FROM P65.
A repeat COPY returns ?VFS 06, leaving both source and destination unchanged.
DEL HELLO removes the RAMDisk file; XDEL HELLO removes the P65 module
independently. No PicoVGA needed.

Budget: 2002 free ROM bytes, BSS 1720, ZP 53 (453 B ROM and 150 B BSS
added relative to the RAM-write kernel). Legacy ROMs remain unchanged.

### 4.4 Generic qualified DIR (BASIC-free EXRAM ROM)

    DIR RAM:/
    DIR SD:/
    DIR FD0:/

OPENDIR (5) takes an absolute path and zero flags, returns a directory FD
from the same three user slots. READDIR (6) requires a fixed-RAM buffer
of at least 102 bytes and returns exactly one record or done=0 at EOF.
CLOSE/ABORT release the FD; READ/WRITE on a directory FD and READDIR on
a file FD return BADF. OPENDIR/READDIR on external mounts use the same
provider gate, descriptor pin and bank restoration as file I/O. Old drivers
without directory operations need updating. No new ABI version or ROM
jump-table slots.

Native RAM supports flat root enumeration, using an independent cursor per
descriptor. It is not a snapshot; concurrent SAVE/DEL may change entries
between READDIR calls. The old bare DIR still displays legacy metadata.
SD uses the existing PicoVGA directory packet (43/44/45) with full 32-bit
file sizes, and remains exclusive to one session. FAT12.P65 now enumerates
the root, skips deleted and volume-label records, validates LFN records,
and lists directories and files (including empty files) using VFAT 12.3
names or SFN aliases. Subdirectory traversal remains future work. The shell reports F or D, filename
and hexadecimal 32-bit size.

Hardware smoke: install the updated FAT12.P65 with FDC.P65, insert a
diskette and run DIR FD0:/ twice; verify filenames and sizes. DIR RAM:/
lists the same files as bare DIR, without load/run fields. DIR SD:/ can
be checked when PicoVGA is available. The media is not written.

Budget: 1229 free ROM bytes, BSS 1720, ZP 53 (773 B ROM, no extra BSS
relative to COPY). SDDIR shares the new SD directory decoder in this
profile while preserving its historical display. Legacy ROMs unchanged.

## 5. Clients and migration

BASIC.P65 uses common VFS OPEN, READ, WRITE, CLOSE and ABORT for
qualified text files. For example:

    LOAD "FD0:/PROGRAM.BAS"
    SAVE "SD:/PROGRAM.BAS"
    LOAD "SD:/PROGRAM.BAS"

SDLOAD and SDSAVE remain compatibility aliases to the same VFS path.
SAVE may execute inside a stored program and preserves execution state.
Existing files are replaced only after explicit direct-mode confirmation;
during RUN an existing destination returns $06 without prompting.
LOAD is direct-only. It streams text in bounded 128-byte chunks, accepting
CR, LF and a final line without newline. Nonempty lines must start with
strictly increasing nonzero 16-bit decimal line numbers and contain
statement text. Invalid or oversized input leaves the previous program
unchanged. A successful CLOSE precedes committing the staged program.
For text paths the filesystem provider determines read/write support.
FAT12 supports SAVE to writable media; IDE/IEC remain future providers.

Bare names and RAM:/ names use the binary BASIC format and 12.3 filenames in the external BASIC kernel. Native RAM VFS writes are available for
applications (section 3.1b). Do not
assume RAM binary BASIC files and text files are interchangeable.
SD-specific kernel transport stays in ROM, including initial XLOAD from SD.
Generic COPY and qualified DIR are implemented independently of BASIC;
DELETE (operation 8, path, flags zero) is available on SD, RAM and writable
FAT12 root files. External providers may implement DELETE without allocating
a handle. The external shell exposes qualified DEL; bare DEL remains legacy
RAMDisk via VFS in profile F. STAT and RENAME are implemented in profile F
(SD, RAM and FAT12).

## 6. Implementation and acceptance gates

1. A: publish this draft and add reproducible ROM budgets for all four profiles.
2. B: native generic read/write/close/directory services for SD and RAM.
   Keep the existing SD bootstrap intact until VFS XLOAD has equivalent tests.
   B1 (read access) and B2 (native SD/RAM writes) are done; directory services
   remain pending.
3. C: migrate BASIC SAVE/LOAD, retire SD-specific BASIC routines, version
   RAMDisk filename layout. Test no-EXRAM RAM/SD and running SAVE.
4. D: mock filesystem provider then FAT12 over FDC. Prove load, unload,
   dependency rejection and bank restoration.
5. E: generic COPY and qualified DIR (implemented); VFS DELETE and external-shell DEL implemented; STAT and RENAME implemented in F; further external utilities pending.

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


## Shell convenience: one-command recall

In the BASIC-free EXRAM kernel the shell accepts ANSI Up (CSI A / SS3 A)
over ACIA. Only the last complete non-empty input line is retained in a
64-byte fixed-RAM buffer; recall replaces the current line, echoes it and
waits for Enter. Backspace edits the recalled line. An empty Enter,
cancelled line or overflowed line must not overwrite history. Standalone
ESC remains a bounded cancellation. BASIC's own editor and binary transfer
paths are not changed. The legacy ROM profiles retain the original editor
because their size constraints and compatibility differ. A native keyboard
input path would need to translate its Up event consistently when added.

Boot storage (SPI, EEPROM, SYSFS, autoloading) is explicitly out of scope
for the current VFS integration.
