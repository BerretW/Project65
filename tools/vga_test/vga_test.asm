; PicoVGA text, cursor, color and memory-write test.
; Writes only to the PicoVGA at $CF00-$CF07; no status reads or READY polling.
;
; Run from RAM at $3100. The VGA output is visual; progress is also reported
; through the ROM serial monitor routines.
;
; Build:
;   ca65 -t none --cpu 65C02 vga_test.asm -o vga_test.o
;   ld65 -t none -S $3100 vga_test.o -o vga_test.bin
;   python ../ihex_gen.py vga_test.bin 3100 vga_test.hex

.setcpu "65C02"

ROM_PRINTLN = $FF18

PICO_DATA    = $CF00
PICO_ADDR_LO = $CF01
PICO_ADDR_HI = $CF02
PICO_MEMORY  = $CF03
PICO_X       = $CF04
PICO_Y       = $CF05
PICO_COLOR   = $CF06
PICO_CONTROL = $CF07

STR_PTR  = $80
BG_INDEX = $82
FG_INDEX = $83

.org $3100

start:
    LDA #<msg_start
    LDX #>msg_start
    JSR ROM_PRINTLN

    ; Enable cursor and CR-to-next-line, then clear the display.
    LDA #$05
    STA PICO_CONTROL
    LDA #$80
    STA PICO_CONTROL

    LDA #$07
    STA PICO_COLOR
    STZ PICO_X
    STZ PICO_Y
    LDA #<screen_title
    LDX #>screen_title
    JSR screen_puts

    LDA #$07
    STA PICO_COLOR
    STZ PICO_X
    LDA #$01
    STA PICO_Y
    LDA #<screen_subtitle
    LDX #>screen_subtitle
    JSR screen_puts

    LDA #$07
    STA PICO_COLOR
    STZ PICO_X
    LDA #$03
    STA PICO_Y
    LDA #<screen_color_heading
    LDX #>screen_color_heading
    JSR screen_puts

    ; Draw an 8x8 foreground/background color matrix on rows 5-12.
    STZ BG_INDEX
color_bg_loop:
    LDA #$07
    STA PICO_COLOR
    STZ PICO_X
    LDA BG_INDEX
    CLC
    ADC #$05
    STA PICO_Y

    LDA BG_INDEX
    CLC
    ADC #$30
    STA PICO_DATA
    LDA #':'
    STA PICO_DATA
    LDA #' '
    STA PICO_DATA

    STZ FG_INDEX
color_fg_loop:
    LDA BG_INDEX
    ASL A
    ASL A
    ASL A
    ASL A
    ORA FG_INDEX
    STA PICO_COLOR

    LDA FG_INDEX
    CLC
    ADC #$30
    STA PICO_DATA

    INC FG_INDEX
    LDA FG_INDEX
    CMP #$08
    BNE color_fg_loop

    INC BG_INDEX
    LDA BG_INDEX
    CMP #$08
    BNE color_bg_loop

    ; Check explicit X/Y cursor positioning.
    LDA #$07
    STA PICO_COLOR
    STZ PICO_X
    LDA #$0F
    STA PICO_Y
    LDA #<screen_cursor_label
    LDX #>screen_cursor_label
    JSR screen_puts
    LDA #$14
    STA PICO_X
    LDA #$0F
    STA PICO_Y
    LDA #<screen_cursor_result
    LDX #>screen_cursor_result
    JSR screen_puts

    ; Exercise CR using the enabled automatic next-line control bit.
    STZ PICO_X
    LDA #$11
    STA PICO_Y
    LDA #<screen_cr_label
    LDX #>screen_cr_label
    JSR screen_puts
    STZ PICO_X
    LDA #$12
    STA PICO_Y
    LDA #<screen_cr_first
    LDX #>screen_cr_first
    JSR screen_puts
    LDA #$0D
    STA PICO_DATA
    LDA #<screen_cr_second
    LDX #>screen_cr_second
    JSR screen_puts

    ; Write a message through the auto-incrementing VRAM data port at row 21.
    LDA #$07
    STA PICO_COLOR
    LDA #$48                ; 21 * 40 = $0348
    STA PICO_ADDR_LO
    LDA #$03                ; bit 7 clear selects character VRAM
    STA PICO_ADDR_HI
    LDA #<screen_vram_label
    LDX #>screen_vram_label
    JSR memory_puts

    ; Color those cells through the CRAM data port (white on background 1).
    LDA #$48                ; same cells at row 21, column 0
    STA PICO_ADDR_LO
    LDA #$83                ; bit 7 selects CRAM, high address bits = $03
    STA PICO_ADDR_HI
    LDX #$0C
    LDA #$17
cram_color_loop:
    STA PICO_MEMORY
    DEX
    BNE cram_color_loop

    LDA #<msg_done
    LDX #>msg_done
    JSR ROM_PRINTLN
    RTS

; In: A = string address low byte, X = high byte. String is zero-terminated.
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

; Write a zero-terminated string through the auto-incrementing VRAM port.
; In: A = string address low byte, X = high byte.
memory_puts:
    STA STR_PTR
    STX STR_PTR+1
    LDY #$00
memory_puts_loop:
    LDA (STR_PTR),Y
    BEQ memory_puts_done
    STA PICO_MEMORY
    INY
    BNE memory_puts_loop
    INC STR_PTR+1
    BRA memory_puts_loop
memory_puts_done:
    RTS

msg_start: .byte "PicoVGA test started; inspect VGA output", 0
msg_done:  .byte "PicoVGA test writes sent", 0

screen_title:        .byte "PicoVGA hardware test", 0
screen_subtitle:     .byte "Text, cursor, colors, VRAM and CRAM", 0
screen_color_heading:.byte "FG 0-7 across BG 0-7:", 0
screen_cursor_label: .byte "Cursor X=20 Y=15:", 0
screen_cursor_result:.byte "OK", 0
screen_cr_label:     .byte "CR/newline test:", 0
screen_cr_first:     .byte "FIRST", 0
screen_cr_second:    .byte "SECOND", 0
screen_vram_label:   .byte "VRAM PORT OK", 0
