; PicoVGA Breakout for the Project65 W65C02.
; Runs from RAM at $3100 under AppartusOS; display uses 40x25 text cells.
; Input is polled from the serial console: A/D to move, Q to quit.
; No sound.

.setcpu "65C02"

ROM_SCAN     = $FF12
PICO_DATA    = $CF00
PICO_X       = $CF04
PICO_Y       = $CF05
PICO_COLOR   = $CF06
PICO_CONTROL = $CF07

STR_PTR      = $80
PADDLE_Y     = 21
PADDLE_SIZE  = 7

.org $3100

start:
    LDA #$00
    STA PICO_CONTROL
    LDA #$80
    STA PICO_CONTROL
    JSR new_game

game_loop:
    JSR poll_input
    JSR move_ball
    JSR frame_delay
    JMP game_loop

new_game:
    LDA #$00
    STA score_hundreds
    STA score_tens
    STA score_ones
    LDA #$03
    STA lives
    JSR draw_screen

    LDX #$00
    LDA #$01
@init_bricks:
    STA bricks,X
    INX
    CPX #144
    BNE @init_bricks
    LDA #144
    STA bricks_left
    JSR draw_bricks

    LDA #16
    STA paddle_x
    LDA #$E5
    STA paddle_char
    LDA #$03
    STA draw_color
    JSR draw_paddle
    JSR reset_ball
    JSR draw_score
    JSR draw_lives
    RTS

draw_screen:
    LDA #$80
    STA PICO_CONTROL
    LDA #$07
    STA draw_color
    STA PICO_COLOR

    LDX #12
    LDY #0
    LDA #>title_text
    STA STR_PTR+1
    LDA #<title_text
    JSR print_at
    LDX #2
    LDY #1
    LDA #>score_label
    STA STR_PTR+1
    LDA #<score_label
    JSR print_at
    LDX #27
    LDY #1
    LDA #>lives_label
    STA STR_PTR+1
    LDA #<lives_label
    JSR print_at
    LDX #10
    LDY #24
    LDA #>controls_text
    STA STR_PTR+1
    LDA #<controls_text
    JSR print_at

    LDA #1
    STA draw_index
@top_wall:
    LDA #$C0
    LDX draw_index
    LDY #3
    JSR draw_cell
    INC draw_index
    LDA draw_index
    CMP #39
    BNE @top_wall

    LDA #4
    STA draw_index
@side_walls:
    LDA #$C2
    LDX #1
    LDY draw_index
    JSR draw_cell
    LDA #$C2
    LDX #38
    LDY draw_index
    JSR draw_cell
    INC draw_index
    LDA draw_index
    CMP #22
    BNE @side_walls
    RTS

print_at:
    STA STR_PTR
    STX PICO_X
    STY PICO_Y
    LDA draw_color
    STA PICO_COLOR
    LDY #$00
@print:
    LDA (STR_PTR),Y
    BEQ @done
    STA PICO_DATA
    INY
    BNE @print
    INC STR_PTR+1
    BRA @print
@done:
    RTS

draw_bricks:
    STZ row_index
    LDA #4
    STA row_y
@row:
    LDX row_index
    LDA brick_colors,X
    STA draw_color
    STZ column_index
@column:
    LDX column_index
    TXA
    CLC
    ADC #2
    TAX
    LDY row_y
    LDA #$E5
    JSR draw_cell
    INC column_index
    LDA column_index
    CMP #36
    BNE @column
    INC row_index
    INC row_y
    LDA row_index
    CMP #4
    BNE @row
    RTS

poll_input:
    JSR ROM_SCAN
    BEQ @done
    CMP #'q'
    BNE @check_upper_quit
    JMP exit_game
@check_upper_quit:
    CMP #'Q'
    BNE @check_left
    JMP exit_game
@check_left:
    CMP #'a'
    BEQ @left
    CMP #'A'
    BEQ @left
    CMP #'d'
    BEQ @right
    CMP #'D'
    BEQ @right
@done:
    RTS
@left:
    LDA paddle_x
    CMP #2
    BEQ @done
    JSR erase_paddle
    DEC paddle_x
    LDA #$E5
    STA paddle_char
    LDA #$03
    STA draw_color
    JSR draw_paddle
    RTS
@right:
    LDA paddle_x
    CMP #31
    BEQ @done
    JSR erase_paddle
    INC paddle_x
    LDA #$E5
    STA paddle_char
    LDA #$03
    STA draw_color
    JSR draw_paddle
    RTS

move_ball:
    LDA #' '
    LDX ball_x
    LDY ball_y
    STZ draw_color
    JSR draw_cell

    LDA ball_x
    STA next_x
    LDA dx
    BMI @move_left
    INC next_x
    BRA @check_x
@move_left:
    DEC next_x
@check_x:
    LDA next_x
    CMP #2
    BCS @check_right_wall
    LDA #$01
    STA dx
    LDA #2
    STA next_x
    BRA @move_y
@check_right_wall:
    CMP #38
    BCC @move_y
    LDA #$FF
    STA dx
    LDA #37
    STA next_x

@move_y:
    LDA ball_y
    STA next_y
    LDA dy
    BMI @move_up
    INC next_y
    BRA @check_top_wall
@move_up:
    DEC next_y
@check_top_wall:
    LDA next_y
    CMP #4
    BCS @check_brick
    LDA #$01
    STA dy
    LDA #4
    STA next_y

@check_brick:
    LDA next_y
    CMP #4
    BCC @check_paddle
    CMP #8
    BCS @check_paddle
    SEC
    SBC #4
    TAX
    LDA brick_row_offsets,X
    CLC
    ADC next_x
    SEC
    SBC #2
    TAX
    LDA bricks,X
    BEQ @check_paddle

    STZ bricks,X
    DEC bricks_left
    JSR add_score
    LDA #' '
    LDX next_x
    LDY next_y
    STZ draw_color
    JSR draw_cell

    LDA dy
    EOR #$FF
    INC A
    STA dy
    LDA ball_y
    STA next_y
    LDA dy
    BMI @brick_up
    INC next_y
    BRA @brick_bounced
@brick_up:
    DEC next_y
@brick_bounced:
    LDA next_y
    CMP #4
    BCS @check_paddle
    LDA #4
    STA next_y
    LDA #$01
    STA dy

@check_paddle:
    LDA next_y
    CMP #PADDLE_Y
    BNE @store_ball
    LDA dy
    BMI @store_ball
    LDA next_x
    SEC
    SBC paddle_x
    CMP #PADDLE_SIZE
    BCS @missed_paddle
    LDA #$FF
    STA dy
    LDA #PADDLE_Y-1
    STA next_y
    LDA next_x
    SEC
    SBC paddle_x
    CMP #2
    BCC @angle_left
    CMP #5
    BCS @angle_right
    BRA @store_ball
@angle_left:
    LDA #$FF
    STA dx
    BRA @store_ball
@angle_right:
    LDA #$01
    STA dx
    BRA @store_ball

@missed_paddle:
    DEC lives
    JSR draw_lives
    LDA lives
    BNE @life_remains
    JMP game_over
@life_remains:
    JSR reset_ball
    RTS

@store_ball:
    LDA next_x
    STA ball_x
    LDA next_y
    STA ball_y
    LDA #$07
    STA draw_color
    LDA #$D1
    LDX ball_x
    LDY ball_y
    JSR draw_cell
    LDA bricks_left
    BNE @done
    JMP you_win
@done:
    RTS

reset_ball:
    JSR erase_paddle
    LDA #16
    STA paddle_x
    LDA #$E5
    STA paddle_char
    LDA #$03
    STA draw_color
    JSR draw_paddle
    LDA #20
    STA ball_x
    LDA #15
    STA ball_y
    LDA #$01
    STA dx
    LDA #$FF
    STA dy
    LDA #$07
    STA draw_color
    LDA #$D1
    LDX ball_x
    LDY ball_y
    JSR draw_cell
    RTS

erase_paddle:
    LDA #$20
    STA paddle_char
    STZ draw_color
    JSR draw_paddle
    RTS

draw_paddle:
    STZ paddle_draw_index
@loop:
    LDA paddle_x
    CLC
    ADC paddle_draw_index
    TAX
    LDY #PADDLE_Y
    LDA paddle_char
    JSR draw_cell
    INC paddle_draw_index
    LDA paddle_draw_index
    CMP #PADDLE_SIZE
    BNE @loop
    RTS

add_score:
    INC score_ones
    LDA score_ones
    CMP #10
    BNE @draw
    STZ score_ones
    INC score_tens
    LDA score_tens
    CMP #10
    BNE @draw
    STZ score_tens
    INC score_hundreds
@draw:
    JSR draw_score
    RTS

draw_score:
    LDA #$07
    STA draw_color
    LDA score_hundreds
    CLC
    ADC #'0'
    LDX #9
    LDY #1
    JSR draw_cell
    LDA score_tens
    CLC
    ADC #'0'
    LDX #10
    LDY #1
    JSR draw_cell
    LDA score_ones
    CLC
    ADC #'0'
    LDX #11
    LDY #1
    JSR draw_cell
    RTS

draw_lives:
    LDA #$07
    STA draw_color
    LDA lives
    CLC
    ADC #'0'
    LDX #34
    LDY #1
    JSR draw_cell
    RTS

draw_cell:
    STA cell_char
    STX cell_x
    STY cell_y
    LDA draw_color
    STA PICO_COLOR
    LDA cell_x
    STA PICO_X
    LDA cell_y
    STA PICO_Y
    LDA cell_char
    STA PICO_DATA
    RTS

frame_delay:
    LDX #$60
@outer:
    LDY #$FF
@inner:
    DEY
    BNE @inner
    DEX
    BNE @outer
    RTS

game_over:
    LDA #<game_over_text
    LDX #>game_over_text
    JMP show_end
you_win:
    LDA #<you_win_text
    LDX #>you_win_text
show_end:
    STA STR_PTR
    STX STR_PTR+1
    LDA #$07
    STA draw_color
    STA PICO_COLOR
    LDX #16
    LDY #11
    JSR print_at_ptr
    LDX #8
    LDY #13
    LDA #>restart_text
    STA STR_PTR+1
    LDA #<restart_text
    JSR print_at
@wait:
    JSR ROM_SCAN
    CMP #'q'
    BEQ exit_game
    CMP #'Q'
    BEQ exit_game
    CMP #'r'
    BEQ @restart
    CMP #'R'
    BEQ @restart
    CMP #' '
    BNE @wait
@restart:
    JMP new_game

print_at_ptr:
    STX PICO_X
    STY PICO_Y
    LDY #$00
@print:
    LDA (STR_PTR),Y
    BEQ @done
    STA PICO_DATA
    INY
    BNE @print
    INC STR_PTR+1
    BRA @print
@done:
    RTS

exit_game:
    RTS

title_text:      .byte "PICO BREAKOUT",0
score_label:     .byte "SCORE:",0
lives_label:     .byte "LIVES:",0
controls_text:   .byte "A/D MOVE   Q QUIT",0
game_over_text:  .byte "GAME OVER",0
you_win_text:    .byte "YOU WIN!",0
restart_text:    .byte "SPACE/R RESTART  Q QUIT",0
brick_colors:    .byte $04,$02,$06,$03
brick_row_offsets: .byte 0,36,72,108

cell_char:       .byte 0
cell_x:          .byte 0
cell_y:          .byte 0
draw_color:      .byte 0
draw_index:      .byte 0
row_index:       .byte 0
row_y:           .byte 0
column_index:    .byte 0
paddle_draw_index: .byte 0
paddle_x:        .byte 0
paddle_char:     .byte 0
ball_x:          .byte 0
ball_y:          .byte 0
dx:              .byte 0
dy:              .byte 0
next_x:          .byte 0
next_y:          .byte 0
score_hundreds:  .byte 0
score_tens:      .byte 0
score_ones:      .byte 0
lives:           .byte 0
bricks_left:     .byte 0
bricks:          .res 144
