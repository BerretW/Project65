# SHELL.P65

The full command shell of AppartusOS V12. The ROM only contains the recovery
monitor; see [V12_KERNEL.md](V12_KERNEL.md) for boot order and for installing
`SHELL.P65` on a blank EE0.

## Boot

The ROM offers a CPU-cycle-bounded ESC window (hold/send ESC while resetting
to stay in the monitor). Otherwise it reuses a resident module named SHELL on
soft reset, or loads `EE0:/SHELL.P65`. The image must be a valid APP named
SHELL. `EXIT` returns to the monitor. To update a resident shell: replace
`EE0:/SHELL.P65`, then use the RESET button (or EXIT and `XDEL 1`).

## Directories and startup scripts

After `CD`, relative paths and `DIR` use the selected volume. `.`, `..` and
`/` resolve within the volume. EE volumes have a root directory only;
`MKDIR`/`RMDIR` apply to providers that support directories.

At normal boot the shell runs `EE0:/AUTOEXEC.BAT` if present: up to 512
printable ASCII bytes, 63 characters per line, CR/LF. The whole script is read
and validated before commands run.

```
# Startup
XLOAD EE0:/PICOVGA.P65
XLOAD EE0:/BASIC.P65
XLIST
```

Allowed commands: XLOAD, XRUN, BASIC, CD, PWD, DIR, STAT, VER, XLIST, FREE.
Lines starting with `#` are ignored. Other commands (FORMAT, RESET, RECV,
AUTORUN, …) stop the script, as do argument and VFS errors. Manually starting
the shell does not run the file; `AUTORUN` does. This is not a sandbox.

## Commands

- `XRUN [id|name|path]` runs a resident module, or loads and runs a
  device-qualified path. The app stays resident; `XDEL id|name|ALL` unloads.
- `XINFO`, `XMAP` show modules and EXRAM bank owners. The running shell keeps
  one slot and one bank.
- `SAVE`, `RUN`, `GO`, `DUMP`, `FREE`, `IRQ`, `BASIC`, `FORMAT`, `FDCINFO`.
- Unknown commands are passed to the ROM monitor (`VER`, `LOAD`, …).

## Terminal service

The shell exports terminal interface $21 version 1; see
[TERMINAL_ABI.md](TERMINAL_ABI.md).

## Identify the installed build

`VER` prints the ROM's Git commit, target and CPU clock. `XINFO <id|name>`
shows the loaded image CRC32; `XVER SHELL` shows a module's Git commit and
CRC32.

## Exporting resident modules

`XSAVE <id|name> <path> [/Y]` writes the original image of a resident module
(header included, logical bank order), validating its CRC32 before and after.
A changed resident image reports `?P65 IMAGE CHANGED`; it cannot be recovered.

```text
XSAVE SHELL EE0:/SHELL.P65 /Y
```

## Shell ABI

See `Firmware/src/kernel_api.inc`. Fixed RAM `$1000-$17FF` is reserved for the
shell; applications start at `$1800`. Only one module can claim it, and it
must check the signature `SHLL,1` at `$FFE6` first.

- `OS_SHELL_EXEC` ($FFEB) runs an uppercase NUL-terminated command of at most
  63 bytes and restores the caller's bank. Carry indicates dispatch, not
  command success. Not nestable.
- `OS_SHELL_GETLINE` ($FFEE) reads and edits a line in a 64-byte fixed-RAM
  buffer (A/Y).
- `OS_MOD_CONTROL` ($FFF1), X = operation: LOAD_PATH (0), RUN_ID (1),
  SHELL_ENTER (2), SHELL_LEAVE (3), BANK_OWNER (4), RD_REPLY (5),
  BOOT_QUERY (6), STORAGE_QUERY (7), IRQ_CLEAR (8), HEADER (9). Unknown
  operations return carry set. Paths passed to LOAD_PATH must be in fixed RAM,
  not in the banked window.

## Binary file transfer

XMODEM-CRC, through VFS:

```text
RECV EE0:/HELLO.P65 00000057
SEND EE0:/HELLO.P65
```

RECV takes the exact eight-hex-digit byte count. Start the upload after
`FILE RECV XXXXXXXX`; padding of the last block is not written, and blocks are
ACKed only after VFS confirms the write. Existing targets need a final `/Y`.

SEND prints `FILE SEND`, waits for `C`, pads the last block with 1A and prints
`FILE SENT XXXXXXXX CCCC` (exact length and CRC16/XMODEM of the four
little-endian length bytes). Receivers must trim to that length; Studio's
**Download file...** does so, and **Upload file...** uses RECV.

## Delete, copy, inspect and rename

```text
DEL EE0:/OLD.P65
COPY EE0:/HELLO.P65 RAM:/HELLO
STAT EE0:/HELLO.P65
REN EE0:/OLD.P65 EE0:/NEW.P65
```

Only one EE file or directory can be open at a time, so copy between EE files
through `RAM:`. COPY, XSAVE and RECV are create-only unless `/Y` is given.
RENAME works within one volume and refuses existing destinations.
`DEL`, `RUN` and `SAVE` without a device use the RAMDisk or the current
directory.
