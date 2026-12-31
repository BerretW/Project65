# BigBoard hardware

Aktivní deska používá [schéma 11-2-1](Eagle/SBC_65C02_IRQ_BigBoard_v11-2-1.sch)
a [PCB 11-2-2](Eagle/SBC_65C02_IRQ_BigBoard_v11-2-2.brd).
Ve složce [Eagle](Eagle/) jsou také náhledy desky a schématu. Zdroj hlavního
GAL22V10 dekodéru je [`GAL/gal.pld`](GAL/gal.pld).

| Oblast | Součástky a zapojení |
|---|---|
| CPU a hodiny | W65C02SP (IC4), 4 MHz z QG1; revize 11-1-1 měla děličku z 32 MHz |
| RAM | 32 KiB SRAM 62256 (IC6); IC7 má ve schématu stejný výběr a sběrnici |
| ROM | 39SF010 (IC10), 128 KiB flash; JP10 vybírá jednu 16KiB banku. IC11 (28C256) není pro aktivní firmware osazen současně s IC10. |
| Reset a sběrnice | DS1233 (IC8), 74AC244 (IC5) |
| Sériová konzole | R6551 ACIA (IC19), krystal 1,8432 MHz a USB-C bridge MCP2221A |
| Paralelní I/O | W65C22S6TP (IC16), konektor JP8, IRQ1 |
| ISA-8 | Tři sloty X1–X3, dekodéry 74HC138 (IC18/IC20); na slotech jsou vyvedeny CS8–CS15 |
| IRQ | Prioritní enkodér 74HC148 (IC17) a latch 74HC574 (IC27) |

[Interaktivní kusovník a osazovací plán (iBOM)](../IBOM.md) – generování HTML a CI artefakty pro základní desku a karty.

## Adresní mapa V11

| Adresa | Zařízení |
|---|---|
| `$0000–$7FFF` | Interní RAM |
| `$8000–$BFFF` | Okna MMU, volitelně EXRAM |
| `$C000–$C00F` | ACIA |
| `$C010–$C01F` | VIA |
| `$C020–$C02F` | IRQ latch |
| `$C030–$C03F` | CS3: čtení joysticku |
| `$C040–$C04F` | CS4: zápis sedmisegmentovky |
| `$C050–$C07F` | CS5–CS7: výstupy dekodéru nejsou ve schématu připojené |
| `$C080–$C0FF` | ISA CS8–CS15; PicoVGA je standardně na CS15 (`$C0F0`) |
| `$C100–$FFFF` | Vybraná ROM banka, mimo překrytí I/O |

IRQ0 má nejvyšší prioritu (ACIA), za ním je VIA (IRQ1), ISA (IRQ2–6)
a tlačítko S1 (IRQ7). NMI je externí vstup, ne VIA timer.

Revize 11.2 přidává sedmisegmentovku, IRQ LED, vstup joysticku a vedení
signálů pro DMA. CS3 a CS4 nejsou na slotech vyvedeny, ale karta
dekódující tato I/O okna z adresové sběrnice může s obvody desky kolidovat.
Označení `11-1-1`
nebo `V11_1_1` ve Studiích je název kompatibilního profilu, ne úplná
emulace těchto doplňků.

## Manuály systémů

Pro schéma 11-2-1 včetně příkladů pro assembler a BASIC:

- [VIA: paralelní porty, registry a časovače](systemy/VIA.md)
- [IRQ: priority, stav a systémový tick](systemy/IRQ.md)
- [Sedmisegmentový displej](systemy/SEDMISEGMENTOVKA.md)
- [Vstupní port joysticku](systemy/JOYSTICK.md)

## Obvody desky

| Oblast | Obvody |
|---|---|
| Procesor a reset | [W65C02 IC4](obvody/W65C02.md), [DS1233 IC8](obvody/DS1233.md) |
| RAM | [62256 IC6](obvody/62256.md), [AS6C1008 IC7](obvody/AS6C1008.md) |
| ROM | [39SF010 IC10](obvody/39SF010.md), [28C256 IC11](obvody/28C256.md) |
| Adresování | [GAL22V10 IC15](obvody/GAL22V10.md), [74HC138 IC18/IC20](obvody/74HC138.md), [74HCT32 IC9](obvody/74HC32.md) |
| I/O a konzole | [W65C22 IC16](obvody/W65C22.md), [R6551 IC19](obvody/R6551.md), [MCP2221A IC3](obvody/MCP2221A.md) |
| IRQ a indikace | [74HC148 IC17](obvody/74HC148.md), [74HC574 IC27](obvody/74HC574.md), [74HC273 IC2](obvody/74HC273.md) |
| Budiče | [74HC244/74HCT244 IC1/IC5](obvody/74HC244.md) |

IC6 a IC7 jsou ve schématu připojené na stejnou RAM oblast, nikoli IC7
na MMU okno. Před současným osazením ověř jejich sdílený výběr a sběrnici.

## Rozšiřující karty

- [PicoVGA: registry a grafický protokol](picovga/PicoVGA-dokumentace.md)
- [PGA2350: SD protokol A5/A6](picovga/PGA2350-SD.md)
- [EXRAM: firmware API](../docs/p65/EXRAM_KERNEL_API.md)
- Starší TMS9918A a GameDuino jsou v [archivu Eagle](../archive/10_2_1/eagle/).
