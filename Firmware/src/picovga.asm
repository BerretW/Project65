.include "io.inc65"

.setcpu "65C02"
.smart on
.autoimport on

.export _picovga_init
.export _picovga_putc, _picovga_clear, _picovga_color, _picovga_cursor
.export gr_put_byte

.segment "CODE"

_picovga_init:
    LDA #$02
    STA PICOVGA_COLOR
    LDA #$05
    STA PICOVGA_CONTROL
    STZ PICOVGA_ADDR_LO
    STZ PICOVGA_ADDR_HI
    STZ PICOVGA_MEMORY
    LDA #$80
    STA PICOVGA_CONTROL
    STZ PICOVGA_X
    STZ PICOVGA_Y
    RTS

_picovga_putc:
gr_put_byte:
    STA PICOVGA_DATA
    CLC
    RTS

_picovga_clear:
    LDA #$80
    STA PICOVGA_CONTROL
    RTS

_picovga_color:
    STA PICOVGA_COLOR
    RTS

_picovga_cursor:
    STX PICOVGA_X
    STY PICOVGA_Y
    RTS
