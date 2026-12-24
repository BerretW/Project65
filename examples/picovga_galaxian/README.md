# PicoVGA Galaxian sprite/tile test

Small 65C02 visual benchmark for BigBoard 11-1-1 and PicoVGA on ISA CS15
(`$C0F0`). It writes a custom 8x8 star glyph into character code 1, places the
stars directly in VRAM, and animates up to 16 native 4-bpp transparent sprites.
The image starts with one sprite; each additional bitmap is loaded only when
you increase the count.
See the [PicoVGA protocol notes](../../hardware/picovga/PicoVGA-dokumentace.md) for packet and
tile details.

This is a visual stress test, not a frame-rate or bus-throughput measurement.
The PicoVGA write protocol has no usable acknowledgement or flow control, so
the program does not infer a maximum safe write speed.
The user confirmed stable operation with all 16 sprites at 4 MHz on real
BigBoard 11-1-1 hardware. This does not establish long-term reliability or a
maximum bus throughput.

## Build

With `ca65`, `ld65` and Python on `PATH`, run `build.bat` here. It creates
`output/examples/picovga_galaxian/galaxian.hex`, linked for `$3100`.

## Run

Start AppartusOS, open `galaxian.hex` in `tools/uploader.py`, and choose
**Nahrát a spustit**. The uploader loads it, saves it to the RAM disk, and
runs it.

- Start at `N=1`; press `+` (or `=`) to add one sprite, up to 16.
- Press `-` to hide the last sprite.
- Press `Q` to hide all sprites, restore character 1, clear the screen and
  return to AppartusOS.

The keys are read from ACIA. Increase the count one at a time and note the
first count at which artifacts appear, along with the CPU clock. Do not treat
the count as a guaranteed 60 Hz limit or as a measurement of transfer speed.
