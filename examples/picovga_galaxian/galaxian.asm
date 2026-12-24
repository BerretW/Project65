; PicoVGA V11 sprite/tile visual benchmark for the W65C02.
; Runs from RAM at $3100 under AppartusOS.
; Start with one sprite; use +/= and - over ACIA to change the sprite count.
; Q hides the sprites, restores the custom tile, and returns to AppartusOS.

.setcpu "65C02"

ROM_SCAN     = $FF12
ROM_PRINTLN  = $FF18

PICO_DATA    = $C0F0
PICO_ADDR_LO = $C0F1
PICO_ADDR_HI = $C0F2
PICO_MEMORY  = $C0F3
PICO_X       = $C0F4
PICO_Y       = $C0F5
PICO_COLOR   = $C0F6
PICO_CONTROL = $C0F7

PTR          = $80
ACTIVE_COUNT = $82
LOADED_COUNT = $83
VISIBLE      = $84

SPR_X_LO     = $90
SPR_X_HI     = $A0
SPR_Y        = $B0
SPR_DIR      = $C0

.org $3100

start:
    LDA #<serial_start
    LDX #>serial_start
    JSR ROM_PRINTLN

    JSR init_positions
    STZ ACTIVE_COUNT
    STZ LOADED_COUNT

    LDA #$84                ; Clear screen; cursor off; auto-LF on.
    STA PICO_CONTROL
    LDA #$06
    STA PICO_COLOR

    JSR hide_all_sprites
    JSR load_star_tile
    JSR draw_star_field

    LDA #$07
    STA PICO_COLOR
    JSR draw_labels
    JSR increase_count      ; Start at N=1, loading only one bitmap.

main_loop:
    JSR poll_input
    BCS exit_program
    JSR animate_sprites
    JSR frame_delay
    BRA main_loop

exit_program:
    JSR hide_all_sprites
    LDA #$1B
    STA PICO_DATA
    LDA #$05                ; Restore character 1's default glyph.
    STA PICO_DATA
    LDA #$01
    STA PICO_DATA
    LDA #$84
    STA PICO_CONTROL
    LDA #$07
    STA PICO_COLOR
    LDA #<serial_done
    LDX #>serial_done
    JSR ROM_PRINTLN
    RTS

init_positions:
    LDX #$00
@copy:
    LDA initial_x_lo,X
    STA SPR_X_LO,X
    LDA initial_x_hi,X
    STA SPR_X_HI,X
    LDA initial_y,X
    STA SPR_Y,X
    LDA initial_dir,X
    STA SPR_DIR,X
    INX
    CPX #16
    BNE @copy
    RTS

hide_all_sprites:
    LDA #$00
    STA VISIBLE
    LDX #$00
@hide:
    JSR send_position
    INX
    CPX #16
    BNE @hide
    RTS

load_star_tile:
    LDA #$1B
    STA PICO_DATA
    LDA #$04                ; Upload an 8x8 monochrome glyph.
    STA PICO_DATA
    LDA #$01                ; Tile code 1; written to VRAM, not terminal.
    STA PICO_DATA
    LDX #$00
@row:
    LDA star_tile,X
    STA PICO_DATA
    INX
    CPX #8
    BNE @row
    RTS

draw_star_field:
    LDX #$00
@star:
    LDA star_addr_lo,X
    STA PICO_ADDR_LO
    LDA star_addr_hi,X
    STA PICO_ADDR_HI        ; VRAM selected; address is Y*40 + X.
    LDA #$01
    STA PICO_MEMORY         ; Writes the tile and current color attribute.
    INX
    CPX #STAR_COUNT
    BNE @star
    RTS

draw_labels:
    STZ PICO_X
    STZ PICO_Y
    LDA #<title_text
    LDX #>title_text
    JSR screen_puts

    STZ PICO_X
    LDA #$01
    STA PICO_Y
    LDA #<status_text
    LDX #>status_text
    JSR screen_puts
    JSR update_status

    STZ PICO_X
    LDA #$18
    STA PICO_Y
    LDA #<help_text
    LDX #>help_text
    JSR screen_puts
    RTS

screen_puts:
    STA PTR
    STX PTR+1
    LDY #$00
@print:
    LDA (PTR),Y
    BEQ @done
    STA PICO_DATA
    INY
    BNE @print
    INC PTR+1
    BRA @print
@done:
    RTS

update_status:
    LDA #$09                ; Digits follow "SPRITES: " on row 1.
    STA PICO_X
    LDA #$01
    STA PICO_Y

    LDA ACTIVE_COUNT
    CMP #10
    BCC @single_digit
    LDA #'1'
    STA PICO_DATA
    LDA ACTIVE_COUNT
    SEC
    SBC #10
    CLC
    ADC #'0'
    STA PICO_DATA
    RTS
@single_digit:
    LDA #'0'
    STA PICO_DATA
    LDA ACTIVE_COUNT
    CLC
    ADC #'0'
    STA PICO_DATA
    RTS

poll_input:
    JSR ROM_SCAN
    BEQ @continue
    CMP #'+'
    BEQ @increase
    CMP #'='
    BEQ @increase
    CMP #'-'
    BEQ @decrease
    CMP #'q'
    BEQ @quit
    CMP #'Q'
    BEQ @quit
@continue:
    CLC
    RTS
@increase:
    JSR increase_count
    CLC
    RTS
@decrease:
    JSR decrease_count
    CLC
    RTS
@quit:
    SEC
    RTS

increase_count:
    LDA ACTIVE_COUNT
    CMP #16
    BCS @done
    TAX
    INC ACTIVE_COUNT
    CPX LOADED_COUNT
    BCC @show_existing
    JSR load_sprite
    INC LOADED_COUNT
    BRA @update
@show_existing:
    LDA #$01
    STA VISIBLE
    JSR send_position
@update:
    JSR update_status
@done:
    RTS

decrease_count:
    LDA ACTIVE_COUNT
    BEQ @done
    DEC ACTIVE_COUNT
    LDX ACTIVE_COUNT
    LDA #$00
    STA VISIBLE
    JSR send_position
    JSR update_status
@done:
    RTS

load_sprite:
    LDA #$1B
    STA PICO_DATA
    LDA #$03                ; Upload native 4-bpp sprite bitmap.
    STA PICO_DATA
    TXA
    STA PICO_DATA
    LDA SPR_X_LO,X
    STA PICO_DATA
    LDA SPR_X_HI,X
    STA PICO_DATA
    LDA SPR_Y,X
    STA PICO_DATA

    LDA #<ship_bitmap
    STA PTR
    LDA #>ship_bitmap
    STA PTR+1
    LDY #$00
@bitmap:
    LDA (PTR),Y
    STA PICO_DATA
    INY
    CPY #128
    BNE @bitmap
    LDA #$01                ; Show after the complete packet is sent.
    STA PICO_DATA
    RTS

animate_sprites:
    LDX #$00
@sprite:
    CPX ACTIVE_COUNT
    BCS @done
    JSR move_sprite
    LDA #$01
    STA VISIBLE
    JSR send_position
    INX
    BRA @sprite
@done:
    RTS

move_sprite:
    LDA SPR_DIR,X
    BEQ @left
@right:
    LDA SPR_X_HI,X
    CMP #$01
    BNE @inc_low
    LDA SPR_X_LO,X
    CMP #48                 ; Right edge at X=304 for a 16px sprite.
    BCC @inc_low
    STZ SPR_DIR,X
    BRA @left
@inc_low:
    INC SPR_X_LO,X
    BNE @done
    INC SPR_X_HI,X
    RTS
@left:
    LDA SPR_X_HI,X
    BNE @dec_low
    LDA SPR_X_LO,X
    BNE @dec_low
    LDA #$01
    STA SPR_DIR,X
    BRA @right
@dec_low:
    LDA SPR_X_LO,X
    BNE @dec_byte
    DEC SPR_X_HI,X
@dec_byte:
    DEC SPR_X_LO,X
@done:
    RTS

send_position:
    LDA #$1B
    STA PICO_DATA
    LDA #$02                ; Move/show/hide; bitmap stays resident.
    STA PICO_DATA
    TXA
    STA PICO_DATA
    LDA SPR_X_LO,X
    STA PICO_DATA
    LDA SPR_X_HI,X
    STA PICO_DATA
    LDA SPR_Y,X
    STA PICO_DATA
    LDA VISIBLE
    STA PICO_DATA
    RTS

frame_delay:
    LDX #64
@outer:
    LDY #200
@inner:
    DEY
    BNE @inner
    DEX
    BNE @outer
    RTS

STAR_COUNT = 24

serial_start:
    .byte "PicoVGA sprite/tile test: start N=1; +/- changes N; Q quits.",0
serial_done:
    .byte "PicoVGA test finished.",0

title_text:
    .byte "P65C02 PICOVGA GALAXIAN",0
status_text:
    .byte "SPRITES: ",0
help_text:
    .byte "+/- CHANGE SPRITES   Q QUIT",0

star_tile:
    .byte $18,$3C,$7E,$FF,$7E,$3C,$18,$00

star_addr_lo:
    .byte $7B,$85,$92,$9D,$1B,$25,$32,$3D
    .byte $BB,$C5,$D2,$DD,$5B,$65,$72,$7D
    .byte $FB,$05,$12,$1D,$9B,$A5,$B2,$BD
star_addr_hi:
    .byte $00,$00,$00,$00,$01,$01,$01,$01
    .byte $01,$01,$01,$01,$02,$02,$02,$02
    .byte $02,$03,$03,$03,$03,$03,$03,$03

initial_x_lo:
    .byte 8,48,88,128,168,208,248,32
    .byte 8,48,88,128,168,208,248,32
initial_x_hi:
    .byte 0,0,0,0,0,0,0,1
    .byte 0,0,0,0,0,0,0,1
initial_y:
    .byte 70,70,70,70,70,70,70,70
    .byte 135,135,135,135,135,135,135,135
initial_dir:
    .byte 0,1,0,1,0,1,0,1
    .byte 1,0,1,0,1,0,1,0

; 16x16 transparent meteor/ship tile, 4-bit palette indexes (0=transparent).
ship_bitmap:
    .byte $00,$00,$00,$00,$00,$00,$00,$00
    .byte $00,$00,$00,$11,$11,$00,$00,$00
    .byte $00,$00,$11,$12,$22,$21,$00,$00
    .byte $00,$11,$12,$22,$22,$21,$11,$00
    .byte $01,$12,$22,$23,$32,$22,$21,$10
    .byte $12,$22,$23,$33,$33,$32,$22,$21
    .byte $22,$23,$33,$34,$43,$33,$32,$22
    .byte $23,$33,$34,$44,$44,$43,$33,$32
    .byte $23,$33,$34,$44,$44,$43,$33,$32
    .byte $22,$23,$33,$34,$43,$33,$32,$22
    .byte $12,$22,$23,$33,$33,$32,$22,$21
    .byte $01,$12,$22,$23,$32,$22,$21,$10
    .byte $00,$11,$12,$22,$22,$21,$11,$00
    .byte $00,$00,$11,$12,$22,$11,$00,$00
    .byte $00,$00,$00,$11,$11,$00,$00,$00
    .byte $00,$00,$00,$00,$00,$00,$00,$00
