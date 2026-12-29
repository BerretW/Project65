# P65 Commander 0.2

`P65CMD.P65` je samostatná dvoupanelová správa souborů pro AppartusOS. Používá veřejné VFS ABI a terminálovou službu `SHELL.P65`, nikoliv přímý přístup k médiím či VGA. ROM se kvůli aplikaci nemění. Terminál Studia musí podporovat ANSI/VT100 klávesy a režim 80 × 24. Nový SHELL.P65 navíc zrcadlí oba panely na novém 80×25 PicoVGA (RP2350) a aktivní panel na starším 40×25 PicoVGA; vstup zůstává sériový.

## Sestavení a spuštění

Sestav příklady `build_p65_examples.bat`, nahraj `output/examples/p65/P65CMD.P65` a nový `SHELL.P65` na SD (poté reset). V aktuálním externím shellu spusť:

```text
XLOAD SD:/P65CMD.P65
XRUN P65CMD
```

Případně `XRUN SD:/P65CMD.P65`. Pro FD0 musí být předem nahrané moduly `FDC.P65` a `FAT12.P65`. Levý panel začíná na SD, pravý na RAMDisku.

## Ovládání

| Klávesa | Funkce |
|---|---|
| Tab, vlevo/vpravo | Změna aktivního panelu |
| Nahoru/dolů | Výběr položky |
| PgUp/PgDn, Home/End | Stránkování a pohyb v seznamu |
| Enter | Otevření adresáře nebo spuštění souboru `.P65` |
| Backspace | Nadřazený adresář |
| F1 | Nápověda |
| F2 | Změna média aktivního panelu (SD, RAM, FD0) |
| F3 | Prohlížení textu / hex (H), PgUp/PgDn, Esc |
| F4 | Textový editor (šipky vlevo/vpravo, Home/End, F2 uložit, Esc návrat) |
| F5 | Kopie souboru nebo adresářového stromu do protějšího panelu |
| F6 | Přejmenování souboru |
| F7 | Vytvoření adresáře |
| F8 / Delete | Smazání souboru nebo prázdného adresáře po potvrzení |
| F9 | Obnovení obou panelů |
| F10 / Esc | Návrat do shellu |
| F11 | Přesun vybraného souboru |
| F12 | Zapnout/vypnout zrcadlení na PicoVGA |
| Mezerník / Insert | Označení položky na aktuální stránce |

## Vlastnosti a omezení

- Každý panel nezávisle udržuje cestu, stránku a výběr. Zobrazuje 16 položek, další stránky lze procházet bez načtení celého adresáře. Pohyb uvnitř stránky překresluje pouze změněné řádky.
- Dlouhé názvy se v panelu mohou zkrátit znakem `~`, operace však používají plnou cestu. Nový název při F6/F7 má limit 16 znaků. Podporované znaky a adresáře závisejí na VFS poskytovateli. RAMDisk a FAT12 mají v současnosti jen kořenový adresář.
- Různá média: bloky 512 B, průběžný čítač přenesených bajtů v hex. Stejné médium: alokace dalších 16KiB bank z volné EXRAM, dokud není celý zdroj ve stagingu; následně se zdroj zavře a zapisuje cíl. Nedostatek volné EXRAM odmítne kopii před otevřením cíle. Banky jsou uvolněny po dokončení i po chybě.
- Přepis vyžaduje samostatné potvrzení. VFS zápis není atomický: chyba či reset může zanechat nový nebo přepsaný soubor neúplný. Při přesunu mezi médii se zdroj maže až po úspěšném zavření cíle; stejný svazek používá RENAME bez přepisu.
- Označení platí pouze pro aktuální 16položkovou stránku. F5/F8/F11 postupně zpracují označené položky s potvrzením každé; zrušení nebo chyba přeruší dávku. F6 zůstává jednotlivé přejmenování.
- Rekurzivní kopie vytváří nový strom adresářů (nejvýše 8 úrovní), odmítne existující cílový adresář i kopii do sebe. Při selhání mohou zůstat částečné výsledky. Přesun adresářového stromu, přejmenování adresářů a rekurzivní mazání nejsou podporovány.
- F3 čte soubor po 256 B a používá SEEK pro listování; H přepíná text/hex. F4 načte celý textový soubor do 8 KiB, zachovává původní bajty a vložený Enter používá LF. Binární data a delší soubory odmítá. F2 ukládá po potvrzení přímo do původního souboru, Esc zahodí změny po potvrzení. Editor zatím nemá vyhledávání ani undo.
- SHELL.P65 automaticky detekuje schopnost 80×25 (RP2350). Oba panely i celý náhled jsou na VGA i sériovém terminálu. Starší FW zachová 40×25: Tab přepíná aktivní panel a náhled ukazuje levou polovinu. F12 zrcadlení vypne/zapne; při ukončení se obnoví předchozí režim VGA. USB vstup není součástí tohoto rozšíření.
- Po spuštění jiného P65 programu se Commander ukončí do shellu, protože program může použít stejnou pracovní RAM.
- Modul potřebuje jednu 16KiB EXRAM banku, pracovní RAM v aplikačním rozsahu a volné banky při kopírování na stejném médiu.
