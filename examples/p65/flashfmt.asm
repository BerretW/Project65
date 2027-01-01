; FLASHFMT.P65 - explicit quick format for W25Q64 on /CS0.
.setcpu "65C02"
.include "kernel_api.inc"
.segment "HEADER"
.res 64,0
.segment "CODE"
    OS_PRINTLN message
    jsr ROM_GETC
    cmp #'Y'
    bne cancelled
    ldx #0
    lda #$A5
    ldy #$5A
    jsr OS_IFACE_CALL
    .byte $63,1
    bcs fail
    OS_PRINTLN success
    clc
    rts
cancelled:
    OS_PRINTLN cancel_msg
    clc
    rts
fail:
    pha
    OS_PRINT error_msg
    pla
    jsr ROM_PRINTHEX
    jsr ROM_PUTNL
    sec
    rts
message:.asciiz "QUICK FORMAT FLASH: ALL FILES LOST. Y = confirm"
success:.asciiz "FLASH FORMAT OK"
cancel_msg:.asciiz "Cancelled"
error_msg:.asciiz "FLASH FORMAT FAILED: "
