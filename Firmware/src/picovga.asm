.include "io.inc65"

.setcpu "65C02"
.smart on
.autoimport on

.export _picovga_init
.export _picovga_putc, _picovga_clear, _picovga_color, _picovga_cursor
.export gr_put_byte, _picovga_available

.segment "BSS"
picovga_present: .res 1

.segment "CODE"

PICO_API = PICOVGA_BASE + 15

_picovga_init:
    LDA PICO_API
    CMP #$A4
    BEQ @present
    CMP #$A5
    BEQ @present
    CMP #$A6
    BEQ @present
    STZ picovga_present
    RTS
@present:
    LDA #1
    STA picovga_present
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
    PHA
    LDA picovga_present
    BEQ @absent
    PLA
    STA PICOVGA_DATA
    CLC
    RTS
@absent:
    PLA
    SEC
    RTS

_picovga_clear:
    LDA picovga_present
    BEQ @absent
    LDA #$80
    STA PICOVGA_CONTROL
    CLC
    RTS
@absent:
    SEC
    RTS

_picovga_color:
    PHA
    LDA picovga_present
    BEQ @absent
    PLA
    STA PICOVGA_COLOR
    CLC
    RTS
@absent:
    PLA
    SEC
    RTS

_picovga_cursor:
    LDA picovga_present
    BEQ @absent
    STX PICOVGA_X
    STY PICOVGA_Y
    CLC
    RTS
@absent:
    SEC
    RTS

_picovga_available:
    LDA picovga_present
    BEQ @absent
    CLC
    RTS
@absent:
    SEC
    RTS
