.setcpu "65C02"
.include "kernel_api.inc"
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    OS_PRINTLN message
    RTS
.segment "RODATA"
message: .asciiz "HELLO FROM P65"
