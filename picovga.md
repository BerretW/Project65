
## Základní vlastnosti

* Adresa:  **`$CF00–$CF07`** .
* Obrazovka:  **40 × 25 znaků** , tedy 1000 pozic.
* Každá pozice má vlastní znak a barvu popředí i pozadí.
* Připojeny jsou jen adresové bity A0–A2, proto se registry při aktivním `/CS` opakují každých 8 bajtů.

## Registry

| Adresa    | Zápis                                                    | Čtení                                         |
| --------- | --------------------------------------------------------- | ----------------------------------------------- |
| `$CF00` | Odeslání znaku nebo řídicího kódu na pozici kurzoru | Stav                                            |
| `$CF01` | Dolních 8 bitů adresy obrazové paměti                 | Dolních 8 bitů adresy                         |
| `$CF02` | Horní bity adresy a výběr paměti                      | Horní bity adresy a výběr paměti            |
| `$CF03` | Zápis do vybrané paměti; posune adresu                 | Hodnota z vybrané paměti; má posunout adresu |
| `$CF04` | Pozice kurzoru X:`0–39`                                | Pozice kurzoru X                                |
| `$CF05` | Pozice kurzoru Y:`0–24`                                | Pozice kurzoru Y                                |
| `$CF06` | Aktuální barva textu a pozadí                          | Aktuální barva                                |
| `$CF07` | Řízení a vymazání obrazovky                          | Aktuální řídicí bity                       |

**Důležité:** Čtení a jeho časování zatím není důkladně ověřené. Zejména automatický posun adresy při opakovaném čtení `$CF03` se může ztratit. Čtení používej zatím jako experimentální.

### Stav `$CF00`

| Bit | Význam                               |
| --- | ------------------------------------- |
| 7   | Nastavený: firmware hlásí`READY` |
| 0   | Indikace vertikálního zatemnění   |

`READY` je v současném firmwaru  **trvale nastavené** . Není to skutečný handshake ani záruka, že se žádný zápis neztratí. Indikace vertikálního zatemnění je orientační.

## Barvy: `$CF06`

Hodnota se skládá takto:

**barva = barva_textu + 16 × barva_pozadí**

| Hodnota | Zamýšlená barva |
| ------: | ------------------ |
|       0 | černá            |
|       1 | červená          |
|       2 | zelená            |
|       3 | žlutá            |
|       4 | modrá             |
|       5 | purpurová         |
|       6 | tyrkysová         |
|       7 | bílá             |

Například `67` znamená žlutý text (`3`) na modrém pozadí (`4 × 16`). Na tvém zapojení se ale zobrazil tyrkysový text na červeném:  **červený a modrý kanál mohou být prohozené** .

Změna `$CF06` ovlivní nově zapisované znaky, nikoli barvy dříve zapsaných znaků. Ovlivňuje také horní a dolní okraj obrazovky.

## Řízení: `$CF07`

| Bit | Funkce                                           |
| --- | ------------------------------------------------ |
| 0   | Zapnutí kurzoru                                 |
| 1   | Inverzní zobrazení nově zapisovaných znaků  |
| 2   | Automatický přechod na další řádek při CR |
| 7   | Při zápisu vymazání obrazovky                |

Počáteční hodnota je `5`: zapnutý kurzor a automatický přechod na další řádek.

* Zápis **`128`** vymaže obrazovku a zachová stávající řídicí bity.
* Při jiné hodnotě s bitem 7 se obrazovka vymaže a současně nastaví zbývající řídicí bity.
* Vymazání nastaví kurzor na `0,0` a použije aktuální barvu pozadí.

## Zápis znaku přes `$CF00`

Běžný znak se zapíše na pozici kurzoru, uloží se k němu aktuální barva a kurzor se posune. Na konci obrazovky následuje posun obsahu nahoru.

Vybrané řídicí kódy:

|              Kód | Funkce                                                    |
| ----------------: | --------------------------------------------------------- |
|            `13` | CR; s nastaveným bitem 2 řízení také další řádek |
|            `10` | Další řádek                                           |
|   `8`nebo`20` | Smazat předchozí znak                                   |
| `12`nebo`147` | Vymazat obrazovku                                         |
|            `19` | Kurzor na začátek obrazovky                             |
|    `17`/`145` | Kurzor dolů / nahoru                                     |
|    `29`/`157` | Kurzor doprava / doleva                                   |
|    `18`/`146` | Inverze zapnout / vypnout                                 |
|      `128–135` | Nastavení barvy pozadí`0–7`                          |

Kódy `160–255` obsahují grafické znaky, například `211` je srdce. Tabulka je ve `font8x8.h`; jde o vlastní přibližnou sadu, nikoli ověřenou úplnou kompatibilitu s PETSCII.

## Přímý přístup k obrazové paměti

Adresa buňky je:

**adresa = Y × 40 + X**

Do `$CF01` patří dolní bajt adresy. V `$CF02`:

* bity  **0–1** : horní dva bity adresy,
* bit  **7 = 0** : znaková paměť VRAM,
* bit  **7 = 1** : barevná paměť CRAM.

Po zápisu do `$CF03` se adresa posune o 1; po pozici 999 se vrátí na 0. Zápis znaku do VRAM zároveň uloží k buňce aktuální barvu z `$CF06`.

V CRAM má atribut formát:

**bity 0–2: barva textu**

**bit 3:    inverze**

**bity 4–6: barva pozadí**

Například zápis bílého srdce na první pozici:

**10** POKE** **$CF06**,**7

**20** POKE** **$CF01**,**0

**30** POKE** **$CF02**,**0

**40** POKE** **$CF03**,**211

Pro driver zatím počítej s tím, že  **není ověřená maximální bezpečná rychlost zápisu ani spolehlivost čtení** . Před nasazením je potřeba otestovat delší souvislé zápisy a čtení na skutečném počítači.
