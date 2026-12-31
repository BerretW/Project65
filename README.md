# Project65

Project65 je domácí počítač s W65C02, sériovou konzolí, třemi ISA-8 sloty
a vlastním firmwarem AppartusOS. Aktuální deska používá schéma BigBoard 11-2-1
a PCB revize 11-2-2.

## Kde co je

| Oblast | Obsah |
|---|---|
| [Hardware](hardware/README.md) · [iBOM](IBOM.md) | Schéma, adresní mapa, manuály systémů a obvodů a dokumentace PicoVGA |
| [Firmware](Firmware/README.md) | Minimal ROM, AppartusOS, přepínače sestavení a testy |
| [Studio](emulators/studio/README.md) a [Studio2](emulators/Studio2/README.md) | Dva samostatné emulátory s debuggerem, terminálem a vlastním CLI |
| [Vývoj her a aplikací](Firmware/docs/GAME_DEVELOPER_GUIDE.md) | Aplikační ABI a postup pro běžné programy běžící v RAM |
| [BASIC](Firmware/docs/basic.md) a [P65 / EXRAM](docs/p65/README.md) | Příručka BASICu, bankované aplikace `.P65`, jejich formát a nahrávání |
| [Příklady](examples/README.md) | Zdrojové kódy pro BASIC, `.P65`, hry a periferní testy |
| [Nástroje](tools/README.md) | Uploader, packer `.P65`, převodníky a editor grafiky |
| [Archiv](archive/README.md) | Staré desky, firmware a experimenty; nepatří do aktivních buildů |

## Sestavení na Windows

Hlavní skripty spouštěj z kořene. Všechny výsledky zapisují do `output/`,
který Git ignoruje. Buildy různých projektů si výstupy navzájem nemažou.

| Skript | Potřebuje | Výsledek |
|---|---|---|
| [`build_minimal.bat`](build_minimal.bat) | cc65 | `output/firmware/MIN_ROM.bin` |
| [`build_appartus.bat`](build_appartus.bat) | cc65 | Výběr profilu A–F/R, samostatné ROM a přehled funkcí v `output/firmware/` |
| [`build_studio.bat`](build_studio.bat) | CMake, MSVC, Qt 6 | `output/studio/p65studio.exe` a `p65studio-cli.exe` |
| [`build_studio2.bat`](build_studio2.bat) | CMake, MSVC, Ninja, `VCPKG_ROOT` | `output/studio2/bin/p65studio2.exe` a `output/studio2/build/p65studio2-cli.exe` |
| [`build_p65_examples.bat`](build_p65_examples.bat) | Python, cc65 | `output/examples/p65/` |
| [`build_shmup.bat`](build_shmup.bat) | Python s Pillow, cc65 | `output/examples/shmup/` |

Pro aktuální Project65 s EXRAM zvol profil **F** (externí BASIC a shell)
příkazem `.\build_appartus.bat F`. Bez parametrů skript nabídne menu
profilů i frekvence. [Přehled variant](Firmware/README.md#builds).

Například pro standardní AppartusOS ve Studiu v PowerShellu:

```powershell
.\build_appartus.bat A
.\build_studio.bat C:\Qt\6.8.3\msvc2022_64
.\output\studio\p65studio-cli.exe --board v11-2-1 --pico-slot 15 --interactive .\output\firmware\APPARTUS_OS.bin
```

V desktopovém Studiu otevři stejnou ROM, vyber profil V11 a ověř PicoVGA na
CS15. Pro software využívající bankovanou EXRAM zapni
[profil EXRAM v AppartusOS](Firmware/README.md#exram-512-and-p65); ve Studiu
přidej `--exram`. Profil EXRAM má vlastní soubor `APPARTUS_OS_EXRAM.bin`, takže
standardní sestavení nepřepíše.
