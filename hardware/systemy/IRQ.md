# Systém přerušení IRQ

Platí pro [schéma BigBoard 11-2-1](../Eagle/SBC_65C02_IRQ_BigBoard_v11-2-1.sch)
a AppartusOS. Signály IRQ jsou aktivní v nule a mají pull-up. Prioritní
enkodér IC17 vybírá nejvyšší aktivní zdroj, jeho kód zachycuje IC27 a
výstup enkodéru vede na IRQ procesoru.

| Priorita | Zdroj |
|---|---|
| IRQ0 — nejvyšší | ACIA |
| IRQ1 | VIA |
| IRQ2–IRQ6 | rozšiřující sběrnice |
| IRQ7 — nejnižší | tlačítko S1 |

NMI je samostatný vstup, ne další výstup VIA ani součást prioritního
enkodéru. Tlačítko S2 jej připojuje k zemi.

## Čtení stavu

Čtení `$C020–$C02F` vrací latch IC27; firmware pro něj definuje
`IRQ_STATUS = $C020` v [`io.inc65`](../../Firmware/src/io.inc65).
Bity 1–3 obsahují invertovaný kód prioritního enkodéru, bity 0 a 4–7
jsou ve schématu nulové. Pokud je příslušný zdroj aktivní v okamžiku
zachycení a žádný vyšší zdroj není aktivní:

| Zdroj | Hodnota |
|---|---:|
| IRQ0 | `$0E` |
| IRQ1 | `$0C` |
| IRQ2 | `$0A` |
| IRQ3 | `$08` |
| IRQ4 | `$06` |
| IRQ5 | `$04` |
| IRQ6 | `$02` |
| IRQ7 | `$00` |

Latch vzorkuje stav s PHI2, takže krátký signál se může změnit před
čtením. Při žádném aktivním vstupu může být kód také `$0E`: samotná
hodnota tedy **neprokazuje aktivní IRQ0 ani existenci přerušení**.
Čtení latch nevymaže příčinu IRQ; tu je nutné potvrdit na zdroji.

### Assembler: načtení diagnostického kódu

```asm
.include "io.inc65"

    LDA IRQ_STATUS
    AND #$0E          ; A = zachycený kód, nikoli test aktivního IRQ
```

### BASIC: načtení diagnostického kódu

```basic
10 I=PEEK($C020) AND 14
20 PRINT I
30 END
```

Výsledek je okamžitý vzorek, nikoli seznam všech současných zdrojů.
V BASICu se tím nenainstaluje obsluha IRQ.

## AppartusOS a uživatelské programy

AppartusOS používá časovač T1 ve [VIA](VIA.md) pro systémový čas.
IRQ obsluha potvrzuje pouze tento zdroj; jiný aktivní zdroj včetně S1 bez
vhodné vlastní obsluhy může bránit návratu do programu. Běžný program
nesmí T1 přenastavovat, potvrzovat ani vypínat jeho IRQ. Další zdroje
nepovoluj bez vlastní obsluhy, která správně identifikuje a potvrdí
zdroje a současně zachová systémový tick. Pouhé čtení `$C020` nestačí.
Minimal ROM tento systémový tick neposkytuje.

### Assembler: čekání pomocí systémového ticku

Tento příklad pod AppartusOS čeká přibližně 200 ms, aniž by měnil VIA.
Vyžaduje zapnutá procesorová IRQ. API vrací dolní byte v A, horní v X.
Odečítání je modulo 256; smyčka musí čítač přečíst alespoň jednou za
256 tiků.

```asm
.include "kernel_api.inc"

    JSR OS_TICK_READ
    STA start_tick
wait_tick:
    JSR OS_TICK_READ
    SEC
    SBC start_tick
    CMP #20
    BCC wait_tick
    ; pokračuj

.segment "BSS"
start_tick: .res 1
```

### BASIC: čekání na systémové tiky

```basic
10 PRINT "CEKAM"
20 WAIT 20
30 PRINT "HOTOVO"
40 END
```

Jeden veřejný tick je nominálně 10 ms; `WAIT 20` tedy znamená přibližně
200 ms. Čas není kalibrovanými hodinami. Viz
[podrobnosti a omezení ticku](../../Firmware/README.md#appartusos-18-irq-timing)
a [`TICKS()` a `WAIT`](../../Firmware/docs/basic.md).

IRQ LED na desce indikuje aktivní signál IRQ; není samostatně programově
ovládaná. Příklady a hodnoty jsou odvozené ze schématu a zdrojového kódu,
nikoli nově ověřené na fyzické desce.
