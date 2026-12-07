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
ROM_PRINTHEX = $FF1E
ROM_PUTNL = $FF15
ROM_PUTC = $FF09

PICO_DATA    = $CF00
PICO_ADDR_LO = $CF01
PICO_ADDR_HI = $CF02
PICO_MEMORY  = $CF03
PICO_X       = $CF04
PICO_Y       = $CF05
PICO_COLOR   = $CF06
PICO_CONTROL = $CF07

STR_PTR  = $21
BG_INDEX = $31
FG_INDEX = $32

.org $3100

start:
    LDA #<msg_start
    LDX #>msg_start
    JSR ROM_PRINTLN
    LDA #<msg_init_begin
    LDX #>msg_init_begin
    JSR ROM_PRINTLN

    ; Enable cursor and CR-to-next-line, then clear the display.
    LDA #$05
    STA PICO_CONTROL
    LDA #<msg_control_05
    LDX #>msg_control_05
    JSR ROM_PRINTLN
    LDA #$80
    STA PICO_CONTROL
    LDA #<msg_control_80
    LDX #>msg_control_80
    JSR ROM_PRINTLN

    LDA #$07
    STA PICO_COLOR
    LDA #<msg_title_color
    LDX #>msg_title_color
    JSR ROM_PRINTLN
    STZ PICO_X
    LDA #<msg_title_x
    LDX #>msg_title_x
    JSR ROM_PRINTLN
    STZ PICO_Y
    LDA #<msg_title_y
    LDX #>msg_title_y
    JSR ROM_PRINTLN
    LDA #<screen_title
    LDX #>screen_title
    JSR screen_puts
    LDA #<msg_title_done
    LDX #>msg_title_done
    JSR ROM_PRINTLN

    LDA #$07
    STA PICO_COLOR
    LDA #<msg_subtitle_color
    LDX #>msg_subtitle_color
    JSR ROM_PRINTLN
    LDA #$00
    STA PICO_X
    LDA #<msg_subtitle_x
    LDX #>msg_subtitle_x
    JSR ROM_PRINTLN
    LDA #$01
    STA PICO_Y
    LDA #<msg_subtitle_y
    LDX #>msg_subtitle_y
    JSR ROM_PRINTLN
    LDA #<msg_subtitle_begin
    LDX #>msg_subtitle_begin
    JSR ROM_PRINTLN
    LDA #<screen_subtitle
    LDX #>screen_subtitle
    JSR screen_puts
    LDA #'R'
    JSR ROM_PUTC
    LDA #<msg_subtitle_done
    LDX #>msg_subtitle_done
    JSR ROM_PRINTLN

    LDA #$07
    STA PICO_COLOR
    LDA #<msg_heading_color
    LDX #>msg_heading_color
    JSR ROM_PRINTLN
    LDA #<msg_heading_x_begin
    LDX #>msg_heading_x_begin
    JSR ROM_PRINTLN
    LDA #$00
    STA PICO_X
    LDA #<msg_heading_x
    LDX #>msg_heading_x
    JSR ROM_PRINTLN
    LDA #<msg_heading_y_begin
    LDX #>msg_heading_y_begin
    JSR ROM_PRINTLN
    LDA #$03
    STA PICO_Y
    LDA #<msg_heading_y
    LDX #>msg_heading_y
    JSR ROM_PRINTLN
    LDA #<msg_heading_begin
    LDX #>msg_heading_begin
    JSR ROM_PRINTLN
    LDA #<screen_color_heading
    LDX #>screen_color_heading
    JSR screen_puts
    LDA #<msg_heading_done
    LDX #>msg_heading_done
    JSR ROM_PRINTLN

    ; Draw an 8x8 foreground/background color matrix on rows 5-12.
    LDA #<msg_color_start
    LDX #>msg_color_start
    JSR ROM_PRINTLN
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

    LDA BG_INDEX
    BNE @skip_color_probe
    LDA FG_INDEX
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
@skip_color_probe:
    LDA FG_INDEX
    CLC
    ADC #$30
    STA PICO_DATA

    INC FG_INDEX
    LDA FG_INDEX
    CMP #$08
    BNE color_fg_loop

    LDA BG_INDEX
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    INC BG_INDEX
    LDA BG_INDEX
    CMP #$08
    BNE color_bg_loop

    LDA #<msg_color_done
    LDX #>msg_color_done
    JSR ROM_PRINTLN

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
    PHY
    LDA #'.'
    JSR ROM_PUTC
    PLY
    INY
    BNE screen_puts_loop
    INC STR_PTR+1
    BRA screen_puts_loop
screen_puts_done:
    LDA #'!'
    JSR ROM_PUTC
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
msg_init_begin: .byte "PicoVGA init begin", 0
msg_control_05: .byte "PicoVGA control $05 written", 0
msg_control_80: .byte "PicoVGA control $80 written", 0
msg_title_color: .byte "PicoVGA title color set", 0
msg_title_x: .byte "PicoVGA title X set", 0
msg_title_y: .byte "PicoVGA title Y set", 0
msg_title_done: .byte "PicoVGA title written", 0
msg_subtitle_color: .byte "PicoVGA subtitle color set", 0
msg_subtitle_x: .byte "PicoVGA subtitle X set", 0
msg_subtitle_y: .byte "PicoVGA subtitle Y set", 0
msg_subtitle_begin: .byte "PicoVGA subtitle write begin", 0
msg_subtitle_done: .byte "PicoVGA subtitle written", 0
msg_heading_color: .byte "PicoVGA heading color set", 0
msg_heading_x_begin: .byte "PicoVGA heading X begin", 0
msg_heading_x: .byte "PicoVGA heading X set", 0
msg_heading_y_begin: .byte "PicoVGA heading Y begin", 0
msg_heading_y: .byte "PicoVGA heading Y set", 0
msg_heading_begin: .byte "PicoVGA heading write begin", 0
msg_heading_done: .byte "PicoVGA heading written", 0
msg_color_start: .byte "PicoVGA coulor rows:", 0
msg_color_done: .byte "PicoVGA color matrix complete", 0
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
