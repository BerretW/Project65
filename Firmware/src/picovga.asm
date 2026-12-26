; PicoVGA text driver. This module owns every text/cursor/colour register.
;
; The card is optional. It is identified by the API ID register ($C0FF): $A4,
; $A5 or $A6. The ID is read on every call, so a card that starts more slowly
; than the CPU is still found and no presence flag has to be kept in RAM.
; Build with -D P65_PICOVGA_ASSUME=1 for old cards without an ID register.
;
; All output calls return C=0 when written and C=1 when no card answered.
; X and Y are preserved.
.include "io.inc65"

.setcpu "65C02"
.smart on
.autoimport on

.export _picovga_init, _picovga_check
.export _picovga_putc, _picovga_clear, _picovga_color, _picovga_cursor
.export _picovga_foreground
.export gr_put_byte

PICOVGA_API = PICOVGA_BASE + 15

.segment "CODE"

; Writes to an empty slot are harmless, so initialisation needs no check.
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

; C=0 card present, C=1 absent. Preserves A, X and Y.
_picovga_check:
.ifdef P65_PICOVGA_ASSUME
    CLC
.else
    PHA
    LDA PICOVGA_API
    SEC
    SBC #$A4
    CMP #3
    PLA
.endif
    RTS

_picovga_putc:
gr_put_byte:
    JSR _picovga_check
    BCS absent
    STA PICOVGA_DATA
absent:
    RTS

_picovga_clear:
    LDA #$80
    JSR _picovga_check
    BCS absent
    STA PICOVGA_CONTROL
    RTS

; A=foreground 0-7; the background stays as it is.
_picovga_foreground:
    EOR PICOVGA_COLOR
    AND #$8F
    EOR PICOVGA_COLOR
; A=foreground + 16*background
_picovga_color:
    JSR _picovga_check
    BCS absent
    STA PICOVGA_COLOR
    RTS

; X=column, Y=row
_picovga_cursor:
    JSR _picovga_check
    BCS absent
    STX PICOVGA_X
    STY PICOVGA_Y
    RTS
