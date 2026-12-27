# AppartusBASIC extensions (BASIC_EXT), ABI 1

EXRAM builds can add BASIC statements from resident P65 modules of type
`BASIC_EXT` (4). The ROM holds only the lookup and a few interpreter services;
the commands themselves live in module EXRAM. The official package is
[`BASICEXT.P65`](../../examples/p65/basicext.asm) with `AUTO`, `RENUM`, `VCLS`, `VCOLOR`, `VLOCATE`, `VPUT` and `VPRINT`.
Constants are in [`kernel_api.inc`](../../Firmware/src/kernel_api.inc), the ROM
host in [`appartus_basic_ext.inc`](../../Firmware/src/os/appartus_basic_ext.inc).

Without a matching extension (or without EXRAM) such a statement is simply
`?SYNTAX ERROR`. The standard ROM has no extension support.

## Install and remove

```text
XLOAD SERIAL            ; or XLOAD /BASICEXT.P65  ->  n EXT bb BASICEXT
BASIC
AUTO 100,10
RENUM
BYE
XDEL BASICEXT
```

`XLIST` shows `EXT`. `XRUN` refuses an extension. It stays resident like any
module: a soft `RESET` keeps it, the RESET button or a power cycle clears it.
Several extensions can be resident at once (8 module slots).

## Image layout

The code area of logical bank 0 starts at `$8040`:

```text
$8040  .byte 1                  ; BASIC_EXT_ABI
$8041  "AUTO",0, "RENUM",0, 0   ; keyword list, ends with an empty string
...    handler                  ; the header entry address, any place in bank 0
```

Keywords are upper-case `A`-`Z` only, at least 3 and at most 127 characters;
the whole list must fit in 255 bytes. A statement matches a keyword only as a
complete word (`AUTOX=1` is not `AUTO`). The loader rejects:

| Problem | Message |
|---|---|
| wrong ABI version, empty list, short or non-`A`-`Z` keyword | `?EXRAM/P65 ERROR` |
| keyword equal to a built-in statement or function, or to a keyword of a resident extension | `?CONFLICT` |

A rejected module is removed completely. Words that are not built-in statements
or functions (for example `THEN`, `TO`, `STEP`) are not checked; do not use
them, they never reach the extension in that position.

Pack with `--type basic_ext` (the packer sets minimum kernel ABI 3):

```powershell
python .\tools\p65pack.py --name MYEXT --type basic_ext --entry-bank 0 `
  --entry-address 0x8050 .\MYEXT.P65 .\myext.bin
```

A module may also use init, shutdown and interfaces like any other module.

## Handler

All events go to the header entry address with bank 0 mapped. It ends with
`RTS`; C=0 is success, C=1 with A = `BASIC_EXT_ERR_*` is an error:

| A | Message |
|---:|---|
| 0 | `?SYNTAX ERROR` |
| 1 | `?RANGE ERROR` |
| 2 | `?PROG FULL` |
| 3 | `?UNDEFINED LINE` |

| Event (A) | Input | Output |
|---|---|---|
| `BASIC_EXT_CMD` (0) | X = keyword index, Y = 1 in a direct line, 0 in a running program | the handler must consume its arguments through the services below |
| `BASIC_EXT_PROMPT` (1) | X = 1 if the last line entered was stored | print the prompt, A = maximum line length (at most 80) |
| `BASIC_EXT_LINE` (2) | X/Y = input buffer (NUL-terminated) | the handler may rewrite it, at most 80 characters; Y = new length |

`PROMPT` and `LINE` are only sent after the handler turned the line hook on
with `BX_HOOK`. An error from them turns the hook off. `ESC` turns it off
without calling the module; so do `NEW`, `CLEAR`, `RUN`, `LOAD` and entering
BASIC again.

Zero page `$80`-`$FF` and fixed RAM are not preserved between events. Keep
state in the module's own banks. Handlers may call the kernel and other modules
(`OS_MOD_CALL`, `OS_IFACE_CALL`); the services below refuse nested callers.
The selected EXRAM bank is restored after every event, also after an error.

## Services, `JSR OS_BASIC_EXT` (`$FFAE`)

X = function, A/Y = argument. C=0 success, C=1 refused. X is clobbered, A/Y
carry results. Only the handler that is currently running may call them.

| X | Function | Effect |
|---:|---|---|
| 0 | `BX_PEEK` | A = next non-blank character of the statement (0 at the end, `:` before the next statement) |
| 1 | `BX_SKIP` | step over that character, A = next non-blank |
| 2 | `BX_NUMBER` | parse a decimal, `$`hex or `0b` literal → A/Y; C=1 if there is none |
| 3 | `BX_EXPR` | evaluate a numeric expression → A/Y |
| 4 | `BX_HOOK` | A = 1: line hook on for this module, 0: off |
| 5 | `BX_EDIT` | direct line only: A/Y = free program bytes; the direct line ends after this statement |
| 6 | `BX_STORE` | direct line only: store the line `"number text"` at A/Y like a typed line (text up to 251 characters, `"number"` alone deletes) |
| 7 | `BX_PRINT` | execute the existing PRINT parser using the PicoVGA text console; output routing is restored on completion or error |

An error inside `BX_EXPR` (for example `?DIV/0`) reports the message and does
not return to the handler. Do not rely on code after `BX_EXPR` for cleanup.

The program starts at `BASIC_PROGRAM` (`$2000`) as lines
`number.lo, number.hi, text, 0`, ending with a line number 0. Text has no
leading blanks. Read it directly; change it only after `BX_EDIT`, and change
text only with `BX_STORE` (a same-number store replaces the line in place).

## BASICEXT.P65

| Command | Behaviour |
|---|---|
| `AUTO [start[,step]]` | direct line only; default `10,10`; prompts with the next number, an empty line deletes it, `ESC` ends. A rejected line (`?LINE TOO LONG`, `?PROG FULL`) keeps the same number; passing 65535 reports `?RANGE ERROR` and ends. Bad arguments are `?SYNTAX ERROR` |
| `RENUM [start[,step[,old]]]` | direct line only; default `10,10,1`; renumbers lines from `old`, updates `GOTO`, `GOSUB` and `IF … THEN n` references, keeps strings, `REM` and `DATA`. Bad arguments, overlapping numbers or numbers above 65535 are `?RANGE ERROR`; if the result would not fit it is `?PROG FULL`. A failed `RENUM` changes nothing |

Limitations: `IF condition 100` (without `THEN`) is not renumbered, references
to missing lines stay as written, and `AUTO` lines are at most 74 characters.

### Optional PicoVGA text graphics

Load `PICOVGA.P65` in addition to `BASICEXT.P65` on a machine with a
PicoVGA card. AUTO and RENUM work without the driver. Video commands are
available in direct mode and stored programs; numeric arguments are expressions.

| Command | Effect |
|---|---|
| `VCLS` | clear the PicoVGA screen |
| `VCOLOR fg[,bg]` | foreground/background 0–7; omitted background is preserved |
| `VLOCATE column,row` | cursor, 0–39 and 0–24 |
| `VPUT column,row,char` | position cursor and write byte 0–255 |
| `VPRINT items` | standard BASIC PRINT syntax, but output goes to PicoVGA |

The provider exports interface `$20` v1, with X selecting the operation and
A/Y carrying values (see `kernel_api.inc`). It is discovered on each call,
so unloading it cannot leave a stale pointer in BASICEXT. Missing providers
or hardware report `?SYNTAX ERROR` with the current BASIC extension ABI.
Normal serial PRINT and AUTO/RENUM remain available. The ROM keeps the
existing console and SD bootstrap routines. VPRINT requires the updated ROM
(BX_PRINT) and driver (VGA_PRESENT); update all three together.

## Writing your own extension

Start from [`basicext.asm`](../../examples/p65/basicext.asm) and
[`build_examples.py`](../../examples/p65/build_examples.py). Link bank 0 with
[`p65_bank0.cfg`](../../Firmware/config/p65_bank0.cfg), keep the ABI byte and
keyword list at `$8040`, and pass the handler address as the entry address.
[`test_basic_ext.py`](../../Firmware/tests/test_basic_ext.py) has a small
second package with expressions, errors and a line hook. Modules are native
code; load only code you trust.
