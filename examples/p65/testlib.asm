; TESTLIB.P65: reference LIBRARY, interface $40 version 1.
; Call: A + Y -> A, X = number of calls since XLOAD (private state).
.setcpu "65C02"
.include "kernel_api.inc"

IFACE_TESTLIB = $40

.segment "HEADER"
    .res 64

.segment "CODE"
    jmp  no_entry               ; $8040: a library is not a program
    jmp  init                   ; $8043
    jmp  shutdown               ; $8046
    .byte 1, 1, 0               ; $8049: one export, no requirements
    .byte IFACE_TESTLIB, 1, 0
    .addr add

no_entry:
    sec
    rts

init:
    stz  calls
    clc
    rts

shutdown:
    clc
    rts

add:
    sty  operand
    clc
    adc  operand
    inc  calls
    ldx  calls
    clc
    rts

operand: .res 1
calls:   .res 1
