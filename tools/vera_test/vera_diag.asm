; VERA VRAM diagnostic, loaded at $3100. Run as a subroutine (RTS).
; Destructive to VRAM $00000-$1F9BF. Results go to the ACIA.
.setcpu "65C02"

ACIA_DATA   = $C800
ACIA_STATUS = $C801
ADDR_LO     = $C000
ADDR_MI     = $C001
ADDR_HI     = $C002
DATA0       = $C003
DATA1       = $C004
CTRL        = $C005

STR_PTR     = $F0               ; two bytes
PAGE        = $F2
BANK        = $F3
PATTERN     = $F4
MODE        = $F5
EXPECTED    = $F6
ACTUAL      = $F7
OFFSET      = $F8
COUNT       = $F9
PASS        = $FA

.org $3100

start:
    PHP
    CLD
    STZ CTRL                    ; DATA0 and DCSEL=0, no reset
    LDA #<title
    LDX #>title
    JSR puts
    JSR port_test
    BCC :+
    JMP failed_ports
:
    STZ PASS
next_pass:
    LDX PASS
    LDA patterns,X
    STA PATTERN
    LDA modes,X
    STA MODE
    LDA #<pass_msg
    LDX #>pass_msg
    JSR puts
    LDA PASS
    INC A
    JSR hex_byte
    JSR newline

    JSR first_page
fill_page:
    JSR set_page
    LDY #0
fill_byte:
    JSR make_pattern
    STA DATA0
    INY
    CPY COUNT
    BNE fill_byte
    JSR advance_page
    BCC fill_page

    JSR first_page
verify_page:
    JSR set_page
    LDY #0
verify_byte:
    JSR make_pattern
    STA EXPECTED
    LDA DATA0
    CMP EXPECTED
    BEQ :+
    JMP failed_vram
:
    INY
    CPY COUNT
    BNE verify_byte
    JSR advance_page
    BCC verify_page

    LDA #<ok_msg
    LDX #>ok_msg
    JSR puts
    INC PASS
    LDA PASS
    CMP #6
    BNE next_pass
    LDA #<done_msg
    LDX #>done_msg
    JSR puts
    PLP
    RTS

; DATA0 and DATA1 must retain independent address and increment state.
; Crosses $0FFFF/$10000 and reads each port with increment zero.
port_test:
    STZ CTRL
    LDA #$FF
    STA ADDR_LO
    STA ADDR_MI
    LDA #$10
    STA ADDR_HI
    LDA #1
    STA CTRL
    LDA #$10
    STA ADDR_LO
    LDA #0
    STA ADDR_MI
    LDA #$11
    STA ADDR_HI
    LDA #$A5
    STA DATA0
    LDA #$3C
    STA DATA1
    LDA #$5A
    STA DATA0
    LDA #$C3
    STA DATA1

    STZ CTRL
    LDA #$FF
    STA ADDR_LO
    STA ADDR_MI
    STZ ADDR_HI
    LDA DATA0
    CMP #$A5
    BNE @fail
    STZ ADDR_LO
    STZ ADDR_MI
    LDA #1
    STA ADDR_HI
    LDA DATA0
    CMP #$5A
    BNE @fail
    LDA #1
    STA CTRL
    LDA #$10
    STA ADDR_LO
    STZ ADDR_MI
    LDA #1
    STA ADDR_HI
    LDA DATA1
    CMP #$3C
    BNE @fail
    LDA #$11
    STA ADDR_LO
    LDA DATA1
    CMP #$C3
    BNE @fail
    STZ CTRL
    LDA #<ports_ok
    LDX #>ports_ok
    JSR puts
    CLC
    RTS
@fail:
    STZ CTRL
    SEC
    RTS

first_page:
    STZ PAGE
    STZ BANK
    RTS

; COUNT=0 means a full 256-byte page; last page stops before $1F9C0.
set_page:
    STZ CTRL
    STZ ADDR_LO
    LDA PAGE
    STA ADDR_MI
    LDA BANK
    ORA #$10
    STA ADDR_HI
    STZ COUNT
    LDA BANK
    BEQ @done
    LDA PAGE
    CMP #$F9
    BNE @done
    LDA #$C0
    STA COUNT
@done:
    RTS

advance_page:
    LDA BANK
    BEQ @advance
    LDA PAGE
    CMP #$F9
    BEQ @done
@advance:
    INC PAGE
    BNE @more
    INC BANK
@more:
    CLC
    RTS
@done:
    SEC
    RTS

make_pattern:
    LDA MODE
    BEQ @fixed
    TYA
    EOR PAGE
    EOR PATTERN
    LDX BANK
    BEQ @return
    EOR #$A5
@return:
    RTS
@fixed:
    LDA PATTERN
    RTS

failed_vram:
    STA ACTUAL
    STY OFFSET
    LDA #<fail_msg
    LDX #>fail_msg
    JSR puts
    LDA BANK
    JSR hex_byte
    LDA PAGE
    JSR hex_byte
    LDA OFFSET
    JSR hex_byte
    LDA #<expected_msg
    LDX #>expected_msg
    JSR puts
    LDA EXPECTED
    JSR hex_byte
    LDA #<actual_msg
    LDX #>actual_msg
    JSR puts
    LDA ACTUAL
    JSR hex_byte
    JSR newline
    PLP
    RTS
failed_ports:
    LDA #<ports_fail
    LDX #>ports_fail
    JSR puts
    PLP
    RTS

; puts preserves Y; A and X may change.
puts:
    STA STR_PTR
    STX STR_PTR+1
    PHY
    LDY #0
@loop:
    LDA (STR_PTR),Y
    BEQ @done
    JSR putc
    INY
    BNE @loop
@done:
    PLY
    RTS

hex_byte:
    PHA
    LSR A
    LSR A
    LSR A
    LSR A
    JSR hex_digit
    PLA
    AND #$0F
hex_digit:
    CMP #10
    BCC :+
    ADC #6
:
    ADC #$30
putc:
    PHA
@wait:
    LDA ACIA_STATUS
    AND #$10
    BEQ @wait
    PLA
    STA ACIA_DATA
    RTS
newline:
    LDA #13
    JSR putc
    LDA #10
    JMP putc

patterns: .byte $00,$FF,$AA,$55,$00,$FF
modes:    .byte 0,0,0,0,1,1
title:        .byte 13,10,"VERA VRAM DIAGNOSTIC (DESTRUCTIVE)",13,10,0
ports_ok:     .byte "DATA0/DATA1: PASS",13,10,0
ports_fail:   .byte "DATA0/DATA1: FAIL",13,10,0
pass_msg:     .byte "VRAM PASS ",0
ok_msg:       .byte "PASS",13,10,0
done_msg:     .byte "DONE: VRAM $00000-$1F9BF PASS",13,10,0
fail_msg:     .byte "FAIL ADDRESS $",0
expected_msg: .byte " EXPECTED $",0
actual_msg:   .byte " GOT $",0
