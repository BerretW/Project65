# VERA testy

`build.bat` sestaví původní vizuální test `vera_test.hex`, který zobrazí dva
řádky textu. Všechny buildy v této složce ukládají do `output/examples/vera_test/`.
Samostatný `vera_diag.asm` automaticky ověřuje VRAM a vypisuje výsledky
na sériovou linku ACIA.

## Vizuální test

`build_visual.bat` sestaví `vera_visual.hex` pro adresu `$3100`.
Nahrajte jej a spusťte jako podprogram stejně jako diagnostiku níže.
Na VGA monitoru má zůstat rámeček po celém obvodu, 16 barevných polí
(včetně černé a bílé), jednobodová šachovnice a čitelný text.
Obraz zůstává i po návratu do shellu. Test přepíše dlaždicovou mapu,
font a prvních 16 barev palety; nastaví také režim a registry vrstvy 0.
Výsledek vyžaduje vizuální kontrolu, nejde o automatický PASS/FAIL test.

## Sestavení a spuštění diagnostiky

Spusťte `build_diag.bat` (vyžaduje `ca65`, `ld65` a Python). Nahrajte
vzniklý `vera_diag.hex` na adresu `$3100` stejným způsobem jako původní
test a spusťte jej jako podprogram; po dokončení se vrací instrukcí `RTS`.
Například v AppartusOS použijte `LOAD`, poté `SAVE DIAG 3100 <velikost>`
(velikost binárního souboru jako čtyřmístné hexadecimální číslo) a `RUN DIAG`.

**Test přepíše VRAM `$00000–$1F9BF`: obraz a dosavadní data se ztratí.**
Nespouštějte jej, pokud jsou tato data potřebná. Vyhrazené adresy PSG,
palety a atributů spritů `$1F9C0–$1FFFF` nezapisuje. Registr CTRL nastaví
na nulu a po skončení ponechá adresní registry změněné.

Test nejprve ověří nezávislost portů DATA0/DATA1 a přechod přes `$0FFFF`.
Poté každý bajt běžné VRAM zapíše a přečte v šesti průchodech: `$00`,
`$FF`, `$AA`, `$55`, adresní vzor a jeho doplněk. Při první chybě zastaví
a vypíše adresu, očekávaný a skutečně přečtený bajt. `DONE ... PASS`
znamená úspěch pouze těchto testů, nikoli celé VERA.

Pro kontrolu obrazu poté znovu spusťte původní `vera_test.hex`. Výsledek
je nutné vizuálně zkontrolovat; diagnostika zatím netestuje vrstvy,
bitmapy, sprity, zvuk, SD/SPI ani všechny kroky inkrementu.
