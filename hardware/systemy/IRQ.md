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
IRQ0 je připojeno na I7 enkodéru, IRQ7 na I0. Aktivně nízké výstupy
A0–A2 jsou připojeny na D1–D3, výsledný kód je číslo IRQ krát dvě.
Bity 0 a 4–7
jsou ve schématu nulové. Pokud je příslušný zdroj aktivní v okamžiku
zachycení a žádný vyšší zdroj není aktivní:

| Zdroj | Hodnota |
|---|---:|
| IRQ0 | `$00` |
| IRQ1 | `$02` |
| IRQ2 | `$04` |
| IRQ3 | `$06` |
| IRQ4 | `$08` |
| IRQ5 | `$0A` |
| IRQ6 | `$0C` |
| IRQ7 | `$0E` |

Latch vzorkuje stav s PHI2, takže krátký signál se může změnit před
čtením. Při žádném aktivním vstupu může být kód také `$0E`: samotná
hodnota tedy **neprokazuje aktivní IRQ7 ani existenci přerušení**.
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
Nový kernel s externím BASICem nabízí volitelné ABI `IRQD` (viz
`kernel_api.inc`) pro registraci IRQ2–IRQ6. ISR zachytí kód před obsluhou
T1, u registrovaného zdroje zamaskuje jeho místní IRQ a uloží příznak.
Ovladač vyzvedne příznak přes `OS_IRQ_TAKE`, obslouží příčinu a případně
znovu povolí zdroj. Registrace patří modulu a ruší se při jeho odstranění.
FDC.P65 zatím IRQ6 neregistruje: PC8477 DOR `$C0E2`, bit 3 zůstává
vypnutý (PC-AT režim). Reset, mechanické operace i FIFO jsou obsluhovány
pollingem nezávisle na IRQD. Před povolením IRQ6 je nutné ověřit skutečné
zapojení enkodéru a potvrzení zdroje na HW.
IRQ0 (ACIA) zůstává polled, IRQ7 nelze rozlišit od neaktivního vstupu.
Externí kernel s rozhraním `IRQA` přidává následující možnosti:

- `OS_IRQ_BIND_ACK` ($FFE0): A/Y = ukazatel na 32 bajtů kódu v aktuální
  EXRAM bance, X = IRQ2–6. Kernel kód překopíruje do pevné RAM.
- Kód je pozičně nezávislý a musí skončit RTS v předvídatelném čase.
  Volání s A=0 potvrzuje IRQ, A=1 vypíná zdroj před odregistrováním,
  Y je číslo IRQ. C=0 znamená úspěch, C=1 selhání. Nesmí měnit banku,
  volat kernel, měnit sdílenou ZP, povolit IRQ ani zasahovat mimo vlastní
  registry zařízení. A/X/Y jsou pro obsluhu volné.
- `OS_IRQ_TAKE` vrací sloučený příznak události a funguje s oběma ABI.
  `OS_IRQ_UNBIND` při selhání quiesce odmítne uvolnit registraci.
- `OS_IRQ_FAULT` ($FFE3) vrací A=0 nebo číslo problematické linky + 1.
  `IRQ` vypíše stav, `IRQ ON` po odstranění příčiny znovu povolí IRQ.
  Nepotvrzený, neregistrovaný nebo stále aktivní zdroj vede k nastavení
  I v přerušeném kontextu, aby IRQ neuvízlo v nekonečné smyčce. Nejde o
  elektrické odpojení zdroje, IRQ LED může svítit dál. Do obnovení IRQ
  neběží ani systémový čas; programy čekající na tick mohou stát.
  Ruční CLI může IRQ znovu povolit. Krátký zaniklý IRQ může být kvůli
  nerozlišitelnému kódu 7 vyhodnocen konzervativně jako chyba.

Před zapnutím IRQ řadiče FDC je stále nutný test jeho potvrzení na HW.
Rozhraní nezaručuje, že vadný nebo nekonečně běžící kód ovladače vrátí
řízení kernelu; obsluha je důvěryhodný nízkoúrovňový kód.
VIA T1 je vyhrazený kernelu. Pouhé čtení `$C020` nepotvrzuje zdroj.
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
