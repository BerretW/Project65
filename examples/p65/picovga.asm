; PICOVGA.P65 - optional text-graphics service, interface $20 v1.
.setcpu "65C02"
.include "kernel_api.inc"

.segment "HEADER"
    .res 64
.segment "CODE"
    jmp no_entry
    jmp init
    jmp shutdown
    .byte 1, 1, 0
    .byte IFACE_PICOVGA, 1, 0
    .addr video_call

no_entry:
    sec
    rts
init:
    lda PICO_BASE+15
    sec
    sbc #$A4
    cmp #3
    rts
shutdown:
    clc
    rts

; X = operation, A/Y = parameters. C=1 on invalid request or absent device.
; Preserve A/Y through the presence check.
video_call:
    pha
    jsr init
    pla
    bcs failed
    cpx #VGA_PRESENT
    beq shutdown
    cpx #VGA_CLEAR
    beq clear
    cpx #VGA_COLOR
    beq color
    cpx #VGA_FOREGROUND
    beq foreground
    cpx #VGA_LOCATE
    beq locate
    cpx #VGA_PUTC
    beq putc
failed:
    sec
    rts
clear:
    jmp PICO_CLEAR
color:
    ; Packed 3-bit foreground and background, bit 3/7 not allowed.
    bit #$88
    bne failed
    jmp PICO_COLOR
foreground:
    cmp #8
    bcs failed
    eor PICO_REG_COLOR
    and #$8F
    eor PICO_REG_COLOR
    jmp PICO_COLOR
locate:
    cmp #40
    bcs failed
    cpy #25
    bcs failed
    tax
    jmp PICO_CURSOR
putc:
    jmp PICO_PUTC
