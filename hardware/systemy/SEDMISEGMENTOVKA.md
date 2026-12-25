# Sedmisegmentový LED displej

Platí pro [schéma BigBoard 11-2-1](../Eagle/SBC_65C02_IRQ_BigBoard_v11-2-1.sch).
DISP1 má společnou anodu, segmenty jsou přes odpory připojené k registru
IC2. Zápis do `$C040–$C04F` (CS4) uloží nový vzorek; všechny adresy okna
vybírají tentýž registr. Pro zpětné čtení uložené hodnoty není samostatný
registr. Po resetu se IC2 nuluje, a tedy rozsvítí segmenty.

| Bit | 7 | 6 | 5 | 4 | 3 | 2 | 1 | 0 |
|---|---|---|---|---|---|---|---|---|
| Segment | DP | G | F | E | D | C | B | A |

**Nula segment rozsvítí, jednička zhasne.** Například `$FF` vše zhasne,
`$F9` zobrazí 1 a `$7F` rozsvítí jen desetinnou tečku. Některé vzory
číslic bez tečky:

| Číslice | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 |
|---|---|---|---|---|---|---|---|---|---|---|
| Hodnota | `$C0` | `$F9` | `$A4` | `$B0` | `$99` | `$92` | `$82` | `$F8` | `$80` | `$90` |

## Assembler: číslice 1 a zhasnutí

```asm
    LDA #$F9
    STA $C040       ; zobraz 1
    ; ... vlastní program ...
    LDA #$FF
    STA $C040       ; zhasni
```

## BASIC: číslice 1 a zhasnutí

```basic
10 POKE $C040,$F9
20 WAIT 100
30 POKE $C040,$FF
40 END
```

`WAIT 100` je přibližně jedna sekunda a vyžaduje funkční systémový tick
AppartusOS. Bez čekání lze hodnoty zapisovat i přímo na BASIC promptu.

CS4 není vyvedeno na ISA. Karta, která tyto adresy sama dekóduje ze
sběrnice, však může na zápis také reagovat. Studio podle současné dokumentace displej
neemuluje. Hodnoty jsou odvozené ze schématu, nikoli nově ověřené na
fyzické desce. Ostatní indikační LED jsou připojeny k signálům desky,
ne k tomuto registru; IRQ LED popisuje [IRQ manuál](IRQ.md).
