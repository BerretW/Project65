; PicoVGA stress test for 65C02 SBC (AppartusOS, load/run at $3100).
; Exercises:
;   1. CRAM color-wave blast: 256 frames x 1000 CRAM writes via $CF03 (256,000 writes)
;   2. VRAM tile morph blast: 128 frames x 1000 VRAM writes via $CF03 (128,000 writes)
;   3. Scroll storm: 120 full lines + CR via $CF00 (95 full-screen scrolls)
;   4. Bouncing PETSCII ball inside double-line frame + summary screen
;
; Self-terminating; press ESC over ACIA at any time to abort early.
;
; Build:
;   ca65 -t none --cpu 65C02 pico_stress.asm -o pico_stress.o
;   ld65 -t none -S $3100 pico_stress.o -o pico_stress.bin
;   python ../ihex_gen.py pico_stress.bin 3100 pico_stress.hex

.setcpu "65C02"

ROM_SCAN    = $FF12
ROM_PRINTLN = $FF18

PICO_DATA    = $CF00
PICO_ADDR_LO = $CF01
PICO_ADDR_HI = $CF02
PICO_MEMORY  = $CF03
PICO_X       = $CF04
PICO_Y       = $CF05
PICO_COLOR   = $CF06
PICO_CONTROL = $CF07

; Safe user ZP (AppartusOS + cc65 occupy $00-$45)
STR_PTR = $80               ; 2 bytes
FRAME   = $82
ROW     = $83
COL     = $84
TMP     = $85
BALL_X  = $86
BALL_Y  = $87
BALL_DX = $88
BALL_DY = $89
STEP_CT = $8A
DLY_LO  = $8B
DLY_HI  = $8C

.org $3100

start:
    LDA #<msg_start
    LDX #>msg_start
    JSR ROM_PRINTLN

    ; Cursor OFF, auto-LF ON, clear screen with black background.
    LDA #$07
    STA PICO_COLOR
    LDA #$84                ; clear screen + set control=$04 (cursor off, auto-LF on)
    STA PICO_CONTROL

; ===========================================================================
; Phase 1: Full-speed CRAM diagonal color wave (256 frames x 1000 writes)
; ===========================================================================
    LDA #<msg_phase1
    LDX #>msg_phase1
    JSR ROM_PRINTLN

    ; Pre-fill all 1000 VRAM cells with a repeating PETSCII texture.
    STZ PICO_ADDR_LO
    STZ PICO_ADDR_HI        ; VRAM, addr 0
    STZ ROW
p1_fill_row:
    STZ COL
p1_fill_col:
    LDA ROW
    CLC
    ADC COL
    AND #$07
    TAX
    LDA wave_chars,X
    STA PICO_MEMORY
    INC COL
    LDA COL
    CMP #40
    BNE p1_fill_col
    INC ROW
    LDA ROW
    CMP #25
    BNE p1_fill_row

    ; Blast 256 frames of 1000 CRAM bytes at maximum CPU speed.
    STZ FRAME
p1_frame_loop:
    JSR check_esc
    BCC :+
    JMP abort_exit
:

    STZ PICO_ADDR_LO
    LDA #$80                ; CRAM, addr 0
    STA PICO_ADDR_HI

    STZ ROW
p1_cram_row:
    ; Base phase = ROW + FRAME
    LDA ROW
    CLC
    ADC FRAME
    STA TMP

    LDX #40
    LDA TMP
p1_cram_col:
    ; Combine FG (bits 0-2) and BG (bits 4-6) from running phase in A.
    TAY
    AND #$07
    STA DLY_LO              ; reuse as scratch for FG
    TYA
    LSR A
    AND #$07
    ASL A
    ASL A
    ASL A
    ASL A
    ORA DLY_LO
    STA PICO_MEMORY
    TYA
    INC A
    DEX
    BNE p1_cram_col

    INC ROW
    LDA ROW
    CMP #25
    BNE p1_cram_row

    INC FRAME
    BNE p1_frame_loop

; ===========================================================================
; Phase 2: Full-speed VRAM tile morph blast (128 frames x 1000 writes)
; ===========================================================================
    LDA #<msg_phase2
    LDX #>msg_phase2
    JSR ROM_PRINTLN

    STZ FRAME
p2_frame_loop:
    JSR check_esc
    BCC :+
    JMP abort_exit
:

    STZ PICO_ADDR_LO
    STZ PICO_ADDR_HI        ; VRAM, addr 0

    STZ ROW
p2_row_loop:
    ; Cycle color per row + frame (foreground 1..7 on black/tinted BG)
    LDA ROW
    CLC
    ADC FRAME
    AND #$07
    BNE p2_fg_ok
    LDA #$07
p2_fg_ok:
    STA PICO_COLOR

    ; Pick tile from 16-entry PETSCII table based on (ROW + FRAME)
    LDA ROW
    EOR FRAME
    AND #$0F
    TAX
    LDA morph_chars,X

    LDY #40
p2_col_loop:
    STA PICO_MEMORY
    DEY
    BNE p2_col_loop

    INC ROW
    LDA ROW
    CMP #25
    BNE p2_row_loop

    INC FRAME
    LDA FRAME
    CMP #128
    BNE p2_frame_loop

; ===========================================================================
; Phase 3: Rapid scroll storm via $CF00 (120 lines = 95 full-screen scrolls)
; ===========================================================================
    LDA #<msg_phase3
    LDX #>msg_phase3
    JSR ROM_PRINTLN

    LDA #$07
    STA PICO_COLOR
    LDA #$84                ; clear + cursor off + auto-LF on
    STA PICO_CONTROL

    STZ FRAME
p3_line_loop:
    JSR check_esc
    BCC :+
    JMP abort_exit
:

    ; White line prefix "LN " + hex byte
    LDA #$05
    STA PICO_DATA
    LDA #'L'
    STA PICO_DATA
    LDA #'N'
    STA PICO_DATA
    LDA #' '
    STA PICO_DATA
    LDA FRAME
    JSR pico_put_hex
    LDA #' '
    STA PICO_DATA

    ; Pick PETSCII foreground color from 7-color table
    LDA FRAME
    AND #$07
    TAX
    LDA scroll_colors,X
    STA PICO_DATA

    ; 31 graphic characters (total 37 chars + CR -> no wrap, clean scroll)
    LDA FRAME
    AND #$0F
    TAX
    LDA morph_chars,X
    LDY #31
p3_bar_loop:
    STA PICO_DATA
    DEY
    BNE p3_bar_loop

    LDA #$0D                ; CR + auto-LF -> triggers scroll after row 24
    STA PICO_DATA

    INC FRAME
    LDA FRAME
    CMP #120
    BNE p3_line_loop

; ===========================================================================
; Phase 4: Bouncing PETSCII heart/ball inside double-line box (180 steps)
; ===========================================================================
    LDA #<msg_phase4
    LDX #>msg_phase4
    JSR ROM_PRINTLN

    LDA #$07
    STA PICO_COLOR
    LDA #$84                ; clear + cursor off
    STA PICO_CONTROL

    JSR draw_box

    LDA #2
    STA BALL_X
    LDA #2
    STA BALL_Y
    LDA #1
    STA BALL_DX
    STA BALL_DY
    LDA #180
    STA STEP_CT
    STZ FRAME

p4_step_loop:
    JSR check_esc
    BCC :+
    JMP abort_exit
:

    ; Draw dim trail dot at previous position
    LDA BALL_X
    STA PICO_X
    LDA BALL_Y
    STA PICO_Y
    LDA #$06                ; cyan/yellow trail
    STA PICO_COLOR
    LDA #$D7                ; hollow circle trail
    STA PICO_DATA

    ; Advance X with bounce inside cols 1..38
    LDA BALL_X
    CLC
    ADC BALL_DX
    STA BALL_X
    CMP #1
    BNE p4_chk_xmax
    LDA #1
    STA BALL_DX
    BRA p4_move_y
p4_chk_xmax:
    CMP #38
    BNE p4_move_y
    LDA #$FF                ; -1
    STA BALL_DX

p4_move_y:
    ; Advance Y with bounce inside rows 1..23
    LDA BALL_Y
    CLC
    ADC BALL_DY
    STA BALL_Y
    CMP #1
    BNE p4_chk_ymax
    LDA #1
    STA BALL_DY
    BRA p4_draw_ball
p4_chk_ymax:
    CMP #23
    BNE p4_draw_ball
    LDA #$FF                ; -1
    STA BALL_DY

p4_draw_ball:
    LDA BALL_X
    STA PICO_X
    LDA BALL_Y
    STA PICO_Y
    INC FRAME
    LDA FRAME
    AND #$07
    BNE p4_col_ok
    LDA #$07
p4_col_ok:
    STA PICO_COLOR
    LDA #$D3                ; PETSCII heart
    STA PICO_DATA

    ; Visible pacing delay (~15 ms at 2-4 MHz)
    LDA #20
    STA DLY_HI
p4_dly_outer:
    STZ DLY_LO
p4_dly_inner:
    DEC DLY_LO
    BNE p4_dly_inner
    DEC DLY_HI
    BNE p4_dly_outer

    DEC STEP_CT
    BNE p4_step_loop

; ===========================================================================
; Summary screen + clean exit
; ===========================================================================
    LDA #$07
    STA PICO_COLOR
    LDA #$85                ; clear + cursor ON + auto-LF ON
    STA PICO_CONTROL

    JSR draw_box

    LDA #4
    STA PICO_X
    LDA #3
    STA PICO_Y
    LDA #<sum_title
    LDX #>sum_title
    JSR screen_puts

    LDA #4
    STA PICO_X
    LDA #6
    STA PICO_Y
    LDA #<sum_p1
    LDX #>sum_p1
    JSR screen_puts

    LDA #4
    STA PICO_X
    LDA #8
    STA PICO_Y
    LDA #<sum_p2
    LDX #>sum_p2
    JSR screen_puts

    LDA #4
    STA PICO_X
    LDA #10
    STA PICO_Y
    LDA #<sum_p3
    LDX #>sum_p3
    JSR screen_puts

    LDA #4
    STA PICO_X
    LDA #12
    STA PICO_Y
    LDA #<sum_p4
    LDX #>sum_p4
    JSR screen_puts

    LDA #4
    STA PICO_X
    LDA #16
    STA PICO_Y
    LDA #<sum_ok
    LDX #>sum_ok
    JSR screen_puts

    ; Park cursor cleanly inside bottom area
    LDA #2
    STA PICO_X
    LDA #22
    STA PICO_Y

    LDA #<msg_done
    LDX #>msg_done
    JSR ROM_PRINTLN
    RTS

abort_exit:
    LDA #$07
    STA PICO_COLOR
    LDA #$05                ; restore cursor ON + auto-LF ON
    STA PICO_CONTROL
    LDA #<msg_abort
    LDX #>msg_abort
    JSR ROM_PRINTLN
    RTS

; Non-blocking ESC check via ACIA. Returns C=1 if ESC ($1B) pressed, C=0 otherwise.
check_esc:
    JSR ROM_SCAN
    CMP #$1B
    BEQ @esc
    CLC
    RTS
@esc:
    SEC
    RTS

; Draw full 40x25 double-line border using PETSCII $F4-$F9.
draw_box:
    LDA #$07
    STA PICO_COLOR
    STZ PICO_X
    STZ PICO_Y
    LDA #$F6
    STA PICO_DATA
    LDA #$F4
    LDX #38
    JSR repeat_char
    LDA #$F7
    STA PICO_DATA

    LDA #1
    STA ROW
@side_loop:
    STZ PICO_X
    LDA ROW
    STA PICO_Y
    LDA #$F5
    STA PICO_DATA
    LDA #39
    STA PICO_X
    LDA ROW
    STA PICO_Y
    LDA #$F5
    STA PICO_DATA
    INC ROW
    LDA ROW
    CMP #24
    BNE @side_loop

    STZ PICO_X
    LDA #24
    STA PICO_Y
    LDA #$F8
    STA PICO_DATA
    LDA #$F4
    LDX #38
    JSR repeat_char
    ; Write bottom-right corner (39,24 = cell 999 = $03E7) via VRAM port
    ; so PICO_DATA does not trigger a screen scroll at the last cell.
    LDA #$E7
    STA PICO_ADDR_LO
    LDA #$03
    STA PICO_ADDR_HI
    LDA #$F9
    STA PICO_MEMORY
    RTS

; Print byte in A as 2 uppercase hex digits to PICO_DATA.
pico_put_hex:
    PHA
    LSR A
    LSR A
    LSR A
    LSR A
    JSR @nibble
    PLA
    AND #$0F
@nibble:
    TAX
    LDA hex_digits,X
    STA PICO_DATA
    RTS

repeat_char:
    STA PICO_DATA
    DEX
    BNE repeat_char
    RTS

screen_puts:
    STA STR_PTR
    STX STR_PTR+1
    LDY #$00
@loop:
    LDA (STR_PTR),Y
    BEQ @done
    STA PICO_DATA
    INY
    BNE @loop
    INC STR_PTR+1
    BRA @loop
@done:
    RTS

wave_chars:
    .byte $A6, $E6, $A8, $DC, $7F, $D1, $D3, $DA

morph_chars:
    .byte $A6, $E6, $CD, $CE, $BC, $EF, $D6, $DB
    .byte $D3, $DA, $C1, $D8, $A9, $E7, $E8, $DF

scroll_colors:
    .byte $05, $1C, $1E, $9E, $1F, $9C, $9F, $05

hex_digits:
    .byte "0123456789ABCDEF"

msg_start:  .byte "PicoVGA stress test started (ESC=abort)", 0
msg_phase1: .byte "Phase 1: CRAM wave (256 frames x 1000 WR)", 0
msg_phase2: .byte "Phase 2: VRAM morph (128 frames x 1000 WR)", 0
msg_phase3: .byte "Phase 3: Scroll storm (120 lines)", 0
msg_phase4: .byte "Phase 4: Bouncing heart + box", 0
msg_done:   .byte "PicoVGA stress test COMPLETE!", 0
msg_abort:  .byte "PicoVGA stress test aborted.", 0

sum_title:  .byte $9E, "=== PICOVGA STRESS TEST DONE ===", $05, 0
sum_p1:     .byte "1. CRAM WAVE:    256,000 WR  OK", 0
sum_p2:     .byte "2. VRAM MORPH:   128,000 WR  OK", 0
sum_p3:     .byte "3. SCROLL STORM: 120 LINES   OK", 0
sum_p4:     .byte "4. BOUNCE + BOX: 180 STEPS   OK", 0
sum_ok:     .byte $1E, "ALL PHASES PASSED ", $1C, $D3, $05, 0
