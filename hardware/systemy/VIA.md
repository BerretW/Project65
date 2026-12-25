# Paralelní rozhraní VIA

Platí pro [schéma BigBoard 11-2-1](../Eagle/SBC_65C02_IRQ_BigBoard_v11-2-1.sch).
W65C22 (IC16) má dva osmibitové porty, dva časovače, sériový posuvný registr a řídicí
signály. Používá `$C010–$C01F` a jeho přerušení je připojeno na IRQ1.
Konstanty pro ca65 jsou v [`io.inc65`](../../Firmware/src/io.inc65).

## Připojení

|            JP8 | Signál            |            JP8 | Signál            |
| -------------: | ------------------ | -------------: | ------------------ |
|              1 | +5 V               |              2 | +5 V               |
|     3, 5, 7, 9 | PA0, PA1, PA2, PA3 |    4, 6, 8, 10 | PB0, PB1, PB2, PB3 |
| 11, 13, 15, 17 | PA4, PA5, PA6, PA7 | 12, 14, 16, 18 | PB4, PB5, PB6, PB7 |
|             19 | GND                |             20 | GND                |

Na JP9 jsou CA1 = 1, CB1 = 2, CA2 = 3 a CB2 = 4. Jejich funkce
závisí na nastavení PCR a dalších registrů, nejde o další piny PA/PB.
Před připojením vypni napájení, ověř číslování konektoru a spoj země.
Vstupy a výstupy pracují v 5V systému: nepřipojuj výstup proti jinému
aktivnímu výstupu ani přímo zátěž překračující povolený proud VIA.
Pro LED použij odpor, pro větší zátěže vhodný budič. Při vstupu zajisti
definovanou úroveň; nepředpokládej interní pull-up.

## Registry

| Adresa               | Symbol                          | Funkce                                            |
| -------------------- | ------------------------------- | ------------------------------------------------- |
| `$C010`            | `VIA_ORB` / `VIA_IRB`       | výstupní / vstupní data portu B                |
| `$C011`            | `VIA_ORA` / `VIA_IRA`       | port A s handshake                                |
| `$C012`            | `VIA_DDRB`                    | směr jednotlivých bitů B                       |
| `$C013`            | `VIA_DDRA`                    | směr jednotlivých bitů A                       |
| `$C014`, `$C015` | `VIA_T1C_L`, `VIA_T1C_H`    | čítač časovače T1                            |
| `$C016`, `$C017` | `VIA_T1L_L`, `VIA_T1L_H`    | latch časovače T1                               |
| `$C018`, `$C019` | `VIA_T2C_L`, `VIA_T2C_H`    | čítač časovače T2                            |
| `$C01A`            | `VIA_SR`                      | posuvný registr                                  |
| `$C01B`            | `VIA_ACR`                     | pomocné řízení, včetně režimů časovačů |
| `$C01C`            | `VIA_PCR`                     | řízení CA1/CA2/CB1/CB2                         |
| `$C01D`            | `VIA_IFR`                     | příznaky přerušení                           |
| `$C01E`            | `VIA_IER`                     | povolení přerušení                            |
| `$C01F`            | `VIA_ORA_NH` / `VIA_IRA_NH` | port A bez handshake                              |

V DDR nastavuje bit 1 výstup, 0 vstup; bit 0 odpovídá PA0/PB0.
Zápis do ORA/ORB nastavuje výstupní latch; fyzickou úroveň řídí také DDR
a případné alternativní funkce. Čtení portu závisí na směru a režimu
latchování. Přístupy k portům mohou potvrzovat související příznaky a
ovládat handshake; `$C01F` neprovádí handshake portu A. Podrobnosti režimů
a elektrické limity jsou v datasheetu W65C22S.

IFR bit 7 signalizuje alespoň jeden **povolený** aktivní zdroj, bity 6–0
jsou T1, T2, CB1, CB2, posuvný registr, CA1, CA2. Zápis 1 do příslušného
bitu IFR příznak maže. U IER zápis s bitem 7 = 1 vybrané bity povolí;
s bitem 7 = 0 je zakáže. Například `$C0` povolí T1, `$40` jej zakáže;
nejde o běžný přepis celého registru.

## AppartusOS a přerušení

AppartusOS používá T1 pro systémové tiky a v ACR nastavuje jeho průběžný
režim bez výstupu na PB7. **Neměň T1, jeho povolení v IER ani bity ACR
řídící T1/PB7**, nečti T1C_L a nepotvrzuj T1 přes IFR: narušil bys hodiny,
`WAIT` a `TICKS()`. Při úpravě jiných bitů ACR zachovej horní dva bity.
Nech zapnutá procesorová IRQ. Ostatní zdroje IRQ AppartusOS neobsluhuje:
bez vlastní vhodné obsluhy je nepovoluj, jinak může systém zůstat v IRQ.
Minimal ROM systémový tick neposkytuje. Podrobnosti jsou v
[manuálu IRQ](IRQ.md) a [popisu časování](../../Firmware/README.md#appartusos-18-irq-timing).
Volitelné VFS zařízení `VIA` také používá port A, ale nenastavuje jeho DDR.

## Assembler: PB0 výstup, PB1 vstup

Příklad předpokládá, že PB0 není připojen k jinému výstupu a PB1 má externě
definovanou úroveň. Ostatní bity DDR se zachovají; čtení portu může změnit
hodnoty zapsané do latch vstupních bitů. Rutinu nepouštěj současně s jiným
kódem měnícím port B.

```asm
.include "io.inc65"

    LDA VIA_ORB
    ORA #VIA_PB0
    STA VIA_ORB             ; připrav výstupní latch
    LDA VIA_DDRB
    ORA #VIA_PB0
    AND #$FD                ; PB1 vstup
    STA VIA_DDRB
    LDA VIA_IRB
    AND #VIA_PB1            ; A = 0 nebo 2
```

Čtení portu může mít vedlejší účinky na handshake a příznaky CB. Vstupní
bity přečtené při úpravě ORB se zároveň zapíší do jejich výstupního latch;
při pozdější změně směru s tím počítej. Pro čistě výstupní aplikace lze
udržovat vlastní stínovou kopii latch.

## BASIC: PB0 výstup, PB1 vstup

`POKE` zapisuje spodní bajt hodnoty, `PEEK` vrací 0–255. Příklad je
samostatný program; `B` obsahuje 0 nebo 2. Při použití portu platí stejná
omezení a vedlejší účinky jako u assembleru.

```basic
10 POKE $C010,PEEK($C010) OR 1
20 POKE $C012,(PEEK($C012) OR 1) AND 253
30 B=PEEK($C010) AND 2
40 PRINT B
50 END
```

Pro změnu všech bitů například `POKE $C011,85` připraví střídavý vzorek
a `POKE $C013,255` nastaví PA0–PA7 jako výstupy. Pokud už jsou některé
piny výstupní, první zápis je změní ihned. Používej to jen při odpovídajícím
zapojení; příkazy přepíší všechny výstupy a směry portu A.

## Joystick na portu B

Tento příklad používá **digitální joystick se šesti samostatnými signály**
U, R, D, L a tlačítky T1, T2. Každý signál má vlastní pull-up na +5 V;
při stisku se spojí s GND. Rozepnutý vstup tedy čte 1, stisknutý 0.
Přiřazení odpovídá tomuto joysticku, nikoli univerzálnímu pinoutu. Analogové
výstupy potenciometrů nelze tímto způsobem přímo číst.

### Zapojení

Připojuj při vypnutém napájení a ověř piny joysticku i JP8 podle jejich
označení. Schéma představuje logické propojení, nikoli pohled na konektor:

```text
Joystick                              BigBoard 11-2-1, JP8

U      (vlastní pull-up na +5 V)  ----  pin 18  PB7
R      (vlastní pull-up na +5 V)  ----  pin 16  PB6
D      (vlastní pull-up na +5 V)  ----  pin 14  PB5
L      (vlastní pull-up na +5 V)  ----  pin 12  PB4
T1     (vlastní pull-up na +5 V)  ----  pin 10  PB3
T2     (vlastní pull-up na +5 V)  ----  pin 8   PB2
GND                               ----  pin 19  GND
```

| Funkce       | Bit |   Maska | Stisk     |
| ------------ | --: | ------: | --------- |
| U — nahoru  | PB7 | `$80` | bit 7 = 0 |
| R — doprava | PB6 | `$40` | bit 6 = 0 |
| D — dolů   | PB5 | `$20` | bit 5 = 0 |
| L — doleva  | PB4 | `$10` | bit 4 = 0 |
| T1           | PB3 | `$08` | bit 3 = 0 |
| T2           | PB2 | `$04` | bit 2 = 0 |

Další pull-upy na desce ani v tomto zapojení nejsou potřeba. Pokud
joystick potřebuje napájení pro své pull-upy, připoj jej podle jeho
specifikace; pro kompatibilní 5V modul lze použít +5 V na JP8 pinu 1 nebo
2. Nepřipojuj paralelně dva nezávislé napájecí zdroje. Ověř kompatibilitu
napětí, proudovou spotřebu a přípustné úrovně vstupů VIA; 3,3V joystick
nepřipojuj automaticky k 5 V a v případě potřeby použij převodník úrovní.
Před připojením také zajisti, aby PB2–PB7 nebyly používány jako výstupy
nebo pro jinou funkci; příklady níže je nastaví jako vstupy.

### Assembler: čtení joysticku

Příklad nastaví PB2–PB7 jako vstupy, zachová směr PB0–PB1 a vypne
vstupní latch portu B, aby se četl aktuální stav. Tím změní režim čtení
pro **celý** port B; nepoužívej jej souběžně s kódem, který latch potřebuje.
Ostatní bity ACR včetně nastavení systémového časovače T1 zůstanou beze
změny. Čtení portu B může potvrdit související příznaky CB.

```asm
.include "io.inc65"

.segment "CODE"
    LDA VIA_DDRB
    AND #$03            ; PB2–PB7 jako vstupy
    STA VIA_DDRB
    LDA VIA_ACR
    AND #$FD            ; vypnout latch vstupů portu B
    STA VIA_ACR

    LDA VIA_IRB
    AND #$FC
    STA joy_state       ; jeden vzorek šesti signálů
    LDA joy_state
    AND #$80
    BEQ up_pressed
    JMP done            ; UP není stisknut
up_pressed:
    ; obsluha UP
done:

.segment "BSS"
joy_state: .res 1
```

Další směry a tlačítko testuj stejným způsobem maskami z tabulky; více
nulových bitů znamená současný stisk. Chceš-li průběžný stav, čti
`VIA_IRB` opakovaně.

### BASIC: binární výpis

AppartusOS používá přerušení časovače T1 pro systémové tiky. Současný
BASIC neumožňuje spustit vlastní BASIC obsluhu přímo z IRQ a samotná
změna stavu PB2–PB7 v tomto zapojení nevyvolá přímo IRQ. PB6 lze sice
využít jako vstup čítače T2, ten ale nesleduje změny všech šesti signálů.
Program proto pomocí
`WAIT` využívá systémové tiky založené na IRQ a joystick čte až v běžícím
BASIC programu, nikoli v obsluze přerušení. Krátký stisk mezi vzorky se
může ztratit. K ukončení stiskni `Q` v sériové konzoli.

Přibližně každých 100 ms načte stav a při změně vypíše osm bitů v pořadí
`URDLT1T2--`, od PB7 po PB0. Poslední dva bity program maskuje na nulu:
nejsou tedy skutečným stavem PB1 a PB0. Například `01111100` znamená
stisknuté U; `11111100` znamená žádný stisk. Stejně jako assemblerový
příklad změní latchování celého portu B.

```basic
10 POKE $C012,PEEK($C012) AND $03
20 POKE $C01B,PEEK($C01B) AND $FD
30 P=-1
40 J=PEEK($C010) AND $FC
50 IF J=P THEN 140
60 P=J
70 M=128
80 FOR I=1 TO 8
90 IF (J AND M)=0 THEN PRINT "0";
100 IF (J AND M)<>0 THEN PRINT "1";
110 M=M/2
120 NEXT I
130 PRINT
140 GET K$
150 IF K$="Q" THEN END
160 WAIT 10
170 GOTO 40
```

Toto připojení používá přímo VIA na JP8, nikoli samostatný
[vstupní port joysticku na JP1](JOYSTICK.md).

Příklady jsou odvozené ze schématu a zdrojového kódu, nikoli nově
ověřené na fyzické desce.
