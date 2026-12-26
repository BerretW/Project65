.setcpu "65C02"
.include "kernel_api.inc"
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    JSR OS_MOD_CALL
    .byte 0, 1
    .addr $8000
    RTS
