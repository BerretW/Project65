# External shell (first-stage opt-in profile)

The external-shell kernel is a separate 16 KiB ROM build. Existing profiles
including the external BASIC kernel remain available unchanged. It boots
without an external card, SD filesystem or shell image; only the additional
commands require the external shell.

## Build and installation (Windows PowerShell)

From the repository root with cc65 on PATH:

```powershell
$env:P65_EXTERNAL_BASIC = '1'
$env:P65_EXTERNAL_SHELL = '1'
.\build_appartus.bat C
.\build_p65_examples.bat
```

Program `output/firmware/APPARTUS_OS_EXRAM_EXTERNAL_SHELL.bin` into ROM.
Copy `output/examples/p65/SHELL.P65` to `SD:/SYSTEM/SHELL.P65` (preferred)
or `SD:/SHELL.P65` (root fallback). BASIC, FDC and FAT12 are still ordinary
separately loaded modules; there is not yet a configuration-file autoloader.

To build the previous external BASIC kernel, unset the extra flag:
`Remove-Item Env:P65_EXTERNAL_SHELL`, then build profile C again.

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
supports memory and module diagnostics and loading via serial or native media.
The optional profile's monitor only supports the legacy RAM directory and
SDDIR; use SHELL.P65 for VFS COPY/DIR and integrated floppy FORMAT/FDCINFO.
The standalone FDCINFO.P65 application remains usable from the monitor.

## What moved

- Normal HELP and shell command dispatch for COPY, VFS DIR, floppy FORMAT
  and FDCINFO live in SHELL.P65. Existing VFS COPY/DIR and floppy command
  logic is shared source, not a second implementation.
- XRUN accepts both existing IDs/names and a device-qualified path:
  `XRUN SD:/HELLO.P65`, `XRUN FD0:/LONGFILENAME.P65`,
  `XRUN RAM:/HELLO`. It loads then runs by the returned ID. A failed
  load does not run the previous app. A successful app stays resident
  as before; use XDEL to unload it. If an APP cannot start, unload is tried.
- Remaining commands are dispatched by the ROM compatibility bridge. This is
  deliberately a first stage, not a full removal of the ROM shell. History is
  still handled by the kernel's line editor.
- A running shell uses one module slot and one 16 KiB EXRAM bank.
  It cannot be unloaded while active; XDEL ALL removes the other modules.
  EXIT permits unloading it. XBANK is monitor-only while a shell is running
  (keeping another bank selected would unmap the shell's instructions).
- The old driver and application ABI addresses are unchanged; only the new
  profile advertises the optional signature `SHLL,1` at $FFE6.

## Shell ABI

See `Firmware/src/kernel_api.inc`. The external profile reserves the
fixed-RAM range $1000-$11FF for the shell. Applications have their existing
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
  LOAD_PATH (0), RUN_ID (1), SHELL_ENTER (2), SHELL_LEAVE (3).
  LOAD_PATH takes A/Y fixed-RAM VFS path and returns module ID in A or carry
  set; Y identifies a VFS error, X an outstanding descriptor if cleanup
  failed. RUN_ID takes A=module ID. It uses the existing bank-safe foreground
  call gate. ENTER/LEAVE claim/release workspace for the current module.
  Unknown operations return carry set. The shell claim is cleared on RESET
  or when its XRUN call returns.

The external shell cannot make a faulty or deliberately non-returning
application safe. Hardware verification is still required. AUTOEXEC,
XSAVE and migration of the remaining ROM commands are subsequent work.
