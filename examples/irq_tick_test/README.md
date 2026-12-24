# AppartusOS IRQ tick test

This 65C02 program runs under **AppartusOS 1.7 IRQ or later** on BigBoard 11-1-1.
It reads `OS_TICK_READ` and prints a line to the serial console every 100
ticks (nominally one second):

```text
IRQ TICK TEST: 100 TICKS/SECOND. Q=QUIT
SEC=0001 TICK=$0123
SEC=0002 TICK=$0187
```

`SEC` is a decimal elapsed-second counter, wrapping at 10000. `TICK` is the
absolute 16-bit system tick in hexadecimal, wrapping at `$FFFF`; the initial
value depends on when the program starts. Consecutive readings normally
increase by about `$0064`, modulo 65536. Use a stopwatch to compare the
printed seconds with real time. If the count stops, check that the board is
running AppartusOS 1.7 IRQ or later and that the ROM was built for the actual CPU
clock. This is a functional timing test, not a precision measurement.

## Run

Connect the serial console at 19200 baud, 8N1. In `tools/uploader.py`, open
`tick_test.hex` and choose **Nahrát a spustit**. The uploader loads the program
at `$3100`, saves it to the RAMDisk and runs it. Type **Q** and press **Enter** in the uploader's terminal to return
to the shell. The program does not use or clear PicoVGA.

Alternatively, upload the HEX using the shell `LOAD` command, then use
`SAVE TICK 3100 00E5` and `RUN TICK`. The size `$00E5` applies to the
provided HEX; recalculate it if the program changes. The program must be
entered as a subroutine so its final `RTS` returns to the shell.

## Build

With `ca65`, `ld65` and Python on `PATH`, run `build.bat` from this directory.
It creates `tick_test.bin` and `tick_test.hex` for `$3100` in
`output/examples/irq_tick_test/`.
