

Pro Project65 bych vytvořil **samostatný diagnostický firmware Project65 RAMTEST**, který by fungoval i v případě, že je SRAM kompletně nefunkční. Neměl by pouze ověřovat, zda lze do paměti zapisovat, ale především odhalovat občasné chyby, vadné buňky, problémy adresní sběrnice a nestabilitu při dlouhodobém provozu.

## **1. Základní požadavky**

- Napsaný v assembleru 65C02.
- Spouštěný přímo z EEPROM.
- Bez využití SRAM pro vlastní běh.
- Bez využití zásobníku během testování.
- Bez instrukcí `JSR`, `RTS`, `PHA`, `PLA` během samotného testu.
- Zakázaná IRQ přerušení a zajištěné blokování NMI.
- Výstup přes ACIA, bez RAM bufferu.
- Testování celého dostupného adresního prostoru SRAM včetně Zero Page a zásobníku.
- Podpora nekonečného opakování testů.
- Funkčnost při různých frekvencích procesoru.
- Destruktivní testování – původní obsah SRAM nebude zachován.

## **2. Jednotlivé testy**

**T01 – Walking Ones**

Postupný zápis a čtení hodnot:

`01 02 04 08 10 20 40 80`

Odhaluje nefunkční datové bity a zkraty mezi datovými vodiči.

**T02 – Walking Zeros**

`FE FD FB F7 EF DF BF 7F`

Opačný test datové sběrnice. Odhaluje bity trvale nastavené do logické jedničky.

**T03 – Address Bus Test**

Zápis odlišných hodnot na adresy odpovídající jednotlivým adresním bitům.

`0000 0001 0002 0004 0008 ... 4000`

Odhaluje zkraty adresních vodičů, nefunkční adresní bity a zrcadlení paměti.

**T04 – Solid Bits**

Zaplnění celé paměti hodnotou `00`, následná kontrola. Poté totéž s hodnotou `FF`.

Odhaluje vadné paměťové buňky.

**T05 – Checkerboard**

Střídavý zápis hodnot `55` a `AA` na sousední adresy. Následně obrácení vzoru.

Odhaluje některé poruchy vzájemného ovlivňování bitů a paměťových buněk.

**T06 – March C-**

Systematické čtení a přepisování celé paměti ve vzestupném i sestupném směru.

Odhaluje vadné buňky, poruchy přechodu mezi stavy, některé adresní chyby a vzájemné ovlivňování buněk.

**T07 – Pseudorandom Test**

Zaplnění paměti deterministickou sekvencí pseudonáhodných hodnot a následná kontrola stejné sekvence.

Při každém průchodu použít jiné výchozí semínko. Velmi důležitý test pro hledání náhodných chyb.

**T08 – Data Retention Test**

Zaplnění SRAM, čekání bez přístupu do paměti a následná kontrola obsahu.

Intervaly například 1, 10 a 60 sekund.

Odhaluje nestabilní paměťové buňky.

**T09 – Stress Test**

Opakované zápisy a čtení bez zbytečných prodlev a výpisů na sériový port.

Zaměřeno na nestabilitu časování, napájení a datové sběrnice.

## **3. Testovací režimy**

| Režim            | Obsah                                       |
| ----------------- | ------------------------------------------- |
| Quick Test        | T01–T05                                    |
| Full Test         | T01–T09                                    |
| Burn-in           | Nekonečné opakování kompletního testu  |
| Stress Only       | Nepřetržité intenzivní čtení a zápis |
| Retention         | Dlouhodobé uchování dat                  |
| Custom Range      | Test zvoleného rozsahu adres               |
| Stop on Error     | Zastavení při první chybě               |
| Continue on Error | Hlášení chyb a pokračování testu      |

## **4. Návrh uživatelského rozhraní**

Takto bych si představoval výstup přes sériový terminál:

\================================
&#x20;     PROJECT65 RAMTEST
&#x20;         VERSION 1.0
\================================

CPU:       W65C02
CLOCK:     4 MHz
RAM START: $0000
RAM END:   $7FFF
RAM SIZE:  32768 BYTES

[1] QUICK TEST
[2] FULL TEST
[3] BURN-IN TEST
[4] STRESS TEST
[5] RETENTION TEST
[6] CUSTOM RANGE

SELECT MODE > 2

T01 WALKING ONES ...... PASS
T02 WALKING ZEROS ..... PASS
T03 ADDRESS BUS ....... PASS
T04 SOLID BITS ........ PASS
T05 CHECKERBOARD ...... PASS
T06 MARCH C- ......... FAIL

MEMORY ERROR DETECTED

ADDRESS:   $4F82
EXPECTED:  $AA
ACTUAL:    $A8
XOR MASK:  $02
FAILED BIT: D1
OPERATION: READ
TEST:      MARCH C-\

[S] STOP  [C] CONTINUE  [R] RETRY

## **5. Diagnostika chyb**

Každá zaznamenaná chyba by měla obsahovat:

| Položka             | Příklad     |
| -------------------- | ------------- |
| Číslo testu        | T06           |
| Adresa               | `$4F82`     |
| Očekávaná hodnota | `$AA`       |
| Přečtená hodnota  | `$A8`       |
| XOR maska chyby      | `$02`       |
| Chybný datový bit  | D1            |
| Směr testování    | ASC / DESC    |
| Fáze testu          | READ / VERIFY |
| Číslo průchodu    | 147           |

Podle opakujících se chyb pak můžeme hledat jejich původ.

| Chování                              | Možná příčina                          |
| -------------------------------------- | ------------------------------------------- |
| Chybuje stále stejná adresa          | Vadná paměťová buňka                   |
| Chybuje stále stejný bit             | Datová sběrnice nebo vadný bit SRAM      |
| Chybují pravidelně vzdálené adresy | Adresní sběrnice                          |
| Chyby na náhodných adresách         | Časování, rušení nebo nestabilní SRAM |
| Chyby až po zahřátí                | Teplotní nestabilita                       |
| Chyby pouze při vyšší frekvenci    | Časování nebo integrita signálů        |
| Chyby po delší době bez zápisu     | Data retention                              |

## **6. Burn-in režim**

Ten by pro tebe byl asi nejzajímavější vzhledem k posledním zkušenostem.

PROJECT65 SRAM BURN-IN
\================================

PASS COUNT:     001482
FAILED PASSES:  000003
TOTAL ERRORS:   000007

FIRST ERROR:    $4F82
LAST ERROR:     $1276
ERROR BIT MASK: $23

CURRENT TEST:   PSEUDORANDOM
STATUS:         RUNNING...\

Paměť bys mohl nechat testovat klidně přes noc a ráno bys věděl, jestli je skutečně stabilní.

## **7. Nejdůležitější technické omezení 65C02**

Tady je potřeba dát vývojáři pozor na jednu věc. Klasický paměťový test v assembleru využívá nepřímé adresování přes Zero Page, jenže **Zero Page je součástí testované SRAM**.

Navrhuji proto dvě fáze:

**Fáze A – RAMless test**

- Kód běží výhradně z EEPROM.
- Využívá pouze registry procesoru.
- Adresování pomocí absolutních adres a indexovaných instrukcí.
- Potřebné testovací bloky lze vygenerovat při sestavování firmwaru.
- Ověří Zero Page a zásobník bez jejich využívání.

**Fáze B – rozšířený test**

- Využívá již ověřenou oblast Zero Page jako pracovní prostor.
- Umožňuje komplexnější algoritmy, čítače a statistiky.
- Pracovní oblast se následně znovu otestuje samostatnou RAMless rutinou.
- Úplné statistiky lze alternativně shromažďovat na připojeném PC.

Výpisy a čítače nesmějí být závislé na dosud neověřené paměti.

## **8. Akceptační kritéria**

- Firmware nastartuje i bez osazené SRAM.
- Ohlásí chybu při nefunkční SRAM.
- Otestuje každý dostupný bajt SRAM.
- Otestuje Zero Page.
- Otestuje zásobník.
- Rozpozná zrcadlení adres.
- Identifikuje chybný datový bit.
- Podporuje nepřetržité testování.
- Funguje při 4 MHz.
- Nespoléhá na PicoVGA ani jiné rozšiřující karty.
- Dokáže pokračovat i při nalezení chyby mimo svůj pracovní prostor.
- Umožňuje sestavení samostatného BIN souboru pro EEPROM 28C256.

Rozsah paměti `$0000–$7FFF` v ukázce je předpoklad pro 32KB SRAM; skutečný test musí respektovat paměťovou mapu Project65, včetně případné další SRAM a vynechání periferií.

**Osobně bych RAMTEST zařadil mezi oficiální servisní nástroje Project65.** Nejen kvůli současnému Cypressu, ale také pro každou nově osazenou desku. Každý nový počítač by před instalací standardního firmwaru absolvoval kompletní paměťový test.

---

## ROM pro systémovou EEPROM (28C64)

Pro skutečnou desku je cílem systémová EEPROM **28C64, 8 KB** (mapovaná na `$E000–$FFFF`); zmínka o 28C256 výše neodpovídá osazenému čipu. Zdroj ROM je `ramtest.asm`, linker konfigurace `ramtest.cfg` a sestavení zajišťuje `build_ramtest.bat`.

V PowerShellu nebo `cmd.exe` spusť:

```text
examples\ram_test\build_ramtest.bat
```

Výstupem je surový 8192bajtový obraz `output\examples\ram_test\RAMTEST_28C64.bin`, včetně reset/IRQ/NMI vektorů. Naprogramuj jej jako celý obraz 28C64 externím EEPROM programátorem. Tento obraz **nahrazuje systémovou ROM**; před zápisem si zazálohuj původní EEPROM, aby šel firmware obnovit.

### Implementované funkce

- Start přímo z reset vektoru EEPROM; sériový výstup přes ACIA 19200 8N1.
- RAMless kontrola Zero Page `$0000–$00FF` a stránky zásobníku `$0100–$01FF` vzory `$00` a `$FF` ještě před použitím pracovních proměnných. Na konci běhu se znovu ověří celá stránka zásobníku a pracovní ukazatel `$00FE–$00FF`.
- Testovaný adresní rozsah je `$0000–$7FFF` včetně. Stránky `$0000–$01FF` se ověřují RAMless; běžné testy pracují s `$0200–$7FFF`. Horní SRAM `$8000–$BFFF` se netestuje ani nepoužívá.
- Kód nepoužívá zásobník ani instrukce `JSR`, `RTS`, `PHA`, `PLA`.
- Režimy po spuštění:
  - **1 Quick** — T01–T05.
  - **2 Full** — T01–T09 včetně retention přestávek 1, 10 a 60 sekund.
  - **3 Burn-in** — opakuje kompletní sadu testů; po průchodu vypíše souhrn.
  - **4 Stress** — nekonečně opakuje intenzivní zápis/čtení na výchozím rozsahu `$0200–$7FFF`.
  - **5 Retention** — provede pouze T08 a skončí; používá výchozí rozsah `$0200–$7FFF`.
  - **6 Custom** — zadání začátku a konce v hexadecimálním tvaru; povolený rozsah je `$0200–$7FFF`. Spustí celou sadu T01–T09 jednou.
- Klávesou **K** lze nastavit předpokládanou frekvenci CPU na 1, 2, 4, 8 nebo 16 MHz (výchozí 4 MHz). Časovač VIA1 se používá pro retention prodlevy; frekvence se automaticky nezjišťuje.
- Klávesa **E** přepíná politiku chyb (výchozí zastavení). Při zastavovací politice nabídne chyba **S**top, **C**ontinue nebo **R**etry. Pokračovací politika zaznamená chybu a automaticky pokračuje.
- Souhrn zobrazuje počet průchodů, neúspěšných průchodů, chyb, první a poslední chybnou adresu a OR masku chybných bitů. Diagnostika jednotlivé chyby zahrnuje test, průchod, adresu, očekávanou/skutečnou hodnotu, XOR, bit, směr a fázi.

T01/T02 ověřují datové bity na začátku a konci běžného rozsahu. T03 ověřuje adresní aliasy dvěma průchody s dolním a horním bajtem adresy. T04–T09 procházejí celý zvolený rozsah. Chyba v počáteční RAMless kontrole vypíše obecné hlášení a zastaví se, protože pracovní RAM ještě nelze bezpečně použít pro podrobnou diagnostiku.

Test je destruktivní a přepisuje obsah testovaného rozsahu; zálohuj si potřebná data. Pro běžný režim a custom zůstává `$8000–$BFFF` nedotčeno. Výstupní obraz je sestaven pro systémovou 28C64, nikoli 28C256.

Emulátorem byla ověřena Quick sada a Full sada na malém custom rozsahu, včetně T08. Fyzické měření na desce a SRAM při různých taktech zatím ověřeno není.
