# SHELL.P65 terminal ABI, version 1

SHELL.P65 remains an APP, with a public interface export `$21` version 1.
Applications may declare this interface as a P65 requirement, or discover
it at runtime via OS_IFACE_FIND. No ROM changes or hardcoded shell entry
addresses are needed. The existing OS_IFACE_CALL switches banks and restores
the caller's bank, registers and flags according to the gateway rules.
Applications not using the terminal interface continue working without SHELL.

```asm
    .include "kernel_api.inc"
    LDA #9                  ; column, zero-based
    LDY #4                  ; row, zero-based
    LDX #TERM_GOTOXY
    JSR OS_IFACE_CALL
    .byte IFACE_TERMINAL, TERM_VERSION
    BCS failed
```

All calls use X as operation and A/Y as arguments. C=0 succeeds; C=1 returns
A=TERM_ERR_INVALID (1), TERM_ERR_SEQUENCE (2), or a module gateway error
(MOD_ERR_*, e.g. F3 if provider missing). A, X, Y, OS_ZP_OSPTR and flags
are volatile except for documented outputs and gateway interrupt semantics.
No use from interrupts. The library stores no mutable state in the loaded
P65 image; it does not allocate EXRAM. The optional VGA mirror uses private shell BSS.

| X | Name | Parameters / result |
|---|---|---|
| 0 | TERM_INIT | Begin screen session; A=80, Y=24 default size |
| 1 | TERM_CLEAR | Erase screen and home |
| 2 | TERM_GOTOXY | A=column 0..79, Y=row 0..23 |
| 3 | TERM_COLOR | A=foreground, Y=background (ANSI color numbers 0..7) |
| 4 | TERM_ATTR | A=0 reset, 1 bold, 7 inverse, 22 normal intensity, 27 inverse off |
| 5 | TERM_CURSOR | A=0 hide, 1 show |
| 6 | TERM_PUTS | A/Y=pointer, printable ASCII NUL-terminated in shared app RAM $1800-$7DFF; at most 255 characters |
| 7 | TERM_GETKEY | Blocking; returns A=ASCII or key code, Y=0 |
| 8 | TERM_GETSIZE | A=80, Y=24 (contract/default, not a physical terminal probe) |
| 9 | TERM_SCROLL | A=lines 1..24, Y=0 up, 1 down |
| 10 | TERM_RESET | Reset attributes, show cursor, end screen session |
| 11 | TERM_PUTC | A=raw byte (including control characters) |
| 12 | TERM_ERASE_LINE | Erase entire line without moving cursor |
| 13 | TERM_VGA_VIEW (optional) | A=0 disable, 1 mirror left half, 2 mirror right half (both mirror full width on native 80-column hardware); C=1 when unavailable |

TERM_PUTS validates the complete string before emitting characters. Since
the calling application's bank is not mapped during OS_IFACE_CALL, copy
strings from the caller's bank into shared application RAM, or emit one
character at a time. Never pass a banked pointer to TERM_PUTS. Use TERM_PUTC
for explicit CR/LF or control characters. ASCII only for TERM_PUTS prevents
filenames or other untrusted text from inserting escape sequences.

Serial ACIA remains the primary backend, independent of graphics hardware.
TERM_INIT/RESET use DEC alternate-screen extension (?1049h/l), accepted by
modern ANSI terminals (older terminals may ignore it). Colors, cursor
visibility and S/T scrolling use common ANSI extensions to original VT100.
A classic terminal with 80x24 geometry remains suitable for basic text,
cursor motion and inverse rendition; color, cursor visibility, alternate
screen or scroll extensions may be unavailable. No terminal response is
required.

TERM_GETKEY normalizes LF to CR and serial DEL to backspace. CSI/SS3
arrows return $80..$83 (up/down/right/left), Home/End $84/$85,
Insert/Delete $86/$87, PageUp/PageDown $88/$89, and F1..F12 $90..$9B.
ESC alone returns $1B after a bounded inter-byte wait (~40 ms at 4 MHz,
dependent on CPU clock). CSI 1~ / 7~ and 4~ / 8~ are Home and End; common
numeric tilde and SS3 F1..F4 sequences are supported. Unknown or modified
escape sequences return TERM_ERR_SEQUENCE; incomplete sequences time out.
NUL is not a terminal key. Input is byte-oriented ASCII, not UTF-8;
modified keys and terminal negotiation are outside v1.

Project65 Studio (original) and Studio2 support the service's 80x24 alternate screen (colors, inverse,
cursor, erase, scroll), keeping the serial transcript separate. Their local
"Return to serial transcript" buttons recovers the normal view if an
application crashes before TERM_RESET. This does not abort code on the
target computer. Their function and navigation keys send ANSI input sequences.
The PicoVGA text bus uses the existing native register protocol; no raw ANSI bytes are sent there. Optional TERM_VGA_VIEW mirrors positioned printable ASCII and colors. Shell probes the A6 response bank 12 capability ($C8), then enables CONTROL bit 3 for native 80×25 text. On old cards the 40×25 fallback shows the selected half in rows 1–19; title/footer use the left half. TERM_CLEAR/ERASE_LINE are mirrored. Serial remains 80×24 and is the only input. Advanced SGR, scrolling and visible cursor are serial-only in this initial mirror. TERM_INIT defaults to serial-only; TERM_RESET disables the mirror, clears VGA and restores the previous video mode. Older SHELL modules reject op 13 and applications can fall back to serial. No Pico firmware or ROM changes are necessary for the 40-column mirror.

## Hardware test

Build examples, install the new SHELL.P65 and TERMTEST.P65. Replace the
resident shell by exiting/unloading/reloading as described in
EXTERNAL_SHELL.md. The ROM from the directory/AUTOEXEC branch is sufficient.

```
XLOAD SD:/TERMTEST.P65
XRUN TERMTEST
```

The test shows styled text, prints decoded key values and exits on ESC.
The prompt and normal serial transcript return. Do not start a binary
serial upload while a fullscreen application owns terminal input.
