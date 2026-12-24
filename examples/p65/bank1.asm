.setcpu "65C02"
.include "kernel_api.inc"
.segment "CODE"
    OS_PRINTLN message
    RTS
.segment "RODATA"
message: .asciiz "HELLO FROM BANK 1"
