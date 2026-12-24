; PicoVGA PETSCII control-code and character-set test.
; Exercises PETSCII control codes via $CF00 (no $CF06 color writes during test),
; complete ASCII $20-$7F, complete graphics set $A0-$FF, box drawing, and cursor
; movement codes ($11/$91/$1D/$9D).
;
; Run from RAM at $3100.
;
; Build:
;   ca65 -t none --cpu 65C02 petscii_test.asm -o petscii_test.o
;   ld65 -t none -S $3100 petscii_test.o -o petscii_test.bin
;   python ../ihex_gen.py petscii_test.bin 3100 petscii_test.hex

.setcpu "65C02"

ROM_PRINTLN = $FF18

PICO_DATA    = $CF00
PICO_X       = $CF04
PICO_Y       = $CF05
PICO_CONTROL = $CF07

; Safe user ZP (AppartusOS + cc65 occupy $00-$45)
STR_PTR  = $80
ROW_IDX  = $82
CHAR_VAL = $83
COL_CNT  = $84

.org $3100

start:
    LDA #<msg_start
    LDX #>msg_start
    JSR ROM_PRINTLN

    ; Enable cursor + auto-LF on CR, set black BG + white FG via PETSCII codes,
    ; clear screen with PETSCII CLR ($93), and verify HOME ($13) overwrites (0,0).
    LDA #$05
    STA PICO_CONTROL
    LDA #$80                ; black background
    STA PICO_DATA
    LDA #$05                ; white foreground
    STA PICO_DATA
    LDA #$92                ; reverse off
    STA PICO_DATA
    LDA #$93                ; PETSCII CLR + HOME
    STA PICO_DATA
    LDA #'X'                ; overwritten by row 0 if HOME ($13) works
    STA PICO_DATA
    LDA #$13                ; PETSCII HOME -> (0,0)
    STA PICO_DATA

    ; Row 0: double-line top border ($F6, 38x $F4, $F7)
    LDA #$F6
    STA PICO_DATA
    LDA #$F4
    LDX #38
    JSR repeat_char
    LDA #$F7
    STA PICO_DATA

    ; Row 1: title banner with card suits, arrows and pi
    STZ PICO_X
    LDA #1
    STA PICO_Y
    LDA #<banner_row
    LDX #>banner_row
    JSR screen_puts

    ; Row 2: double-line bottom border ($F8, 38x $F4, $F9)
    STZ PICO_X
    LDA #2
    STA PICO_Y
    LDA #$F8
    STA PICO_DATA
    LDA #$F4
    LDX #38
    JSR repeat_char
    LDA #$F9
    STA PICO_DATA

    ; Row 3: PETSCII FG colors, custom BG colors ($80-$87), and reverse ($12/$92)
    STZ PICO_X
    LDA #3
    STA PICO_Y
    LDA #<row_colors_rvs
    LDX #>row_colors_rvs
    JSR screen_puts

    ; Row 4: Backspace ($08) and DEL ($14) tests
    STZ PICO_X
    LDA #4
    STA PICO_Y
    LDA #<row_edit_codes
    LDX #>row_edit_codes
    JSR screen_puts

    ; Row 5: header for full $A0-$FF graphic character map
    STZ PICO_X
    LDA #5
    STA PICO_Y
    LDA #<row_gfx_hdr
    LDX #>row_gfx_hdr
    JSR screen_puts

    ; Rows 6-11: full $A0-$FF table (6 rows x 16 chars)
    STZ ROW_IDX
    LDA #$A0
    STA CHAR_VAL
gfx_row_loop:
    STZ PICO_X
    LDA ROW_IDX
    CLC
    ADC #6
    STA PICO_Y

    ; Row label: 'A'..'F' + "0: "
    LDA ROW_IDX
    CLC
    ADC #'A'
    STA PICO_DATA
    LDA #'0'
    STA PICO_DATA
    LDA #':'
    STA PICO_DATA
    LDA #' '
    STA PICO_DATA

    LDA #16
    STA COL_CNT
gfx_col_loop:
    LDA CHAR_VAL
    STA PICO_DATA
    INC CHAR_VAL
    DEC COL_CNT
    BNE gfx_col_loop

    INC ROW_IDX
    LDA ROW_IDX
    CMP #6
    BNE gfx_row_loop

    ; Right-side rounded box (cols 21-38, rows 6-11) for cursor & shade tests
    LDA #21
    STA PICO_X
    LDA #6
    STA PICO_Y
    LDA #$C9                ; rounded top-left
    STA PICO_DATA
    LDA #$C0
    LDX #16
    JSR repeat_char
    LDA #$CF                ; rounded top-right
    STA PICO_DATA

    LDA #21
    STA PICO_X
    LDA #7
    STA PICO_Y
    LDA #<box_row7
    LDX #>box_row7
    JSR screen_puts

    LDA #21
    STA PICO_X
    LDA #8
    STA PICO_Y
    LDA #<box_empty
    LDX #>box_empty
    JSR screen_puts

    LDA #21
    STA PICO_X
    LDA #9
    STA PICO_Y
    LDA #<box_empty
    LDX #>box_empty
    JSR screen_puts

    LDA #21
    STA PICO_X
    LDA #10
    STA PICO_Y
    LDA #<box_row10
    LDX #>box_row10
    JSR screen_puts

    LDA #21
    STA PICO_X
    LDA #11
    STA PICO_Y
    LDA #$CA                ; rounded bottom-left
    STA PICO_DATA
    LDA #$C0
    LDX #16
    JSR repeat_char
    LDA #$CB                ; rounded bottom-right
    STA PICO_DATA

    ; Exercise cursor codes ($1D right, $9D left, $11 down, $91 up) inside box.
    ; Expected visual inside box:
    ;   row 8: 12 OK
    ;   row 9: 43
    LDA #24
    STA PICO_X
    LDA #8
    STA PICO_Y
    LDA #<cursor_seq
    LDX #>cursor_seq
    JSR screen_puts

    ; Rows 13-16: full ASCII $20-$7F (3 rows x 32 chars; $7F is solid block)
    STZ PICO_X
    LDA #13
    STA PICO_Y
    LDA #<row_ascii_hdr
    LDX #>row_ascii_hdr
    JSR screen_puts

    STZ ROW_IDX
    LDA #$20
    STA CHAR_VAL
ascii_row_loop:
    STZ PICO_X
    LDA ROW_IDX
    CLC
    ADC #14
    STA PICO_Y

    ; Row label: '2'/'4'/'6' + "0: "
    LDA ROW_IDX
    ASL A
    CLC
    ADC #'2'
    STA PICO_DATA
    LDA #'0'
    STA PICO_DATA
    LDA #':'
    STA PICO_DATA
    LDA #' '
    STA PICO_DATA

    LDA #32
    STA COL_CNT
ascii_col_loop:
    LDA CHAR_VAL
    STA PICO_DATA
    INC CHAR_VAL
    DEC COL_CNT
    BNE ascii_col_loop

    INC ROW_IDX
    LDA ROW_IDX
    CMP #3
    BNE ascii_row_loop

    ; Row 18: 7 colored hearts ($D3) using PETSCII color codes
    STZ PICO_X
    LDA #18
    STA PICO_Y
    LDA #<row_hearts
    LDX #>row_hearts
    JSR screen_puts

    ; Rows 19-21: single/double box junctions, diagonals, circles, triangles
    STZ PICO_X
    LDA #19
    STA PICO_Y
    LDA #<row_shapes1
    LDX #>row_shapes1
    JSR screen_puts

    STZ PICO_X
    LDA #20
    STA PICO_Y
    LDA #<row_shapes2
    LDX #>row_shapes2
    JSR screen_puts

    STZ PICO_X
    LDA #21
    STA PICO_Y
    LDA #<row_shapes3
    LDX #>row_shapes3
    JSR screen_puts

    ; Row 23: summary footer; ensure black BG / white FG / RVS OFF
    STZ PICO_X
    LDA #23
    STA PICO_Y
    LDA #<row_footer
    LDX #>row_footer
    JSR screen_puts

    ; Park cursor on row 24 so it does not cover test output
    STZ PICO_X
    LDA #24
    STA PICO_Y

    LDA #<msg_done
    LDX #>msg_done
    JSR ROM_PRINTLN
    RTS

; Write character in A, repeated X times, to PICO_DATA.
repeat_char:
    STA PICO_DATA
    DEX
    BNE repeat_char
    RTS

; In: A = string address low byte, X = high byte. Zero-terminated.
screen_puts:
    STA STR_PTR
    STX STR_PTR+1
    LDY #$00
screen_puts_loop:
    LDA (STR_PTR),Y
    BEQ screen_puts_done
    STA PICO_DATA
    INY
    BNE screen_puts_loop
    INC STR_PTR+1
    BRA screen_puts_loop
screen_puts_done:
    RTS

msg_start: .byte "PicoVGA PETSCII test started", 0
msg_done:  .byte "PicoVGA PETSCII test complete", 0

banner_row:
    .byte $F5, " PICOVGA PETSCII TEST   "
    .byte $C1, $1C, $D3, $05, $D8, $1C, $DA, $05, " "
    .byte $9E, $EB, $EC, $ED, $EE, " "
    .byte $9F, $DE, $05, "   ", $F5, 0

row_colors_rvs:
    .byte "FG:"
    .byte $05, "W", $1C, "R", $1E, "G", $1F, "B"
    .byte $9C, "M", $9E, "Y", $9F, "C", $87, $90, "K", $80, $05
    .byte " BG:"
    .byte $80, "0", $81, "1", $82, "2", $83, "3"
    .byte $84, "4", $85, "5", $86, "6", $87, $90, "7", $80, $05
    .byte " RVS:", $12, "INV", $92, " OK", 0

row_edit_codes:
    .byte "BS:ABX", $08, "C  DEL:12X", $14, "3  CLR:$93 HOME:$13", 0

row_gfx_hdr:
    .byte "GFX 0123456789ABCDEF", 0

box_row7:
    .byte $C2, " CURSOR $1D/$11 ", $C2, 0

box_empty:
    .byte $C2, "                ", $C2, 0

box_row10:
    .byte $C2, " SHADE: ", $A6, $A8, $DC, $E6, $7F, $FF, "  ", $C2, 0

cursor_seq:
    .byte "12", $9D, $11, "3", $9D, $9D, "4", $91, $1D, " OK", 0

row_ascii_hdr:
    .byte "ASCII $20-$7F ($7F=block):", 0

row_hearts:
    .byte "HEARTS: "
    .byte $1C, $D3, $1E, $D3, $9E, $D3, $1F, $D3
    .byte $9C, $D3, $9F, $D3, $05, $D3
    .byte "  (1..7 via $CF00)", 0

row_shapes1:
    .byte "BOX/T:  ", $B0, $C0, $B2, $C0, $AE
    .byte "  ", $F6, $F4, $FC, $F4, $F7
    .byte "  ", $CD, $CE, $D6, $D1, $D7, 0

row_shapes2:
    .byte "        ", $AB, $C0, $DB, $C0, $B3
    .byte "  ", $FA, $F4, $FE, $F4, $FB
    .byte "  ", $A9, $E7, $E8, $DF, $DE, 0

row_shapes3:
    .byte "        ", $AD, $C0, $B1, $C0, $BD
    .byte "  ", $F8, $F4, $FD, $F4, $F9
    .byte "  ", $BC, $EF, $F0, $F1, $F2, $F3, 0

row_footer:
    .byte $80, $92, $05, "PETSCII TEST OK - READY FOR STRESS TEST", 0
