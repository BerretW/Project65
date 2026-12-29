# P65 Commander 0.1

`P65CMD.P65` je samostatná dvoupanelová správa souborů pro AppartusOS. Používá veřejné VFS ABI a terminálovou službu `SHELL.P65`, nikoliv přímý přístup k médiím či VGA. ROM se kvůli aplikaci nemění. Terminál Studia musí podporovat ANSI/VT100 klávesy a režim 80 × 24.

## Sestavení a spuštění

Sestav příklady `build_p65_examples.bat`, nahraj `output/examples/p65/P65CMD.P65` na SD a v aktuálním externím shellu spusť:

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
| F5 | Kopie vybraného souboru do adresáře protějšího panelu |
| F6 | Přejmenování souboru |
| F7 | Vytvoření adresáře |
| F8 / Delete | Smazání souboru nebo prázdného adresáře po potvrzení |
| F9 | Obnovení obou panelů |
| F10 / Esc | Návrat do shellu |

## Vlastnosti a omezení

- Každý panel nezávisle udržuje cestu, stránku a výběr. Zobrazuje 16 položek, další stránky lze procházet bez načtení celého adresáře. Pohyb uvnitř stránky překresluje pouze změněné řádky.
- Dlouhé názvy se v panelu mohou zkrátit znakem `~`, operace však používají plnou cestu. Nový název při F6/F7 má limit 16 znaků. Podporované znaky a adresáře závisejí na VFS poskytovateli. RAMDisk a FAT12 mají v současnosti jen kořenový adresář.
- Kopírování mezi médii používá bloky 512 B. Kopie v rámci téhož média má v této verzi limit 12 KiB, protože např. SD poskytovatel nepodporuje dvě současné session. Větší soubor se odmítne před vytvořením cíle. Přepis existujícího cíle je zakázán; při chybě zápisu může zůstat nový neúplný soubor a aplikace na to upozorní.
- Rekurzivní kopírování, přejmenování adresářů a výběr více souborů zatím nejsou podporovány.
- Po spuštění jiného P65 programu se Commander ukončí do shellu, protože program může použít stejnou pracovní RAM.
- Modul potřebuje jednu 16KiB EXRAM banku a pracovní RAM v aplikačním rozsahu; také využívá 12KiB buffer pro kopie na stejném médiu.
