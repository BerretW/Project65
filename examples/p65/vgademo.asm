.setcpu "65C02"
.include "kernel_api.inc"
.segment "HEADER"
    .res 64, 0
.segment "CODE"
    STZ OS_ZP_OSPTR
    LDA #$80
    STA OS_ZP_OSPTR+1
    LDA #1
    JMP OS_BANK_CALL
