# External shell (first-stage opt-in profile)

The external-shell kernel is a separate 16 KiB ROM build. Existing profiles
including the external BASIC kernel remain available unchanged. It boots
without an external card, SD filesystem or shell image; only the additional
commands require the external shell.

## Build and installation (Windows PowerShell)

From the repository root with cc65 on PATH:

```powershell
.\build_appartus.bat F
.\build_p65_examples.bat
```

Program `output/firmware/APPARTUS_OS_EXRAM_EXTERNAL_SHELL.bin` into ROM.
Copy `output/examples/p65/SHELL.P65` to `SD:/SYSTEM/SHELL.P65` (preferred)
or `SD:/SHELL.P65` (root fallback). BASIC, FDC and FAT12 are still ordinary
separately loaded modules, optionally loaded by AUTOEXEC.BAT (see below).

To build the previous external BASIC kernel, run `.\build_appartus.bat E`.
Running the batch without arguments opens the profile and clock menu.

## Boot and recovery

The ROM initializes the kernel, probes EXRAM, mounts the RAMDisk and prints
the banner. It offers a brief, CPU-cycle-bounded ESC window; hold/send ESC
while resetting to bypass the external shell. Otherwise it reuses a resident
module named SHELL on soft reset, or reads the preferred SD path and the root
fallback through the native SD/P65 loader. The boot image must be a valid APP
named SHELL; wrong headers are rejected before claiming EXRAM or calling init.
On failure the built-in monitor appears. A valid but incompatible/crashing
shell may still require an ESC recovery boot.

In the ROM monitor without SD, send the module via `XLOAD SERIAL`, then
`XRUN SHELL`. `EXIT` in the external shell returns to the monitor. To update
a resident shell, EXIT, XDEL SHELL, replace its SD image, then RESET.
Soft RESET reuses the loaded version unless it has been unloaded. The monitor
supports module diagnostics and loading via serial or native media.
The optional profile's monitor only supports the legacy RAM directory and
SDDIR; use SHELL.P65 for VFS COPY/DIR and integrated floppy FORMAT/FDCINFO.
The standalone FDCINFO.P65 application remains usable from the monitor.

## Directories and startup scripts

Use a matching ROM, SHELL.P65 and PicoVGA SD firmware (storage opcodes
48/49). The initial working directory is RAM:/; after CD, relative
file paths and DIR use the selected volume/directory. Absolute paths remain
valid; `.`, `..` and `/` resolve within the current volume, without walking
above its root. Example:

```
MKDIR SD:/PROGRAMS
CD SD:/PROGRAMS
PWD
COPY SD:/HELLO.P65 RAM:/HELLO
COPY RAM:/HELLO HELLO.P65
DIR
XRUN ./HELLO.P65
DEL HELLO.P65
CD ..
RMDIR PROGRAMS
```

MKDIR creates one directory, RMDIR removes empty directories only. SD
FAT16/FAT32 supports both; directory creation/removal on FAT12 and RAMDisk
is not implemented yet (VFS error 0A for updated providers). Existing file
operations and floppy root directories remain supported. Same SD-to-SD
COPY still needs a RAM intermediate due to the single SD session.

At normal boot, SHELL.P65 reads `SD:/SYSTEM/AUTOEXEC.BAT`, or falls back
to `SD:/AUTOEXEC.BAT` if it is missing. A missing script is normal. The
script is limited to 512 printable ASCII bytes, 63 characters per line,
CR/LF accepted. The complete script is read and validated, then the SD
session is closed before dispatching commands. Example:

```
# Startup
XLOAD SD:/FDC.P65
XLOAD SD:/FAT12.P65
XLOAD SD:/BASIC.P65
XLIST
```

Supported commands: XLOAD, XRUN, BASIC, CD, PWD, DIR, STAT, VER, XLIST.
Use explicit device paths when loading modules. BASIC is interactive and
continues the script when BYE returns. Lines beginning with # are ignored.
Commands outside the whitelist, including FORMAT, RESET, RECV and AUTORUN,
stop the script; shell argument and VFS errors also stop it. Some legacy
ROM commands report errors directly without returning a structured failure.
Holding ESC during reset bypasses the shell and AUTOEXEC. Manually running
SHELL from the monitor does not auto-run the file; the shell command
AUTORUN explicitly runs it. This is a startup convenience, not a sandbox:
loaded applications can access the machine normally.

## Terminal service

SHELL.P65 exports the optional terminal interface $21 version 1. See
[TERMINAL_ABI.md](TERMINAL_ABI.md) for the application calling convention and
TERMTEST.P65 demonstration. It uses the existing module gateway and emits
serial ANSI/VT100-compatible sequences, without increasing the ROM size.

## Identify the installed build

`VER` in profile F prints the ROM's Git commit, profile and CPU clock.
`XINFO <id|name>` also shows the original loaded image CRC32. Use
`XVER SHELL` or `XVER FAT12` to display a resident P65's Git commit
and CRC32. Older modules report GIT UNKNOWN; the CRC is still useful.
The metadata is optional and does not change module interface versions,
ABI or logical bank count. Rebuild and install SHELL.P65 for XVER.
The ROM build manifest also records provenance for legacy profiles,
whose ROM version banner stays unchanged to preserve their tight budgets.

## What moved

- Normal HELP and shell command dispatch for COPY, VFS DIR, floppy FORMAT
  and FDCINFO live in SHELL.P65. Existing VFS COPY/DIR and floppy command
  logic is shared source, not a second implementation.
- XRUN accepts both existing IDs/names and a device-qualified path:
  `XRUN SD:/HELLO.P65`, `XRUN FD0:/LONGFILENAME.P65`,
  `XRUN RAM:/HELLO`. It loads then runs by the returned ID. A failed
  load does not run the previous app. A successful app stays resident
  as before; use XDEL to unload it. If an APP cannot start, unload is tried.
- DUMP, XMAP, SAVE, RUN and DEL now live in SHELL.P65. The ROM monitor
  keeps the recovery loader and module management; those commands require
  the shell in profile F.
- Remaining commands are dispatched by the ROM compatibility bridge. This is
  deliberately a first stage, not a full removal of the ROM shell. History is
  still handled by the kernel's line editor.
- A running shell uses one module slot and one 16 KiB EXRAM bank.
  It cannot be unloaded while active; XDEL ALL removes the other modules.
  EXIT permits unloading it. XBANK is monitor-only while a shell is running
  (keeping another bank selected would unmap the shell's instructions).
- The old driver and application ABI addresses are unchanged; only the new
  profile advertises the optional signature `SHLL,1` at $FFE6.

## Exporting resident modules

`XSAVE <id|name> <path>` is implemented entirely in SHELL.P65 using the
existing OS_MOD_BANK, OS_EXRAM_READ and OS_VFS calls. No new ROM or ABI
is needed. For example, transfer SHELL.P65 with XMODEM, run it manually,
then `XSAVE SHELL SD:/SHELL.P65` to install it for the next boot. `XSAVE 2
FD0:/MYAPP.P65` exports by module ID; quoted names/paths may contain spaces.
RAM targets follow the selected RAMDisk naming rules.

The export reads exactly the declared image length in logical bank order
(including the original 64-byte header) and validates CRC32 before creating
the file and again before CLOSE. It does not include padding or reconstruct
physical bank mappings. Existing destinations are refused (VFS error 06) unless the optional final /Y is supplied.
A missing module or ambiguous name is rejected; a changed resident image
(e.g. self-modifying app or driver that initialized in-image state) reports
`?P65 IMAGE CHANGED`. XSAVE cannot recover its original bytes; do not
re-sign runtime state as a clean executable. A future raw serial installer
can preserve original files independently of activation. The selected
shell bank is maintained throughout. As with COPY, a failed SD write
may leave a partial file; the shell attempts ABORT and reports a retained
descriptor if cleanup fails.

## Shell ABI

See `Firmware/src/kernel_api.inc`. The external profile reserves the
fixed-RAM range $1000-$17FF for the shell. Applications have their existing
scratch range starting at $1800. The linker checks that kernel BSS cannot
overlap the reserved shell workspace. Only one module can claim it at a time.
The module must check the signature before touching the workspace.

- `OS_SHELL_EXEC` ($FFEB) executes an uppercase NUL-terminated command of
  at most 63 bytes, restoring the caller's bank on return. Command messages
  carry the command-specific result. Carry indicates bridge dispatch, not
  the invoked command's success. Nested dispatch is refused.
- `OS_SHELL_GETLINE` ($FFEE) reads and edits one line in a 64-byte fixed RAM
  buffer (A/Y pointer). It preserves the existing echo/history semantics.
- `OS_MOD_CONTROL` ($FFF1) is a multiplexed extension gateway, so future
  operations do not need to occupy more fixed vector entries. X=operation:
  LOAD_PATH (0), RUN_ID (1), SHELL_ENTER (2), SHELL_LEAVE (3),
  BANK_OWNER (4; A=bank, returns owner byte), RD_REPLY (5; A=opaque
  legacy RAMDisk message token).
  LOAD_PATH takes A/Y fixed-RAM VFS path and returns module ID in A or carry
  set; Y identifies a VFS error, X an outstanding descriptor if cleanup
  failed. RUN_ID takes A=module ID. It uses the existing bank-safe foreground
  call gate. ENTER/LEAVE claim/release workspace for the current module.
  Unknown operations return carry set. The shell claim is cleared on RESET
  or when its XRUN call returns.

The external shell cannot make a faulty or deliberately non-returning
application safe. Hardware verification is still required. AUTOEXEC and migration of the remaining ROM commands are subsequent work.

## Binary file transfer through VFS

The external shell has two independent XMODEM-CRC file commands:

```text
RECV SD:/HELLO.P65 00000057
SEND SD:/HELLO.P65
RECV "FD0:/LONG NAME.BIN" 00001000
```

RECV takes an exact eight-hex-digit byte count (00000000 is an empty
file). The command is limited to 63 characters, as with COPY. Start a
128-byte XMODEM-CRC upload after the shell prints `FILE RECV XXXXXXXX` (accepted byte count) and sends
`C`. The last block's padding is not written. The receiver rejects
premature EOT and extra new blocks, checks packet number, complement and
CRC16, and ACKs a new block only after VFS confirms the write. Duplicate
blocks are ACKed without writing again, including sequence wrap.
Existing targets are refused unless the optional final `/Y` is supplied
(to request explicit replacement). EOT is
ACKed and `FILE RECEIVED` printed only after successful VFS CLOSE.

SEND prints `FILE SEND`, waits for the receiver's `C`, then transmits
standard 128-byte CRC frames. It fills short nonzero VFS reads until a
full block or true EOF, pads only the final block with 1A, and closes
the source before sending EOT. After EOT ACK it prints
`FILE SENT XXXXXXXX CCCC` (eight hexadecimal digits, exact length,
followed by CRC16/XMODEM of the four little-endian length bytes).
An ordinary XMODEM receiver can receive the padded file, but must trim
using this length; do not strip all trailing 1A bytes since they may
belong to the original. The Studio receiver does this automatically.

Both directions use the same fixed 128-byte COPY buffer, bounded retries
and CAN cancellation. No module registry changes, driver activation or
additional EXRAM claims are involved. A P65 larger than all available
EXRAM can therefore be stored and downloaded but cannot be loaded
until enough banks are available. RAMDisk itself can allocate storage
banks as needed. Backend limits still apply (for example legacy
RAMDisk names, floppy capacity). SD errors/cancellation can leave an
incomplete destination; RAM/FAT12 use their own VFS abort semantics.
The sender/receiver never reports success without confirmation.

## Delete and replace files

```text
DEL SD:/OLD.P65
DEL FD0:/LONGFILENAME.P65
DEL RAM:/TEST
COPY SD:/HELLO.P65 FD0:/HELLO.P65 /Y
XSAVE SHELL SD:/SHELL.P65 /Y
RECV SD:/HELLO.P65 00000057 /Y
```

Qualified DEL calls VFS DELETE (operation 8, flags zero). It supports
regular files on SD, RAM and writable FAT12 root directories, including
validated long names and their SFN aliases. It does not recursively delete
directories. Bare DEL resolves to RAMDisk via VFS.
COPY, XSAVE and RECV are create-only unless /Y is explicitly supplied.
Same-volume SD COPY is still unsupported; open files and protected media
cannot be deleted. SD replacement is not atomic: a failed replacement can
lose old contents and leave a partial file. RAM and FAT12 stage replacements;
FAT12 is not journaled and interrupted metadata writes can leak clusters.
Use updated kernel, SHELL.P65 and FAT12.P65. Existing PicoVGA SD DELETE support
is sufficient.

## Inspect files and directories

```text
STAT SD:/HELLO.P65
STAT FD0:/LONGFILENAME.P65
STAT RAM:/TEST
STAT SD:/
```

STAT prints type (F file or D directory), read-only attribute (R or -),
canonical basename, and exact 32-bit byte size in hexadecimal. Roots show
a slash. VFS operation 7 reuses the 102-byte directory record, without
opening a public descriptor. The new operation requires profile F ROM,
updated SHELL.P65 and updated FAT12.P65 for floppy metadata; no PicoVGA
firmware change is required. A provider without STAT reports VFS 0A.
FAT12 still supports only the root level.

## Rename files

```text
REN SD:/OLD.P65 SD:/NEWNAME.P65
RENAME FD0:/OLD.BIN FD0:/LONGFILENAME.BIN
REN RAM:/OLD RAM:/NEW
```

RENAME (VFS operation 9) changes metadata, not file data. Both paths must
resolve to the same volume; existing destinations, open sessions, directories
and read-only files are rejected. FAT12 supports root files only, preserves
the original FAT chain and needs free directory slots for LFN changes.
Rollback is best effort on I/O errors; neither FAT12 nor SD is journaled.
SD uses native ST_RENAME (47), with at most 128 bytes for the two stripped
paths including the separator. Update PicoVGA and Studio alongside profile F
ROM, SHELL.P65 and FAT12.P65. Previous PicoVGA firmware rejects operation 47.

### Studio uploader (original Studio)

Use **Upload file...** or **Download file...**, select a VFS path, and
select the PC file. These work over the existing internal emulator,
serial hardware or TCP connection; **Upload program...** still uses
XLOAD SERIAL for .P65 and the previous program loaders for other formats.
Check **Overwrite target file (/Y)** before uploading to explicitly replace
an existing file; the checkbox resets after each transfer.
File transfers preserve raw bytes, do not auto-run, and are limited to
64 MiB per file in Studio's host buffer. Downloads replace the local
destination atomically only after EOT, success marker and valid exact
length. A failed transfer does not replace a previously saved PC file.
Studio2 and the standalone Python uploader are unchanged.
