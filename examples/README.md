# Příklady pro Project65

| Příklad | Zdroj | Sestavení nebo spuštění |
|---|---|---|
| BASIC hry a EXRAM diagnostika | [basic](basic/) | Nahraj `.bas` do `BASIC.P65`. Před zápisovým EXRAM testem zálohuj obsah karty. |
| Bankované `.P65` aplikace | [p65](p65/) | [`build_p65_examples.bat`](../build_p65_examples.bat), viz [návod](../docs/p65/P65_GAME_DEVELOPMENT.md) |
| Testy skutečného HW | [BASIC/P65 acceptance test](p65/README.md) | BASIC testy a EXRAM test spouštějí destruktivní operace jen po potvrzení |
| SHMUP z interní RAM | [shmup](shmup/README.md) | [`build_shmup.bat`](../build_shmup.bat) |
| PicoVGA hra | [Galaxian](picovga_galaxian/README.md) | `examples\picovga_galaxian\build.bat` |
| Diagnostika | [IRQ tick](irq_tick_test/README.md), [Memory monitor](mem_mon/) | Viz konkrétní příklad |

Buildy ukládají binární soubory, HEX a mezivýsledky do `output/examples/`
v kořeni repozitáře. U příkladu s IRQ je přiložen také hotový Intel HEX
pro nahrávání bez assembleru. Příklady pro starší desku V10 jsou v
[archivu](../archive/pre_v12/).
