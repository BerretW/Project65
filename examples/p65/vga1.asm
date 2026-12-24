.setcpu "65C02"
.include "kernel_api.inc"
.segment "CODE"
    LDX #0
@loop:
    LDA sprite,X
    STA PICO_DATA
    INX
    CPX #sprite_end-sprite
    BNE @loop
    RTS
.segment "RODATA"
sprite:
    .byte $1B,1,0,40,0,32,2
    .repeat 16, row
        .if row = 0 .or row = 15
            .byte $FF,$FF
        .else
            .byte $80,$01
        .endif
    .endrepeat
    .byte 1
sprite_end:
