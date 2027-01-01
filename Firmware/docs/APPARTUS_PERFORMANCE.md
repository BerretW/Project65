# AppartusOS performance experiment

> **Historical** (before V12); the benchmark scripts named here were removed.

These are the results of the first optimization, before the kernel refactor. Current
sizes and cycle counts are in [APPARTUS_REFACTOR_REPORT.md](APPARTUS_REFACTOR_REPORT.md).

Baseline commit `2fb2b42` and the candidate use the same 4 MHz settings, R6551 polling and cc65 commit `568b49d`. All results are from Studio's W65C02 model. No physical UART or board timings were measured.

## Reproducing the BASIC measurements

Run the following from the repository root in PowerShell. Use the same CLI and benchmark script for both ROMs. Keep each ROM, map and listing together because the breakpoint moves with the code.

```powershell
$env:P65_CPU_MHZ = '4'
$env:P65_ENABLE_EXRAM = '0'
.\build_appartus.bat
python Firmware/tests/benchmark_basic.py --cli output/studio-ci/Release/p65studio-cli.exe --rom output/firmware/APPARTUS_OS.bin --map output/firmware/appartus_os.map --listing output/firmware/appartus/standard/appartus_basic.lst
```

Set `P65_ENABLE_EXRAM` to `1` for the EXRAM build and use `APPARTUS_OS_EXRAM.bin`, `appartus_os_exram.map` and the listing in `appartus/exram`. Run the script against the baseline artifacts before rebuilding. Set the CLI path to the executable from your local build. Each test measures cycles from one entry into BASIC's line reader to the next, including input, prompt and IRQ processing. The serial model accepts output immediately, so printing on a real serial terminal will also depend on its baud rate.

| Standard profile, cycles | Baseline | Candidate |
|---|---:|---:|
| NEW | 114622 | 33372 |
| 100 increments of A | 560346 | 330622 |
| 100 increments of AA | 686517 | 461536 |
| Print 32767 fifty times | 420810 | 293725 |
| 50 iterations near the end of a 32-line program | 952779 | 711379 |
| Append line 330 | 25117 | 11604 |
| Replace line 300 | 27620 | 14966 |
| Delete line 330 | 12400 | 10165 |
| LIST | 118171 | 91312 |

## ROM space

The 16 KiB image and jump table at $FF00 stay fixed. The following numbers exclude the I/O page, jump table, ROMTAIL and vectors.

| Contiguous bytes free before $FF00 | Baseline | Candidate |
|---|---:|---:|
| Standard | 810 | 1053 |
| EXRAM | 297 | 545 |

BASIC saves 174 bytes in the standard build and 168 in EXRAM. Shared utilities save 69 bytes. The EXRAM loader saves an additional 11 bytes. The minimal bootloader still builds its own RAM upload and start routines. The two unused assembly exports `_divide` and `__delay2` have no in-tree callers. Check out-of-tree assembly clients before adopting this change.

## Remaining work

- Line lookup still starts at the beginning of the program. A small cache for repeated jumps would need invalidation on edits, loads, renumbering and direct writes to the program area.
- The cancellation and error paths of XMODEM still matter. Retain packet CRC16 and image CRC32 checks. For an emulator benchmark with a single 16 KiB bank, the mean ACK-to-ACK interval over 127 packets after the first packet fell from 108264 to 97593 cycles. This excludes real serial wire time.
- The existing ROM_DELAY entry at $FF27 saves and restores A without using it for the loop count. On the baseline CPU model, A values 0, 1, 16 and 255 all took 330005 cycles with carry clear and IRQ masked, measured from entry through RTS. Define units and zero semantics before changing this public entry point.
