.setcpu "65C02"

.export _ex_select, _ex_bank, _ex_probe, _ex_test, _ex_call, _ex_get
.export _ex_read, _ex_write, _ex_info, _ex_count
.export _ex_alloc, _ex_free, _ex_claim, _ex_owned
.importzp os_ptr, rd_dst

.segment "BSS"
; Per bank: $00 free, else owner. Zeroed by the hardware reset start-up only, so
; a soft RESET ($FF00) keeps it. Keep it first in this module's BSS:
; test_exram_bank.py finds it there.
owner_of: .res 32
_ex_bank: .res 1
_ex_count: .res 1
saved0:   .res 1
saved8:   .res 1
verify:   .res 1
previous: .res 1

.segment "CODE"
; A = bank, C = invalid. X clobbered.
_ex_select:
    CMP _ex_count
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
    LDA _ex_count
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
    CPX _ex_count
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
    CMP _ex_count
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

; Bank ownership. Only banks below _ex_count are visible to these calls, and
; probing never changes the table. Owners are $01-$04 and $10-$FF.

; C=1 when A is a valid owner. Preserves A, X, Y.
owner_valid:
    CMP #$10
    BCS @done
    CMP #$05
    BCS @reserved
    CMP #$01
@done:
    RTS
@reserved:
    CLC
    RTS

; A = owner, X = bank; C=0 when both are valid.
owner_args:
    JSR owner_valid
    BCC owner_refuse
    CPX _ex_count
    RTS

; A = owner. Returns A = the highest free bank, C=1 refused.
_ex_alloc:
    JSR owner_valid
    BCC owner_refuse
    LDX _ex_count
@next:
    DEX
    BMI owner_refuse
    LDY owner_of,X
    BNE @next
    STA owner_of,X
    TXA
    CLC
    RTS

; X = bank, A = owner; C=1 invalid or already owned.
_ex_claim:
    JSR owner_args
    BCS owner_done
    LDY owner_of,X
    BNE owner_refuse
    STA owner_of,X
owner_done:
    RTS
owner_refuse:
    SEC
    RTS

; X = bank, A = owner; C=1 invalid or not owned by A.
_ex_free:
    JSR owner_args
    BCS owner_done
    CMP owner_of,X
    BNE owner_refuse
    STZ owner_of,X
    CLC
    RTS

; A = owner, or 0 for free banks. Returns A = number of banks, C=1 bad owner.
_ex_owned:
    TAY
    BEQ @count
    JSR owner_valid
    BCS @count
    LDA #0
    BRA owner_refuse
@count:
    LDY #0
    LDX _ex_count
@next:
    DEX
    BMI @end
    CMP owner_of,X
    BNE @next
    INY
    BRA @next
@end:
    TYA
    CLC
    RTS

; Probe banks 0 and 8, restoring both bytes and the original bank.
_ex_probe:
    LDA _ex_bank
    STA previous
    STZ _ex_count
    STZ $C080
    LDA $8000
    STA saved0
    STZ $C088
    LDA $8000
    STA saved8
    LDA #$A5
    STA $8000
    CMP $8000
    BNE @restore
    STZ $C080
    LDA #$5A
    STA $8000
    CMP $8000
    BNE @restore
    STZ $C088
    LDA #$A5
    CMP $8000
    BEQ @large
    LDA #$5A
    CMP $8000
    BNE @restore
    LDA #8
    BRA @detected
@large:
    LDA #32
@detected:
    STA _ex_count
@restore:
    STZ $C088
    LDA saved8
    STA $8000
    STZ $C080
    LDA saved0
    STA $8000
    LDX previous
    STA $C080,X
    LDA _ex_count
    CMP #1                      ; C=1 when detected
    RTS

; Destructive passes distinguish data bits, window address bits and bank bits.
_ex_test:
    JSR _ex_probe
    BCS :+
    SEC
    RTS
:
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
    CMP _ex_count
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
