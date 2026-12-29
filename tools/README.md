# Nástroje

Python závislosti pro grafické nástroje a sériový uploader:

```powershell
python -m pip install -r tools/requirements.txt
```

| Nástroj | Účel |
|---|---|
| [`uploader.py`](uploader.py) | Samostatný tkinter uploader a terminál pro COM (19200 Bd, 8N1) nebo TCP bridge (výchozí `127.0.0.1:6551`) |
| [`p65pack.py`](p65pack.py) | Vytvoření a kontrola `.P65` nebo export `$FF`-doplněného obrazu pro programátor; viz [formát P65](../docs/p65/P65_FILE_FORMAT.md) |
| [`rom_report.py`](rom_report.py) | Obsazení ROM a RAM, kontrola volného místa jednoho sestavení nebo porovnání dvou; automaticky používáno v build_appartus.bat |
| [`bin2ihex.py`](bin2ihex.py), [`ihex_gen.py`](ihex_gen.py) | Převod binárních programů do Intel HEX |
| [P65 Asset Editor](asset-editor/README.md), [`convert_shmup_assets.py`](convert_shmup_assets.py) | Tvorba spritů a dlaždic a konverze assetů pro SHMUP |

## Samostatný uploader

Spusť `python tools/uploader.py`. Obě Studia mají také vlastní terminál
a uploader, se samostatně popsanými režimy.

- **BASIC:** Nejdřív spusť `BASIC`. Zdroj musí obsahovat očíslované tisknutelné
  ASCII řádky s nejvýše 80 znaky. Uploader čeká na echo a prompt; nemaže
  původní program, neukládá jej ani nespouští. Podle potřeby použij `NEW`
  před nahráním a `LIST` nebo `RUN` po něm.
- **Intel HEX a spuštění:** Nech shell AppartusOS na promptu `>`. Tlačítko
  **Nahrát a spustit** použije `LOAD`, zkontroluje `iHEX OK.` a souvislý
  program v `$0200–$5FFF` uloží na RAMDisk a spustí. Rozptýlené nebo jinak
  adresované záznamy se uloží do RAM, ale nespustí automaticky.
- **Minimal bootloader:** `w` nahraje přesně 8192 bajtů do `$6000–$7FFF`,
  `h` načte Intel HEX do interní RAM, `s` spustí `$6000`, `m` otevře WozMon
  a `Ctrl+R` restartuje bootloader.
