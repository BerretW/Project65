; Foreground BASIC application. Same interpreter source as the ROM variant.
.setcpu "65C02"
P65_BASIC_APP = 1
P65_ENABLE_EXRAM = 0
.segment "HEADER"
    .res 64, 0
.include "../../Firmware/src/os/appartus_basic.asm"
.assert basic_p65_entry = $8040, lderror, "BASIC entry moved"
