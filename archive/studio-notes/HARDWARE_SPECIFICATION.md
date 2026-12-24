# Ověřená výchozí konfigurace a nejasnosti

Zdroj: mapa BigBoard a propojení uvedené v projektu, `Firmware/src/io.inc65`,
`PicoVGA-dokumentace.md` a existující Rust model. Nejde o univerzální profil
všech revizí ani o výsledek nového ověření netlistu.

- W65C02, RAM `$0000–$7FFF` a `$8000–$BFFF`, ROM `$E000–$FFFF`.
- ACIA `$C800`, VIA1/IC18 `$CC00` (NMI), VIA2/IC16 `$CC80` (IRQ1).
- PicoVGA `$CF00`, 8 registrů zrcadlených v DEV2. Text 40×25, VRAM a CRAM;
  přesné čtení a fyzické časování reálné karty nejsou ověřeny.
- Současný model má také TMS9918A `$C000` a SAA1099 `$CD00`.
- MMU, bankování, 65C816 GX a rozdíly PCB revizí nelze odvodit z této mapy;
  v novém jádru nejsou prezentovány jako funkční.
- Sériový čip popsané desky je Rockwell R6551; případná W65C51 TDRE chyba
  nesmí být bez ověření vydávána za vlastnost konkrétního fyzického čipu.
