# PicoVGA: dokumentace firmwaru

Toto je programátorská příručka ke sběrnicovému firmwaru pro 65C02:
[VGA-2040](https://github.com/BerretW/picovga/tree/main/VGA-2040/) (Waveshare) a [VGA-2350](https://github.com/BerretW/picovga/tree/main/VGA-2350/)
(Olimex PICO2-XXL a Pimoroni PGA2350). Osm registrů má stejné offsety;
zapojení desek se liší. `$` označuje hexadecimální číslo.

Pro ovladač začněte [mapou registrů](#adresování); pro grafické příkazy
viz [formát paketů](#sprity). Na PGA2350 používejte `pet_vga.uf2` (256 spritů).
Samostatný
`pga2350_av_test.uf2` sběrnici neobsluhuje: jeho 512 barev a stereo tóny
nejsou další režimy registru COLOR ani příkazy pro zvuk.

## Stav a důležitá omezení

- Terminál má 40 sloupců a 25 řádků, barvu textu a pozadí pro každou buňku,
  blikající kurzor, automatický posun obrazovky a grafické znaky.
- Znaková sada je vlastní kombinací ASCII, některých řídicích kódů podobných
  PETSCII a vlastní grafické sady. **Není ověřena jako úplně kompatibilní
  s PETSCII.**
- Zápis znaků, barvy, grafické znaky a přímý zápis do VRAM/CRAM byly
  vyzkoušeny na zařízení. Dlouhodobá spolehlivost a maximální rychlost
  přístupů nejsou ověřeny.
- Na PGA2350 prošel [test čtení a zápisu](https://github.com/BerretW/picovga/blob/main/examples/vga2350-rw.bas)
  pětkrát za sebou (COLOR, VRAM, CRAM včetně přechodu přes buňku 255)
  a prošel i [vizuální zátěžový test](https://github.com/BerretW/picovga/blob/main/examples/stress-test.bas).
  Nejde o ověření maximální rychlosti ani o výsledek testu 256 překryvů.
  Na RP2040 není automatický posun při rychlém opakovaném čtení spolehlivě ověřen.
- Firmware nastavuje RP2040 na 252 MHz, což je přetaktování nad specifikaci.
  Stabilita není zaručena.
- Časování a bezpečné přepínání směru datové sběrnice nebyly prokázány
  měřením. Při pozdní odpovědi čtení může vzniknout riziko kolize. Nastavení
  GPIO na 4 mA **není proudová ochrana** proti kolizi. Před dlouhodobým
  provozem je nutné ověřit zapojení a časování na skutečném zařízení.
- Firmware podporuje nahrávatelné znaky a sprity 16 × 16 v jednobarevném
  i vícebarevném režimu: na PGA2350 256 ID, na ostatních profilech 16 ID.
  Na prototypu byly ověřeny také sprity s paletami a A4 bitmapa a šest
  vrstev s paralaxou. Počet ID nezaručuje časovou rezervu pro jejich
  současné vykreslení.
- Uživatel prohlásil ověřený firmware A5 pro PGA2350 za stabilní. Potvrdil
  funkční zvuk, vrstvy a SD; dlouhodobá spolehlivost a provoz při všech
  kombinacích zátěže ověřeny nejsou. Stabilní soubor je přesnou kopií
  testovaného sestavení a v metadatech proto stále nese `A5-dev`.
  Vývojová verze A6 přidává transformace spritů a dotaz na kolizi dvou
  spritů podle neprůhledných pixelů. Dosud nebyla ověřena na desce.
  HDMI není implementováno.


## Hardware a piny

Následující tabulka pinů a popis LED platí pro **RP2040-Zero**.
Pro PGA2350 viz [mapa pinů nosné desky](https://github.com/BerretW/picovga/blob/main/docs/HARDWARE_PROFILES.md#pimoroni-pga2350).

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

Příklady předpokládají dekódování zařízení na `$C0F0`. Na PGA2350 vybírají
A0–A3 jeden ze 16 registrů uvnitř `DEV_2`; A4 ani A5 nejsou součástí čísla
registru. U ostatních profilů vybírají A0–A2 jen osm registrů. Mimo aktivní
`/CS` zařízení neodpovídá. Hostitelský dekodér musí vybírat celé používané okno.

`BA` je základ vybraný dekodérem hostitele (na PGA2350 signál `DEV_2`).
Všechny přístupy jsou **jednobajtové**. Pro jinou bázi změňte `BA`, ne offsety.

| Port | Příklad | Název | Zápis (`POKE` / `STA`) | Čtení (`PEEK` / `LDA`) |
|---|---|---|---|---|
| `BA+0` | `$C0F0` | DATA / STATUS | Jeden znak terminálu, řídicí kód nebo bajt ESC paketu | Stav: bit 7 READY, bit 0 VBLANK; **ne** poslední zapsaný znak |
| `BA+1` | `$C0F1` | ADDR_LO | Bity 0–7 adresy buňky | Dolní bajt aktuální adresy |
| `BA+2` | `$C0F2` | ADDR_HI | Bity 0–1 = horní dva bity adresy; bit 7: 0 VRAM, 1 CRAM | Horní bity aktuální adresy a výběr paměti |
| `BA+3` | `$C0F3` | MEM_DATA | Znak do VRAM (nastaví i atribut) nebo atribut do CRAM; posune adresu | Bajt vybrané buňky; následuje posun adresy |
| `BA+4` | `$C0F4` | CURSOR_X | Sloupec 0–39; mimo rozsah beze změny | Aktuální sloupec |
| `BA+5` | `$C0F5` | CURSOR_Y | Řádek 0–24; mimo rozsah beze změny | Aktuální řádek |
| `BA+6` | `$C0F6` | COLOR | PGA2350: bity 0–3 = index textu, bity 4–7 = index pozadí; ostatní profily používají bity 0–2 a 4–6 | Uložený bajt barvy |
| `BA+7` | `$C0F7` | CONTROL | Bit 0 = kurzor, 1 = inverze, 2 = automatický LF po CR, 7 = vymazat | Uložené bity 0–6; bit 7 je vždy 0 |

**Rozšíření standardního sběrnicového firmwaru PGA2350:**

| Port | Příklad | Název | Zápis | Čtení |
|---|---|---|---|---|
| `BA+8` | `$C0F8` | SPR_ID | Vybere ID a načte jeho současné X, Y a viditelnost; zahodí nepotvrzené změny | Naposledy zadané ID |
| `BA+9` | `$C0F9` | SPR_X_LO | Dolní bajt pracovní souřadnice X | Pracovní dolní bajt |
| `BA+10` | `$C0FA` | SPR_X_HI | Horní bajt pracovní souřadnice X (platný 0 nebo 1) | Pracovní horní bajt |
| `BA+11` | `$C0FB` | SPR_Y | Pracovní souřadnice Y | Pracovní Y |
| `BA+12` | `$C0FC` | SPR_VISIBLE | 0 = skrýt, nenulová hodnota = zobrazit | Pracovní viditelnost (0/1) |
| `BA+13` | `$C0FD` | SPR_APPLY / STATUS | Jen zápis 1 potvrdí X, Y a viditelnost najednou, bez změny bitmapy | Výsledek posledního výběru nebo potvrzení: 0 OK, 1 neplatné ID, 2 poloha mimo obraz |
| `BA+14` | `$C0FE` | RESPONSE_BANK | 0 = SPR_MAX_ID (výchozí), 1 = stav grafiky, 2 = načtený bajt, 3 = čas rendereru. A5 přidává 4–6 = SD, 7 = audio, 8 = diagnostika sběrnice. A6 přidává 9–10 pro transformace spritů a 11 pro výsledek kolize. | Obsah vybrané banky; v bance 0 vždy 255 |
| `BA+15` | `$C0FF` | TEXT_PALETTE / API_ID | Vybere jednu textovou paletu 0–15; jiný zápis se ignoruje | `$A6` (166), `$A5` (165) nebo starší `$A4` (164), nikoli ID zvolené palety |

Detekce: na známé bázi nejprve **pouze přečtěte** `BA+15`. Ve starém
osmiregistrovém firmwaru může jít o alias CONTROL (bit 7 = 0), nikoli
o bezpečné místo pro zkušební zápis. Na nedekódované adrese nelze podle
čtení otevřené sběrnice zařízení spolehlivě identifikovat.

Příklad: `POKE BA+8,5` vybere sprite 5, `POKE BA+11,96` připraví nové Y
a `POKE BA+13,1` ho přesune bez změny X a viditelnosti. Výsledek přečtete
jako `PEEK(BA+13)`. Rozsahy X=0–319 a Y=0–239 se kontrolují při potvrzení;
při chybě se žádný sprite nezmění. Neplatné ID zruší předchozí výběr a
pracovní pole vynuluje. Po resetu je vybráno ID 0. Čtení horních osmi portů
nemá vedlejší účinky; zejména `BA+11` už není alias MEM_DATA.
Pro zkoušku použijte [test šestnácti portů](https://github.com/BerretW/picovga/blob/main/examples/pga2350-ports.bas).

**První zápis a čtení bez kurzoru** (BASIC; při jiné bázi změňte řádek 10):

```basic
10 BA=49392
20 POKE BA+6,7
30 POKE BA+1,0:POKE BA+2,0
40 POKE BA+3,65
50 POKE BA+1,0
60 PRINT PEEK(BA+3)
```

Na VGA se do první buňky zapíše bílé `A` na černém pozadí; konzole má vypsat
`65`. Řádek 50 vrací ukazatel na buňku 0, protože zápis ho posunul na 1.
Ukazatel paměti není pozice kurzoru. Při plnění obou pamětí zapisujte
**nejdřív znaky a potom atributy**, jinak zápis znaku přepíše vlastní atribut.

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

Běžný firmware RP2350 vrací při čtení `$C0F3` předem připravený bajt z PIO;
po čtení jádro obslouží požadavek na posun a připraví další buňku stejné
paměti. Po buňce 999 následuje 0. Čtení ostatních portů adresu neposouvá.
Sekvenční `PEEK` byly ověřeny v BASICu, nikoli při maximálním taktu ve
smyčce assembleru. Připravené hodnoty nejsou atomickým snímkem všech registrů.

Přímý zápis řídicího kódu do VRAM **neprovede** jeho funkci. Při vykreslení
mají hodnoty `$00–$1F` a `$80–$9F` bez vlastní definice bitmapu samých nul;
po nahrání vlastní dlaždice se vykreslí její bitmapa. Atribut nebo kurzor
může buňku invertovat.

### `$C0F4–$C0F5`: kurzor

Zápis do `$C0F4` přijímá hodnoty 0–39, zápis do `$C0F5` hodnoty 0–24.
Hodnota mimo rozsah se ignoruje. Pozice je vztažená k levému hornímu rohu
textové oblasti. Změna kurzoru nemění obsah paměti.

### `$C0F6`: aktuální barvy

Na PGA2350 API `$A3` se používají **všechny bity** (`BBBBFFFF`); viz níže.
Následující rozložení a pravidla pro osm přímých barev platí pro ostatní profily.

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

Na RP2040-Zero nejnižší bit ovládá GP26, prostřední GP27 a nejvyšší GP28. Výsledné fyzické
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

Na PGA2350 se při zápisu inverzního znaku uloží atribut s prohozenými
indexy; na ostatních profilech se do atributu uloží příznak inverze. Blikající kurzor
dočasně invertuje buňku na pozici kurzoru při vykreslování.

### Reset

Po zapnutí firmware vymaže obrazovku a vypíše úvodní text. Při detekci
aktivního `/RESET` nastaví barvu `$02`, řízení `$05`, adresu paměti 0 a výběr
VRAM, vymaže obrazovku a nastaví kurzor na `0,0`. Také skryje všechny sprity,
ukončí rozpracovaný grafický příkaz a obnoví původní znakovou sadu. Po resetu
sprity před dalším použitím znovu nahrajte. Detekce resetu se provádí
v programové smyčce; není garantována jako okamžitá při trvalé zátěži zápisy.

## VRAM a CRAM

Každá paměť má 1000 bajtů. VRAM obsahuje kód znaku, CRAM atribut. Na PGA2350
je CRAM `BBBBFFFF`, bez samostatného bitu inverze. Následující schéma
a příklad s `$1F` platí jen pro starší profily:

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

### Textové palety PGA2350

Standardní PGA2350 (od API `$A3`) používá pro text, vlastní znaky, kurzor,
pozadí, okraj i sprity tutéž tabulku. Výjimka pro přímé barvy se týká pouze
bitmapové vrstvy L0 (od API `$A4`). K dispozici je
16 nezávislých palet × 16 položek. Každá položka může být libovolná z 512
barev RGB333. Text v jednom snímku používá jednu paletu (max. 16 různých
barev textu včetně pozadí), nikoli všech 512 současně.

- `COLOR` i CRAM: `atribut = 16 × index_pozadí + index_popředí`, oba indexy
  0–15. Přímý zápis CRAM uloží bajt beze změny. Zápis znaku přes terminál či
  VRAM mu přiřadí aktuální atribut; inverze prohodí indexy. Například `$1F`
  nyní znamená popředí 15, pozadí 1. Kurzor indexy prohodí jen při vykreslení.
- **Definice jedné položky:** do `BA+0` pošlete postupně
  `$1B,$06,paleta,index,LO,HI`. Barva je slovo `$0RGB` s každým kanálem
  0–7; `LO=16×G+B`, `HI=R`. Například bílá: `$77,$07`; červená:
  `$00,$07`; modrá: `$07,$00`. Teprve úplný platný paket nahradí položku.
  Paleta/index mimo rozsah nebo nastavený rezervovaný bit způsobí ignorování
  celého paketu. Přijímač neúplného paketu stále čeká na zbylé bajty.
- **Přepnutí:** `POKE BA+15,P`. Při přípravě prvního řádku snímku firmware
  převezme celou tabulku barev najednou. Znaky již na obrazovce, vlastní glyfy,
  jejich pozadí i okraj proto používají stejnou paletu odshora dolů, bez
  přepisu VRAM/CRAM. Přepnutí textové palety nevybírá paletu spritů.
  Předefinování položky ale od dalšího snímku přebarví každý text i sprite,
  který danou paletu a index používá. Pro
  společnou výměnu více položek naplňte neaktivní paletu a pak ji vyberte.
- **Reset:** text i každý sprite začínají s paletou 0. Všech 16 palet má
  shodný výchozí obsah podle přehledu níže.
  Vymazání obrazovky palety neresetuje. Rozhraní neposkytuje čtení
  obsahu palet ani zvoleného ID; ovladač si je může uchovávat.

#### Výchozí barvy po restartu VGA

![Výchozí palety PGA2350: indexy 0–7 jsou černá, červená, zelená, žlutá, modrá, purpurová, azurová a bílá; indexy 8–15 tvoří osm stupňů šedi od černé po bílou.](https://raw.githubusercontent.com/BerretW/picovga/main/docs/pga2350-paleta-reset.svg)

Index patří do atributu `COLOR` nebo CRAM; hodnota `$0RGB` je barva dané
položky. Například index 9 odpovídá tmavě šedé `$0111`. Indexy 0 a 8
jsou po resetu oba černé, ale pixel s hodnotou 0 je u vícebarevného spritu
průhledný; pro černý pixel použijte 8.

Po resetu spusťte [pga2350-palettes.bas](https://github.com/BerretW/picovga/blob/main/examples/pga2350-palettes.bas).
Obraz nejprve tvoří písmena A v základních barvách a šedi. Popředí cykluje
po sloupcích, pozadí po řádcích; při shodě indexů písmeno není vidět.
Po zadání čísla se **tentýž obraz** přebarví do modrých a zelených odstínů.
Další vstup změní jen index 0 na červenou (včetně okraje). Poslední vstup
vrátí původní paletu. [Test portů](https://github.com/BerretW/picovga/blob/main/examples/pga2350-ports.bas) nyní
podporuje API 163 až 166; úspěšný průchod vypíše `PASS: 16 PORTS, MAX ID` a 255.

## Zvuk a SD (PGA2350, API A5 a A6)

Tato část platí pro **sběrnicový firmware PGA2350 API `$A5`** (165) a `$A6`
(166), nikoli
pro stabilní A4 ani pro samostatný AV test. Ověřte `PRINT PEEK(49407)`:
při výchozím `BA=49392` musí vrátit 165 nebo 166. Jinou adresu nastavte podle
dekodéru hostitele. Karta není nutná pro start,
obraz ani zvuk.

Na prototypu uživatel potvrdil funkční zvuk a vytvoření souboru SD testem.
Není tím prokázána kompatibilita všech karet, dlouhodobá spolehlivost ani
časové rezervy při všech kombinacích zátěže.

Rychlá navigace: [zapojení](#zapojení-a-bezpečnost) ·
[zvukové hlasy](#syntezátor-hlasy-a-stereo) ·
[zvukový BASIC příklad](#zvuk-obálka-a-příklady-paketů) ·
[stav SD a postup operace](#sd-režimy-stav-a-řízení-operace) ·
[příkazy SD](#sd-úplný-přehled-asynchronních-operací) ·
[soubory a adresáře](#sd-soubory-a-adresáře) ·
[chyby SD](#sd-chyby-a-obnova).

### Zapojení a bezpečnost

| Signál PGA2350 | Funkce |
|---|---|
| GP30, GP31 | PWM levý a pravý zvukový kanál |
| GP34 | SPI0 SCK karty |
| GP35 | SPI0 TX → MOSI/DI karty |
| GP32 | SPI0 RX ← MISO/DO karty |
| GP33 | CS karty, aktivní v nule |
| GND | Společná zem podle schématu nosné desky |

Použijte [schéma nosné desky](https://github.com/BerretW/picovga/blob/main/VGA-2350/pga2350_sch.png) a
[mapu pinů](https://github.com/BerretW/picovga/blob/main/docs/HARDWARE_PROFILES.md#pimoroni-pga2350). SD karta i její
signály musí pracovat s **3,3 V**; použijte externí pull-up CS. Firmware
nemá vstup detekce karty ani ochrany proti zápisu. Před výměnou kartu
softwarově uvolněte nebo odpojte svazek.

GP30 a GP31 jsou **PWM výstupy**, nikoli přímo výstupy pro reproduktor či
sluchátka. Připojte je přes odpovídající výstupní obvod podle schématu
k vhodnému zesilovači; nezačínejte s vysokou hlasitostí. Výsledný analogový
signál závisí na skutečném zapojení, filtrování a zesilovači.

### Společný formát paketů

Do `BA+0` se postupně zapisují jednotlivé bajty:

```text
27, skupina, op, N, data[0], ..., data[N-1]
```

`27` je ESC, skupina **9** označuje zvuk a **10** SD. `op` vybírá operaci
a `N` udává počet *datových* bajtů, nikoli délku celé zprávy. Čísla v této
kapitole jsou desítková, pokud není uvedeno jinak. Například
`27,9,5,1,1` má čtyřbajtovou hlavičku a jeden datový bajt.

16bitová a 32bitová čísla v datech jsou **little-endian**: nejprve nejnižší
bajt. Hodnota 440 je `184,1`, protože `440 = 184 + 256 × 1`. Pro číslo
123456 je pořadí bajtů `64,226,1,0`. Uvnitř dat je i hodnota 27 obyčejný
bajt. Paket se zpracuje až po přijetí všech `N` datových bajtů. Žádný jiný
producent ani terminál nesmí mezi jeho bajty vložit vlastní data. Neúplný
paket neopraví další ESC; pro přerušení použijte externí reset.

Stav nebo výsledek se čte výběrem banky: `POKE BA+14,banka`, pak
`PEEK(BA+14)`. Samotné čtení neposouvá kurzor výsledku. Po dokončení
programu vraťte banku 0. Zápis do `BA+15` stále vybírá *textovou paletu*;
čtení téhož registru vrací ID API.

### Syntezátor: hlasy a stereo

Syntezátor má šest hlasů 0–5, rozdělených do dvou skupin:

| Skupina | Hlasy | Společné prostředky |
|---:|---|---|
| 0 | 0, 1, 2 | generátor šumu 0 a obálka 0 |
| 1 | 3, 4, 5 | generátor šumu 1 a obálka 1 |

Každý hlas má vlastní frekvenci, levou a pravou hlasitost a příznaky tónu,
šumu a obálky. Základní tón je obdélníkový. Šum i obálku sdílejí všechny
hlasy příslušné skupiny, které je mají zapnuté. Možnostmi připomíná SAA1099,
ale **není s ním kompatibilní registry ani daty skladeb**. Nejde o WAV
přehrávač ani o přímý přenos uživatelských PCM vzorků.

| `op` | `N` | Data v pořadí | Význam |
|---:|---:|---|---|
| 0 | 0 | – | ALL_OFF: ztišit a vrátit výchozí nastavení syntezátoru |
| 1 | 5 | `hlas, Hz_LO, Hz_HI, stereo, příznaky` | Nastavení jednoho hlasu |
| 2 | 3 | `skupina, Hz_LO, Hz_HI` | Rychlost generátoru šumu skupiny |
| 3 | 4 | `skupina, tvar, krok_LO, krok_HI` | Nastavení a nové spuštění obálky |
| 4 | 1 | `skupina` | Znovuspuštění stávající obálky |
| 5 | 1 | `enable` | MASTER: 0 ztišit, 1 povolit výstup |

Pro hlas je přípustná frekvence 0–16000 Hz; **0 hlas vypne**, včetně šumu.
Šum má vlastní rychlost 1–16000 Hz, ale hlas používající šum musí mít
současně nastavenou nenulovou frekvenci. Vzorkování probíhá při 32 kHz;
nejvyšší nastavitelná frekvence tedy nemusí znít jako čistý analogový tón.

`stereo = levá + 16 × pravá`, obě hodnoty 0–15. Například 7 znamená
úroveň 7 vlevo a ticho vpravo, 112 naopak, 119 úroveň 7 v obou kanálech.
Hodnota 0 hlas umlčí v obou kanálech; 255 je maximální nastavení obou.
Hlasitost zesilovače nastavte nezávisle a začínejte nízko.

| Bit v `příznaky` | Hodnota | Význam |
|---:|---:|---|
| 0 | 1 | Obdélníkový tón |
| 1 | 2 | Šum skupiny |
| 2 | 4 | Násobit hlasitost společnou obálkou skupiny |

Hodnoty se sčítají: 1 = tón, 2 = šum, 3 = tón a šum, 5 = tón s obálkou,
6 = šum s obálkou, 7 = tón i šum s obálkou. Bez bitu 0 nebo 1 není
zdroj signálu, takže samotná hodnota 4 nic nehraje. Při kombinaci tónu a
šumu se oba signály míchají; nejde o další nezávislý hlas.

Po resetu i ALL_OFF je MASTER vypnutý a všechny frekvence a hlasitosti
hlasů jsou nulové. Výchozí rychlost obou šumů je 1000 Hz, výchozí obálka
je náběh s krokem 320 vzorků. `MASTER 0` ztiší výstup bez vymazání
nastavení hlasů; `MASTER 1` jej znovu povolí. ALL_OFF nastavení vymaže.

### Zvuk: obálka a příklady paketů

`tvar` je 0 náběh, 1 pokles, 2 trojúhelník. Přičtením 128 se tvar opakuje:
128, 129 nebo 130. Bez opakování zůstane obálka na koncové úrovni. Má
16 úrovní 0–15; trojúhelník stoupá a poté klesá. `krok` je 1–65535
vzorků při 32000 vzorcích za sekundu. Například 320 vzorků je 10 ms na
jeden krok, 1600 vzorků je 50 ms a patnáct kroků poklesu trvá přibližně
750 ms. Nastavení obálky i příkaz TRIGGER ji spouští pro *celou skupinu*.

Každý následující řádek je celý samostatný paket pro `BA+0`:

```text
27,9,0,0                    ALL_OFF
27,9,1,5,0,184,1,119,1      hlas 0: 440 Hz, levá 7, pravá 7, tón
27,9,5,1,1                  povolit MASTER
27,9,1,5,0,0,0,0,0          vypnout pouze hlas 0
27,9,5,1,0                  ztišit MASTER bez vymazání nastavení
```

Pro šum například nastavte `27,9,2,3,0,232,3` (skupina 0, 1000 Hz)
a hlas `27,9,1,5,0,184,1,119,2`. Pro tón s klesající obálkou nastavte
`27,9,3,4,0,1,64,6` (skupina 0, pokles, krok 1600) a potom hlas
`27,9,1,5,0,184,1,119,5`. K dalšímu spuštění obálky pošlete
`27,9,4,1,0`. Je-li MASTER vypnutý, povolte jej příkazem `27,9,5,1,1`.

Následující samostatný příklad pro Appartus BASIC zahraje 440 Hz do obou
kanálů, počká na číslo a zvuk vypne. Stav kontroluje po každém úplném
příkazu; nastavte nízkou hlasitost zesilovače.

```basic
10 BA=49392:A=PEEK(BA+15):IF A<>165 AND A<>166 THEN 900
20 POKE BA+14,7
30 POKE BA,27:POKE BA,9:POKE BA,0:POKE BA,0:GOSUB 700
40 POKE BA,27:POKE BA,9:POKE BA,1:POKE BA,5
50 POKE BA,0:POKE BA,184:POKE BA,1:POKE BA,119:POKE BA,1
60 GOSUB 700
70 POKE BA,27:POKE BA,9:POKE BA,5:POKE BA,1:POKE BA,1
80 GOSUB 700:PRINT "440 HZ. ENTER A NUMBER":INPUT K
90 POKE BA,27:POKE BA,9:POKE BA,0:POKE BA,0
100 POKE BA+14,0:END
700 POKE BA+14,7:S=PEEK(BA+14)
710 IF (S AND 15)=0 THEN RETURN
720 PRINT "AUDIO ERROR. STATUS";S
730 POKE BA,27:POKE BA,9:POKE BA,0:POKE BA,0
740 POKE BA+14,0:END
900 PRINT "PGA2350 API A5/A6 REQUIRED":END
```

### Zvuk: stav a hledání závady

V bance 7 je dolní čtveřice bitů **výsledek posledního úplného zvukového
příkazu**: 0 OK, 1 neznámá operace, 2 nesprávná délka, 3 neplatná hodnota.
Další platný zvukový příkaz hodnotu přepíše, proto po každém úplném
příkazu znovu vyberte banku 7 a stav při diagnostice přečtěte hned. Není
to potvrzení, že posluchač zvuk skutečně slyší.

Horní čtveřice je saturovaný čítač zjištěných opožděných audio bloků
0–15, nikoli přesný počet ztracených vzorků. Blok má 32 stereo vzorků,
tedy přibližně 1 ms. ALL_OFF čítač vynuluje, proto jej odečtěte **před**
ztišením tímto příkazem. `INT(PEEK(BA+14)/16)` po výběru banky 7 vypíše
čítač; `PEEK(BA+14) AND 15` získá chybu příkazu.

Je-li ticho, ověřte v tomto pořadí API 165 nebo 166, správnou bázi a banku 7, chybu
po každém příkazu, nenulovou frekvenci hlasu, jeho stereo úroveň, příznaky
a povolený MASTER. Šum potřebuje nenulovou frekvenci hlasu; klesající
obálka může být již na nule. Potom zkontrolujte výstupní obvod a zesilovač.
[Poslechový test](https://github.com/BerretW/picovga/blob/main/examples/pga2350-audio.bas) postupně zkouší kanály,
současné tóny a šum s obálkou; mezi kroky zadávejte číslo a Enter.

### SD: režimy, stav a řízení operace

SD podporuje dvě výlučná použití: **RAW** pro celé sektory a **FILE** pro
soubory na FAT16/FAT32. Nelze je současně vlastnit ani automaticky přepínat.
Než přejdete z RAW do FILE, proveďte RELEASE_RAW; opačně UNMOUNT.
Bezpečný první krok je PROBE, který zjistí kartu, ale nevezme vlastnictví.
Všechny sektory mají 512 bajtů. Karta se při startu automaticky neprohledává.

| Banka `BA+14` | Čtená hodnota |
|---:|---|
| 4 | Stav: bity 0–1 fáze, bity 2–3 vlastník, bit 7 odmítnutý paket/řízení |
| 5 | Číslo chyby služby; v IDLE, BUSY a DONE je 0 |
| 6 | Vybraný bajt výsledku nebo metadata; výběr se čtením neposouvá |

Fáze získáte jako `S AND 3`: 0 IDLE, 1 BUSY, 2 DONE, 3 ERROR. Vlastníka
získáte jako `S AND 12`: 0 NONE, 4 RAW, 8 FILE. Například 6 znamená DONE
s vlastníkem RAW, 10 DONE s vlastníkem FILE. Bit 7 (`S AND 128`) znamená,
že od posledního ACK byl některý SD paket nebo řídicí příkaz odmítnut;
nelze jej ignorovat a prohlásit celou posloupnost za úspěšnou.

Postup pro **každou** asynchronní operaci uvedenou níže:

1. Zkontrolujte IDLE a vhodného vlastníka; odešlete celý paket skupiny 10.
2. V bance 4 opakovaně čtěte fázi, dokud není DONE nebo ERROR. Operace
   může skončit dříve, než poprvé uvidíte BUSY; nevyžadujte jeho pozorování.
3. V DONE přečtěte potřebná metadata a data. V ERROR nejprve přečtěte banku
   5 a diagnostická metadata. Zkontrolujte také bit 7.
4. Teprve potom odešlete ACK `27,10,0,0`. ACK zahodí výsledek a chybu,
   vrátí IDLE a smaže bit 7; vlastníka ani rozpracovaný upload nemění.
5. Před další operací ověřte stav a vlastníka. Při dlouhém čekání by vlastní
   ovladač měl použít časový limit a oznámit chybu, nikoli čekat navždy.

Během BUSY se jiné **SD** pakety odmítají, neřadí se do fronty. V DONE
a ERROR zůstává výsledek zachován až do ACK; nová práce se také odmítá.
Grafické a zvukové pakety lze posílat samostatně, ale nikdy neprokládat
bajty dvou paketů. Banka je sdílená: před každým čtením vyberte tu správnou.

### SD: ovládání výsledku a metadata

Tyto čtyři příkazy skupiny 10 jsou **synchronní řízení terminálního
výsledku**, použitelné jen v DONE nebo ERROR. Po jejich odeslání se znovu
nečeká na BUSY/DONE:

| `op` | `N` | Data | Význam |
|---:|---:|---|---|
| 0 | 0 | – | ACK, zahodit výsledek a přejít do IDLE |
| 1 | 2 | `offset_LO, offset_HI` | Vybrat bajt výsledku na platném offsetu od 0 |
| 2 | 0 | – | Vybrat další bajt výsledku |
| 3 | 1 | `index` | Vybrat metadata; kurzor výsledku se nemění |

Po dokončení je v bance 6 zvolen první bajt výsledku, nebo 0, je-li
výsledek prázdný. CURSOR i NEXT musí zůstat v mezích délky výsledku;
nepřetáčejí se a neposkytují koncovou značku. Neplatné řízení nastaví
bit 7 a výběr nezmění. Po META je třeba pro čtení dat opět použít CURSOR
nebo NEXT. Příklady výběru a čtení:

```text
27,10,1,2,255,1    CURSOR na offset 511
27,10,3,1,0        META index 0: dolní bajt délky výsledku
```

Po každém příkazu znovu zvolte banku 6 a přečtěte ji. `N=2` u CURSOR počítá
oba bajty offsetu; `N=1` u META počítá jeden index.

| Index META | Význam |
|---:|---|
| 0, 1 | Délka dat výsledku, dolní a horní bajt |
| 2, 3 | Skutečně přenesený počet bajtů, dolní a horní bajt |
| 4 | Příznaky: bit 0 konec souboru, bit 1 konec adresáře |
| 5 | Původní návratový kód FatFs `FRESULT` |
| 6 | Podrobnost chyby SD přenosu |

Délku výsledku a počet přenesených bajtů neslučujte: například zápis může
vrátit počet, ale žádná výsledná data. Nulová délka sama o sobě neznamená
chybu ani konec souboru. Před ACK si uložte vše, co potřebujete.

### SD: úplný přehled asynchronních operací

V tabulce `u16` a `u32` znamenají 2 nebo 4 bajty od nejnižšího. `cesta`
jsou přímo její ASCII bajty, bez zakončovací nuly; `N` je počet těchto
bajtů. Pomlčka znamená `N=0`. Data výsledku jsou dostupná až v DONE.

| `op` | Název | Data | Vlastník před operací a výsledek |
|---:|---|---|---|
| 16 | PROBE | – | NONE; inicializace, výsledek = počet sektorů `u32`, zůstává NONE |
| 17 | CLAIM_RAW | – | NONE → RAW; nové ověření, výsledek = počet sektorů `u32` |
| 18 | RELEASE_RAW | – | RAW → NONE po synchronizaci |
| 19 | RAW_READ | `LBA:u32` | RAW; výsledek = 512 bajtů sektoru, počet 512 |
| 20 | RAW_WRITE | `LBA:u32` | RAW; zápis všech 512 připravených bajtů, počet 512 |
| 24 | BEGIN | – | RAW nebo FILE; zahájit nový prázdně označený upload |
| 25 | UPLOAD | `offset:u16, data[1..128]` | RAW nebo FILE; vložit část do 512bajtového bufferu |
| 32 | MOUNT | – | NONE → FILE; připojit FAT16/32, výsledek = počet sektorů `u32` |
| 33 | UNMOUNT | – | FILE → NONE; zavřít otevřený soubor/adresář a synchronizovat |
| 34 | OPEN_READ | cesta | FILE; otevřít existující soubor pro čtení od začátku |
| 35 | CREATE | cesta | FILE; vytvořit **nový** soubor pro zápis, existující nepřepsat |
| 36 | APPEND | cesta | FILE; otevřít pro přidávání, případně vytvořit |
| 37 | READ | `délka:u16` | FILE; číst 1–512 bajtů do výsledku, počet a EOF v metadatech |
| 38 | WRITE | `délka:u16` | FILE; zapsat prvních 1–512 připravených bajtů, počet v metadatech |
| 39 | SEEK | `pozice:u32` | FILE; absolutní pozice nejvýše na konec otevřeného souboru |
| 40 | SYNC | – | FILE; zapsat změny otevřeného souboru a synchronizovat kartu |
| 41 | CLOSE | – | FILE; synchronizovat a zavřít otevřený soubor |
| 42 | STAT | cesta | FILE; získat záznam existující položky |
| 43 | DIR_OPEN | cesta | FILE; otevřít procházení adresáře, včetně `/` |
| 44 | DIR_NEXT | – | FILE; další záznam, nebo příznak konce adresáře |
| 45 | DIR_END | – | FILE; ukončit procházení adresáře |
| 46 | REMOVE | cesta | FILE; nevratně smazat existující soubor |

Ke každému řádku tabulky patří výše uvedený postup IDLE → DONE/ERROR →
výsledek/diagnostika → ACK. `N` pro UPLOAD je `2 + počet datových bajtů`,
nejvýše 130. Následující seznam ukazuje celé pakety, ne jednu souvislou
zprávu; mezi řádky se musí čekat a potvrzovat:

```text
27,10,16,0                  PROBE
27,10,17,0                  CLAIM_RAW
27,10,19,4,0,0,0,0          RAW_READ sektoru LBA 0
27,10,18,0                  RELEASE_RAW
```

Po PROBE či CLAIM_RAW má výsledek čtyři bajty počtu sektorů. Appartus BASIC
počítá se znaménkovými 16bitovými hodnotami, proto bezpečně vypište všechny
čtyři bajty zvlášť, jako [SD test](https://github.com/BerretW/picovga/blob/main/examples/pga2350-sd.bas); nepokoušejte
se celý 32bitový počet složit do jedné jeho číselné proměnné.
RAW_READ LBA 0 kartu nemění. Bajty 510 a 511 bývají 85 a 170, ale nejsou
univerzálním důkazem správného nebo podporovaného souborového systému.

Následující samostatný příklad pro Appartus BASIC provede pouze PROBE.
Vypíše čtyři bajty kapacity v pořadí od nejnižšího, přečte diagnostiku při
chybě a potvrdí výsledek. Na kartu nezapisuje. Pro stručnost nemá časový
limit čekání; v hotovém ovladači jej doplňte.

```basic
10 BA=49392:A=PEEK(BA+15):IF A<>165 AND A<>166 THEN 900
20 POKE BA+14,4:S=PEEK(BA+14)
30 IF S<>0 THEN 910
40 POKE BA,27:POKE BA,10:POKE BA,16:POKE BA,0
50 POKE BA+14,4
60 S=PEEK(BA+14)
70 IF (S AND 3)<2 THEN 60
80 IF (S AND 128)<>0 THEN 800
90 IF (S AND 3)=3 THEN 850
100 PRINT "SECTOR COUNT BYTES, LOW TO HIGH:"
110 FOR X=0 TO 3
120 POKE BA,27:POKE BA,10:POKE BA,1:POKE BA,2
130 POKE BA,X:POKE BA,0
140 POKE BA+14,6:PRINT PEEK(BA+14)
150 NEXT X
160 POKE BA,27:POKE BA,10:POKE BA,0:POKE BA,0
170 POKE BA+14,0:END
800 PRINT "SD PACKET REJECTED":GOTO 850
850 POKE BA+14,5:E=PEEK(BA+14):PRINT "SD ERROR";E
860 POKE BA,27:POKE BA,10:POKE BA,3:POKE BA,1:POKE BA,5
862 POKE BA+14,6:PRINT "FATFS ERROR";PEEK(BA+14)
864 POKE BA,27:POKE BA,10:POKE BA,3:POKE BA,1:POKE BA,6
866 POKE BA+14,6:PRINT "SD DETAIL";PEEK(BA+14)
870 POKE BA,27:POKE BA,10:POKE BA,0:POKE BA,0
880 POKE BA+14,0:END
900 PRINT "PGA2350 API A5/A6 REQUIRED":END
910 POKE BA+14,0:PRINT "SD NOT IDLE OR IN USE":END
```

### SD: soubory a adresáře

Přístup je k jedinému svazku FAT16 nebo FAT32, s krátkými názvy **8.3**.
FAT12 a exFAT nejsou podporovány. Cesta musí začínat `/`, mít 1–96 ASCII
bajtů včetně `/` a používat komponenty 1–8 znaků, případně tečku a příponu
1–3 znaky. Jsou povolena písmena, číslice a znaky
``_-$~!#%&'()@^`{}``; písmena ve FAT nerozlišují velikost. Nejsou povoleny
mezery, prázdné komponenty, `.` a `..`, označení disku ani koncové `/`
kromě samotného kořene `/`. Názvy existujících položek vracené kartou jsou
v OEM CP437; dlouhé názvy se nepoužívají.

Například `/PGADEMO.TXT` má 12 bajtů a OPEN_READ je:

```text
27,10,34,12,47,80,71,65,68,69,77,79,46,84,88,84
```

Postup čtení: MOUNT → ACK → OPEN_READ → ACK → READ požadované délky →
v DONE zjistit délku a EOF → přečíst platné bajty → ACK. READ opakujte
podle potřeby. Pak CLOSE → ACK → UNMOUNT → ACK. READ může vrátit méně
bajtů, než bylo požadováno, včetně nuly; sledujte skutečnou délku a EOF
z META. Je-li nastaven EOF, úspěšné čtení skončilo na konci souboru.

Postup bezpečného vytvoření: MOUNT → CREATE → BEGIN → UPLOAD → WRITE →
SYNC → CLOSE → UNMOUNT; za každou asynchronní operací následuje její
výsledek a ACK. CREATE při existujícím jméně selže, soubor nepřepíše.
APPEND naopak zapisuje na konec, případně soubor vytvoří. Otevřen může
být jeden soubor; před změnou režimu čtení/zápis jej zavřete. APPEND
nepovoluje SEEK jinam než na konec. Současně může být otevřen jeden
iterátor adresáře.

STAT a DIR_NEXT vracejí záznam: bajt 0 atributy FAT (bit 4 je adresář),
bajty 1–4 velikost `u32` a od bajtu 5 krátký název o délce 1–12 bajtů.
Délku názvu zjistíte z délky výsledku minus 5; není zakončen nulou.
DIR_NEXT na konci vrátí příznak konce adresáře v META 4 a žádný záznam.
DIR_END ukončí iterátor. REMOVE vyžaduje uzavřený soubor i adresářový
iterátor, nepovoluje kořen ani smazání adresáře a při neexistujícím
souboru vrací chybu FatFs. Mazání souboru je nevratné; při výpadku či
chybě I/O není zaručen návrat do původního stavu. Firmware neumí
formátovat, přejmenovávat ani vytvářet nebo mazat adresáře; časové údaje
nepoužívají skutečné hodiny.

REMOVE je novější rozšíření A5: starší firmware se stejným API
ID `165` jej může odmítnout jako neznámou operaci. Pro mazání nahrajte
nově sestavený firmware; samotné API ID podporu REMOVE nepotvrzuje.

### SD: příprava zápisu a ochrana dat

Upload je sdílený pracovní buffer, **nikoli automatická cache zápisu**:
BEGIN označí všechny pozice za nedodané, UPLOAD dodá 1–128 bajtů na
offset `u16`. Rozsah musí skončit nejpozději na offsetu 511; části se
mohou překrývat. WRITE délky `n` vyžaduje dodané všechny bajty 0 až
`n-1`. RAW_WRITE vyžaduje všech 512 bajtů: například čtyři UPLOAD po
128 bajtech na offsety 0, 128, 256 a 384. Každý UPLOAD má `N=130`.

Zápis předaný zařízení nebo souborovému systému spotřebuje připravená
data i při chybě či částečném zápisu. Před dalším zápisem vždy znovu
BEGIN a UPLOAD; data z minulého čtení ani zápisu se automaticky nepovažují
za připravená. Operace jako READ, RAW_READ, úspěšné otevření či zavření,
STAT a DIR_NEXT pracovní oblast také používají nebo zneplatňují.
Po WRITE kontrolujte nejen chybu, ale i skutečný počet přenesených bajtů.

**RAW_WRITE přepisuje přímo sektor karty**, včetně případné tabulky oddílů,
FAT nebo uživatelských dat. Nezkoušejte jej na kartě s cenným obsahem;
použijte zálohu a samostatnou testovací kartu. Ani úspěšný zápis není
náhradou za SYNC/CLOSE/UNMOUNT nebo RELEASE_RAW před odpojením.
Reset, výpadek napájení a vytažení karty nejsou transakční návrat zpět:
i nepotvrzený zápis se již mohl částečně projevit. Při chybě jej automaticky
neopakujte.

### SD: chyby a obnova

| Banka 5 | Význam |
|---:|---|
| 0 | OK |
| 1 | Neznámá operace nebo nesprávný paket |
| 2 | Nesprávný vlastník / režim |
| 3 | Hodnota nebo rozsah mimo povolené meze |
| 4 | Chybějící či neúplný upload |
| 5 | Neplatná cesta |
| 6 | Soubor nebo adresář není otevřen, je již otevřen či má nesprávný režim |
| 7 | Chyba I/O; karta a otevřené prostředky byly zneplatněny |
| 8 | Chyba FatFs; podrobnost je `FRESULT` v META 5 |
| 9 | Připojený souborový systém není podporován |
| 10 | Není místo, zapsáno 0 bajtů |
| 11 | Částečný zápis; skutečný počet je v META 2–3 |
| 12 | REMOVE míří na adresář, nikoli soubor |

META 6 upřesňuje přenos SD: 0 OK, 1 nepřipraveno, 2 rozsah, 3 timeout,
4 chyba protokolu, 5 nepodporováno, 6 odmítnutá data, 7 zrušeno,
8 neplatný argument. Například chyba služby 8 a FatFs 8 při CREATE
znamená, že soubor již existuje; nedošlo k jeho nahrazení. Neúspěšný MOUNT
může místo toho uvést jiný FatFs kód, například nepodporovaný či
nerozpoznaný formát.

Časté hodnoty `FRESULT` v META 5: 4 soubor neexistuje, 5 neexistuje cesta,
6 neplatný název, 7 přístup zamítnut nebo plný adresář, 8 soubor existuje,
13 nebyl nalezen platný FAT svazek. Nezaměňujte je s číslem chyby služby
v bance 5 ani s detailním kódem SD v META 6.

V ERROR nejprve zapište diagnostiku a skutečný počet, potom ACK. Chyba I/O
zahodí vlastníka, otevřené prostředky i upload; pro další práci je nutný
nový PROBE, CLAIM_RAW nebo MOUNT. U ostatních chyb si po ACK ověřte
vlastníka: může zůstat FILE nebo RAW a vyžadovat UNMOUNT či RELEASE_RAW.
Karta nemá spolehlivý asynchronní příznak přítomnosti: její vytažení se
projeví až dalším PROBE nebo neúspěšným I/O.

### SD: BASIC test a kontrola na zařízení

[SD test](https://github.com/BerretW/picovga/blob/main/examples/pga2350-sd.bas) zjistí kapacitu, přečte sektor 0
bez zápisu a vypíše položky kořenového adresáře jako `[FILE]` a `[DIR]`.
Výpis nepřechází do podadresářů; znaky mimo tisknutelné ASCII zobrazuje
jako `?`. Po 15 položkách lze výpis pokračovat volbou `1` nebo ukončit
volbou `0`. Poté zjistí, zda existuje `/PGADEMO.TXT`:

- `0` ukončí test bez změny souborů.
- `1` vytvoří soubor s 12 znaky `A`; pokud již existuje, nejprve
  požádá o potvrzení jeho smazání.
- `2` u existujícího souboru nabídne jeho smazání po dalším potvrzení.

Potvrzení `1` na otázku `DELETE /PGADEMO.TXT?` soubor **nevratně smaže**;
jiná odpověď akci zruší. Přepis je smazání a nové vytvoření, **není
atomický**: chyba nebo výpadek mohou zanechat soubor smazaný či neúplný.
Zálohujte data a používejte testovací kartu. Stejnojmenný adresář test
nesmaže. K mazání a přepisu je nutný A5 firmware s REMOVE nebo A6.

Po vytvoření test provede SYNC, CLOSE a UNMOUNT, svazek znovu připojí a
obsah porovná. Očekávaný výsledek je `SYNC, REMOUNT AND READBACK OK`;
karta se fyzicky nevyjímá. Při chybě test vypíše číslo operace, chybu
služby, FatFs a SD detail a podle vlastníka se pokusí prostředky uvolnit.
Uživatel potvrdil funkčnost firmwaru na prototypu; podrobný rozsah
hardwarové zkoušky mazání a přepisu nebyl zaznamenán.

### Společná zátěž obrazu, zvuku a SD

V [demu vrstev](https://github.com/BerretW/picovga/blob/main/examples/pga2350-layers.bas) zvolte na A5/A6 **6**, potom
lowres nebo hires. Program použije šest hlasů, posouvá obě mapy a opakovaně
**pouze čte** sektor 0. Sledujte obraz, zvuk a vypsané čítače. Banka 7
obsahuje zjištěné opožděné audio bloky; banka 8 počet zjištěných stavů
plného RX FIFO se zablokovaným zápisem PIO od resetu, nejvýše 255. Více
událostí se může sloučit, takže nejde o přesný počet ztracených transakcí.
Nenulové hodnoty vyžadují další ověření; cílem testu jsou obě hodnoty 0.

Na prototypu uživatel po předchozích potížích se synchronizací potvrdil
funkčnost vrstev ve všech režimech, včetně hires. Přesná verze ověřeného
sestavení ani časové rezervy pro všechny scény nebyly zaznamenány.
Pro oddělení vlivu jednotlivých zátěží nabízí demo
na A5/A6 také volby **7** (jen hires a pohyb vrstev), **8** (hires a šest
hlasů bez SD) a **9** (hires a čtení SD bez zapnutého zvuku). Stejně jako
volba 6 provedou 64 kroků, zaznamenají navzorkované maximum z banky 3 a
vrátí se do lowres. Před každým pokusem resetujte zařízení a poznamenejte
poruchy a vypsané čítače; při rozpadlém obrazu může být nutný další reset.
Testy 6 a 9 kartu pouze čtou.

Banka 3 udává čas přípravy dvojice VGA řádků. Porovnávejte stejnou scénu
na stabilním A4, nikoli pouze prázdnou obrazovku. V hires sdílí L0 stránku
s lowres; přepnutí obsah úmyslně nepřevádí.

Další implementační podrobnosti a hostitelské testy SD jsou v anglickém
[PGA2350 SD programming guide](PGA2350-SD.md).

## Bitmapa a šest vrstev (PGA2350, API A4)

Po resetu se zobrazí původní terminál se sprity **nad textem**. Grafiku zapněte
explicitně. Pořadí odspodu (součet bitů určuje viditelnost):

| Bit | Vrstva | Souřadnice a překrývání |
|---:|---|---|
| 1 | L0 bitmapa | 320×240 přímé RGB333 nebo skutečných 640×480 přímé RGB332; bez průhlednosti a bez palety |
| 2, 4 | L1 BG0, L2 BG1 | Dvě mapy 64×64 buněk, každá s vlastním posunem v pixelech. 256 společných dlaždic 8×8, index 0 propouští nižší vrstvu. |
| 8, 16 | L3, L4 sprity | ID 0–127 a 128–255. Uvnitř skupiny vyhrává vyšší ID. Původní spritové příkazy i palety zůstávají. |
| 32 | L5 overlay | Terminál/HUD 40×25 včetně vlastních znaků a kurzoru. Při průhledném pozadí kreslí jen body znaků; mimo text nezakryje obraz. |

Hires mění pouze L0: bod všech vyšších vrstev zabere vždy 2×2 fyzické pixely.
Bez pokrytí vrstvou se ukáže index 0 textové palety. Souřadnice v mapě:
`(obrazový_pixel + scroll) modulo 512`, pro každou osu zvlášť. Kladné X
posouvá obrázek doleva. Neprůhledný L5 zakryje spodní vrstvy i v okraji.

### Názvosloví dlaždic, tilesetu a map

- **Dlaždice (tile):** jeden 8 × 8 obrazový vzor. Každý pixel dlaždice má
  index 0–15, ale ne vlastní konečnou barvu; výsledná barva je vybrána z
  palety buněk.
- **Tileset (atlas dlaždic):** společné paměťové pole až 256 dlaždic
  o identifikátorech `0–255`. Bitmapa dlaždice `ID` začíná na bajtu
  `32 × ID`. Má 8 řádků po 4 bajtech; horní nibble každého bajtu je levý
  pixel, dolní nibble pravý pixel. Index 0 dlaždice funguje jako
  průhledná dlaždice v obou tilemapách.
- **Tilemapa:** mřížka 64 × 64 buněk samostatná pro BG0 a BG1. Každá buňka
  obsahuje právě dvě hodnoty:
  - `ID_dlaždice`, hodnota 0–255,
  - `paleta`, hodnota 0–15.
- **Metatile:** skupina několika dlaždic vytvářející větší herní prvek, např.
  2 × 2 dlaždice = 16 × 16 pixelů. PicoVGA metatile nezná jako samostatný
  typ objektu; hostitelský program zapíše a spravuje jednotlivé dlaždice
  mapy. To stejné platí pro metatile složený ze spriteů.
- **Paleta dlaždicové buňky:** přesměrovává 16 indexů bitmapy přes jednu ze
  16 palet barev. Tato paleta je uložená v tilemapě, tedy jednotlivá buňka
  může mít jinou paletu než sousední buňka, i když obě zobrazují stejný
  `ID_dlaždice`.
- **Dlaždicová vrstva:** vyhodnocení tilemapy scanline po scanline. V BG0 a
  BG1 lze nezávisle měnit posun, ale ne měnit velikost dlaždic; dlaždice
  zůstávají 8 × 8.
- **Atlasový slot:** konkrétní pozice dlaždice v tilesetu. Změna bitmapy
  atlasového slotu se projeví ve všech buňkách, které na tento slot odkazují.
  Změna buňky je rychlejší než nahrávání stejné bitmapy do více pozic.

Tilemapa tedy říká: *„Do této mřížkové buňky vlož tuto dlaždici z atlasu a
použij tuto 16barevnou paletu.“* Tileset definuje tvary, tilemapa definuje
jejich rozmístění a palety.

**Adresování mapové buňky**

Adresa buňky BG0 nebo BG1 na souřadnicích `X,Y` je:

```text
adresa = 2 × (64 × Y + X)
```

Obsah na této adrese je:

```text
bajt0 = ID dlaždice  (0–255)
bajt1 = číslo palety  (0–15)
```

Rozměry mapy jsou 64 × 64, souřadnice proto musí být 0–63. Zápis každé
mapové položky musí být sudý a v párech, protože každá buňka zabírá dva bajty.

Pro zápis jedné buňky je nejprve potřeba nastavit kurzor příkazem `op=3`,
potom poslat blok příkazem `op=4`:

```text
ESC,8,3,4, cílová_vrstva, LO(adresa), byte1(adresa), byte2(adresa)
ESC,8,4,2, ID_dlaždice, číslo_palety
```

Cílová vrstva je `1` pro BG0 nebo `2` pro BG1. Adresu 24 bitů zapisuje
`op=3` jako little-endian: `LO(adresa), byte1(adresa), byte2(adresa)`.

Například změna buňky na `(X,Y)=(20,10)` mapy BG0 na dlaždici 42 a paletu 3
má adresu `2 × (64 × 10 + 20) = 1280` a zápis v BASICu:

```basic
BA = 49392
POKE BA,27 : POKE BA,8 : POKE BA,3 : POKE BA,4
POKE BA,1 : POKE BA,0 : POKE BA,5 : POKE BA,0
POKE BA,27 : POKE BA,8 : POKE BA,4 : POKE BA,2
POKE BA,42 : POKE BA,3
```

Změna palety za běhu nevyžaduje nový nahrávatelný tileset ani nový přenos
bitmapy. Důležité je změnit pouze druhý bajt mapové buňky:

```text
původní_buňka = [42, 3]
animovaná_buňka = [42, 7]
```

Pro blikající květinu nebo mák lze proto stejnou dlaždici opakovaně překreslit
různými paletami; pro paletovou animaci není potřeba měnit `ID_dlaždice`.
Obecně lze měnit každý snímek i `ID_dlaždice`, nebo obě položky najednou.
Změna live mapy se projeví na nejbližším vykreslovaném snímku; `op=2`
zajišťuje commit konfigurace vrstev, nikoli přenos nebo překreslení obsahu
tilemapy.

**Každý paket:** na `BA+0` pošlete `$1B,$08,op,N` a přesně `N` datových bajtů.
`N` je délka dat, ne celého paketu. Všechna vícebajtová čísla jsou little-endian.
Chybné pakety se spotřebují celé, nic nezapíší a nastaví stav 2.

| op | N | Data v pořadí zápisu | Akce |
|---:|---:|---|---|
| 0 | 3 | režim, maska, průhledný_HUD | Připravit režim (0 terminál, 1 RGB333, 2 RGB332), masku 0–63 a HUD 0/1 |
| 1 | 5 | BG (0/1), X16, Y16 | Připravit posun, obě osy 0–511 |
| 2 | 0 | – | Zveřejnit připravené nastavení; renderer je převezme na začátku snímku |
| 3 | 4 | cíl, adresa24 | Nastavit bajtový kurzor pro následující blok nebo čtení |
| 4 | 1–128 | data | Zapsat blok, posunout kurzor o N. RGB333 a buňky map vyžadují sudou adresu i délku. |
| 5 | 0 | – | Načíst jeden bajt do banky odpovědi 2 a posunout kurzor o 1 |
| 6 | 6 / 5 | X16, Y16, barva | Zapsat bod do bitmapy (délka pro RGB333 / RGB332) |
| 7 | 10 / 9 | X16, Y16, šířka16, výška16, barva | Vyplnit neprázdný obdélník v bitmapě; po příkazu čekejte na dokončení |

- Cíl **0**: bitmapa po řádcích, shodně **640 bajtů na řádek**. V režimu 1
  má bod dva bajty `16*G+B,R` (kanály 0–7, jako u palet); v režimu 2
  jeden bajt `RRRGGGBB` (modrá 0,1,2,3 → úroveň DAC 0,2,5,7).
  Pro zápis a čtení platí **připravený** režim, není nutný commit. Před
  přístupem k bitmapě nejdřív vyberte režim 1 nebo 2.
- Cíle **1/2**: mapa BG0/BG1. Buňka na `2*(64*řádek+sloupec)` obsahuje
  `ID_dlaždice,paleta` (0–255, 0–15). Cíl **3**: tileset; dlaždice začíná
  na `32*ID`, následují 4 bajty na řádek, levý pixel v horním nibblu.
- Přesah cílové paměti nebo obdélníku je chyba; žádné zalomení či oříznutí.
  Pro kontrolu zapište na `BA+14` hodnotu **1**: PEEK vrací 0=hotovo/OK,
  1=probíhá výplň, 2=neplatný příkaz. Dokud trvá výplň, další grafické
  pakety `$08` se spotřebují bez provedení; počkejte se zápisem, čtením i commit.
  Pro readback po úspěšném op 5 přepněte na banku **2**, přečtěte `BA+14`;
  samotný PEEK kurzor neposouvá. Nakonec zvolte banku 0 pro původní SPR_MAX_ID.
- Jedna sdílená bitmapová stránka ve vnitřní SRAM, nikoli double buffering.
  Commit mění konfiguraci vrstev, **ne** obsah paměti. Živá editace se může
  projevit uprostřed snímku. Změna formátu nepřevádí staré pixely; pro čistý
  přechod nejprve skryjte L0, vyčkejte následujícího snímku, připravte data
  a znovu L0 odkryjte. Reset ruší výplň i neúplný paket a vypíná vrstvy;
  nečistí bitmapu, dlaždice ani mapy. Návrat do terminálu: `27,8,0,3,0,0,0`
  a potom `27,8,2,0`. Před dalším použitím paměť inicializujte.

**Ověření na desce:** [bitmapový test](https://github.com/BerretW/picovga/blob/main/examples/pga2350-bitmap.bas)
porovná první a poslední pixel zpětným čtením. V obou krocích očekávejte modrou
plochu, vlevo nahoře šachovnici a vpravo dole červený bod. V hires má
šachovnice poloviční fyzickou šířku i výšku oproti lowres. Po druhém kroku
se vrátí terminál. [Demo vrstev](https://github.com/BerretW/picovga/blob/main/examples/pga2350-layers.bas) spusťte
po resetu: pohybuje zeleným a červeným pozadím dvěma rychlostmi pod dvojicí
spritů a pevným nápisem HUD. Maska 63 ukáže vše; 47 skryje horní sprite,
31 skryje HUD, 1 nechá jen modrou bitmapu. Na monitoru sledujte také stabilitu
synchronizace během přípravy map, pohybu a v hires. Ve stabilním vydání
`pga2350-a4-stable` testy na prototypu prošly. Lowres demo se všemi šesti
vrstvami mělo stabilní obraz i při paralaxe; v měřeném snímku byla nejdelší
příprava dvojice řádků 43 µs. Nejde o maximum pro všechny scény.
Volba **5** v demu přečte
banku 3: nejdelší přípravu dvojice aktivních řádků za poslední dokončenou
aktivní část snímku, v mikrosekundách (strop 255). Rozpočet dvojice je asi
63,5 µs **včetně** režie DMA. Číslo není měřením HSYNC ani VSYNC.

## Sprity

Standardní firmware PGA2350 má 256 nezávislých spritů 16 × 16 (ID 0–255).
Ostatní profily používají stejné pakety pro 16 spritů (ID 0–15).
Na PGA2350 s API `$A3`–`$A6` přečtěte (od `$A4` v bance 0)
nejvyšší platné ID z `BA+14`. 256 ID není záruka, že lze při 60 Hz
vykreslit 256 spritů na stejném řádku. [Test mřížky a překryvu](https://github.com/BerretW/picovga/blob/main/examples/sprites256.bas)
ověřuje tyto dva případy odděleně. Rozhraní podporuje původní
jednobarevný formát i nativní vícebarevný formát s průhledností. Souřadnice
jsou v rozlišení 320 × 240 a jeden pixel sprite se na VGA zobrazí jako
2 × 2 fyzické pixely. Ve výchozím terminálovém režimu se sprite kreslí nad
textem i nad okrajem; v šestivrstevném režimu je pořadí vrstev pevné
a maska určuje jejich viditelnost.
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

Příkaz sprite s ID mimo rozsah nahrané varianty, `X_HI` větším než 1, souřadnicí `X`
mimo `0–319` nebo `Y` mimo `0–239` se po přijetí celého paketu ignoruje bez
chybového hlášení, a to i při požadavku na skrytí. Barva jednobarevného sprite
na PGA2350 určuje dolní čtveřice bitů (index 0–15); jinde dolní tři bity.

**Přehled pro ovladač:** každý řádek je jeden paket; všechny bajty včetně
`$1B` zapisujte postupně na **stejnou adresu `BA+0`**. Nenechte výpis textu
ani obsluhu přerušení vložit znak doprostřed paketu. `EN=0` skrývá, jiná
hodnota zobrazuje. Vymazání textové obrazovky sprity neskryje.

| Funkce | Bajty v pořadí zápisu | Celkem |
|---|---|---:|
| Nahrát jednobarevný sprite | `$1B,$01,ID,X_LO,X_HI,Y,COLOR,bitmapa[32],EN` | 40 |
| Přesunout / skrýt beze změny bitmapy | `$1B,$02,ID,X_LO,X_HI,Y,EN` | 7 |
| Nahrát vícebarevný sprite | `$1B,$03,ID,X_LO,X_HI,Y,bitmapa[128],EN` | 135 |
| Vybrat paletu spritu (jen PGA2350) | `$1B,$07,ID,paleta` | 4 |
| Změnit velikost a zrcadlení (jen vývojový PGA2350) | `$1B,$0B,ID,šířka,výška,příznaky` | 6 |
| Dotaz na kolizi dvou spritů (jen vývojový PGA2350) | `$1B,$0C,ID_A,ID_B` | 4 |
| Nahradit znak 8 × 8 | `$1B,$04,kód,bitmapa[8]` | 11 |
| Obnovit původní znak | `$1B,$05,kód` | 3 |

Po resetu má každý sprite paletu 0. Paket `$07` lze poslat před nahráním
bitmapy i kdykoli po něm. Platí jen pro zadané ID, nevyžaduje nový přenos
pixelů a přežije přesun, skrytí i nahrání další bitmapy. Číslo palety mimo
0–15 se ignoruje.

### Metatily a složené sprity

[Demo metatilů a složeného spritu](https://github.com/BerretW/picovga/blob/main/examples/pga2350-metatile-metasprite.bas)
vytvoří pozadí z opakovaných skupin 2 × 2 dlaždic a pohybující se loď
32 × 32 ze čtyř spritů 16 × 16. Jde o běžné dlaždice a sprity, které hostitel
umístí vedle sebe; firmware je nespravuje jako jeden objekt. Pohyb proto
vyžaduje čtyři samostatné příkazy a není atomický. Kolize je nutné řešit
pro jednotlivé sprity nebo pro celý objekt na hostiteli.

Demo vyžaduje A6, přepíše dlaždice 1–4, mapu BG0 a sprity 0–3. Příprava celé
mapy v BASICu může trvat; po dokončení animace se vrátí do terminálového režimu.
Při předčasném přerušení může být pro návrat do výchozího stavu potřeba reset.

### Velikost a zrcadlení — vývojový firmware PGA2350

Tato funkce **není součástí stabilního UF2 A5**. Vývojová verze A6 vrací
API ID 166 a v bance 9 identifikátor podpory. Než odešlete nový příkaz,
ověřte obojí:

```basic
10 BA=49392:IF PEEK(BA+15)<>166 THEN 100
20 POKE BA+14,0:POKE BA+14,9
30 S=PEEK(BA+14):POKE BA+14,0
40 IF S<>83 THEN 100
50 PRINT "TRANSFORMACE SPRITU JE PODPOROVANA":END
100 PRINT "TRANSFORMACE NENI PODPOROVANA":END
```

Zápis banky 0 před bankou 9 je důležitý: starší A5 neznámou banku 9
ignoruje a ponechá banku 0 s hodnotou 255. Výběr banky je sdílený; zápisy
jiného programu nebo přerušení nesmí mezi tyto operace vstoupit. Na starý FW
nový paket neposílejte: jeho parametry by se mohly vypsat jako text.

Zapište `27,11,ID,W,H,F` postupně do `BA+0`:

| Parametr | Význam |
|---|---|
| `ID` | Číslo spritu 0–255. |
| `W`, `H` | Nezávisle šířka a výška: každá pouze 8, 16 nebo 32 logických bodů. |
| `F` | 0 = bez zrcadlení, 1 = vodorovně, 2 = svisle, 3 = obojí. |

Příkaz nemění původní bitmapu 16 × 16, paletu, polohu ani viditelnost;
funguje pro jednobarevné i vícebarevné sprity. Výchozí stav po resetu je
`16,16,0`. Nastavení patří jednotlivému ID a zůstává i po přesunu, skrytí
a nahrání jiné bitmapy. Změna se projeví po přijetí celého paketu, nikoli
nutně na hranici snímku. Levý horní roh zůstává na stejné souřadnici a pravý
či dolní okraj se podle potřeby ořízne.

Převzorkování používá nejbližší zdrojový bod bez vyhlazování. Při zmenšení
na 8 se bez zrcadlení použijí zdrojové souřadnice 0, 2, …, 14; při
zvětšení na 32 se každý bod opakuje dvakrát. Zrcadlení se provádí ve
zdrojové bitmapě před výběrem bodu: při zmenšení se zrcadlením se použijí
souřadnice 15, 13, …, 1. Průhlednost se škáluje stejně jako barvy.

Po dokončení příkazu vyberte banku `10` zápisem `POKE BA+14,10` a přečtěte
`PEEK(BA+14)`: **0** znamená úspěch a **1** nepovolený rozměr nebo příznaky;
při chybě zůstane nastavení nezměněné. Stav se vztahuje k poslednímu úplnému
příkazu transformace; částečný paket stav ani sprite nemění. Nakonec vraťte
banku 0. Současný přístup více producentů k příkazům nebo bance je nutné
vyloučit. Rozšíření může zvýšit čas vykreslování, zejména u více velkých
nebo překrývajících se spritů: počet bezpečných spritů na řádek není zaručen.
Synchronizaci ověřte pro skutečnou scénu, včetně hires a současného zvuku.

[Interaktivní test transformací](https://github.com/BerretW/picovga/blob/main/examples/pga2350-sprite-transform.bas)
po resetu zobrazí vlevo referenční sprite a vpravo upravovaný sprite se
čtyřmi barevnými kvadranty a průhledným výřezem vlevo nahoře. Šířku,
výšku a příznaky zadejte **jednotlivě**, každé číslo potvrďte Enterem;
výřez se musí přesunout na odpovídající roh. Například zadejte postupně
`32`, Enter, `8`, Enter, `1`, Enter: vznikne široký nízký sprite s výřezem
vpravo nahoře. Test zobrazuje povolené hodnoty i zadané nastavení. Pro ukončení
zadejte šířku 0. Vývojovou verzi zatím nepovažujte za hardwarově ověřenou.

### Dotaz na kolizi spritů — vývojový firmware PGA2350

Paket `$1B,$0C,ID_A,ID_B` jednorázově porovná masky dvou spritů. Výsledek
čtěte z banky `11`: **0** znamená bez průniku a **1** průnik. Po čtení vraťte
banku 0. Dotaz na stejné ID vrací 0; skrytý sprite se neúčastní kolize.
Používají se aktuální souřadnice a rozměry po transformaci (šířka a výška
nezávisle 8, 16 nebo 32) i zrcadlení. Kolize nastane jen tam, kde se překryjí
dva neprůhledné pixely. Dotyk hran nestačí. U vícebarevného spritu je index 0
průhledný; u jednobarevného rozhoduje bit bitmapy, nikoli barva spritu.

Výsledek popisuje pouze poslední úplný paket kolizního dotazu. Nový dotaz
přepíše předchozí výsledek; nejde o automatické sledování kolizí ani seznam
párů. Na kolizi zapnutých spritů 0 a 1 se z BASICu zeptáte takto:

```basic
10 BA=49392:POKE BA,27:POKE BA,12:POKE BA,0:POKE BA,1
20 POKE BA+14,11:R=PEEK(BA+14):POKE BA+14,0
30 IF R=1 THEN PRINT "KOLIZE"
```

Pro test průhledného rohu, dotyku hran, změny rozměrů a skrytých spritů použijte
[test kolizí](https://github.com/BerretW/picovga/blob/main/examples/pga2350-sprite-collision.bas). Je určen pro A6
firmware s API ID 166.

### Dvou-snímková animace spritu

[BASIC demo animace](https://github.com/BerretW/picovga/blob/main/examples/pga2350-sprite-animation.bas) načte dvě
varianty jednobarevného spritu, střídá jejich viditelnost a pohybuje je po
obrazovce. Před odesláním dvou krátkých paketů pro přepnutí čeká na VBLANK
(bit 0 stavového portu `BA+0`). Při pomalém hostiteli, který nestihne oba
pakety odeslat během VBLANK, může být vidět trhnutí. Zastavte program příkazem
`BREAK`.

[Interaktivní test palet spritů](https://github.com/BerretW/picovga/blob/main/examples/pga2350-sprite-palettes.bas)
spusťte po resetu. Test přepíše palety 1–15; paletu 0 ponechá pro čitelný text.
Na VGA jsou nahoře čtyři stejné pruhované sprity s popiskem `ID/paleta`
(např. `2/03`). Dole je číslo prohlížené palety a všech 16 jejích vzorků,
označených hexadecimálně `0` až `F`. Menu ovládáte čísly v BASICu:

- **1 – přiřadit:** zadejte ID 0–3 a paletu 0–15. Změní se vybraný sprite,
  jeho popisek a dolní náhled, nikoli ostatní sprity nebo text.
- **2 – náhled:** prohlédněte si jinou paletu bez změny čtyř spritů.
- **3 – upravit barvu:** zadejte index a složky R, G, B (0–7). Například
  přiřaďte spritům 0 a 2 paletu 5 a změňte v ní index 15 (`F`) na `(7,0,0)`.
  Vzorek `F` i pravý pruh obou spritů mají zčervenat. Vzorek `0` ukazuje
  skutečnou barvu položky, zatímco pixel 0 vícebarevného spritu je průhledný.
- **0 – konec:** program skončí a nechá výsledek na VGA. Reset vrátí výchozí palety.

Například `$1B,$02,$FF,$2C,$01,$60,$01` přesune již nahraný sprite 255
na `(300,96)` a zobrazí jej. Tento příklad vyžaduje variantu s 256 ID.
Pro skrytí pošlete tentýž paket s posledním bajtem `$00`.

Nahrání bitmapy a zobrazení sprite:

| Pořadí | Hodnota                      | Význam                                             |
| -------: | ---------------------------- | --------------------------------------------------- |
|        1 | `$1B`                      | Začátek příkazu                                 |
|        2 | `1`                        | Nahrát bitmapu a atributy                          |
|        3 | `ID`                      | Číslo sprite podle varianty firmwaru |
|     4–5 | `X_LO`, `X_HI`           | X souřadnice `X_LO + 256 × X_HI`, rozsah 0–319 |
|        6 | `Y`                        | Y souřadnice, rozsah 0–239                        |
|        7 | `0–15` (PGA2350), jinde `0–7` | Index barvy pro nastavené bity; nulové bity jsou průhledné |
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
| 3 | `ID` | Číslo sprite podle varianty firmwaru |
| 4–5 | `X_LO`, `X_HI` | X souřadnice `X_LO + 256 × X_HI` |
| 6 | `Y` | Y souřadnice |
| 7–134 | 128 bajtů | 4 bity na pixel, po řádcích |
| 135 | `0` nebo nenulová hodnota | Skrýt / zobrazit sprite |

Každý bajt obsahuje dva pixely: levý v horním nibblu, pravý v dolním. Index
`0` je průhledný. **Na PGA2350 od API `$A3` jsou hodnoty 1–15 přímo
indexy ve zvolené paletě spritu** (bez odečítání jedničky). Při migraci
z `$A2` tedy zkontrolujte vícebarevné bitmapy: hodnota 8 již neznamená
bílou a hodnoty 9–15 již nejsou průhledné. Na ostatních profilech hodnoty
1–8 nadále vybírají hardwarové barvy 0–7 a hodnoty 9–15 jsou průhledné.
Vícebarevný formát používá 128 bajtů na bitmapu; pro staré programy zůstává
jednobarevný příkaz `1` beze změny.

Příkaz pro přesun nebo skrytí již nahraného sprite zachová bitmapu i její barvy:

| Pořadí | Hodnota                      | Význam                                        |
| -------: | ---------------------------- | ---------------------------------------------- |
|        1 | `$1B`                      | Začátek příkazu                            |
|        2 | `2`                        | Změnit pozici / viditelnost                   |
|        3 | `ID`                      | Číslo sprite podle varianty firmwaru |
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

Například řádky 20–50 v [galaxian-test.bas](https://github.com/BerretW/picovga/blob/main/examples/galaxian-test.bas) nahrají
vlastní znak s kódem 1 a zapíší jej do buňky `X=20`, `Y=12` přes VRAM.
Zápis znaku přes terminál by kód 1 místo zobrazení ignoroval.

V terminálovém režimu tvoří textová plocha jednu mřížku 40 × 25 buněk,
každou se dvěma barvami. PGA2350 od A4 navíc poskytuje dvě samostatné
posuvné dlaždicové mapy v šestivrstevném režimu. Kolize spritu s dlaždicí
(například hráče se zdí) řeší hra podle průchodnosti polí mapy. Dotaz A6
testuje pouze dvojici spritů.

### Měření doby vykreslení

Počet 16 je softwarový limit, nikoli ověřená záruka 60 Hz. Pro měření lze
v samostatném diagnostickém sestavení nastavit volný GPIO, například:

```bat
cmake -S VGA-2040 -B build-VGA-2040-waveshare_rp2040_zero -DPICOVGA_RENDER_PROFILE_PIN=17
cmake --build build-VGA-2040-waveshare_rp2040_zero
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

[galaxian-test.bas](https://github.com/BerretW/picovga/blob/main/examples/galaxian-test.bas) používá základní adresu `$C0F0`
a zobrazuje jednu vlastní dlaždici a až 16 neprůhledných
vícebarevných spritů na stejných řádcích. Počet spritů `N` se nastavuje na
řádku 5; program nejprve skryje dříve nastavené sprity. Začněte s `N=1`
a zvyšujte jej po jednotlivých pokusech. Je určen pro
vizuální kontrolu a měření, nikoli jako důkaz rychlosti 65C02 nebo spolehlivosti
sběrnice. Pokud obraz ztratí stabilitu, test zastavte a zaznamenejte hodnotu
`N`. Rychlost zápisu z assembleru na 4 MHz musí být ověřena zvlášť;
`READY` zůstává trvale nastavené a nezajišťuje řízení toku.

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
vždy rozhoduje bitmapa ve [font8x8.h](https://github.com/BerretW/picovga/blob/main/VGA-2040/font8x8.h). HL/HP/DL/DP znamená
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

Soubor [build.bat](https://github.com/BerretW/picovga/blob/main/build.bat) používá aktuálně tyto cesty:

- Pico SDK: `C:\pico-sdk-2.3.1`
- ARM GCC: `C:\arm-none-eabi\bin`
- CMake a Ninja musí být dostupné v `PATH`.
- Skript vyhledává Visual Studio C++ Build Tools a nastaví jejich prostředí.

V PowerShellu v kořenovém adresáři projektu:

```powershell
.\build.bat
```

Zvolte `2` nebo `V` a potvrďte Enterem. Výsledkem je
`build-VGA-2040-waveshare_rp2040_zero\pet_vga.uf2`. Pokud SDK, překladač nebo
nástroje máte jinde, upravte cesty ve skriptu.

Pro nahrání připojte desku v režimu BOOTSEL a zkopírujte soubor UF2 na
zobrazený disk RP2040. Po restartu by se měl objevit úvodní text.

## Přehled zdrojů

| Soubor | Obsah |
|---|---|
| [main.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/main.c) | Inicializace a spuštění obou jader |
| [registers.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/core/registers.c) | Registry a stav video paměti |
| [terminal.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/core/terminal.c) | Terminálové a řídicí kódy |
| [video_memory.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/core/video_memory.c) | VRAM, CRAM a nahrávatelné znaky |
| [sprites.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/core/sprites.c) | Příjem grafických příkazů a data spritů |
| [renderer.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/graphics/renderer.c) | Sestavení řádku textu a spritů |
| [vga.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/hardware/vga.c) | VGA PIO a DMA, volitelné měření rendereru |
| [bus.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/hardware/bus.c) | Inicializace a obsluha sběrnice, reset |
| [status_led.c](https://github.com/BerretW/picovga/blob/main/VGA-2040/hardware/status_led.c) | PWM a DMA stavové LED |
| [font8x8.h](https://github.com/BerretW/picovga/blob/main/VGA-2040/font8x8.h) | Bitmapy ASCII a grafických znaků |
| [vga.pio](https://github.com/BerretW/picovga/blob/main/VGA-2040/vga.pio) | VGA synchronizace a výstup RGB |
| [bus_65c02.pio](https://github.com/BerretW/picovga/blob/main/VGA-2040/bus_65c02.pio) | PIO programy pro čtení a zápis sběrnice |
| [CMakeLists.txt](https://github.com/BerretW/picovga/blob/main/VGA-2040/CMakeLists.txt) | Sestavení VGA firmwaru |
| [build.bat](https://github.com/BerretW/picovga/blob/main/build.bat) | Výběr a sestavení projektů VGA, busmon nebo ACIA |
