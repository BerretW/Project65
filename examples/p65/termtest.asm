; TERMTEST.P65 demonstrates the public shell interface, including key decoding.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
TEXT_BUFFER = $1800
.macro term operation
    LDX #operation
    JSR OS_IFACE_CALL
    .byte IFACE_TERMINAL, TERM_VERSION
    jcs failure
.endmacro

.segment "HEADER"
    .res 64
.segment "CODE"
    JMP start
    .byte 1,0,1
    .byte IFACE_TERMINAL,TERM_VERSION
start:
    term TERM_INIT
    CMP #80
    jne failure
    CPY #24
    jne failure
    term TERM_GETSIZE
    CMP #80
    jne failure
    CPY #24
    jne failure
    term TERM_CLEAR
    LDA #0
    term TERM_CURSOR
    LDA #9
    LDY #4
    term TERM_GOTOXY
    LDA #7
    LDY #4
    term TERM_COLOR
    LDA #7
    term TERM_ATTR
    LDX #0
@copy:
    LDA message,X
    STA TEXT_BUFFER,X
    INX
    CMP #0
    BNE @copy
    LDA #<TEXT_BUFFER
    LDY #>TEXT_BUFFER
    term TERM_PUTS
    LDA #0
    term TERM_ATTR
    LDA #0
    LDY #6
    term TERM_GOTOXY
    term TERM_ERASE_LINE
    OS_PRINT instruction
@keys:
    LDX #TERM_GETKEY
    JSR OS_IFACE_CALL
    .byte IFACE_TERMINAL,TERM_VERSION
    BCC @key
    OS_PRINTLN badkey
    BRA @keys
@key:
    CMP #27
    BEQ @done
    PHA
    OS_PRINT label_key
    PLA
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL
    BRA @keys
@done:
    term TERM_RESET
    OS_PRINTLN passed
    CLC
    RTS
failure:
    LDX #TERM_RESET
    JSR OS_IFACE_CALL
    .byte IFACE_TERMINAL,TERM_VERSION
    OS_PRINTLN failed
    SEC
    RTS
.segment "RODATA"
message: .asciiz "P65 TERMINAL SERVICE"
instruction: .byte "KEYS: ESC TO EXIT",13,10,0
label_key: .asciiz "KEY "
badkey: .asciiz "UNKNOWN KEY"
passed: .asciiz "TERMTEST PASS"
failed: .asciiz "TERMTEST FAIL"
