# Projekt65 Emulator & Debug Studio

## 1. Hlavní zadání
Vytvoř plnohodnotnou nativní desktopovou aplikaci pro emulaci, vývoj, ladění a diagnostiku počítačů rodiny Projekt65.

Výsledkem nesmí být pouze jednoduchý emulátor procesoru. Aplikace musí představovat kompletní virtuální vývojovou a diagnostickou stanici umožňující sledování vnitřních stavů počítače, ladění programů, diagnostiku periferií a simulaci hardwarových konfigurací.

Přiložený obrázek použij jako vizuální referenci uživatelského rozhraní. Technické údaje a instrukce z obrázku jsou pouze ilustrativní a nepředstavují specifikaci procesoru.

Pracovní název aplikace:

**Projekt65 Emulator & Debug Studio**

## 2. Technologie

- C++20 nebo novější.
- Qt 6 Widgets.
- CMake.
- Nativní desktopová aplikace.
- Primární platforma Windows 10/11 x64.
- Sekundární platforma Linux.
- JSON pro konfiguraci hardwaru.
- Automatizované unit a integration testy.
- GitHub Actions pro CI.
- Žádné cloudové služby.
- Žádná povinná registrace.
- Žádná závislost na webovém prohlížeči.
- Aplikace musí fungovat kompletně offline.
Emulační jádro musí být samostatná knihovna bez závislosti na Qt.

## 3. Analýza existujícího hardwaru
Před zahájením implementace důkladně prozkoumej dostupné repozitáře, dokumentaci, firmware, schémata a zdrojové kódy Projekt65 a PicoVGA.

Zjisti zejména:

- Používané procesory.
- Adresní mapu.
- Způsob dekódování adres.
- Organizaci RAM a ROM.
- Bankování paměti.
- Mapování periferií.
- Zapojení přerušení.
- Implementaci sériového rozhraní.
- Komunikační protokol PicoVGA.
- Registry PicoVGA.
- Grafické režimy.
- Způsob komunikace s klávesnicí.
- Konfigurace jednotlivých revizí počítače.
Pokud některá informace není dostupná, nevymýšlej ji. Zdokumentuj chybějící údaje a vytvoř konfigurovatelnou implementaci.

Autoritativním zdrojem hardwarových specifikací jsou existující projekty, nikoliv ilustrační obrázek.

## 4. Architektura aplikace
Rozděl projekt na samostatné moduly:

- EmulatorCore
- CPU
- SystemBus
- Memory
- MMU
- Devices
- InterruptController
- Video
- Audio
- Input
- Debugger
- Disassembler
- TraceRecorder
- SnapshotManager
- ProgramLoader
- HardwareProfiles
- VirtualExpansionBus
- TestFramework
- DesktopUI
- CommandLine
GUI nesmí přímo implementovat logiku emulovaných zařízení.

Emulační jádro musí být použitelné bez grafického rozhraní.

Emulace a GUI musí běžet odděleně tak, aby vysoká rychlost emulace nebo velké množství diagnostických dat nezpůsobovalo zamrzání aplikace.

Zajisti bezpečnou synchronizaci stavů mezi emulačním vláknem a GUI.

## 5. Emulace procesorů
Implementuj architekturu umožňující výběr procesoru:

- MOS 6502
- WDC W65C02S
- WDC W65C816S
Prioritou jsou W65C02S a W65C816S.

Podporuj:

- Kompletní oficiální instrukční sadu.
- Všechny adresovací režimy.
- Přesné časování instrukcí.
- Překročení hranic stránek.
- Decimal mode.
- IRQ.
- NMI.
- RESET.
- WAI a STP tam, kde jsou podporovány.
- Emulation a Native mode u 65C816.
- 8bitové a 16bitové režimy registrů.
- 24bitový adresní prostor 65C816.
- Správnou funkci zásobníku.
- Bankové registry.
- Chování relevantních řídicích signálů.
Navrhni emulaci s přesností na sběrnicové cykly. Pokud první implementace pracuje pouze s přesností na instrukce, nesmí být označována jako cycle-accurate.

Správnost CPU ověř standardizovanými testy instrukcí a známými testovacími sadami pro rodinu 6502.

## 6. Hardwarové profily
Aplikace musí umožňovat vytvoření libovolného množství hardwarových konfigurací.

Předpokládané profily:

- Projekt65 – Classic
- Projekt65 – jednotlivé PCB revize
- Projekt65 – rozšířená RAM
- Projekt65 – MMU
- Projekt65 GX – 65C816
- Vlastní uživatelská konfigurace
Každý profil definuje:

- Typ CPU.
- Frekvenci CPU.
- Fyzickou kapacitu RAM.
- Kapacitu ROM.
- Adresní mapu.
- Paměťová okna.
- Bankování.
- Adresy periferií.
- Počet rozšiřujících slotů.
- Osazené rozšiřující karty.
- Konfiguraci přerušení.
- Video hardware.
- Sériová rozhraní.
- Výchozí ROM image.
Vytvoř grafický editor hardwarových profilů.

Uživatel musí být schopen sestavit virtuální počítač bez úpravy zdrojového kódu emulátoru.

Kontroluj konflikty adresních rozsahů a neplatné konfigurace.

## 7. Hlavní uživatelské rozhraní
Vizuálně se inspiruj přiloženým návrhem.

Použij profesionální tmavé rozhraní vhodné pro dlouhodobou práci.

Požadavky:

- Dokovatelné panely.
- Přesouvání panelů.
- Změna velikosti.
- Seskupování do záložek.
- Odpojení panelů do samostatných oken.
- Ukládání pracovního rozložení.
- Několik přednastavených pracovních ploch.
- Světlé a tmavé téma.
- Monospace font pro technická data.
- Zvýrazňování změněných hodnot.
- Kontextové nabídky.
- Nastavitelné klávesové zkratky.
- České a anglické rozhraní.
Přednastavené pracovní plochy:

1. CPU Debugging
2. Memory Debugging
3. Hardware Diagnostics
4. Graphics Development
5. Firmware Development
6. Performance Analysis
Video výstup nesmí být pevnou součástí hlavního debuggeru.

## 8. Ovládání emulace
Hlavní toolbar musí obsahovat:

- Power On
- Power Off
- Run
- Pause
- Stop
- Soft Reset
- Hard Reset
- Cold Boot
- Step Cycle
- Step Instruction
- Step Into
- Step Over
- Step Out
- Run to Cursor
- Run Until Address
- Run Until Interrupt
- Reverse Step
- Reverse Continue
Funkce zpětného krokování musí být dostupné po implementaci systému Time Travel Debugging.

Umožni nastavení rychlosti:

- 0,1×
- 0,25×
- 0,5×
- 1×
- 2×
- 4×
- 10×
- Unlimited
Podporuj vlastní frekvenci CPU.

Při přesném časování musí změna rychlosti emulace měnit rychlost běhu vůči reálnému času, nikoliv logické chování jednotlivých zařízení.

## 9. CPU Inspector
Samostatný panel zobrazující aktuální stav procesoru.

Pro 6502 a 65C02:

- A
- X
- Y
- PC
- SP
- P
- N, V, D, I, Z, C a příslušné stavové bity.
Pro 65C816 navíc:

- 16bitové A, X a Y.
- Direct Page Register.
- Data Bank Register.
- Program Bank Register.
- 16bitový Stack Pointer.
- Emulation flag.
- M a X flag.
- Efektivní 24bitová adresa instrukce.
Funkce:

- Ruční editace registrů.
- Zobrazení HEX, DEC a BIN.
- Zvýraznění změn.
- Zobrazení předchozí hodnoty.
- Vynulování registrů.
- Nastavení jednotlivých příznaků.
- Počet provedených cyklů.
- Počet instrukcí.
- Efektivní frekvence.
- Aktuální režim CPU.
- Stav řídicích signálů.
Zobrazuj pouze registry relevantní pro vybraný procesor.

## 10. Disassembler a Source Debugger
Implementuj plnohodnotný interaktivní disassembler.

Zobrazované sloupce:

- Breakpoint
- Banka
- Adresa
- Strojový kód
- Mnemonika
- Operand
- Efektivní adresa
- Počet cyklů
- Symbol
- Komentář
- Počet provedení instrukce
Funkce:

- Automatické sledování PC.
- Navigace na libovolnou adresu.
- Barevné zvýraznění instrukcí.
- Označení skoků.
- Navigace na cíle skoků.
- Zobrazení call stacku.
- Historie vykonaných instrukcí.
- Ruční patchování instrukcí.
- Export disassemblovaného kódu.
- Import symbolů.
- Pojmenování adres.
- Uživatelské komentáře.
- Zobrazení zdrojového assembleru.
- Propojení instrukcí se zdrojovým souborem.
Podporuj import symbolů a mapovacích souborů z běžných nástrojů, například ca65/cc65, ACME a 64tass.

Disassembler 65C816 musí správně pracovat s proměnlivou šířkou operandů podle příznaků M a X. Pokud jejich stav nelze určit, musí tuto skutečnost označit.

## 11. Memory Inspector
Implementuj pokročilý hexadecimální editor paměti.

Základní vlastnosti:

- HEX editor.
- ASCII náhled.
- Navigace na adresu.
- Volba paměťové banky.
- Více současně otevřených paměťových panelů.
- Editace jednotlivých bajtů.
- Editace bloků paměti.
- 8bitové, 16bitové, 24bitové a 32bitové interpretace.
- Signed a unsigned hodnoty.
- Little-endian a big-endian.
- Vyhledávání HEX sekvencí.
- Vyhledávání ASCII řetězců.
- Vyhledávání číselných hodnot.
- Vyplnění oblasti konstantou.
- Vyplnění testovacím vzorem.
- Kopírování a přesouvání bloků.
- Bookmarky.
- Symbolické adresy.
- Zvýraznění změněných bajtů.
- Zvýraznění čtených a zapisovaných oblastí.
Podporuj různé pohledy na paměť:

- Logický adresní prostor CPU.
- Fyzická RAM.
- ROM.
- EEPROM.
- Bankovaná RAM.
- VRAM.
- Paměť rozšiřujících karet.
- Registry periferií.
Rozlišuj mezi skutečným přístupem přes sběrnici a neinvazivním debuggerovým přístupem.

Pouhé zobrazení registrů periferií v debuggeru nesmí měnit stav emulovaného zařízení.

## 12. Memory Map a MMU Inspector
Vytvoř grafickou mapu celého adresního prostoru.

Barevně odliš:

- RAM
- ROM
- EEPROM
- I/O
- Bankovaná paměť
- VRAM
- Nemapované oblasti
- Chráněné oblasti
- Rozšiřující zařízení
U 65C816 umožni procházení všech dostupných bank.

MMU Inspector musí zobrazovat:

- Aktivní banku.
- Obsah MMU registrů.
- Počet dostupných bank.
- Fyzické mapování.
- Logické mapování.
- Historii přepínání bank.
- Přístupy do jednotlivých bank.
Umožni ruční přepínání bank pro diagnostické účely.

Zobrazuj heatmapu využití paměti a konflikty adresního dekódování.

## 13. Breakpoint Manager
Podporuj následující typy breakpointů:

- Execution
- Memory Read
- Memory Write
- Memory Access
- Address Range
- Register Changed
- Register Value
- I/O Read
- I/O Write
- IRQ
- NMI
- Bank Switch
- CPU State
- Cycle Count
- Instruction Count
- Invalid Opcode
- Unmapped Memory Access
- Peripheral Event
Podmíněné breakpointy musí podporovat výrazy, například:

- `A == $42`
- `PC == $C000`
- `mem[$2000] == $FF`
- `bank == 3`
- `X == 0 && Z == 1`
Podporuj počítadlo zásahů, jednorázové breakpointy, skupiny breakpointů a logovací breakpointy, které nezastaví emulaci.

Breakpointy musí být součástí uloženého debuggerového projektu.

## 14. Watch Inspector
Umožni sledovat libovolné hodnoty:

- Registry CPU.
- Registry periferií.
- Paměťové adresy.
- Symbolické proměnné.
- Výrazy.
- MMU registry.
- Počítadla.
- Ukazatele.
- Datové struktury.
- Pole a řetězce.
Podporuj vlastní formáty zobrazení a graf historie sledovaných hodnot.

Umožni nastavit automatické zastavení při změně sledované hodnoty.

## 15. Stack Inspector
Implementuj samostatný debugger zásobníku.

Zobrazuj:

- Aktuální SP.
- Obsah zásobníku.
- Návratové adresy.
- Historii PUSH a POP.
- Odhad call stacku.
- Vnoření podprogramů.
- Vnoření přerušení.
- Maximální dosaženou hloubku.
- Potenciální přetečení zásobníku.
Pokud nelze návratovou adresu jednoznačně rekonstruovat, označ ji jako odhad.

## 16. Virtuální logický analyzátor
Vytvoř samostatný panel inspirovaný profesionálními logickými analyzátory.

Zobrazuj průběhy:

- PHI2
- R/W
- RESET
- IRQ
- NMI
- RDY
- BE
- SYNC, pokud je dostupný.
- VPA a VDA u 65C816.
- Adresní sběrnice.
- Datové sběrnice.
- MEMR
- MEMW
- RAM_CS
- ROM_CS
- I/O_CS
- Chip select jednotlivých zařízení.
- Uživatelské signály virtuálních periferií.
Funkce:

- Zoom.
- Posouvání časové osy.
- Časové kurzory.
- Měření délky pulzu.
- Měření frekvence.
- Dekódování adresní sběrnice.
- Dekódování datové sběrnice.
- Zobrazení instrukcí nad časovou osou.
- Trigger.
- Pre-trigger a post-trigger.
- Jednorázový a kontinuální záznam.
- Export CSV.
- Export VCD pro GTKWave.
Signály musí vycházet z emulačního modelu, nikoliv z dodatečně vymyšlených průběhů.

## 17. Bus Monitor
Implementuj monitor všech sběrnicových transakcí.

Zobrazuj:

- Číslo cyklu.
- Typ operace.
- Adresu.
- Fyzickou adresu.
- Datovou hodnotu.
- Aktivní zařízení.
- Chip select.
- Stav IRQ a NMI.
- Související instrukci.
Umožni filtrování podle zařízení, adresního rozsahu, typu operace a paměťové banky.

Podporuj detekci:

- Přístupu do nemapované paměti.
- Konfliktu adresních dekodérů.
- Současné aktivace více zařízení.
- Zápisu do chráněné ROM.
- Přístupu k neexistující bance.
- Potenciálních konfliktů na datové sběrnici.

## 18. Emulace periferií
Vytvoř modulární systém virtuálních zařízení.

Prioritní periferie:

- W65C22 VIA.
- W65C51 ACIA.
- SRAM.
- EEPROM.
- MMU Projekt65.
- PicoVGA.
- Klávesnice.
- Rozšiřující sběrnice Projekt65.
Každé zařízení musí mít vlastní:

- Konfiguraci.
- Adresní rozsah.
- Stavové registry.
- Časování.
- Resetovací logiku.
- Snapshot serializaci.
- Debuggerový inspector.
- Automatizované testy.
U W65C51 umožni volit mezi idealizovaným chováním a emulací známé hardwarové chyby transmit-data-register-empty příznaku.

Tato funkce umožní ověřovat softwarová řešení chyby před nasazením na skutečný hardware.

## 19. Samostatné okno video výstupu
Toto je zásadní požadavek.

Video výstup musí být samostatným nativním oknem operačního systému.

Nesmí být pevně zabudovaný do hlavního debuggeru.

Okno musí být možné:

- Přesunout na druhý monitor.
- Maximalizovat.
- Minimalizovat.
- Zavřít bez ukončení emulace.
- Znovu otevřít.
- Přepnout do fullscreen.
- Zobrazit bez debuggeru.
- Nastavit jako always-on-top.
Podporuj:

- Zachování poměru stran.
- Integer scaling.
- Nearest-neighbor.
- Volitelné filtrování.
- Screenshoty.
- Záznam video výstupu.
- Volitelné CRT efekty.
- Zobrazení FPS.
- Informace o aktuálním grafickém režimu.
- Vstup z klávesnice.
- Volitelný vstup z gamepadu.
Grafický výstup musí odpovídat skutečnému PicoVGA protokolu a podporovaným grafickým režimům.

Debugger i video výstup musí být možné používat nezávisle.

## 20. PicoVGA Debugger
Pro PicoVGA vytvoř specializované vývojové nástroje.

### VRAM Inspector

- Zobrazení VRAM.
- HEX editor.
- Grafická interpretace obsahu.
- Změny v reálném čase.
- Export a import VRAM.

### Palette Editor

- Zobrazení barevné palety.
- Editace barev.
- Import a export palet.
- Zobrazení indexů barev.

### Sprite Inspector

- Seznam spritů.
- Pozice X/Y.
- Rozměry.
- Priorita.
- Viditelnost.
- Transformace podporované firmwarem.
- Zdrojová grafická data.
- Samostatný náhled spritu.

### Tile Inspector

- Tilesety.
- Tilemapy.
- Výběr jednotlivých dlaždic.
- Editace tilemapy.
- Export obrazových dat.

### Video Command Monitor

- Historie příkazů odeslaných do PicoVGA.
- Parametry příkazů.
- Čas provedení.
- Stav zpracování.
- Neplatné příkazy.
- Statistika využití příkazů.

### Font Inspector

- Zobrazení znakové sady.
- Editace bitmap znaků.
- Import a export fontů.
Implementuj pouze režimy a funkce odpovídající konkrétní verzi PicoVGA. Budoucí funkce připrav modulárně.

## 21. Sériový terminál
Implementuj samostatný sériový terminál s podporou ACIA.

Funkce:

- ASCII režim.
- HEX režim.
- ANSI escape sequences.
- Nastavitelný baud rate.
- Nastavitelné parametry sériového přenosu.
- Zobrazení RX a TX.
- Historie komunikace.
- Odesílání souborů.
- Ukládání komunikace do souboru.
- Ruční odesílání bajtů.
- Makra.
- Automatizované odpovědi.
- Připojení k virtuálnímu sériovému portu.
- Volitelný bridge na fyzický COM port.
Při pozdějším připojení reálného Projekt65 musí být možné používat stejný terminál pro virtuální i skutečný počítač.

## 22. Správce programů
Umožni nahrávání programů bez restartování aplikace.

Podporované formáty:

- Raw BIN
- ROM
- Intel HEX
- Motorola S-record
- PRG
- ELF pro podporované toolchainy
- Vlastní formát Projekt65, pokud existuje
Při načítání programu umožni nastavit:

- Cílovou adresu.
- Cílovou banku.
- Cílové zařízení.
- Entry point.
- Automatické nastavení PC.
- Automatické spuštění.
- Reset po nahrání.
- Zachování nebo vymazání původního obsahu.
Implementuj drag-and-drop souborů.

Kontroluj překrývání oblastí a zápis mimo dostupnou paměť.

## 23. Memory Dump Manager
Implementuj pokročilou správu paměťových dumpů.

Umožni:

- Uložit kompletní RAM.
- Uložit vybraný rozsah.
- Uložit konkrétní banku.
- Uložit ROM.
- Uložit EEPROM.
- Uložit VRAM.
- Načíst dump na libovolnou adresu.
- Porovnat dva dumpy.
- Porovnat dump s aktuálním stavem paměti.
- Vytvořit binární patch.
- Aplikovat patch.
- Exportovat rozdíly.
Formáty:

- BIN
- HEX
- CSV
- TXT
- JSON
- C array
- Assembler data directives
Graficky zvýrazni rozdíly mezi jednotlivými dumpy.

## 24. Snapshot Manager
Snapshot musí zachytit kompletní stav virtuálního počítače.

Zahrň:

- Stav CPU.
- Obsah RAM.
- Obsah zapisovatelné ROM a EEPROM.
- MMU.
- VRAM.
- Registry periferií.
- Časovače.
- Čekající přerušení.
- Stav sběrnice.
- Rozšiřující karty.
- Fronty vstupních událostí.
- Sériovou komunikaci.
- Stav virtuálních hodin.
Funkce:

- Save State.
- Load State.
- Quick Save.
- Quick Load.
- Automatické snapshoty.
- Pojmenované snapshoty.
- Popis snapshotu.
- Náhled obrazovky.
- Čas vytvoření.
- Porovnání snapshotů.
- Kontrola kompatibility hardwarového profilu.
Snapshoty musí mít verzovaný souborový formát.

Obnovení snapshotu musí reprodukovat deterministické chování emulace, pokud jsou zachyceny všechny relevantní vstupy.

## 25. Time Travel Debugging
Implementuj systém zpětného ladění.

Uživatel musí být schopen:

- Vrátit se o jednu instrukci.
- Vrátit se o jeden cyklus, pokud to umožňuje přesnost jádra.
- Vrátit se na předchozí breakpoint.
- Najít poslední zápis do paměťové adresy.
- Najít poslední změnu registru.
- Najít vznik konkrétního přerušení.
- Přejít na vybraný časový bod.
- Přehrát historii emulace.
- Pokračovat z historického stavu.
Použij kombinaci checkpointů, deterministického replay a záznamů změn.

Nevytvářej kompletní kopii RAM při každé instrukci.

Umožni nastavit maximální spotřebu paměti systému záznamu.

## 26. Trace Recorder
Implementuj konfigurovatelný záznam emulace.

Kategorie záznamu:

- CPU instrukce.
- CPU registry.
- Memory Reads.
- Memory Writes.
- I/O operace.
- Přerušení.
- Bank switching.
- Video Commands.
- Sériová komunikace.
- Události periferií.
- Změny signálů.
- Chyby emulace.
Trace musí být možné filtrovat, prohledávat, ukládat a znovu načítat.

Export podporuj do TXT, CSV, JSON a vlastního kompaktního binárního formátu.

Záznam musí mít nastavitelný velikostní limit a režim kruhového bufferu.

## 27. Performance Profiler
Implementuj profiler určený pro optimalizaci programů.

Zobrazuj:

- Nejčastěji prováděné instrukce.
- Nejčastěji volané podprogramy.
- Počet cyklů na podprogram.
- Čas strávený v jednotlivých adresních rozsazích.
- Vytížení CPU.
- Čas strávený v IRQ a NMI.
- Četnost přístupů do RAM.
- Četnost přístupů do ROM.
- Četnost přístupů k periferiím.
- Četnost přepínání bank.
- Vytížení grafického rozhraní.
Vytvoř grafy, heatmapy, tabulky a časové osy.

Podporuj export výsledků profilování.

## 28. Hardware Fault Injection
Jedním z hlavních účelů aplikace je diagnostika hardwaru Projekt65.

Implementuj systém simulace hardwarových závad.

Podporované závady:

- Náhodně poškozené hodnoty SRAM.
- Stuck-at-0 a stuck-at-1.
- Vadný adresní vodič.
- Vadný datový vodič.
- Address aliasing.
- Vadná paměťová buňka.
- Chybějící paměťová banka.
- Chybný chip select.
- Neaktivní periferie.
- Ztracené přerušení.
- Trvale aktivní IRQ.
- Chybný MMU registr.
- Simulované chyby EEPROM.
- Poruchy sériové komunikace.
- Náhodné nebo periodické chyby.
Umožni konfiguraci:

- Pravděpodobnosti chyby.
- Adresního rozsahu.
- Časového rozsahu.
- Náhodného seedu.
- Podmínek aktivace.
Všechny aktivní simulované závady musí být jasně viditelné v GUI.

Tento systém musí umožnit testování RAM testerů a diagnostického firmwaru včetně reprodukovatelných náhodných chyb.

## 29. Virtuální rozšiřující karty
Vytvoř správce virtuálních rozšiřujících slotů.

Uživatel musí být schopen:

- Přidat kartu.
- Odebrat kartu.
- Změnit slot.
- Nastavit adresní rozsah.
- Nastavit virtuální jumpery.
- Nastavit IRQ.
- Nastavit velikost paměti.
- Otevřít inspector konkrétní karty.
Připrav rozšiřitelné rozhraní pro budoucí zařízení:

- RAM/MMU karta.
- Video karta.
- Audio karta.
- Sériová karta.
- GPIO karta.
- Storage controller.
- Síťová karta.
- FPGA karta.
- Vlastní uživatelská periferie.
Změny konfigurace vyžadující vypnutí virtuálního počítače nesmí být prováděny za běhu.

## 30. Virtuální přední panel počítače
Vytvoř samostatné volitelné okno simulující fyzický přední panel.

Obsah:

- Power LED.
- CPU clock.
- RAM activity.
- ROM activity.
- MEMR LED.
- MEMW LED.
- IRQ LED.
- NMI LED.
- RX/TX LED.
- Aktivita rozšiřujících karet.
- Adresní sběrnice.
- Datová sběrnice.
Ovládací prvky:

- Power.
- Reset.
- NMI.
- IRQ.
- Halt.
- Single Step.
- Virtuální jumpery.
- DIP přepínače.
Zobrazení může využívat agregovanou aktivitu pro LED, aby rychlé signály zůstaly vizuálně čitelné.

## 31. Debugger Console
Implementuj vlastní příkazovou konzoli.

Příklady příkazů:

- `run`
- `pause`
- `reset`
- `step 10`
- `cycle 100`
- `regs`
- `set A $FF`
- `mem $2000 256`
- `poke $2000 $42`
- `break $C000`
- `watch $2000`
- `disasm $8000`
- `bank 3`
- `load program.bin $8000`
- `dump ram.bin`
- `snapshot save test`
- `trace start`
- `irq`
- `nmi`
- `help`
Podporuj historii příkazů, automatické doplňování a provádění souborů s příkazy.

## 32. Automatizace a testování firmwaru
Emulátor musí být použitelný jako automatizované testovací prostředí pro Projekt65.

Vytvoř headless CLI režim.

Příklad:

`p65emu --profile classic --rom firmware.bin --cycles 1000000 --test ramtest.json`

Podporuj testovací scénáře definované pomocí JSON nebo skriptovacího rozhraní.

Testovací scénář musí umožnit:

- Nastavit počáteční stav.
- Načíst firmware.
- Nahrát program.
- Nastavit obsah RAM.
- Nastavit registry.
- Spustit emulaci.
- Simulovat klávesové vstupy.
- Odeslat sériová data.
- Aktivovat IRQ nebo NMI.
- Simulovat hardwarovou závadu.
- Čekat na konkrétní stav.
- Ověřit paměťovou hodnotu.
- Ověřit hodnotu registru.
- Ověřit sériový výstup.
- Porovnat video výstup.
- Zaznamenat trace.
- Vygenerovat výsledek PASS/FAIL.
Přidej export výsledků do JUnit XML pro integraci s CI.

## 33. Projekty a pracovní prostředí
Zaveď vlastní projektový formát, například `.p65project`.

Projekt obsahuje:

- Hardwarový profil.
- ROM image.
- Programy.
- Zdrojové soubory.
- Symboly.
- Breakpointy.
- Watch výrazy.
- Poznámky.
- Konfiguraci debuggeru.
- Rozložení oken.
- Testovací scénáře.
- Nastavení periferií.
- Nastavení trace.
Podporuj seznam posledních projektů a automatické obnovení pracovní relace.

## 34. Budoucí propojení se skutečným hardwarem
Architekturu připrav tak, aby GUI nebylo vázáno výhradně na emulační jádro.

Zaveď abstraktní debuggerový backend.

Budoucí implementace:

- EmulatorBackend
- SerialMonitorBackend
- HardwareDebuggerBackend
- RemoteDebuggerBackend
Cílem je později umožnit využívat stejné panely také při ladění skutečného počítače Projekt65.

Podpora závisí na možnostech skutečného hardwaru a monitorovacího firmwaru.

Neimplementuj falešné hardwarové funkce. Backend musí poskytovat informace o podporovaných schopnostech a GUI podle nich aktivovat nebo deaktivovat nástroje.

## 35. Vývojové milníky

### M0 – Analýza a příprava

- Prozkoumání existujících repozitářů.
- Dokumentace hardwaru.
- Architektura.
- CMake.
- CI.
- Základní testovací framework.

### M1 – Funkční CPU a paměť

- W65C02S.
- Systémová sběrnice.
- RAM.
- ROM.
- Resetovací vektory.
- Základní CLI.
- Testy instrukční sady.
Výstup: spustitelný emulátor schopný vykonat jednoduchý skutečný program.

### M2 – Základní grafický debugger

- Hlavní okno.
- Dokovatelné panely.
- CPU Inspector.
- Disassembler.
- Memory Inspector.
- Run, Pause, Step a Reset.
- Načítání BIN.
- Ukládání dumpů.
Výstup: plně ovladatelná desktopová aplikace pro ladění programů.

### M3 – Emulace Projekt65

- Reálná adresní mapa.
- Hardwarové profily.
- VIA.
- ACIA.
- IRQ/NMI.
- MMU.
- Sériový terminál.
Výstup: spuštění kompatibilního firmwaru Projekt65.

### M4 – PicoVGA

- Emulace protokolu PicoVGA.
- Samostatné video okno.
- Klávesnice.
- Podporované grafické režimy.
- VRAM Inspector.
- Video Command Monitor.
Výstup: skutečný firmware vykresluje obraz přes emulované PicoVGA.

### M5 – Pokročilý debugger

- Breakpoint Manager.
- Watch Inspector.
- Stack Inspector.
- Symboly.
- Source Debugging.
- Memory Map.
- Snapshoty.
- Porovnávání dumpů.

### M6 – W65C816 a Projekt65 GX

- Native mode.
- Emulation mode.
- 24bitové adresování.
- Bankové registry.
- 16bitové registry.
- Hardwarový profil Projekt65 GX.
- Kompletní testy CPU.

### M7 – Hardwarová diagnostika

- Sběrnicové časování.
- Logický analyzátor.
- Bus Monitor.
- Virtuální přední panel.
- Fault Injection.
- Rozšiřující karty.

### M8 – Pokročilá analýza

- Trace Recorder.
- Time Travel Debugging.
- Reverse Step.
- Profiler.
- Heatmapy.
- Deterministický replay.

### M9 – Automatizace

- Headless test runner.
- Skriptovací rozhraní.
- Testy firmwaru.
- CI integrace.
- Automatické reporty.

### M10 – Stabilizace a distribuce

- Optimalizace.
- Uživatelská dokumentace.
- Instalační balíček pro Windows.
- Portable verze.
- Linux build.
- Ukázkové projekty.
- Kompletní regresní testy.

## 36. Pravidla implementace
Nevytvářej pouze vizuální mockup nebo GUI s nefunkčními tlačítky.

Každá implementovaná funkce musí být skutečně propojena s emulačním jádrem.

Zakázáno:

- Generovat falešné hodnoty registrů.
- Zobrazovat náhodné průběhy logického analyzátoru.
- Simulovat úspěšné testy bez jejich provedení.
- Označit neimplementovanou funkci za dokončenou.
- Nahrazovat skutečnou emulaci předem připravenou demonstrací.
- Vytvářet nepotřebné hardcoded závislosti na jedné revizi Projekt65.
Funkce připravované pro budoucí milníky mohou být v GUI viditelné, ale musí být deaktivované a jasně označené jako dosud neimplementované.

Každý milník musí obsahovat spustitelnou demonstraci a ověřitelné výsledky.

Používej existující emulační knihovny pouze po ověření jejich přesnosti, licencí a vhodnosti pro architekturu projektu.

## 37. Evidence práce AI
Vytvoř a průběžně aktualizuj následující soubory:

- `.ai/MISSION.md`
- `.ai/ARCHITECTURE.md`
- `.ai/STATE.md`
- `.ai/TASKS.md`
- `.ai/DECISIONS.md`
- `.ai/TESTS.md`
- `.ai/IMPLEMENTATION_LOG.md`
- `.ai/NEXT.md`
- `.ai/DEMOS.md`
- `.ai/HARDWARE_SPECIFICATION.md`
MISSION musí obsahovat celé zadání.

TASKS musí obsahovat detailní checklist všech milníků.

STATE musí odpovídat skutečnému stavu repozitáře.

TESTS musí obsahovat skutečně provedené testy a jejich výsledky.

DEMOS musí obsahovat přesné instrukce, jak lze jednotlivé implementované funkce ručně ověřit.

DECISIONS musí zdokumentovat důležitá technická rozhodnutí a jejich důvody.

Po každém milníku:

1. Proveď build.
2. Spusť automatizované testy.
3. Ověř nové funkce.
4. Odstraň nalezené regresní chyby.
5. Aktualizuj dokumentaci.
6. Připrav demonstraci.
7. Pokračuj dalším milníkem.

## 38. Konečný cíl
Výsledkem musí být profesionální vývojové prostředí, ve kterém lze vyvíjet operační systém, firmware, aplikace, hry a rozšiřující hardware Projekt65 bez nutnosti neustálého přepisování fyzických EEPROM a testování každé změny na skutečném počítači.

Emulátor musí být současně:

- Virtuálním počítačem.
- CPU debuggerem.
- Hexadecimálním editorem.
- Disassemblerem.
- Logickým analyzátorem.
- Sběrnicovým monitorem.
- Grafickým debuggerem.
- Sériovým terminálem.
- Hardwarovým simulátorem.
- Diagnostickou stanicí.
- Automatizovaným testovacím prostředím.
Zahaj analýzou existujících projektů, vytvoř plán implementace a následně začni realizovat jednotlivé milníky. Nezastavuj práci pouze u vytvoření plánu nebo architektury.