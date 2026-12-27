# P65 BASIC — syntax a manuál

Tento dokument popisuje syntaxi a chování BASICu implementovaného v [appartus_basic.asm](../src/os/appartus_basic.asm).

## 1. Co je to za BASIC?

P65 BASIC je minimalistický line-oriented BASIC pro Project65 SBC.

- aktuální verze interpretu je 1.3
- pracuje s celými čísly, 16bitovými a znaménkovými
- používá číselné proměnné A až Z a AA až ZZ a řetězcové proměnné A$ až Z$
- program je ukládán do paměti RAM jako seznam řádků
- podporuje direktivní příkazy i programové příkazy

## 2. Základní pravidla

### 2.1 Čísla

- všechny hodnoty jsou 16-bitové signed integery
- záporná čísla jsou podporována
- čísla lze zapsat desítkově, hexadecimálně s `$` nebo binárně s `0b` či `0B`

Příklady:

- `10`
- `-5`
- `$1F`
- `$FF00`
- `0b11011011`

### 2.2 Proměnné

Číselné proměnné mohou mít jedno nebo dvě písmena (`A` až `Z`, `AA` až `ZZ`).
Řetězcové proměnné `A$` až `Z$` uchovávají až 255 bajtů a podporují
přiřazení, `INPUT`, `GET`, porovnání a výpis. Dostupná délka závisí na
volném místě sdíleném s poli.

Příklady:

- `A = 10`
- `B = A + 5`
- `SC = 100`

Jednorozměrná číselná pole se vytvářejí příkazem `DIM`; názvy a hodnoty
skalárních proměnných zůstávají nezávislé:

```basic
10 DIM D(130),AA(1)
20 D(0)=1:D(130)=2
```

Indexy jsou od nuly po uvedenou mez včetně. Pole se při vytvoření vynuluje.
Pro všechna pole a řetězce je dohromady k dispozici 3584 bajtů v `$5000–$5DFF`
(s firmwarem pro EXRAM a osazenou kartou v `$7000–$7DFF`);
každé pole potřebuje dva bajty pro mez a dva bajty na každý prvek.
Opakované `DIM` stejného pole, neplatný index nebo nedostatek místa vyvolá
`?RANGE ERROR`. Pole ruší `NEW`, `CLEAR`, úspěšný `LOAD` a spuštění `RUN`.

### 2.3 Programové řádky

Každý řádek programu začíná číslem řádku:

```basic
10 PRINT "Ahoj"
20 END
```

Řádkové číslo 1–65535 může být zadáno jako desetinné číslo nebo hexadecimální
konstanta. Řádek má nejvýše 80 znaků; delší BASIC odmítne hláškou
`?LINE TOO LONG` a neuloží ani nespustí jeho začátek.

Více běžných příkazů lze oddělit dvojtečkou na jednom řádku:

```basic
10 POKE $C0F6,1:POKE $C0F7,2
```

### 2.4 Oddělování příkazů

Dvojtečka odděluje příkazy také při přímém zadání na promptu. `FOR`/`NEXT`
mohou být na jednom řádku, pokud je celé tělo smyčky včetně `NEXT` na tomto
řádku; jinak používej běžný víceřádkový zápis. Je-li podmínka `WHILE` hned na
začátku nepravdivá, hledá se odpovídající `WEND` jen na začátcích dalších řádků.

### Nahrání souboru `.bas`

Studio nabízí dva režimy:

- **BASIC: convert to RAMDisk from shell**: v shellu AppartusOS (`>`) vyber
  `.bas` a použij **Upload program**. Studio převede program do interního
  formátu, nahraje jej do RAM přes Intel HEX a uloží jako nový soubor RAMDisku.
  Poté zadej `BASIC` a `LOAD jméno` podle zprávy uploaderu; `LOAD` nahradí celý
  aktuální program, ale nespustí jej. Jméno se volí tak, aby nekolidovalo
  s existujícím souborem. Potřebné je volné místo v RAMDisku (nejvýše 7920
  bajtů dat celkem) i volný adresářový záznam. Přenos používá RAM od `$2000`
  jako pracovní oblast a přepíše její předchozí obsah. Při přerušení může
  být nutný reset nebo ukončení loaderu pomocí ESC. Je potřeba aktuální
  firmware; soubor je označen `[DAT]` a patří do BASICu, nikoli do shellového
  `RUN` (ten spouští obsah jako strojový kód).
- **BASIC: enter text at BASIC prompt**: spusť `BASIC` a nahraj soubor na
  promptu `BASIC>`. Přenos čeká na ozvěnu každého znaku a prompt po každém
  řádku; existující program nemaže. Pro čistý program nejprve zadej `NEW`.
  Přerušení může program částečně změnit.

Oba režimy přijímají tisknutelné ASCII řádky s desetinnými čísly 1–65535,
příkazem a nejvýše 80 znaky; prázdné řádky ignorují. Písmena včetně textu
v uvozovkách se převádějí na velká. Při opakovaném čísle platí poslední řádek.

## 3. Direktivní příkazy

Tyto příkazy se spouštějí přímo z promptu, nikoli jako programové řádky.

### 3.1 NEW

Smaže celý program.

```basic
NEW
```

### 3.2 LIST

Vypíše uložený program.

```basic
LIST
```

### 3.3 RUN

Spustí program od prvního řádku.

```basic
RUN
```

### 3.4 SAVE / LOAD

Program má k dispozici 12032 bajtů (`$2000–$4EFF`). Firmware pro EXRAM
s osazenou kartou jich má 20224 (`$2000–$6EFF`). Delší program odmítne `LOAD`
(`?BAD FILE`) i vkládání řádků (`?PROG FULL`).

Ukládá a načítá BASIC programy z RAMDisku AppartusOS. Jméno může mít nejvýše
8 znaků, uvozovky jsou volitelné.

```basic
SAVE "DEMO"
NEW
LOAD DEMO
```

`SAVE` přepíše existující soubor. Poslední soubor na disku se zvětšuje i zmenšuje
na místě. Jiný soubor se při zvětšení přesune na konec a jeho starý blok uvolní
až `PACK`. Když se nová verze nevejde, zůstane na disku původní. `LOAD` ověří celý uložený program před nahrazením právě
editovaného programu. RAMDisk je vnitřní RAM, po vypnutí napájení jeho obsah
zaniká. S firmwarem pro EXRAM a osazenou kartou jsou soubory v bankách EXRAM
a disk vyprázdní i tlačítko RESET (viz
[RAMDisk in EXRAM](../../docs/p65/EXRAM_MEMORY_MANAGEMENT.md#ramdisk-in-exram)). Sériový uploader `.bas` zůstává dostupný pro přenos mezi počítačem
a deskou.

### 3.5 CLEAR

Vynuluje proměnné a zásobníky běhu programu, ale ponechá program v paměti.

```basic
CLEAR
```

### 3.6 AUTO

Automaticky čísluje zadávané programové řádky. Výchozí počáteční číslo i krok
jsou 10; `ESC` režim ukončí.

```basic
AUTO
AUTO 100,10
```

Podpora `AUTO` je ve firmware volitelná při sestavení (`P65_ENABLE_AUTO=0`);
výchozí AppartusOS ji ponechává zapnutou.

### 3.7 RENUM

Přečísluje řádky od zadané původní hranice a aktualizuje existující cíle
příkazů `GOTO`, `GOSUB` a `IF ... THEN`. Výchozí parametry jsou
`RENUM 10,10,1`.

```basic
RENUM [nový_začátek[,krok[,původní_začátek]]]
```

Pokud se přečíslování nevejde do programové paměti nebo parametry vytvoří
neplatná čísla řádků, program se nezmění.

`RENUM` je ve výchozí AppartusOS ROM vypnuté kvůli úspoře místa. Pro jeho
zapnutí sestavte firmware s `P65_ENABLE_RENUM=1`; jinak příkaz není dostupný.
Do EXRAM buildu se `RENUM` nevejde; `AUTO` se do něj vejde jen bez VFS nebo
bez `PACK`, proto profil D neobsahuje ani jeden.

### 3.8 STOP / CONT

`STOP` pozastaví běh a `CONT` pokračuje za příkazem `STOP`, včetně stavu
zásobníků smyček a podprogramů. `CONT` je dostupný jen po pozastavení.

```basic
10 PRINT "PAUZA"
20 STOP
30 PRINT "POKRACUJI"
```

### 3.9 BYE

Vrátí se zpět do shellu OS.

```basic
BYE
```

## 4. Programové příkazy

### 4.1 REM

Komentář. Vše za `REM` je ignorováno.

```basic
10 REM Toto je komentář
20 PRINT 1
```

### 4.2 PRINT

Vypíše text nebo hodnotu výrazu na sériovou konzoli.

```basic
10 PRINT "HELLO"
20 PRINT A
30 PRINT 10 + 5
```

Více položek lze oddělit znakem `;` nebo `,`.

```basic
10 PRINT "A=", A
20 PRINT 1; 2; 3
```

- `;` znamená bez nového řádku mezi položkami
- `,` vypíše mezery mezi položkami
- ukončení `;` nebo `,` potlačí nový řádek

Řetězcové proměnné a `CHR$()` lze tisknout:

```basic
10 GET A$
20 PRINT CHR$(65);A$
```

### 4.3 INPUT

Načte vstup z konzole a uloží do proměnné.

```basic
10 INPUT A
```

Volitelně lze zadat prompt:

```basic
10 INPUT "Zadej cislo: ", A
20 INPUT "Pokracovat (Y/N)";Y$
```

`INPUT` přijímá celé číslo se znaménkem v desítkovém, `$` hexadecimálním
nebo `0b`/`0B` binárním zápisu. Neplatný vstup včetně desetinného zlomku vypíše
`?SYNTAX` a požádá o nové zadání. Za `INPUT` může následovat další příkaz
oddělený dvojtečkou. Řetězcový vstup přijme nejvýše 255 znaků; při delším
vstupu vypíše `?RANGE ERROR` a vyžádá nové zadání.

### 4.4 Přiřazení

Podporováno je `LET` i implicitní přiřazení.

```basic
10 LET A = 10
20 B = A + 5
```

### 4.5 IF ... THEN

Podmínka se vyhodnotí a při pravdivém výsledku provede cílový řádek,
`GOTO`, `GOSUB`, `RETURN` nebo příkaz uvedený přímo za `THEN`. Pokud je
taková podmínka nepravdivá, přeskočí se zbytek aktuálního řádku.

```basic
10 IF A > 0 THEN 30
20 PRINT "NE"
30 PRINT "ANO"
40 IF A=1 THEN GOSUB 100
50 IF A=2 THEN A=A+1
```

Poznámka: `THEN` je nepovinný v implementaci, ale doporučený zápis je s ním.

### 4.6 FOR ... TO ... STEP ...

Smyčka s počítadlem.

```basic
10 FOR A = 1 TO 5
20 PRINT A
30 NEXT
```

Volitelný krok:

```basic
10 FOR A = 0 TO 10 STEP 2
20 PRINT A
30 NEXT
```

Počítadlem může být každá číselná proměnná nebo prvek pole.

### 4.7 NEXT

Konec smyčky `FOR`.

```basic
10 FOR A = 1 TO 3
20 PRINT A
30 NEXT
```

### WAIT

`WAIT n` čeká `n` systémových tiků, každý nominálně 10 ms. Přijímá
celočíselný výraz v rozsahu `0..32767`; `WAIT 0` pokračuje ihned.
Časovač VIA T1 a přerušení musí zůstat zapnuté.

```basic
10 PRINT "CEKAM"
20 WAIT 100
30 PRINT "HOTOVO"
```

### 4.8 WHILE ... WEND

Podmíněná smyčka.

```basic
10 A = 0
20 WHILE A < 3
30 PRINT A
40 A = A + 1
50 WEND
```

### 4.9 GOTO

Nepodmíněný skok na jiný řádek.

```basic
10 GOTO 30
20 PRINT "Tento řádek se nepřeskočí"
30 PRINT "Skok funguje"
```

### 4.10 GOSUB / RETURN

`RETURN` pokračuje příkazem za `GOSUB` na stejném řádku, případně na
následujícím řádku. Stejně funguje i `IF ... THEN GOSUB`.

Volání podprogramu.

```basic
10 GOSUB 30
20 END
30 PRINT "Podprogram"
40 RETURN
```

### 4.11 END

Ukončí běh programu.

```basic
10 PRINT "Konec"
20 END
```

### 4.12 STOP

Zastaví běh programu; z promptu lze pokračovat příkazem `CONT`.

```basic
10 PRINT "Krok 1"
20 STOP
30 PRINT "Krok 2"
```

### 4.13 POKE

Zapíše hodnotu do paměti na zadanou adresu.
Příklady ovládání VIA, IRQ, joysticku a sedmisegmentovky na desce 11-2-1
jsou v [manuálech hardware](../../hardware/README.md#manuály-systémů).

```basic
10 POKE 40960, 255
```

PicoVGA lze z BASICu ovládat přímo přes registry, například:

```basic
10 POKE $C0F6,7
20 POKE $C0F7,128
30 POKE $C0F0,65
40 END
```

Tím se nastaví bílá barva, smaže obrazovka a vypíše `A`. BASIC `PRINT`
zůstává na sériové konzoli; pro výstup na VGA použij `VPRINT` níže. VFS
zařízení `PICO` a jeho assemblerové API nejsou z BASICu přímo dostupné.
Časování delších zápisů na PicoVGA je nutné ověřit na skutečné desce; bit
READY není handshake. Registry popisuje [dokumentace PicoVGA](../../hardware/picovga/PicoVGA-dokumentace.md#adresování).

### 4.14 CLR / RUN v programu

`CLR` vynuluje proměnné a řídicí zásobníky, program ponechá. `RUN` restartuje
program od prvního řádku a vynuluje proměnné.

```basic
900 IF A$<>" " THEN GOTO 900
910 CLR:RUN
```

### 4.15 PicoVGA textové příkazy

Standardní PicoVGA na V11 má textový terminál 40×25 a 16 programovatelných
spritů 16×16.
Nemá bitmapový režim obrazovky ani zvuk; registry VIC-II/SID proto nelze
použít beze změny. Sprity se ovládají přes `POKE $C0F0` podle
[dokumentace PicoVGA](../../hardware/picovga/PicoVGA-dokumentace.md). Experimentální firmware pro
PGA2350 může podporovat 256 sprite ID; jejich skutečné vykreslení a časování
je nutné ověřit na hardwaru.
BASIC nabízí tyto textové příkazy:

```basic
10 VCLS
20 VCOLOR 7,0
30 VLOCATE 10,5
40 VPRINT "AHOJ";65
50 VPUT 20,10,64
```

- `VCLS` smaže obrazovku a vrátí kurzor na začátek
- `VCOLOR popredi[,pozadi]` nastaví barvy 0–7; bez pozadí zachová současné
- `VLOCATE x,y` nastaví souřadnice kurzoru (`x=0..39`, `y=0..24`)
- `VPRINT` vypíše text/výrazy na PicoVGA; koncové `;` potlačí nový řádek
- `VPUT x,y,kod` zapíše jeden znak do zadané buňky

`GET A$` načte znak z ACIA bez čekání; pokud znak není k dispozici, nastaví
proměnnou na prázdný znak. Porovnání řetězců podporuje `=` a `<>`.

### 4.16 DATA / READ

`DATA` uvádí číselné konstanty a `READ` je při běhu programu postupně přiřazuje
jedné proměnné. Hodnoty mohou být desítkové, hexadecimální nebo binární. Každý příkaz
`DATA` musí začínat na samostatném číslovaném řádku.

```basic
10 FOR I=1 TO 4:READ B:POKE $0200+I,B:NEXT I
20 DATA 1,128
30 DATA 3,$FF
```

Pořadí čtení je pořadí příkazů `DATA` v programu a pořadí hodnot v každém
seznamu. Při vyčerpání hodnot BASIC vypíše `?OUT OF DATA`.

## 5. Výrazy

### 5.1 Operátory

Podporované operátory:

- `+` sčítání
- `-` odčítání / unární negace
- `*` násobení
- `/` dělení
- `^` celočíselná mocnina s nezáporným exponentem (asociativní zprava)
- `AND` a `OR` bitové operace nad 16bitovými hodnotami

Výsledek mocniny přetéká stejně jako ostatní 16bitové aritmetické operace.
Záporný exponent vyvolá `?RANGE ERROR`.

### 5.2 Porovnání

Podporované porovnání:

- `=` rovnost
- `<>` nerovnost
- `<` menší
- `>` větší
- `<=` menší nebo rovno
- `>=` větší nebo rovno

Porovnání vrací `0` pro nepravdu a `1` pro pravdu.

### 5.3 Závorky

```basic
10 PRINT (2 + 3) * 4
```

### 5.4 PEEK

Načte bajt z paměti na dané adrese.

```basic
10 PRINT PEEK(1024)
```

Poznámka: `PEEK` vrací 8bitovou hodnotu a horní byte je nulový.

### 5.5 INT / RND / řetězcové funkce

- `INT(výraz)` vrátí výraz beze změny; veškerá aritmetika je celočíselná
- `RND(N)` pro kladné `N` vrací celé číslo `0..N-1`, jinak vyvolá `?RANGE ERROR`.
  Dřívější zápis `INT(RND(1)*N)` vrací vždy 0; nahraď ho za `RND(N)`
- `CHR$(výraz)` vytvoří jeden znak pro `PRINT`, `VPRINT` a řetězcové porovnání
- `LEN(řetězec)` vrátí délku v bajtech
- `ASC(řetězec)` vrátí první bajt; prázdný řetězec vyvolá `?RANGE ERROR`
- `MID$(řetězec,od[,počet])` vrátí část od pozice 1 až 255; vynechaný počet
  znamená zbytek řetězce. Počet musí být 0 až 255.

```basic
10 A=1+RND(38)
20 VPRINT CHR$(65)
```

`RND` používá opakovatelný pseudonáhodný generátor se seedem při vstupu do
BASICu. Plovoucí desetinná aritmetika obecně podporována není.

### 5.6 TICKS()

`TICKS()` vrací aktuální 16bitový počet systémových tiků od spuštění OS.
Tiky mají nominálně 10 ms a čítač se přetáčí po 65536 ticích. BASIC ukládá
hodnoty se znaménkem, takže hodnoty `$8000..$FFFF` vypisuje záporně.
Rozdíl počítadel se počítá modulo 65536; pro kladný znaménkový výsledek měř
interval kratší než 32768 tiků.

```basic
10 A=TICKS():WAIT 10:B=TICKS()
20 PRINT B-A
```

## 6. Priorita operátorů

Priorita je následující (od nejnižší po nejvyšší):

1. `OR`
2. `AND`
3. porovnání
4. `+` a `-`
5. `*` a `/`
6. `^`
7. unární `-` a primární výrazy

## 7. Chyby a hlášky

Chyba vždy zastaví program. BASIC vypíše jednu z těchto hlášek:

- `?SYNTAX ERROR` — špatný syntax
- `?UNDEFINED LINE` — neexistující řádek pro `GOTO`, `GOSUB`, `IF`
- `?RANGE ERROR` — hodnota, index nebo délka mimo povolený rozsah, nebo nedostatek
  místa pro pole a řetězce
- `?NESTING` — víc než 8 vnořených `FOR`, `WHILE` nebo `GOSUB`
- `?NO DEVICE` — příkaz potřebuje PicoVGA a žádná karta neodpovídá
- `?LINE TOO LONG` — zadaný řádek je delší než 80 znaků
- `?NEXT WO FOR` — `NEXT` bez odpovídajícího `FOR`
- `?WEND WO WHILE` — `WEND` bez odpovídajícího `WHILE`
- `?RET WO GOSUB` — `RETURN` bez `GOSUB`
- `?DIV/0` — dělení nulou
- `?PROG FULL` — programová paměť je plná
- `?OUT OF DATA` — příkaz `READ` nemá další hodnotu `DATA`
- `Not found.` — soubor pro `LOAD` na RAMDisku neexistuje
- `?FILE NAME` — chybí nebo je neplatné jméno souboru (1–8 znaků)
- `?SD PATH` — chybí nebo je neplatná cesta; musí začínat `/`
- `?BAD FILE` — soubor neobsahuje platný BASIC program
- `?RAMDisk full`, `?INVALID RAMDISK`, `?CLOSE FILES FIRST` — chyby RAMDisku
- `?SD ERROR` — chyba karty; s dodatkem `?NO DEVICE`, když chybí

`RENUM` a `AUTO` hlásí neplatný výsledek jako `?RANGE ERROR`.

- `?CAN'T CONTINUE` — není pozastavený program pro příkaz `CONT`

## 8. Příklad programu

```basic
10 REM Jednoduchý program
20 INPUT "Zadej cislo: ", A
30 IF A > 0 THEN 60
40 PRINT "Cislo je zaporne"
50 GOTO 70
60 PRINT "Cislo je kladne"
70 END
```

Hru využívající PicoVGA sprity pro V11 ukazuje
[space_defender.bas](../../examples/basic/space_defender.bas).
Ovládání přijímá přes ACIA: `WASD` pohyb, mezerník střelba.
Uživatel potvrdil funkční běh hry na reálném BigBoardu 11-1-1 s PicoVGA na
CS15; tato zkouška ověřuje konkrétní hru, nikoli libovolné časování všech zápisů.

## 9. Praktické poznámky

- BASIC je určený pro jednoduché skripty a testování
- jde o podporovanou podmnožinu příkazů ve stylu MS BASIC, ne úplnou
  implementaci MS BASIC
- je vhodný pro práci s pamětí, jednoduchými rutinnami a obsluhou vstupu/výstupu
- programy jsou uloženy jako textové řádky s číslem řádku a nulovým terminátorem

## 10. Shrnutí

Nejčastější konstrukce jsou:

```basic
10 PRINT "Text"
20 INPUT A
30 IF A > 0 THEN 50
40 GOTO 60
50 FOR A = 1 TO 5
60 NEXT
70 WHILE A < 3
80 WEND
90 END
```
