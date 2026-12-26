; COUNTER.P65 - a resident application keeps its data in its own EXRAM bank.
; Each XRUN COUNTER prints one more; XDEL COUNTER and a new XLOAD start over.
.setcpu "65C02"
.include "kernel_api.inc"
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    INC runs
    OS_PRINT label
    LDA runs
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    RTS
runs:  .byte 0
label: .asciiz "RUN COUNT: "
