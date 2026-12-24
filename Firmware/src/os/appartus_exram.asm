.setcpu "65C02"

.export _ex_select, _ex_bank, _ex_probe, _ex_test, _ex_call, _ex_get
.export _ex_read, _ex_write, _ex_info
.importzp os_ptr, rd_dst

.segment "BSS"
_ex_bank: .res 1
saved0:   .res 1
saved31:  .res 1
verify:   .res 1
previous: .res 1

.segment "CODE"
; A = bank, C = invalid. X clobbered.
_ex_select:
    CMP #32
    BCS @end
    TAX
    STA $C080,X
    STA _ex_bank
@end:
    RTS

_ex_get:
    LDA _ex_bank
    RTS

_ex_info:
    JSR _ex_probe
    LDA #32
    LDX #$40
    RTS

; X = bank, os_ptr = window address; A = byte to write / result of read.
_ex_read:
    LDY #0
    BRA access
_ex_write:
    LDY #1
access:
    PHA
    CPX #32
    BCS @bad
    LDA os_ptr+1
    CMP #$80
    BCC @bad
    CMP #$C0
    BCS @bad
    STA $C080,X
    PLA
    CPY #1
    BEQ @write
    LDA (os_ptr)
    BRA @restore
@write:
    STA (os_ptr)
@restore:
    LDX _ex_bank
    STA $C080,X
    CLC
    RTS
@bad:
    PLA
    SEC
    RTS

; A = target bank, os_ptr = target address. The target returns with RTS.
_ex_call:
    CMP #32
    BCS @bad
    LDX os_ptr+1
    CPX #$80
    BCC @bad
    CPX #$C0
    BCS @bad
    TAY
    LDA _ex_bank
    PHA
    TYA
    JSR _ex_select
    PHP
    JSR @jump
    PLP
    CLD
    PLA
    TAX
    STA $C080,X
    STA _ex_bank
    RTS
@bad:
    SEC
    RTS
@jump:
    JMP (os_ptr)

; Reversible probe: distinct signatures detect open bus and bank aliasing.
_ex_probe:
    LDA _ex_bank
    STA previous
    LDA #0
    JSR _ex_select
    LDA $8000
    STA saved0
    LDA #31
    JSR _ex_select
    LDA $8000
    STA saved31
    LDA #$A5
    STA $8000
    STZ $C080
    LDA #$5A
    STA $8000
    CMP $8000
    BNE @failed
    STZ $C09F
    LDA #$A5
    CMP $8000
    BEQ @restore
@failed:
    CLC
@restore:
    PHP
    STZ $C09F
    LDA saved31
    STA $8000
    STZ $C080
    LDA saved0
    STA $8000
    LDA previous
    JSR _ex_select
    PLP
    RTS

; Destructive passes distinguish data bits, window address bits and bank bits.
_ex_test:
    LDX #2
@phase:
    STZ verify
@start:
    STZ _ex_bank
@pass:
    LDY #0
    STZ rd_dst
    LDA #$80
    STA rd_dst+1
    LDA _ex_bank
    PHX
    JSR _ex_select
    PLX
@byte:
    TYA
    CPX #2
    BEQ @pattern
    LDA rd_dst+1
    CPX #1
    BEQ @pattern
    LDA _ex_bank
@pattern:
    BIT verify
    BMI @verify
    STA (rd_dst),Y
    BRA @next
@verify:
    CMP (rd_dst),Y
    BNE @failed
@next:
    INY
    BNE @byte
    INC rd_dst+1
    LDA rd_dst+1
    CMP #$C0
    BNE @byte
    INC _ex_bank
    LDA _ex_bank
    CMP #32
    BCC @pass
    LDA verify
    EOR #$80
    STA verify
    BMI @start
    DEX
    BPL @phase
    CLC
    BRA @done
@failed:
    SEC
@done:
    PHP
    LDA #0
    JSR _ex_select
    PLP
    RTS
