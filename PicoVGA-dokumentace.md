# PicoVGA: dokumentace firmwaru

Dokumentace odpovídá zdrojovým souborům v adresáři [VGA](VGA/).
PicoVGA je textový VGA terminál pro počítač s procesorem 65C02 a deskou
Waveshare RP2040-Zero. Hexadecimální čísla jsou v tomto dokumentu označena
prefixem `$`.

## Stav a důležitá omezení

- Terminál má 40 sloupců a 25 řádků, barvu textu a pozadí pro každou buňku,
  blikající kurzor, automatický posun obrazovky a grafické znaky.
- Znaková sada je vlastní kombinací ASCII, některých řídicích kódů podobných
  PETSCII a vlastní grafické sady. **Není ověřena jako úplně kompatibilní
  s PETSCII.**
- Zápis znaků, barvy, grafické znaky a přímý zápis do VRAM/CRAM byly
  vyzkoušeny na zařízení. Dlouhodobá spolehlivost a maximální rychlost
  přístupů nejsou ověřeny.
- Čtení registrů je experimentální. Zejména automatický posun při opakovaném
  čtení `$C0F3` není spolehlivě ověřen.
- Firmware nastavuje RP2040 na 252 MHz, což je přetaktování nad specifikaci.
  Stabilita není zaručena.
- Časování a bezpečné přepínání směru datové sběrnice nebyly prokázány
  měřením. Při pozdní odpovědi čtení může vzniknout riziko kolize. Nastavení
  GPIO na 4 mA **není proudová ochrana** proti kolizi. Před dlouhodobým
  provozem je nutné ověřit zapojení a časování na skutečném zařízení.
- Firmware podporuje 16 programovatelných spritů 16 × 16 v jednobarevném i
  vícebarevném režimu a nahrávatelné znaky. Uživatel potvrdil běh ASM
  vizuálního testu na BigBoardu 11-1-1 při 4 MHz se stabilními 16 sprity.
  Tento test nedokazuje dlouhodobou spolehlivost ani maximální rychlost
  sběrnice. Bitmapový režim, HDMI a zvuk nejsou implementovány.


## Hardware a piny

Signály označené `/` jsou aktivní v logické nule. Datové a řídicí signály
na straně RP2040 musí mít odpovídající 3,3V úrovně; 5V sběrnici 65C02
nepřipojujte přímo k GPIO RP2040.

| GPIO RP2040 | Funkce |
|---|---|
| GP0–GP7 | D0–D7, obousměrná datová sběrnice přes převodník úrovní |
| GP8–GP10 | A0–A2, výběr jednoho z osmi registrů |
| GP11 | `/MEM_R`, signál `LV_R` v současném zapojení |
| GP12 | `/CS`, výběr zařízení |
| GP13 | `/MEM_W`, zápis |
| GP14 | VGA HSYNC |
| GP15 | VGA VSYNC |
| GP16 | Vestavěná adresovatelná RGB LED desky |
| GP26 | VGA červená, podle definice firmwaru |
| GP27 | VGA zelená |
| GP28 | VGA modrá, podle definice firmwaru |
| GP29 | `/RESET` |

Popsané zapojení sběrnice používá 74LVC4245A se stranou A pro 5 V a stranou B
pro 3,3 V. Směr a povolení převodníku jsou řízeny externími signály. Konkrétní
zapojení i časové rezervy je nutné ověřit podle skutečného schématu a měřením;
samotná tato tabulka nezaručuje bezpečnost zapojení.

Výstup RGB je tříbitový: každá ze tří složek má jeden bit, tedy osm přímých
barev. Skutečné barvy závisejí na zapojení výstupu. Při dosavadním testování
vypadalo, že červený a modrý kanál mohou být prohozené.

VGA signál odpovídá přibližně 640 × 480 při 60 Hz. Znaky používají matici
8 × 8, roztaženou vodorovně i svisle na 16 × 16 obrazových bodů. Textová
oblast má 640 × 400 bodů a nad ní a pod ní je 40řádkový barevný okraj.
Barva okraje odpovídá aktuálnímu pozadí v registru `$C0F6`.

Logický obraz pro sprity má 320 × 240 bodů. Textová a dlaždicová oblast
zabírá `X=0–319`, `Y=20–219`; každý znak tvoří 8 × 8 logických bodů.
Souřadnice sprite jsou vztažené k levému hornímu rohu celého logického
obrazu, nikoli k hornímu okraji textu.

### Generování obrazu

Core 0 zpracovává zápisy ze sběrnice; core 1 připravuje obraz po řádcích
do dvou střídavých bufferů. Výstup řádku zajišťují PIO a DMA. Při
nastaveném systémovém taktu 252 MHz vycházejí návrhové hodnoty:

| Parametr | Hodnota |
|---|---:|
| Takt VGA PIO | 25,2 MHz |
| Řádek | 800 taktů, přibližně 31,75 µs |
| Snímek | 525 řádků, přibližně 16,67 ms |
| Obnovovací frekvence | přibližně 60 Hz |

Nejde o naměřenou rezervu procesoru. Při přetížení rendereru nebo problému
se sběrnicí nemusí obraz zůstat správný ani synchronizovaný.

### Stavová LED

Aktuální zdrojový kód nastavuje LED na GP16 tak, aby přibližně každých
0,53 sekundy střídala zelenou a zhasnutý stav. Je řízena pomocí PWM a DMA.
Jde o indikaci běhu generátoru obrazu, **ne** o kontrolu správnosti sběrnice.
Tato verze byla sestavena; její chování na desce a případný vliv na časování
ještě musí být ověřeny.

## Adresování

Příklady předpokládají dekódování zařízení na `$C0F0`. Firmware používá pouze
A0–A2, a proto se jeho osm registrů opakuje každých osm adres všude, kde
externí dekodér aktivuje `/CS`. Skutečný rozsah zrcadlení tedy závisí na
dekodéru počítače.

| Adresa | Název | Zápis | Čtení |
|---|---|---|---|
| `$C0F0` | DATA / STATUS | Terminál nebo bajt grafického příkazu | Stav |
| `$C0F1` | ADDR_LO | Dolní bajt adresy VRAM/CRAM | Dolní bajt adresy |
| `$C0F2` | ADDR_HI | Horní bity adresy a výběr paměti | Horní bity adresy a výběr paměti |
| `$C0F3` | MEM_DATA | Data vybrané paměti a posun adresy | Data vybrané paměti; plánovaný posun adresy |
| `$C0F4` | CURSOR_X | Sloupec kurzoru 0–39 | Sloupec kurzoru |
| `$C0F5` | CURSOR_Y | Řádek kurzoru 0–24 | Řádek kurzoru |
| `$C0F6` | COLOR | Aktuální barva textu a pozadí | Aktuální hodnota registru |
| `$C0F7` | CONTROL | Řízení a vymazání obrazovky | Aktuální řídicí hodnota |

### `$C0F0`: zápis terminálu a stav

Zápis odešle znak, řídicí kód nebo bajt grafického příkazu popsaného níže.
Není-li právě přijímán grafický příkaz, zobrazitelný znak se zapíše na místo
kurzoru s aktuálním atributem a kurzor se posune doprava. Na konci řádku
přejde na začátek dalšího; při překročení spodního okraje se obraz posune
nahoru.

Při čtení:

| Bit | Význam |
|---|---|
| 7 | `READY`, v současné implementaci trvale 1 |
| 0 | Orientační indikace vertikálního zatemnění |
| 1–6 | 0 |

`READY` není skutečný signál obsazení ani potvrzení přijetí zápisu. Nedokazuje,
že je možné bez ztrát zapisovat libovolnou rychlostí. Stav VBLANK se odvozuje
od právě připravovaného řádku, ne od přesně změřené polohy monitoru.

### `$C0F1–$C0F3`: obrazová paměť

Pozice buňky se počítá:

```text
adresa = Y × 40 + X
X = 0 až 39
Y = 0 až 24
adresa = 0 až 999
```

`$C0F1` nastavuje bity 0–7 adresy. V `$C0F2`:

| Bit | Význam |
|---|---|
| 0–1 | Bity 8–9 adresy |
| 2–6 | Zápis se ignoruje; při čtení 0 |
| 7 | 0 = znaková paměť VRAM; 1 = barevná paměť CRAM |

Příklad: pozice `X=0`, `Y=16` má adresu 640 = `$280`:
`$C0F1 = $80`, `$C0F2 = $02` pro VRAM nebo `$82` pro CRAM.

Zápis do `$C0F3`:

- Ve VRAM zapíše znak **a současně jeho atribut** podle aktuálního `$C0F6`
  a bitu inverze v `$C0F7`.
- V CRAM zapíše přímo celý bajt atributu, bez změny znaku.
- Posune adresu o jednu buňku; po 999 pokračuje od nuly.
- Adresy 1000–1023 lze nastavit, ale zápis se ignoruje a další adresa se
  vrátí na 0. Předem připravené čtení pro tyto adresy vrací 0.

Čtení `$C0F3` je připravováno pomocí PIO a DMA. Firmware se následně pokouší
adresu posunout, ale rychlá opakovaná čtení mohou vrátit zastaralá data nebo
ztratit posun. Připravené hodnoty nejsou atomickým snapshotem všech registrů.
Nespoléhejte zatím na čtení jako na ověřené rychlé rozhraní.

Přímý zápis řídicího kódu do VRAM **neprovede** jeho funkci. Při vykreslení
mají hodnoty `$00–$1F` a `$80–$9F` bez vlastní definice bitmapu samých nul;
po nahrání vlastní dlaždice se vykreslí její bitmapa. Atribut nebo kurzor
může buňku invertovat.

### `$C0F4–$C0F5`: kurzor

Zápis do `$C0F4` přijímá hodnoty 0–39, zápis do `$C0F5` hodnoty 0–24.
Hodnota mimo rozsah se ignoruje. Pozice je vztažená k levému hornímu rohu
textové oblasti. Změna kurzoru nemění obsah paměti.

### `$C0F6`: aktuální barvy

```text
bit  7    6 5 4    3    2 1 0
     -    pozadí   -    text
```

```text
hodnota = barva_textu + 16 × barva_pozadí
```

| Číslo | Bity 2–0 (BGR) | Zamýšlená barva |
|---:|:---:|---|
| 0 | 000 | černá |
| 1 | 001 | červená |
| 2 | 010 | zelená |
| 3 | 011 | žlutá |
| 4 | 100 | modrá |
| 5 | 101 | purpurová |
| 6 | 110 | tyrkysová |
| 7 | 111 | bílá |

Nejnižší bit ovládá GP26, prostřední GP27 a nejvyšší GP28. Výsledné fyzické
barvy závisejí na kabeláži. Hodnota `67` (`$43`) znamená podle firmwaru žlutý
text na modrém pozadí.

Registr uchovává i ostatní zapsané bity, ale pro tvorbu barevného atributu se
používají jen bity 0–2 a 4–6. Inverze se řídí bitem 1 registru `$C0F7`;
bit 3 registru `$C0F6` ji nezapíná. Změna barvy se vztahuje na nové znaky,
nikoli zpětně na stávající buňky. Zároveň mění barvu horního a dolního okraje.

### `$C0F7`: řízení

| Bit | Funkce |
|---|---|
| 0 | Povolení blikajícího kurzoru |
| 1 | Inverze nově zapisovaných znaků |
| 2 | CR automaticky přejde na další řádek |
| 3–6 | Hodnota se uchovává, aktuálně bez funkce |
| 7 | Při zápisu vymazání obrazovky; jako řídicí bit se neuchovává |

Zápis `$80` pouze vymaže obrazovku a zachová řídicí registr. Jiné hodnoty
s nastaveným bitem 7 nejprve vymažou obrazovku a následně nastaví bity 0–6.
Například zápis `$85` vymaže obrazovku a nastaví řízení na `$05`.

Inverze se ukládá do atributu každého nově zapsaného znaku. Blikající kurzor
dočasně invertuje buňku na pozici kurzoru při vykreslování.

### Reset

Po zapnutí firmware vymaže obrazovku a vypíše úvodní text. Při detekci
aktivního `/RESET` nastaví barvu `$02`, řízení `$05`, adresu paměti 0 a výběr
VRAM, vymaže obrazovku a nastaví kurzor na `0,0`. Také skryje všechny sprity,
ukončí rozpracovaný grafický příkaz a obnoví původní znakovou sadu. Po resetu
sprity před dalším použitím znovu nahrajte. Detekce resetu se provádí
v programové smyčce; není garantována jako okamžitá při trvalé zátěži zápisy.

## VRAM a CRAM

Každá paměť má 1000 bajtů. VRAM obsahuje kód znaku, CRAM atribut:

```text
bit 7     6 5 4     3       2 1 0
    -     pozadí    inverze text
```

Bit 7 se při vykreslování nepoužívá. Přímý zápis do CRAM umožňuje upravit
barvu i inverzi již existujícího znaku. Například `$17` je bílý text na
červeném pozadí; `$1F` přidává inverzi.

Vymazání obrazovky vyplní VRAM mezerami, CRAM aktuálními barvami **bez
inverze** a nastaví kurzor na `0,0`. Při scrollování se první řádek odstraní,
ostatní řádky VRAM i CRAM se přesunou o řádek nahoru a poslední se vyplní
mezerami v aktuálních barvách bez inverze.

## Sprity

Firmware má 16 nezávislých spritů 16 × 16, číslovaných 0–15. Podporuje původní
jednobarevný formát i nativní vícebarevný formát s průhledností. Souřadnice
jsou v rozlišení 320 × 240 a jeden pixel sprite se na VGA zobrazí jako
2 × 2 fyzické pixely. Sprite se kreslí nad textem i nad okrajem obrazovky.
Při překrytí má sprite s vyšším číslem přednost.
Povolené souřadnice označují levý horní roh. Část sprite mimo pravý nebo
dolní okraj je oříznuta; záporné souřadnice nejsou podporovány.

Sprity se ovládají posíláním bajtů do `$C0F0`; zapojení ani GPIO se nemění.
Bajt `$1B` (ESC) zahájí příkaz. Během posílání příkazu jsou všechny následující
bajty interpretovány jako jeho parametry, ne jako text. Pošlete vždy celý
příkaz ve správném pořadí. Příjem nemá časový limit ani potvrzení; při
neúplném příkazu zůstanou další bajty `$C0F0` jeho parametry. Samotné
vymazání obrazovky příjem neukončí. Pro obnovení lze použít `/RESET`.
Neznámý opcode se spolu s úvodním ESC spotřebuje a přijímač se vrátí do
klidového stavu.

Příkaz sprite s číslem mimo `0–15`, `X_HI` větším než 1, souřadnicí `X`
mimo `0–319` nebo `Y` mimo `0–239` se po přijetí celého paketu ignoruje bez
chybového hlášení, a to i při požadavku na skrytí. Barva jednobarevného sprite
používá pouze dolní tři bity zadané hodnoty.

Nahrání bitmapy a zobrazení sprite:

| Pořadí | Hodnota                      | Význam                                             |
| -------: | ---------------------------- | --------------------------------------------------- |
|        1 | `$1B`                      | Začátek příkazu                                 |
|        2 | `1`                        | Nahrát bitmapu a atributy                          |
|        3 | `0–15`                    | Číslo sprite                                      |
|     4–5 | `X_LO`, `X_HI`           | X souřadnice `X_LO + 256 × X_HI`, rozsah 0–319 |
|        6 | `Y`                        | Y souřadnice, rozsah 0–239                        |
|        7 | `0–7`                     | Barva                                               |
|    8–39 | 32 bajtů                    | Bitmapa po řádcích, dva bajty na řádek         |
|       40 | `0` nebo nenulová hodnota | Skrýt / zobrazit sprite                            |

V každém řádku bitmapy je nejlevější bod bit 7 prvního bajtu; následuje bit 6
až bit 0 a potom bity 7 až 0 druhého bajtu. Nová bitmapa se zpřístupní po
přijetí celého příkazu, nikoli synchronně se snímkem. Rychlé opakované
přepisování může kolidovat s vykreslováním.

Vícebarevná bitmapa se nahrává příkazem `$1B,3`:

| Pořadí | Hodnota | Význam |
|---:|---|---|
| 1 | `$1B` | Začátek příkazu |
| 2 | `3` | Nahrát vícebarevnou bitmapu |
| 3 | `0–15` | Číslo sprite |
| 4–5 | `X_LO`, `X_HI` | X souřadnice `X_LO + 256 × X_HI` |
| 6 | `Y` | Y souřadnice |
| 7–134 | 128 bajtů | 4 bity na pixel, po řádcích |
| 135 | `0` nebo nenulová hodnota | Skrýt / zobrazit sprite |

Každý bajt obsahuje dva pixely: levý v horním nibblu, pravý v dolním. Index
`0` je průhledný; indexy `1–8` zobrazí osm hardwarových barev v pořadí
0–7. Indexy `9–15` jsou rezervované a vykreslí se jako průhledné.
Vícebarevný formát používá 128 bajtů na bitmapu; pro staré programy zůstává
jednobarevný příkaz `1` beze změny.

Příkaz pro přesun nebo skrytí již nahraného sprite zachová bitmapu i její barvy:

| Pořadí | Hodnota                      | Význam                                        |
| -------: | ---------------------------- | ---------------------------------------------- |
|        1 | `$1B`                      | Začátek příkazu                            |
|        2 | `2`                        | Změnit pozici / viditelnost                   |
|        3 | `0–15`                    | Číslo sprite                                 |
|     4–5 | `X_LO`, `X_HI`           | X souřadnice ve stejném formátu jako výše |
|        6 | `Y`                        | Y souřadnice                                  |
|        7 | `0` nebo nenulová hodnota | Skrýt / zobrazit sprite                       |

Například lze poslat nahrání sprite 0 na pozici `100,60` v bílé barvě takto:

```basic
10 POKE $C0F0,27
20 POKE $C0F0,1
30 POKE $C0F0,0
40 POKE $C0F0,100
50 POKE $C0F0,0
60 POKE $C0F0,60
70 POKE $C0F0,7
80 POKE $C0F0,1:POKE $C0F0,128:POKE $C0F0,3:POKE $C0F0,192
90 POKE $C0F0,7:POKE $C0F0,224:POKE $C0F0,15:POKE $C0F0,240
100 POKE $C0F0,31:POKE $C0F0,248:POKE $C0F0,63:POKE $C0F0,252
110 POKE $C0F0,127:POKE $C0F0,254:POKE $C0F0,255:POKE $C0F0,255
120 POKE $C0F0,255:POKE $C0F0,255:POKE $C0F0,127:POKE $C0F0,254
130 POKE $C0F0,63:POKE $C0F0,252:POKE $C0F0,31:POKE $C0F0,248
140 POKE $C0F0,15:POKE $C0F0,240:POKE $C0F0,7:POKE $C0F0,224
150 POKE $C0F0,3:POKE $C0F0,192:POKE $C0F0,1:POKE $C0F0,128
160 POKE $C0F0,1
```

Program nahraje jednoduchý diamant. Pro přesun téhož sprite na `120,60` bez
změny bitmapy a barvy pošlete bajty `27,2,0,120,0,60,1` do `$C0F0`.

### Nahrávatelné znaky

Každý z 256 kódů lze nahradit vlastní jednobitovou dlaždicí 8 × 8.
Odešlete do `$C0F0` bajty `27,4,kód,r0,r1,r2,r3,r4,r5,r6,r7`.
Každý `r` je jeden řádek shora dolů, bit 7 je vlevo. Barvy a inverzi určuje
atribut příslušné buňky CRAM stejně jako u běžného znaku. Chcete-li zobrazit
i kódy, které terminál považuje za řídicí, zapište je přímo do VRAM.

Příkaz `27,5,kód` vrátí původní znak; `/RESET` vrátí všechny původní znaky.
Vymazání obrazovky vlastní znaky nemaže. Nahrání se projeví až po úplném
příkazu, ale není synchronizované s celým snímkem; rychlé opakované změny
mohou kolidovat s vykreslováním. Změna definice ovlivní všechny buňky
s daným kódem.

Příklad nahrání dlaždice a jejího umístění do VRAM je v
[ASM vizuálním testu](tools/picovga_galaxian/galaxian.asm). Dlaždici zapisuje
přes VRAM, protože terminálový zápis kódu 1 by místo zobrazení ignoroval.

Nejde o samostatný hardwarový tile engine: pozadí tvoří jedna mřížka
40 × 25 buněk, každá se dvěma barvami. Plynulý pixelový posun pozadí,
další vrstvy ani detekce kolizí nejsou implementovány.

### Měření doby vykreslení

Počet 16 je softwarový limit, nikoli ověřená záruka 60 Hz. Pro měření lze
v samostatném diagnostickém sestavení nastavit volný GPIO, například:

```bat
cmake -S VGA -B build-VGA-waveshare_rp2040_zero -DPICOVGA_RENDER_PROFILE_PIN=17
cmake --build build-VGA-waveshare_rp2040_zero
```

Použijte stejnou konfiguraci SDK a překladače jako při běžném sestavení.
Před připojením sondy ověřte, že zvolený pin je na konkrétní desce dostupný
a elektricky volný. Ve smyčce generátoru je během volání rendereru na pinu
vysoký impuls; počáteční příprava řádku 0 před spuštěním smyčky se neměří.
Měřte jeho maximální délku i polohu vůči HSYNC při současné zátěži sběrnice.
Jmenovitá perioda řádku je asi 31,75 µs, ale samotná délka impulsu pod touto
hodnotou ještě nezaručuje splnění všech termínů DMA ani správný obraz.
Diagnostika sama přidává malou režii. Impulsy nejsou ve výchozím sestavení.
Pro jejich vypnutí nastavte `-DPICOVGA_RENDER_PROFILE_PIN=` a sestavte znovu.

[ASM vizuální test](tools/picovga_galaxian/README.md) používá základní adresu
`$C0F0`, jednu vlastní dlaždici a až 16 průhledných vícebarevných spritů.
Počet `N` začíná na 1; přes ACIA jej lze měnit klávesami `+`/`-`. Test je
určen pro vizuální kontrolu souběhu dlaždic a spritů, nikoli jako důkaz
rychlosti 65C02 nebo spolehlivosti sběrnice. Pokud obraz ztratí stabilitu,
zastavte test a zaznamenejte `N` i takt CPU. `READY` zůstává trvale nastavené
a nezajišťuje řízení toku.
Uživatel potvrdil stabilní běh při 4 MHz a `N=16`; nejde o měření maximální
rychlosti sběrnice ani dlouhodobé spolehlivosti.

## Řídicí kódy pro zápis do `$C0F0`

| Hex | Dec | Funkce |
|---|---:|---|
| `$05` | 5 | Bílý text |
| `$08` | 8 | Backspace: posun vlevo a smazání znaku |
| `$0A` | 10 | LF: další řádek; sloupec se nemění |
| `$0C` | 12 | Vymazání obrazovky a HOME |
| `$0D` | 13 | CR: sloupec 0; pokud je zapnutý auto-LF, také další řádek |
| `$11` | 17 | Kurzor dolů; na posledním řádku scroll |
| `$12` | 18 | Inverze nových znaků zapnout |
| `$13` | 19 | HOME: kurzor `0,0` |
| `$14` | 20 | Smazání předchozího znaku, stejně jako `$08` |
| `$1B` | 27 | Začátek grafického příkazu pro sprite nebo vlastní znak |
| `$1C` | 28 | Červený text |
| `$1D` | 29 | Kurzor doprava; na konci přechod na další řádek |
| `$1E` | 30 | Zelený text |
| `$1F` | 31 | Modrý text |
| `$80–$87` | 128–135 | Barva pozadí 0–7; vlastní rozšíření PicoVGA |
| `$90` | 144 | Černý text |
| `$91` | 145 | Kurzor nahoru, nejvýše na první řádek |
| `$92` | 146 | Inverze nových znaků vypnout |
| `$93` | 147 | Vymazání obrazovky a HOME |
| `$9C` | 156 | Purpurový text |
| `$9D` | 157 | Kurzor vlevo; na začátku řádku přechod na předchozí |
| `$9E` | 158 | Žlutý text |
| `$9F` | 159 | Tyrkysový text |

Ostatní neuvedené kódy z rozsahů `$00–$1F` a `$80–$9F` se při zápisu do
terminálu ignorují, pokud právě neprobíhá příjem grafického příkazu.
Na souřadnici `0,0` backspace zůstane na místě a smaže tuto buňku.
Při CR se zapnutým auto-LF neposílejte navíc LF, pokud nechcete přejít
o další řádek.

## Mapa znaků

Tabulky uvádějí původní znakovou sadu. Vlastní definice jednotlivých kódů
mají při vykreslování přednost.

### ASCII `$20–$7F`

Tabulka uvádí 16 kódů na řádek; sloupce jsou nízké hexadecimální číslice
`0–F`. `SP` je mezera. `$7F` je v tomto fontu plný blok, nikoli mazání.

```text
     0  1  2  3  4  5  6  7  8  9  A  B  C  D  E  F
$2x SP  !  "  #  $  %  &  '  (  )  *  +  ,  -  .  /
$3x  0  1  2  3  4  5  6  7  8  9  :  ;  <  =  >  ?
$4x  @  A  B  C  D  E  F  G  H  I  J  K  L  M  N  O
$5x  P  Q  R  S  T  U  V  W  X  Y  Z  [  \  ]  ^  _
$6x  `  a  b  c  d  e  f  g  h  i  j  k  l  m  n  o
$7x  p  q  r  s  t  u  v  w  x  y  z  {  |  }  ~  blok
```

### Grafické znaky `$A0–$FF`

Sloupec „řádky“ uvádí přesný obraz znaku jako osm hexadecimálních bajtů shora
dolů. V každém bajtu je bit 7 vlevo, bit 0 vpravo; 1 znamená barvu textu,
0 barvu pozadí. Při inverzi se jejich význam obrátí. Názvy jsou orientační;
vždy rozhoduje bitmapa ve [font8x8.h](VGA/font8x8.h). HL/HP/DL/DP znamená
horní levý / horní pravý / dolní levý / dolní pravý.

| Hex | Dec | Řádky bitmapy | Popis |
|---|---:|---|---|
| `$A0` | 160 | `00 00 00 00 00 00 00 00` | prázdný |
| `$A1` | 161 | `F0 F0 F0 F0 F0 F0 F0 F0` | levá polovina |
| `$A2` | 162 | `00 00 00 00 FF FF FF FF` | dolní polovina |
| `$A3` | 163 | `FF 00 00 00 00 00 00 00` | horní linka |
| `$A4` | 164 | `00 00 00 00 00 00 00 FF` | dolní linka |
| `$A5` | 165 | `C0 C0 C0 C0 C0 C0 C0 C0` | levá čtvrtina |
| `$A6` | 166 | `AA 55 AA 55 AA 55 AA 55` | šachovnice |
| `$A7` | 167 | `03 03 03 03 03 03 03 03` | pravá čtvrtina |
| `$A8` | 168 | `00 00 00 00 AA 55 AA 55` | dolní šachovnice |
| `$A9` | 169 | `80 C0 E0 F0 F8 FC FE FF` | trojúhelník DL |
| `$AA` | 170 | `0F 0F 0F 0F 0F 0F 0F 0F` | pravá polovina |
| `$AB` | 171 | `18 18 18 1F 1F 18 18 18` | T-spoj vpravo |
| `$AC` | 172 | `00 00 00 00 0F 0F 0F 0F` | čtvrtblok DP |
| `$AD` | 173 | `18 18 18 1F 1F 00 00 00` | roh DL |
| `$AE` | 174 | `00 00 00 F8 F8 18 18 18` | roh HP |
| `$AF` | 175 | `00 00 00 00 00 00 FF FF` | dolní čtvrtina |
| `$B0` | 176 | `00 00 00 1F 1F 18 18 18` | roh HL |
| `$B1` | 177 | `18 18 18 FF FF 00 00 00` | T-spoj nahoru |
| `$B2` | 178 | `00 00 00 FF FF 18 18 18` | T-spoj dolů |
| `$B3` | 179 | `18 18 18 F8 F8 18 18 18` | T-spoj vlevo |
| `$B4` | 180 | `C0 C0 C0 C0 C0 C0 C0 C0` | svislá čára vlevo |
| `$B5` | 181 | `E0 E0 E0 E0 E0 E0 E0 E0` | svislá čára 3/8 vlevo |
| `$B6` | 182 | `0E 0E 0E 0E 0E 0E 0E 0E` | svislá čára 3/8 vpravo |
| `$B7` | 183 | `FF FF 00 00 00 00 00 00` | horní čtvrtina |
| `$B8` | 184 | `FF FF FF 00 00 00 00 00` | horní 3/8 |
| `$B9` | 185 | `00 00 00 00 00 FF FF FF` | dolní 3/8 |
| `$BA` | 186 | `03 03 03 03 03 03 03 03` | svislá čára vpravo |
| `$BB` | 187 | `00 00 00 00 F0 F0 F0 F0` | čtvrtblok DL |
| `$BC` | 188 | `F0 F0 F0 F0 0F 0F 0F 0F` | čtvrtbloky HL a DP |
| `$BD` | 189 | `18 18 18 F8 F8 00 00 00` | roh DP |
| `$BE` | 190 | `0F 0F 0F 0F 00 00 00 00` | čtvrtblok HP |
| `$BF` | 191 | `F0 F0 F0 F0 00 00 00 00` | čtvrtblok HL |
| `$C0` | 192 | `00 00 00 FF FF 00 00 00` | vodorovná čára |
| `$C1` | 193 | `18 3C 7E FF FF DB 18 3C` | piky |
| `$C2` | 194 | `18 18 18 18 18 18 18 18` | svislá čára |
| `$C3` | 195 | `00 00 00 FF FF 00 00 00` | vodorovná čára |
| `$C4` | 196 | `00 FF 00 00 00 00 00 00` | vodorovná čára, řádek 1 |
| `$C5` | 197 | `00 00 FF 00 00 00 00 00` | vodorovná čára, řádek 2 |
| `$C6` | 198 | `00 00 00 00 FF 00 00 00` | vodorovná čára, řádek 4 |
| `$C7` | 199 | `30 30 30 30 30 30 30 30` | svislá čára, sloupce 2–3 |
| `$C8` | 200 | `0C 0C 0C 0C 0C 0C 0C 0C` | svislá čára, sloupce 4–5 |
| `$C9` | 201 | `00 00 00 03 0C 18 18 18` | zaoblený roh HL |
| `$CA` | 202 | `18 18 18 0C 03 00 00 00` | zaoblený roh DL |
| `$CB` | 203 | `18 18 18 30 C0 00 00 00` | zaoblený roh DP |
| `$CC` | 204 | `18 18 18 1F 1F 00 00 00` | roh DL |
| `$CD` | 205 | `C0 60 30 18 0C 06 03 01` | úhlopříčka |
| `$CE` | 206 | `03 06 0C 18 30 60 C0 80` | opačná úhlopříčka |
| `$CF` | 207 | `00 00 00 C0 30 18 18 18` | zaoblený roh HP |
| `$D0` | 208 | `00 00 00 00 00 FF 00 00` | vodorovná čára, řádek 5 |
| `$D1` | 209 | `00 3C 7E 7E 7E 7E 3C 00` | plný kruh |
| `$D2` | 210 | `00 00 00 00 00 00 FF 00` | vodorovná čára, řádek 6 |
| `$D3` | 211 | `00 66 FF FF FF 7E 3C 18` | srdce |
| `$D4` | 212 | `60 60 60 60 60 60 60 60` | svislá čára, sloupce 1–2 |
| `$D5` | 213 | `00 00 00 03 0C 18 18 18` | oblouk HL |
| `$D6` | 214 | `C3 66 3C 18 18 3C 66 C3` | kříž X |
| `$D7` | 215 | `00 3C 42 42 42 42 3C 00` | prázdný kruh |
| `$D8` | 216 | `18 3C 3C 7E FF 7E 18 3C` | kříže, karetní symbol |
| `$D9` | 217 | `06 06 06 06 06 06 06 06` | svislá čára, sloupce 5–6 |
| `$DA` | 218 | `18 3C 7E FF FF 7E 3C 18` | kára, diamant |
| `$DB` | 219 | `18 18 18 FF FF 18 18 18` | kříž |
| `$DC` | 220 | `AA 55 AA 55 00 00 00 00` | horní šachovnice |
| `$DD` | 221 | `18 18 18 18 18 18 18 18` | svislá čára |
| `$DE` | 222 | `00 7E 24 24 24 24 26 00` | pí |
| `$DF` | 223 | `FF FE FC F8 F0 E0 C0 80` | trojúhelník HL |
| `$E0` | 224 | `00 00 00 00 00 00 00 00` | prázdný |
| `$E1` | 225 | `F0 F0 F0 F0 F0 F0 F0 F0` | levá polovina |
| `$E2` | 226 | `FF FF FF FF 00 00 00 00` | horní polovina |
| `$E3` | 227 | `FF 00 00 00 00 00 00 00` | horní linka |
| `$E4` | 228 | `00 00 00 00 00 00 00 FF` | dolní linka |
| `$E5` | 229 | `FF FF FF FF FF FF FF FF` | plný blok |
| `$E6` | 230 | `CC CC 33 33 CC CC 33 33` | hrubá šachovnice |
| `$E7` | 231 | `01 03 07 0F 1F 3F 7F FF` | trojúhelník DP |
| `$E8` | 232 | `FF 7F 3F 1F 0F 07 03 01` | trojúhelník HP |
| `$E9` | 233 | `80 C0 E0 F0 F8 FC FE FF` | trojúhelník DL |
| `$EA` | 234 | `0F 0F 0F 0F 0F 0F 0F 0F` | pravá polovina |
| `$EB` | 235 | `18 3C 7E 18 18 18 18 00` | šipka nahoru |
| `$EC` | 236 | `18 18 18 18 7E 3C 18 00` | šipka dolů |
| `$ED` | 237 | `10 30 7E FF 7E 30 10 00` | šipka doleva |
| `$EE` | 238 | `08 0C 7E FF 7E 0C 08 00` | šipka doprava |
| `$EF` | 239 | `0F 0F 0F 0F F0 F0 F0 F0` | čtvrtbloky HP a DL |
| `$F0` | 240 | `FF FF FF FF 0F 0F 0F 0F` | tři čtvrtbloky, bez DL |
| `$F1` | 241 | `FF FF FF FF F0 F0 F0 F0` | tři čtvrtbloky, bez DP |
| `$F2` | 242 | `F0 F0 F0 F0 FF FF FF FF` | tři čtvrtbloky, bez HP |
| `$F3` | 243 | `0F 0F 0F 0F FF FF FF FF` | tři čtvrtbloky, bez HL |
| `$F4` | 244 | `00 00 00 FF 00 FF 00 00` | dvojitá vodorovná čára |
| `$F5` | 245 | `24 24 24 24 24 24 24 24` | dvojitá svislá čára |
| `$F6` | 246 | `00 00 00 3F 20 27 24 24` | dvojitý roh HL |
| `$F7` | 247 | `00 00 00 FC 04 E4 24 24` | dvojitý roh HP |
| `$F8` | 248 | `24 24 27 20 3F 00 00 00` | dvojitý roh DL |
| `$F9` | 249 | `24 24 E4 04 FC 00 00 00` | dvojitý roh DP |
| `$FA` | 250 | `24 24 27 20 27 24 24 24` | dvojité T vpravo |
| `$FB` | 251 | `24 24 E4 04 E4 24 24 24` | dvojité T vlevo |
| `$FC` | 252 | `00 00 00 FF 00 E7 24 24` | dvojité T dolů |
| `$FD` | 253 | `24 24 E7 00 FF 00 00 00` | dvojité T nahoru |
| `$FE` | 254 | `24 24 E7 00 E7 24 24 24` | dvojitý kříž |
| `$FF` | 255 | `FF FF FF FF FF FF FF FF` | plný blok |

Například srdce `$D3` (`211`) má obraz:

```text
........
.##..##.
########
########
########
.######.
..####..
...##...
```

## Příklady v BASICu

Příklady předpokládají, že konkrétní BASIC podporuje hexadecimální zápis `$`
a příkazy `POKE`, `FOR` a `NEXT`. Před zadáním nového programu použijte
`NEW`, aby nezůstaly staré řádky. Příklady znaků a barev počítají s původní
znakovou sadou a výchozím řízením `$05` po zapnutí nebo resetu.

### Sedm barevných srdcí a text

```basic
10 POKE $C0F6,0
20 POKE $C0F0,147
30 FOR C=1 TO 7
40 POKE $C0F6,C
50 POKE $C0F0,211
60 NEXT C
70 POKE $C0F6,67
80 POKE $C0F0,65
90 POKE $C0F0,66
100 POKE $C0F0,67
```

### Zápis na konkrétní pozici přes kurzor

```basic
10 POKE $C0F6,7
20 POKE $C0F4,10
30 POKE $C0F5,5
40 POKE $C0F0,65
```

Vypíše bílé `A` na souřadnici `10,5`. Pozadí je černé.

### Přímý zápis a změna barvy buňky

```basic
10 POKE $C0F6,7
20 POKE $C0F1,128
30 POKE $C0F2,2
40 POKE $C0F3,86
50 POKE $C0F3,211
60 POKE $C0F1,129
70 POKE $C0F2,130
80 POKE $C0F3,23
```

Do buněk `0,16` a `1,16` zapíše `V` a srdce. Potom přes CRAM nastaví
srdci bílý text na červeném pozadí podle logických barev firmwaru.
Barva na monitoru může být jiná při prohozeném zapojení RGB.

### Test scrollování

```basic
10 POKE $C0F7,5
20 POKE $C0F6,7
30 POKE $C0F0,147
40 FOR C=65 TO 94
50 POKE $C0F0,C
60 POKE $C0F0,13
70 NEXT C
```

Program zapíše 30 znaků pod sebe, a tím překročí výšku 25 řádků.

## Sestavení a nahrání

Soubor [build.bat](build.bat) používá aktuálně tyto cesty:

- Pico SDK: `C:\pico-sdk-2.3.1`
- ARM GCC: `C:\arm-none-eabi\bin`
- CMake a Ninja musí být dostupné v `PATH`.
- Skript vyhledává Visual Studio C++ Build Tools a nastaví jejich prostředí.

V PowerShellu v kořenovém adresáři projektu:

```powershell
.\build.bat
```

Zvolte `2` nebo `V` a potvrďte Enterem. Výsledkem je
`build-VGA-waveshare_rp2040_zero\pet_vga.uf2`. Pokud SDK, překladač nebo
nástroje máte jinde, upravte cesty ve skriptu.

Pro nahrání připojte desku v režimu BOOTSEL a zkopírujte soubor UF2 na
zobrazený disk RP2040. Po restartu by se měl objevit úvodní text.

## Přehled zdrojů

| Soubor | Obsah |
|---|---|
| [main.c](VGA/main.c) | Inicializace a spuštění obou jader |
| [registers.c](VGA/core/registers.c) | Registry a stav video paměti |
| [terminal.c](VGA/core/terminal.c) | Terminálové a řídicí kódy |
| [video_memory.c](VGA/core/video_memory.c) | VRAM, CRAM a nahrávatelné znaky |
| [sprites.c](VGA/core/sprites.c) | Příjem grafických příkazů a data spritů |
| [renderer.c](VGA/graphics/renderer.c) | Sestavení řádku textu a spritů |
| [vga.c](VGA/hardware/vga.c) | VGA PIO a DMA, volitelné měření rendereru |
| [bus.c](VGA/hardware/bus.c) | Inicializace a obsluha sběrnice, reset |
| [status_led.c](VGA/hardware/status_led.c) | PWM a DMA stavové LED |
| [font8x8.h](VGA/font8x8.h) | Bitmapy ASCII a grafických znaků |
| [vga.pio](VGA/vga.pio) | VGA synchronizace a výstup RGB |
| [bus_65c02.pio](VGA/bus_65c02.pio) | PIO programy pro čtení a zápis sběrnice |
| [CMakeLists.txt](VGA/CMakeLists.txt) | Sestavení VGA firmwaru |
| [build.bat](build.bat) | Výběr a sestavení projektů VGA, busmon nebo ACIA |
