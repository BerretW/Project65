# Vstupní port joysticku

Platí pro [schéma BigBoard 11-2-1](../Eagle/SBC_65C02_IRQ_BigBoard_v11-2-1.sch).
Osm vstupů čte buffer IC1 na `$C030–$C03F` (CS3); všechny adresy okna
vrací stejné vstupy. RN2 přitahuje jednotlivé vstupy k +5 V přes 22 kΩ.
Spínač připojený mezi vstup a GND vrací **0 při sepnutí, 1 při rozepnutí**.
Směry a tlačítka nejsou schématem určeny: přiřaď si je podle připojeného
ovladače, nepředpokládej standardní pinout jiného joysticku.

| JP1 pin | Signál | Bit | Maska |
|---:|---|---:|---:|
| 1 | +5 V | — | — |
| 2 | JOY_1 | 0 | `$01` |
| 3 | JOY_2 | 1 | `$02` |
| 4 | JOY_3 | 2 | `$04` |
| 5 | JOY_4 | 3 | `$08` |
| 6 | JOY_5 | 4 | `$10` |
| 7 | JOY_6 | 5 | `$20` |
| 8 | JOY_7 | 6 | `$40` |
| 9 | JOY_8 | 7 | `$80` |
| 10 | GND | — | — |

Připojuj při vypnutém napájení, ověř číslování a polaritu konektoru.
Nezkratuj +5 V s GND a nepřiváděj na vstup vyšší napětí než připouští
dané 5V zapojení. Při testu připoj například spínač mezi piny 2 a 10,
nikoli mezi +5 V a GND. Pro aktivní elektroniku ověř kompatibilitu úrovní
a společnou zem.

## Assembler: test JOY_1

```asm
    LDA $C030
    AND #$01
    BEQ stisknuto
    ; rozepnuto
    JMP hotovo
stisknuto:
    ; sepnuto
hotovo:
```

Pro více tlačítek přečti byte jednou a
testuj jednotlivé masky ze stejného vzorku.

## BASIC: čtení JOY_1 a JOY_2

```basic
10 J=PEEK($C030)
20 IF (J AND 1)=0 THEN PRINT "JOY 1 SEPNUT"
30 IF (J AND 2)=0 THEN PRINT "JOY 2 SEPNUT"
40 END
```

CS3 není vyvedeno na ISA. Karta, která toto okno sama dekóduje ze sběrnice
a při čtení také řídí data, však může způsobit konflikt. Současné profily Studia
vstup joysticku 11.2 neemulují. Příklady jsou odvozené ze schématu, nikoli
nově ověřené na fyzické desce.
