# Project65 V12 firmware

Aktivní firmware má dvě 16 KiB ROM pro jednu banku 39SF010: minimální a
AppartusOS pro Project65 V12. Starší firmware je v
[`archive/10_2_1/Firmware_v10_2_1/`](../archive/10_2_1/Firmware_v10_2_1/).
Programátorská příručka: [developer guide](docs/GAME_DEVELOPER_GUIDE.md).

## Builds

Nainstaluj cc65 (`cc65`, `ca65`, `ld65`) a Python 3.9+ na `PATH` a spusť
z kořene repozitáře:

```bat
build_minimal.bat
build_appartus.bat
build_p65_examples.bat
```

- `output/firmware/MIN_ROM.bin` – ACIA bootloader, EWOZ monitor, Intel HEX loader.
- `output/firmware/APPARTUS_OS.bin` – jediný kernel AppartusOS, s `.map` a
  `APPARTUS_OS.build.txt` (konfigurace a volná ROM).
- `output/examples/p65/` – `SHELL.P65`, `BASIC.P65`, ovladače a aplikace.

`build_appartus.bat 2` nebo `8` postaví ROM pro jiný takt (soubor se
suffixem), `--config` jen vypíše parametry. Profily A–F a R už neexistují.

Prvních `$100` bajtů obrazu je `$FF`, protože `$C000-$C0FF` je I/O stránka.
JP10 staticky vybírá A14–A16; při všech uzemněných se používá banka 0.
Neosazuj IC10 (39SF010) a IC11 (28C256) současně.

## V12 hardware map

| Adresa | Zařízení |
|---|---|
| `$0000-$7FFF` | 32 KiB interní RAM |
| `$8000-$BFFF` | okno EXRAM (8 nebo 32 bank) |
| `$C000-$C00F` | R6551 ACIA, 19200 8N1 |
| `$C010-$C01F` | W65C22 VIA (IRQ1, SPI na PORTB) |
| `$C020-$C02F` | stavový registr IRQ |
| `$C030-$C03F` | CS3: joystick |
| `$C040-$C04F` | CS4: sedmisegmentový displej |
| `$C080-$C0FF` | okna ISA CS8–CS15; PicoVGA je na CS15 (`$C0F0-$C0FF`) |
| `$C100-$FFFF` | ROM |

VIA PORTB: PB0 MOSI, PB1 SCK, PB2–PB6 /CS0–/CS4 (EE0–EE4), PB7 MISO.

## EXRAM and P65

AppartusOS V12 EXRAM i SPI úložiště EE0 předpokládá. Popis bootu, recovery
monitoru, prvního naplnění prázdné EE0, ukládání na EE0 a změn kompatibility
je v [**docs/p65/V12_KERNEL.md**](../docs/p65/V12_KERNEL.md).

- SHELL: `HELP`, `DIR`, `CD`, `PWD`, `MKDIR`, `RMDIR`, `COPY`, `DEL`, `REN`,
  `STAT`, `SAVE`, `RUN`, `GO`, `DUMP`, `FORMAT`, `AUTORUN`, `BASIC`, `XLOAD`,
  `XRUN`, `XDEL`, `XINFO`, `XMAP`, `XSAVE`, `XVER`, `RECV`, `SEND`, `FREE`,
  `IRQ`, `FDCINFO`, `EXIT`. Viz [EXTERNAL_SHELL.md](../docs/p65/EXTERNAL_SHELL.md).
- Moduly a aplikace: [ABI](../docs/p65/P65_APPLICATION_ABI.md),
  [moduly](../docs/p65/P65_MODULE_GUIDE.md),
  [formát P65](../docs/p65/P65_FILE_FORMAT.md),
  [EXRAM API](../docs/p65/EXRAM_KERNEL_API.md),
  [sériové nahrávání](../docs/p65/P65_SERIAL_UPLOAD.md).
- [BASIC](docs/basic.md) je aplikace `BASIC.P65` včetně `AUTO` a `RENUM`.
- Soft `RESET` zachová rezidentní moduly, tlačítko RESET je smaže.
- Vlastnictví EXRAM bank je kooperativní; `POKE` a přímý přístup ho obcházejí.

### RAMDisk

RAMDisk drží soubory v bankách EXRAM (až 16 souborů, alokace podle potřeby)
a hardwarový reset jej vyprázdní. Adresář je na `$7EF0`. Kompaktuje ho
[`RDPACK.P65`](../examples/p65/README.md#rdpackp65-compact-the-ramdisk).
Trvalé soubory ukládej na `EE0:`.

### Hra větší než banka

`LOAD` přijme Intel HEX a `GO 1800` (v SHELLu) zavolá vstup na `$1800`.
Adresu kód nijak neověřuje; použij jen po úspěšném přenosu. Viz
[SHMUP demo](../examples/shmup/README.md).

## PicoVGA

PicoVGA se detekuje registrem ID (`$C0FF` = `$A4`–`$A6`); pro staré karty bez
registru sestav `picovga.asm` s `-D P65_PICOVGA_ASSUME=1`. ROM poskytuje
jump table PicoVGA a zápisové zařízení `PICO`. SD karta PicoVGA se ve V12
nepoužívá; SD služby kernelu vracejí chybu.

## AppartusOS IRQ timing

AppartusOS rezervuje VIA T1 a používá IRQ1 ve free-running režimu: jeden tick
za 10 ms (100 Hz); 8 MHz build potřebuje dvě přerušení na tick. Takt buildu
musí odpovídat skutečnému CPU/VIA. Interval byl ověřen ve Studiu, ne na
hardwaru.

`OS_TICK_READ` (`$FF6C`, `src/kernel_api.inc`) atomicky vrací 16bitový čítač:
A dolní, X horní bajt; Y a maska přerušení se zachovají. Čítač přetéká po
zhruba 655 s.

```asm
    JSR OS_TICK_READ
    STA start_tick
wait_tick:
    JSR OS_TICK_READ
    SEC
    SBC start_tick
    CMP #20              ; ~200 ms
    BCC wait_tick
```

Programy nesmí překonfigurovat T1 a musí mít povolené IRQ. Při dlouhých
kritických sekcích se ticky ztrácejí.

```powershell
python .\Firmware\tests\test_irq_tick.py --cli .\output\studio\p65studio-cli.exe --rom .\output\firmware\APPARTUS_OS.bin --mhz 4
```

Pro test na desce slouží
[`irq_tick_test`](../examples/irq_tick_test/README.md).

## Testy

Viz [testy V12](../docs/p65/V12_KERNEL.md#testy). Testy v `tests/` jsou
samostatné skripty; py65 testy nenahrazují ověření na skutečné desce.
