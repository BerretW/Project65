; VERA VGA visual test, loaded at $3100 and called as a subroutine.
; Uses the same 80x60 1bpp tile mode and font as vera_test.asm.
.setcpu "65C02"

ADDR_LO     = $C000
ADDR_MI     = $C001
ADDR_HI     = $C002
DATA0       = $C003
CTRL        = $C005
DC_VIDEO    = $C009
DC_HSCALE   = $C00A
DC_VSCALE   = $C00B
DC_BORDER   = $C00C
L0_CONFIG   = $C00D
L0_MAPBASE  = $C00E
L0_TILEBASE = $C00F
L0_HSCROLL_L = $C010
L0_HSCROLL_H = $C011
L0_VSCROLL_L = $C012
L0_VSCROLL_H = $C013

PTR         = $F0               ; two bytes
ROW         = $F2
COL         = $F3
COLOR       = $F4

.org $3100

start:
    PHP
    CLD
    STZ CTRL
    LDA #$01                    ; VGA, layers disabled while drawing
    STA DC_VIDEO

    ; Full 640x480 active area, independent of previous display settings.
    LDA #2
    STA CTRL
    STZ DC_VIDEO                ; HSTART / 4
    LDA #160
    STA DC_HSCALE               ; HSTOP / 4
    STZ DC_VSCALE               ; VSTART / 2
    LDA #240
    STA DC_BORDER               ; VSTOP / 2
    STZ CTRL
    LDA #$80
    STA DC_HSCALE
    STA DC_VSCALE
    STZ DC_BORDER
    LDA #$60                    ; 128x64, 1bpp tiles
    STA L0_CONFIG
    STZ L0_MAPBASE
    LDA #$20                    ; tile data at $04000
    STA L0_TILEBASE
    STZ L0_HSCROLL_L
    STZ L0_HSCROLL_H
    STZ L0_VSCROLL_L
    STZ L0_VSCROLL_H

    ; Sixteen explicitly defined colors at $1FA00.
    STZ ADDR_LO
    LDA #$FA
    STA ADDR_MI
    LDA #$11
    STA ADDR_HI
    LDX #0
@palette:
    LDA palette,X
    STA DATA0
    INX
    CPX #32
    BNE @palette

    ; Upload font and a one-pixel checkerboard tile.
    STZ ADDR_LO
    LDA #$40
    STA ADDR_MI
    LDA #$10
    STA ADDR_HI
    LDA #<vdp_font
    STA PTR
    LDA #>vdp_font
    STA PTR+1
    LDX #4
    LDY #0
@font:
    LDA (PTR),Y
    STA DATA0
    INY
    BNE @font
    INC PTR+1
    DEX
    BNE @font
    LDX #0
@tiles:
    LDA checker,X
    STA DATA0
    INX
    CPX #8
    BNE @tiles

    ; Clear the full map, including the off-screen columns and rows.
    STZ ADDR_LO
    STZ ADDR_MI
    LDA #$10
    STA ADDR_HI
    LDX #64
@clear_row:
    LDY #128
@clear_col:
    LDA #$20
    STA DATA0
    LDA #1
    STA DATA0
    DEY
    BNE @clear_col
    DEX
    BNE @clear_row

    ; Frame at the edges of the 80x60 visible tile area.
    STZ ROW
    JSR horizontal
    LDA #59
    STA ROW
    JSR horizontal
    LDA #1
    STA ROW
@sides:
    STZ COL
    JSR set_position
    LDA #'|'
    JSR white_char
    LDA #79
    STA COL
    JSR set_position
    LDA #'|'
    JSR white_char
    INC ROW
    LDA ROW
    CMP #59
    BNE @sides

    LDA #2
    STA ROW
    LDA #3
    STA COL
    LDA #<title
    LDX #>title
    JSR text
    LDA #4
    STA ROW
    LDA #8
    STA COL
    LDA #<palette_title
    LDX #>palette_title
    JSR text

    ; 16 palette entries, four tiles wide and eight tiles high.
    LDA #6
    STA ROW
@bar_row:
    LDA #8
    STA COL
    JSR set_position
    STZ COLOR
@bar_color:
    LDY #4
@bar_tile:
    LDA #$20
    STA DATA0
    LDA COLOR
    ASL A
    ASL A
    ASL A
    ASL A
    STA DATA0
    DEY
    BNE @bar_tile
    INC COLOR
    LDA COLOR
    CMP #16
    BNE @bar_color
    INC ROW
    LDA ROW
    CMP #14
    BNE @bar_row

    LDA #14
    STA ROW
    LDA #8
    STA COL
    JSR set_position
    LDX #0
@numbers:
    LDA digits,X
    JSR white_char
    LDY #3
@spaces:
    LDA #' '
    JSR white_char
    DEY
    BNE @spaces
    INX
    CPX #16
    BNE @numbers

    LDA #18
    STA ROW
    LDA #8
    STA COL
    LDA #<grid_title
    LDX #>grid_title
    JSR text
    LDA #20
    STA ROW
@grid_row:
    LDA #8
    STA COL
    JSR set_position
@grid_col:
    LDA #$80
    JSR white_char
    INC COL
    LDA COL
    CMP #72
    BNE @grid_col
    INC ROW
    LDA ROW
    CMP #40
    BNE @grid_row

    LDA #43
    STA ROW
    LDA #8
    STA COL
    LDA #<geometry_title
    LDX #>geometry_title
    JSR text
    LDA #46
    STA ROW
    LDA #8
    STA COL
    LDA #<alphabet
    LDX #>alphabet
    JSR text
    LDA #48
    STA ROW
    LDA #8
    STA COL
    LDA #<message
    LDX #>message
    JSR text

    LDA #$11                    ; VGA + layer 0
    STA DC_VIDEO
    PLP
    RTS

set_position:
    LDA ROW
    STA ADDR_MI
    LDA COL
    ASL A
    STA ADDR_LO
    LDA #$10
    STA ADDR_HI
    RTS

white_char:
    STA DATA0
    LDA #1
    STA DATA0
    RTS

horizontal:
    STZ COL
    JSR set_position
    LDA #'+'
    JSR white_char
    LDX #78
@line:
    LDA #'-'
    JSR white_char
    DEX
    BNE @line
    LDA #'+'
    JMP white_char

; A/X = null-terminated string, ROW/COL = position.
text:
    STA PTR
    STX PTR+1
    JSR set_position
    LDY #0
@next:
    LDA (PTR),Y
    BEQ @done
    JSR white_char
    INY
    BNE @next
@done:
    RTS

; Palette bytes are GB then 0R.
palette:
    .byte $00,$00, $FF,$0F, $00,$08, $F8,$0A
    .byte $0C,$0C, $A0,$00, $80,$00, $7F,$0E
    .byte $50,$0D, $00,$06, $66,$0F, $44,$04
    .byte $88,$08, $F8,$08, $F4,$04, $CC,$0C
checker:
    .byte $AA,$55,$AA,$55,$AA,$55,$AA,$55
digits:         .byte "0123456789ABCDEF"
title:          .byte "PROJECT65 - VERA VGA VISUAL TEST",0
palette_title:  .byte "16 COLOR BARS",0
grid_title:     .byte "1-PIXEL CHECKERBOARD - SHOULD BE SHARP",0
geometry_title: .byte "FRAME SHOULD BE VISIBLE ON ALL FOUR EDGES",0
alphabet:       .byte "ABCDEFGHIJKLMNOPQRSTUVWXYZ  0123456789",0
message:        .byte "IMAGE REMAINS ON SCREEN AFTER RETURN TO SHELL",0

.include "font.asm"
