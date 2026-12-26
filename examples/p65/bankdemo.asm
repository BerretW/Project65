.setcpu "65C02"
.include "kernel_api.inc"
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    JSR OS_MOD_CALL         ; logical bank 1 of this module, wherever it was put
    .byte 0, 1
    .addr $8000
    OS_PRINTLN message
    RTS
.segment "RODATA"
message: .asciiz "RETURNED TO BANK 0"
