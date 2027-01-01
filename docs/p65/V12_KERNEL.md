# AppartusOS pro Project65 V12

Jediný produkční kernel. Historické profily A–F a R, legacy SD a BASIC v ROM
byly odstraněny; starší revize zůstávají v předchozích commitech a vydáních.

## Cílový hardware

- W65C02, 4 MHz (`build_appartus.bat 2|8` postaví i jiný takt),
- EXRAM v okně `$8000-$BFFF` (8 nebo 32 bank),
- SPI NOR na VIA PORTB: PB0 MOSI, PB1 SCK, PB2 /CS0 (EE0), PB3–PB6 /CS1–4
  (EE1–EE4), PB7 MISO,
- sériová konzole 19200 8N1. PicoVGA je volitelná.

Ovladač NOR byl na skutečné desce ověřen jen s W25Q64 a jen jako rezidentní
P65 driver. **ROM V12 jako celek je ověřena pouze v emulaci (Studio, py65).**

## Co je v ROM a co na EE0

| ROM (`APPARTUS_OS.bin`, 16 KiB) | P65 aplikace na EE0 |
|---|---|
| konzole, recovery monitor | `SHELL.P65` – plnohodnotný shell |
| SPI, filesystem P65F1, VFS | `BASIC.P65` |
| správa RAM, EXRAM a RAMDisku | ovladače a knihovny (`PICOVGA`, `FDC`, `FAT12`, …) |
| P65 loader a moduly, IRQ, tick | ostatní programy |

Volné místo v ROM vypisuje `output/firmware/APPARTUS_OS.build.txt`
(v současnosti desítky bajtů – další funkce patří do P65).

## Start

1. Bez EXRAM: `?EXRAM FAULT` a monitor.
2. `ESC=ROM monitor` – krátké okno pro ruční přerušení (držet ESC při resetu).
3. SHELL z registru EXRAM (po soft resetu), jinak `EE0:/SHELL.P65`.
4. `?EE0 FAULT`: flash neodpovídá. `?NO SHELL nn`: SHELL nejde načíst,
   `nn` je `VFS_ERR_*` (`05` chybí soubor, `00` vadný obraz).
5. SHELL spustí `EE0:/AUTOEXEC.BAT`, pokud existuje.

Ve všech chybových stavech zůstává dostupný sériový monitor. Kernel nikdy
neformátuje úložiště sám.

## Recovery monitor

```
HELP  VER  RESET  LOAD
DIR [EEn:]   FORMAT [EEn:]   EEWR addr size name
XLOAD file|SERIAL   XLIST   XRUN [n]
```

`DIR`/`FORMAT` bez `EEn:` pracují s RAMDiskem.

### První naplnění prázdné EE0

Sestav aplikace (`build_p65_examples.bat`, výstup `output\examples\p65\`).

1. V monitoru: `FORMAT EE0:` a potvrď `Y`. Formát smaže všechny soubory.
2. `XLOAD SERIAL` a pošli `SHELL.P65` přes XMODEM-CRC.
3. `XRUN`.
4. V SHELLu pro každý soubor: `RECV EE0:/JMENO.P65 delka` a XMODEM. `delka`
   je přesná délka souboru jako 8 hex číslic. Nejméně `SHELL.P65`, dále
   `BASIC.P65` a potřebné ovladače.
5. Reset; SHELL se načte z EE0.

Bez XMODEM lze zapsat soubor do 17920 bajtů přes Intel HEX: `LOAD`, potom
`EEWR adresa delka JMENO` (oblast `$1800-$5DFF`). Soubory HEX připraví
`python tools/flash_provision.py vstup vystup.hex`.

## Úložiště

- Cesty `EE0:/` … `EE4:/`. EE1–EE4 jsou povolené jen řádkem `CSn=S`
  v `EE0:/SYSTEM.CFG`.
- Najednou lze mít otevřený jen jeden soubor nebo adresář na EE zařízeních
  (VFS FD `$FE`). Přejmenování mezi zařízeními se odmítá.
- Formát média popisuje [P65F1_SPI_STORAGE.md](P65F1_SPI_STORAGE.md):
  pouze kořenový adresář, omezené vyrovnávání opotřebení metadat.

## Změny kompatibility pro aplikace

Adresy veřejné jump table se nemění.

| Rozhraní | V12 |
|---|---|
| SD služby (`OS_SD_*`), `OS_BASIC_EXT` | vrací chybu (C=1) |
| moduly typu BASIC_EXT | loader je odmítne; `AUTO`/`RENUM` jsou v `BASIC.P65` |
| ROM příkazy `GO`, `FREE`, `XINFO`, `XDEL`, `IRQ`, `BASIC` | jsou v SHELLu |
| `XRUN jméno` | v SHELLu; monitor bere jen číslo slotu |
| `XBANK`, `XTEST` | odstraněny (test EXRAM: `EXRTEST.P65`) |

Nehotové: kopírování mezi EE zařízeními a `EEINFO`.

## Studio

Obě Studia emulují SPI NOR na VIA PORTB desky V11. Obraz flash je soubor
(chybějící se vytvoří prázdný, 8 MiB) a zápisy se do něj ukládají průběžně.

- GUI: **Board → Attach EE0 flash image…** (Studio si cestu pamatuje);
  Studio2: **Machine → Attach EE0 flash image…**.
- CLI Studia: `--ee0 soubor.bin`, další čipy `nor attach 1..4 soubor` /
  `nor detach n`. Studio2 CLI: `--ee0 soubor.bin`.

Je nutné zapnout i EXRAM. Emulace neřeší časování, napětí ani ochranu zápisu.

## Testy

```bat
build_appartus.bat
build_p65_examples.bat
build_studio.bat
pip install py65==1.2.0
python Firmware\tests\test_native_storage.py
python Firmware\tests\test_v12_rom.py --cli output\studio\build\bin\p65studio-cli.exe --rom output\firmware\APPARTUS_OS.bin --apps output\examples\p65
python Firmware\tests\test_v12_kernel.py --rom output\firmware\APPARTUS_OS.bin
```

`test_irq_tick.py` také potřebuje `p65studio-cli`.

## Akceptace na hardwaru (neprovedeno)

Reset s prázdnou a poškozenou flash, bez PicoVGA a bez EXRAM; recovery postup
výše; vypnutí napájení během zápisu; takty 2/4/8 MHz.
