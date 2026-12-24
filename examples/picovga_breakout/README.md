# PicoVGA Breakout

Breakout for the Project65 W65C02 and the text-mode PicoVGA terminal. The
playfield uses colored character cells; the game does not use sound.

## Build

Run `build.bat` from this directory. It creates
`output/examples/picovga_breakout/breakout.hex`, assembled for
RAM address `$3100`.

## Run

Start AppartusOS, open `breakout.hex` in `tools/uploader.py`, and choose
**Nahrát a spustit**. The uploader loads the program, saves it to the RAM disk,
and runs it.

The current AppartusOS build reads game controls from the serial connection
(19200 baud, 8N1), not from the PS/2 keyboard:

- `A` / `D` — move the paddle
- `Q` — quit back to the OS shell
- `Space` or `R` — restart after a win or game over

Frame speed depends on the selected CPU clock.
