# Vývoj her a aplikací pro Project65

Tento návod je určený jako samostatný podklad pro vývojáře programů a her pro
BigBoard 11-2-1/11-2-2 s firmwarem AppartusOS. Firmware používá společnou V11
adresní mapu. Historická V10 dokumentace ani V10 firmware nejsou pro tento
návod směrodatné.

## Rychlý start

Nejjednodušší cesta pro nativní hru je 65C02 assembly, sestavení přes `ca65` a
`ld65` a běh z RAM pod AppartusOS:

1. Sestavte AppartusOS podle [návodu k firmware](../README.md) a spusťte jej.
2. Program zlinkujte na `$1800`. Kód, data, grafické assety i pracovní RAM se
   musí vejít do rozsahu `$1800-$5DFF` (17 920 bajtů).
3. Načtěte Intel HEX příkazem `LOAD`, případně nahrajte binární soubor pomocí
   uploaderu ve Studiu na adresu `$1800`.
4. Na shellu zadejte `GO 1800`. Adresa je hexadecimální a nepíše se před ni
   znak `$`.
5. Ukončete hru instrukcí `RTS`; AppartusOS se vrátí na shell.

`GO` pouze zavolá zadanou adresu. Neověřuje, zda byl program správně nahrán.
Před spuštěním proto vždy dokončete úspěšné nahrání. Nahrávaný program používá
stejnou RAM jako BASIC, takže před nahráním uložte případnou práci v BASICu.
Hra nahraná tímto způsobem se nekopíruje na RAMDisk a nebude vidět v `DIR`.

Jako sestavitelný příklad použijte
[SHMUP demo](../../examples/shmup/README.md) a jeho
[zdrojový kód](../../examples/shmup/shmup_demo.asm). Ukazuje rozložení programu od `$1800`,
nastavení zero page a vytvoření binárního i Intel HEX obrazu. Pro nový projekt
zkopírujte jeho linker konfiguraci a build skript a upravte je pro vlastní
zdrojové soubory.

Pro spuštění ve Studiu lze použít například:

```bat
output\studio\p65studio-cli.exe --board v11-2-1 --pico-slot 15 --interactive output\firmware\APPARTUS_OS.bin
```

## Cílové prostředí a adresní mapa

Aktivní deska běží s W65C02 na 4 MHz. AppartusOS je umístěn v ROM a používá
ACIA pro sériovou konzoli, jednu VIA, systémový časovač a PicoVGA na ISA CS15.
Ve Studiu vyberte profil V11 a ověřte, že je PicoVGA přiřazena na CS15.

| Rozsah | Zařízení / použití |
|---|---|
| `$0000-$7FFF` | 32 KB interní RAM |
| `$0000-$00FF` | Zero page; část používá runtime a AppartusOS |
| `$0100-$01FF` | Hardwarový zásobník 65C02 |
| `$0200-$17FF` | BSS a pracovní oblast OS; OS BSS končí před `$1800` |
| `$1800-$5DFF` | Program a data hry; sdílí se s programem a poli BASICu |
| `$5E00-$5FFF` | Rezerva softwarového zásobníku OS; nepoužívat pro hru |
| `$6000-$7FFF` | 8KB RAMDisk AppartusOS; nepoužívat pro hru |
| `$8000-$BFFF` | MMU okna; tato verze firmware je nepoužívá jako RAM |
| `$C000-$C00F` | R6551 ACIA, sériový vstup/výstup |
| `$C010-$C01F` | VIA, paralelní port JP8 a IRQ1 |
| `$C020-$C02F` | IRQ status latch |
| `$C030-$C0FF` | Dekódované ISA expanzní adresy |
| `$C0F0-$C0F7` | Základní registry PicoVGA při zapojení na CS15 |
| `$C100-$FFFF` | Vybraná 16KB banka ROM firmware |

Rozsah hry `$1800-$5DFF` zahrnuje program i jeho data a má přesně 17 920
bajtů. Aplikační linker má hlídat, aby žádný segment nepřesáhl `$5DFF`.
Vlastní zero-page proměnné umisťujte do `$80-$FF`; OS ABI zabírá `$40-$53` a
runtime/BASIC používají další nižší adresy. Profily s externím BASICem (E, F)
využívají pro pracovní proměnné kernelu i zbytek oblasti `$00-$3F`, proto pod
`$80` nespoléhejte na žádnou „volnou“ adresu. Paměť v `$8000-$BFFF` nepovažujte
za rozšířenou RAM, kterou lze bezpečně použít.

## EXRAM a formát P65

Studio umí volitelně simulovat kartu EXRAM na V11:

```bat
output\studio\p65studio-cli.exe --board v11-2-1 --exram --interactive output\firmware\APPARTUS_OS_EXRAM.bin
```

Při zapnuté emulaci je okno `$8000-$BFFF` mapováno do právě vybrané 16KB banky.
Zápis na `$C080-$C09F` vybere banku podle adresy zápisu, nikoli podle hodnoty
datového bajtu. Čtení tohoto registru banku nemění a nevrací její číslo.
Emulace je vypnutá ve výchozím stavu a při resetu se vybírá banka 0. EXRAM
rezervuje expanzní chip-selecty CS8 a CS9.

Souborový formát a samostatný packer jsou popsány v
[P65_FILE_FORMAT.md](../../docs/p65/P65_FILE_FORMAT.md). Volitelný
[EXRAM build AppartusOS](../README.md#exram-512-and-p65) přidává nahrávání z SD i
přes XMODEM a příkaz `XRUN`. V [návodu pro bankované hry](../../docs/p65/P65_GAME_DEVELOPMENT.md)
jsou příklady, nastavení linkeru a pravidla volání mezi bankami. Běžné
nebankované aplikace nadále používají RAM `$1800-$5DFF`.

## Kostra nebankovaného programu

Základní kostra vstupu z ACIA může vypadat takto:

```asm
.setcpu "65C02"
.include "kernel_api.inc"

.segment "CODE"
start:
    JSR ROM_INTEN
game_loop:
    JSR ROM_SCAN
    BEQ game_loop       ; A=0: zatím nepřišel znak
    CMP #'Q'
    BEQ game_exit
    ; zpracovat vstup, aktualizovat stav a vykreslit snímek
    BRA game_loop
game_exit:
    RTS                 ; návrat do AppartusOS
```

Assembleru předejte include cestu `Firmware\src`; program musí být zlinkovaný
na `$1800` a výstupní obraz musí obsahovat právě adresy, které se mají nahrát.

Program `GO` volá jako běžnou podprogramovou rutinu, ne přes resetovací vektor.
Začněte proto přímo na vstupní adrese a pro návrat použijte vyvážené `RTS`.
Inicializujte si vlastní pracovní proměnné; nahrání binárního obrazu samo
neinicializuje rezervované BSS.

## Vstup a časování

- Vstup z klávesnice hry je dostupný přes sériovou ACIA (19200 Bd, 8N1).
  Použijte neblokující `ROM_SCAN`, pokud má herní smyčka dál překreslovat
  obraz, nebo `ROM_GETC` pro čekání na znak.
- AppartusOS 1.8 rezervuje VIA T1 pro nominální systémový tik každých 10 ms.
  Čtěte jej přes `OS_TICK_READ`; nepřenastavujte T1 ani nevypínejte IRQ na
  dlouhou dobu.
- Časovač byl ověřen ve Studiu, nikoli změřen na fyzické desce. Tiky se mohou
  ztratit při dlouhém zakázání IRQ nebo zpožděné obsluze; nejde o přesné
  nástěnné hodiny. Pro animaci porovnávejte uplynulý čas, nespoléhejte na
  přesný počet instrukcí v busy-loopu.
- AppartusOS obsluhuje svůj časovač; ostatní IRQ zdroje nemají aplikační
  obsluhu. Nepovolujte ani neaktivujte jiné zdroje IRQ bez vlastního ISR.
- Deska 11.2 má také joystickové signály, ale současný firmware pro ně
  neposkytuje hotové herní API. Hra může číst jen zařízení, pro která
  implementuje vlastní obsluhu.

## PicoVGA a grafika

Standardní firmware PicoVGA a profil Studia poskytují 16 spritů 16×16 (ID
0–15), textovou obrazovku 40×25 a ESC příkazy pro sprity. Nejde o VIC-II:
není k dispozici SID zvuk ani kompatibilita s jeho bitmapovým režimem.
Vlastní bitmapové režimy, rozšířené vrstvy/tilemapy a vyšší počet spritů
závisí na konkrétní variantě firmwaru PGA2350; nepředpokládejte je na
standardním zařízení. Kompletní
rozdíly a protokol jsou v [dokumentaci PicoVGA](../../hardware/picovga/PicoVGA-dokumentace.md).

AppartusOS nabízí následující přímé volání:

| Rutina | Vstup | Poznámka |
|---|---|---|
| `PICO_PUTC` | `A` = znak nebo řídicí kód | Zápis do PicoVGA; neověřuje přítomnost karty ani připravenost |
| `PICO_CLEAR` | — | Vymaže textovou obrazovku |
| `PICO_COLOR` | `A` = barva popředí + 16 × barva pozadí | Pro standardní profil barvy 0–7 |
| `PICO_CURSOR` | `X` = sloupec 0–39, `Y` = řádek 0–24 | Nastaví textový kurzor |

Tato volání neposkytují pacing ani potvrzení od karty. Protokol sprite posílejte
po bajtech na stejnou adresu `$C0F0` a nedovolte, aby se do nedokončeného ESC
paketu vložil jiný výstup. Rutiny `PICO_*` neprohlašují chybu, pokud karta
chybí. BASIC ve firmware nemá grafické příkazy; z BASICu lze sprity posílat
přes `POKE $C0F0` a číst klávesy přes `GET A$` (viz [příručka BASICu](basic.md)).

### Sprite pakety standardního PicoVGA

Všechny bajty jednoho paketu zapisujte postupně na `$C0F0`. `ID` je 0–15,
souřadnice označují levý horní roh spritu v logickém prostoru 320×240 a
`EN=0` sprite skryje; nenulové `EN` jej zobrazí.

| Operace | Bajty v pořadí zápisu |
|---|---|
| Nahrát jednobarevný sprite 16×16 | `$1B,$01,ID,X_LO,X_HI,Y,COLOR,bitmapa[32],EN` |
| Přesunout nebo skrýt nahraný sprite | `$1B,$02,ID,X_LO,X_HI,Y,EN` |
| Nahrát vícebarevný sprite 16×16 | `$1B,$03,ID,X_LO,X_HI,Y,bitmapa[128],EN` |

Při odesílání paketu nesmí výpis textu ani jiné volání vložit bajt doprostřed.
Příjem nemá potvrzení a nedokončený paket nemá časový limit. Přesné formáty
bitmap, barvy a další příkazy jsou v [protokolu PicoVGA](../../hardware/picovga/PicoVGA-dokumentace.md).

## Veřejné rutiny a jump table

Adresy jsou pevné a každá položka jump table je instrukce `JMP` délky 3 bajty.
Volá se přes `JSR`, například `JSR ROM_PUTS`. Symbolické konstanty, konvence a
OS zero-page proměnné jsou v [`kernel_api.inc`](../src/kernel_api.inc);
include použijte jako autoritativní zdroj při sestavování. Základní ROM rutiny
jsou dostupné také v minimal buildu. Rozšířené `OS_*` rutiny vyžadují
AppartusOS.

### Základní ROM (`$FF00-$FF33`)

| Adresa | Symbol | Funkce / předání argumentů |
|---|---|---|
| `$FF00` | `ROM_RST` | Restart do hlavního programu/bootloaderu |
| `$FF03` | `ROM_INTEN` | Povolit IRQ (`CLI`) |
| `$FF06` | `ROM_INTDI` | Zakázat IRQ (`SEI`) |
| `$FF09` | `ROM_PUTC` | Vypsat znak v `A` na ACIA |
| `$FF0C` | `ROM_PUTS` | Vypsat nulou ukončený řetězec; ukazatel `A` low, `X` high |
| `$FF0F` | `ROM_GETC` | Blokující příjem z ACIA, znak v `A` |
| `$FF12` | `ROM_SCAN` | Neblokující příjem; `A=0`, pokud znak není k dispozici |
| `$FF15` | `ROM_PUTNL` | Odeslat CR+LF |
| `$FF18` | `ROM_PRINTNL` | Vypsat řetězec a CR+LF; ukazatel `A/X` |
| `$FF1B` | `ROM_PRTBYTE` | Vypsat byte z `A` jako dva hexadecimální znaky |
| `$FF1E` | `ROM_PRINTHEX` | Vypsat byte z `A` jako `$` a dva hexadecimální znaky |
| `$FF21` | `ROM_INSCAN` | Neblokující skenování vstupu ACIA |
| `$FF24` | `ROM_GETINP` | Čekat na vstup ACIA |
| `$FF27` | `ROM_DELAY` | Softwarové zpoždění; délka v `A`, ne časový standard |
| `$FF2A` | `ROM_ACIA_INIT` | Inicializovat ACIA na 19200 Bd, 8N1 |
| `$FF2D` | `ROM_IRQ_INIT` | Zakázat zdroje IRQ VIA |
| `$FF30` | `ROM_NMI_INIT` | V11 kompatibilní no-op; VIA negeneruje NMI |
| `$FF33` | `ROM_INIT_VEC` | Nastavit IRQ/NMI vektory na výchozí ISR |

### AppartusOS (`$FF36-$FF75`)

| Adresa | Symbol | Funkce / předání argumentů |
|---|---|---|
| `$FF36` | `OS_SHELL` | Vstoupit do shellu; nevrací se |
| `$FF39` | `OS_RD_INIT` | Inicializovat RAMDisk |
| `$FF3C` | `OS_RD_LIST` | Vypsat adresář RAMDisku na ACIA |
| `$FF3F` | `OS_RD_FIND` | Najít název přes `OS_ZP_OSPTR`; `C=0` nalezeno, `C=1` nenalezeno |
| `$FF42` | `OS_RD_SAVE` | Uložit oblast RAM na RAMDisk; argumenty v OS zero page |
| `$FF45` | `OS_RD_DEL` | Smazat položku určenou `OS_ZP_RDIDX` |
| `$FF48` | `OS_RD_RUN` | Spustit položku určenou `OS_ZP_RDIDX` |
| `$FF4B` | `OS_RD_FREE` | Vypsat volné místo RAMDisku |
| `$FF4E` | `OS_RD_CPY` | Kopírovat `OS_ZP_RDSRC` → `OS_ZP_RDDST`, délka `OS_ZP_SIZEHI:LO` |
| `$FF51` | `OS_FIO_INIT` | Inicializovat tabulku file descriptorů |
| `$FF54` | `OS_FOPEN` | `A/X` = ukazatel na název zařízení/souboru; výstup `A=FD`, `C=1` chyba |
| `$FF57` | `OS_FCLOSE` | `X=FD`; zavřít FD 3–5, FD 0–2 jsou chráněné |
| `$FF5A` | `OS_FGETC` | `X=FD`; výstup byte v `A`, `C=1` EOF/chyba; čte i SD deskriptor z `OS_VFS` (mění `OS_ZP_OSPTR`) |
| `$FF5D` | `OS_FPUTC` | `A=byte`, `X=FD`; `C=1` chyba; soubory jsou jen pro čtení |
| `$FF60` | `PICO_PUTC` | `A=znak/řídicí kód` |
| `$FF63` | `PICO_CLEAR` | Vymazat PicoVGA textovou obrazovku |
| `$FF66` | `PICO_COLOR` | `A=barva popředí + 16 × barva pozadí` |
| `$FF69` | `PICO_CURSOR` | `X=sloupec`, `Y=řádek` |
| `$FF6C` | `OS_TICK_READ` | Atomicky přečíst tiky: `A=low`, `X=high`; zachová `Y` a stav IRQ |
| `$FF6F` | `OS_SD_COMMAND` | SD příkaz; `A=opcode`, `X=délka`, payload přes `OS_ZP_OSPTR` |
| `$FF72` | `OS_SD_OPEN` | Otevřít SD soubor/adresář; `A=34/43`, `X=délka cesty`, cesta přes `OS_ZP_OSPTR` |
| `$FF75` | `OS_SD_IO` | `A=0` číst až 128 bajtů, `A=1` zavřít SD relaci |
| `$FFB4` | `OS_VFS` | Čtení ze SD a RAMDisku přes `SD:/…`, `RAM:/…`; `X=operace`, `A/Y=request` ([VFS ABI](../../docs/p65/VFS_ABI.md)); verze na `$FFB7` |

U OS volání, kde je popsán příznak `C`, ho testujte ihned po návratu. OS
zero-page ABI `$40-$53` nepoužívejte pro vlastní proměnné. SD funkce jsou
výhradní a nereentrantní; pro běžnou herní smyčku obvykle není důvod SD
zařízení držet otevřené. SD vyžaduje firmware PicoVGA s potvrzovací bariérou na
`$C0FF`; `OS_SD_OPEN` a `OS_SD_IO` ji provádějí samy, po `OS_SD_COMMAND` ji
musí před čtením odpovědi provést volající
([PGA2350-SD](../../hardware/picovga/PGA2350-SD.md)).

## Doporučená struktura hry

- Nahrávejte kód a assety jako jediný obraz do herní oblasti; hlídejte součet
  kódu, dat, map a sprite bitmap.
- V hlavní smyčce neblokujícím způsobem načtěte vstup, aktualizujte stav hry a
  vykreslete jen změněné objekty.
- Pro stabilní rychlost oddělte logiku hry od kreslení a řiďte ji rozdílem
  systémových tiků. Timer je nominální, nikoli kalibrovaný.
- Přerušení maskujte jen krátce. Nesahejte na VIA T1, kterou používá OS.
- Testujte nejprve ve Studiu; stejná mapa adres neznamená, že Studio emuluje
  každé fyzické rozšíření. Nastavení PicoVGA slotu musí odpovídat hardwaru.

Další informace o sestavení firmware, RAMDisku, časovači a V11 omezeních jsou
v [Firmware README](../README.md). Pro konkrétní nativní hru použijte
[SHMUP demo](../../examples/shmup/README.md); pro sprite a tile protokol použijte
[dokumentaci PicoVGA](../../hardware/picovga/PicoVGA-dokumentace.md).
