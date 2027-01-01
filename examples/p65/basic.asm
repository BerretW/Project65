; Foreground BASIC application (EE0:/BASIC.P65).
.setcpu "65C02"
.segment "HEADER"
    .res 64, 0
.include "../../Firmware/src/os/appartus_basic.asm"
.assert basic_p65_entry = $8040, lderror, "BASIC entry moved"
