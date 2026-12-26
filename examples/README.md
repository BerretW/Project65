# Příklady pro Project65

| Příklad | Zdroj | Sestavení nebo spuštění |
|---|---|---|
| BASIC hry a EXRAM diagnostika | [basic](basic/) | Nahraj `.bas` do AppartusOS. Před zápisovým EXRAM testem zálohuj obsah karty. |
| Bankované `.P65` aplikace | [p65](p65/) | [`build_p65_examples.bat`](../build_p65_examples.bat), viz [návod](../docs/p65/P65_GAME_DEVELOPMENT.md) |
| Testy skutečného HW | [BASIC/P65 acceptance test](p65/README.md) | BASIC testy a EXRAM test spouštějí destruktivní operace jen po potvrzení |
| SHMUP z interní RAM | [shmup](shmup/README.md) | [`build_shmup.bat`](../build_shmup.bat) |
| PicoVGA hry a testy | [Breakout](picovga_breakout/README.md), [Galaxian](picovga_galaxian/README.md), [VGA testy](vga_test/) | `examples\<název>\build.bat` |
| Diagnostika | [IRQ tick](irq_tick_test/README.md), [RAM test ROM](ram_test/readme.md), [Memory monitor](mem_mon/) | Viz konkrétní příklad |
| Další ASM ukázky | [APRTS VGA](aprts_vga/), [audio](audio/), [hello](hello/), [VERA](vera_test/README.md) | `examples\<název>\build.bat` |

Buildy ukládají binární soubory, HEX a mezivýsledky do `output/examples/`
v kořeni repozitáře. U příkladu s IRQ je přiložen také hotový Intel HEX
pro nahrávání bez assembleru.
