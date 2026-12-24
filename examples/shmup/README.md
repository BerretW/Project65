# Project65 standalone SHMUP demo

The demo is a single-image 65C02 game with embedded tiles and sprites.
It does not require an SD card, cartridge or RAMDisk file.

## Input assets

Place these files in this directory:

- `tilemap.bmp`: exactly 320 x 240 pixels
- `sprites.bmp`: exactly 128 x 128 pixels

Missing files are generated as template examples. A 128 x 128 sprite sheet
contains eight rows and eight columns of 16 x 16 sprites.

## Build

Install Pillow (`python -m pip install -r tools/requirements.txt`) and run
from the repository root:

```bat
build_shmup.bat
```

Outputs in `output/examples/shmup/`:

- `shmup_demo.bin`
- `shmup_demo.hex`
- `shmup_assets.inc65`

Both images start at `$1800`. The linker enforces a 17,920-byte limit
through `$5DFF`. Game variables use zero page `$80–$94`.

## Load in Studio

1. In the original Studio, select V11 and verify PicoVGA is mapped to CS15
   (the Studio default), then load the updated
   `output\firmware\APPARTUS_OS.bin`. Start the CPU and wait for `>`.
2. Save any BASIC work. In **Upload program**, enable **Run after LOAD**
   and select **one** of `shmup_demo.hex` or `shmup_demo.bin`. Do not use
   **Start $6000** or older images linked at `$0200` or `$2000`.
3. `Q` returns to the shell. `GO 1800` restarts the game while its RAM is
   intact. `DIR` lists files only; this game is not copied to the RAMDisk.

For CLI testing, boot the OS first, then load one image and use the serial
shell (`474F20313830300D` is `GO 1800` followed by CR):

```text
run 500000
load-bin 1800 output\examples\shmup\shmup_demo.bin
serial-send 474F20313830300D
run 1000000
```

Or:

```text
run 500000
load-hex output\examples\shmup\shmup_demo.hex
serial-send 474F20313830300D
run 1000000
```

The CLI is started with PicoVGA mapped to CS15:

```bat
output\studio\p65studio-cli.exe --board v11-2-1 --pico-slot 15 --interactive output\firmware\APPARTUS_OS.bin
```

The demo is controlled over the ACIA serial input:

- `A` and `D`: left/right
- `W` and `S`: up/down
- Space: fire

On PGA2350 API A4-A6, the converted tile map and tile set are uploaded to
BG0 and the 320 x 240 scroll position is changed by the game loop. On an older
PicoVGA profile, the demo keeps the sprite-only path and skips tile upload.
The converter reserves tile ID 0 for transparency and quantizes graphic colors
to the PGA2350 reset palette used by the emulator.
