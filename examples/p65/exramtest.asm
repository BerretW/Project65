; EXRTEST.P65 - EXRAM acceptance test through the bank ownership API.
; It writes only to banks it has allocated itself, never to another owner's,
; and releases them on success and on failure. Temporary banks mostly use
; BANK_OWNER_P65, which the kernel frees when this program returns or on RESET.
; XRUN does not report the program's carry: read the final PASS/FAIL line.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

TEMP        = $EF       ; second owner for the conflict and copy checks

banks       = $80
free_count  = $81
temp_count  = $82
bank_a      = $83
bank_b      = $84
chk_bank    = $85
mode        = $86       ; checksum pass: 0 records, $80 compares
cur         = $87
count       = $88       ; 2 bytes
pat         = $8A       ; 2 bytes: offset that produced the expected byte
sum         = $8C       ; 2 bytes
p65_before  = $8E
temp_before = $8F
called      = $90
own_bank    = $91       ; physical bank holding this program

.macro COPY owner, src, soff, dst, doff, len
    LDA #<(soff)
    STA OS_ZP_RDSRC
    LDA #>(soff)
    STA OS_ZP_RDSRC+1
    LDA #<(doff)
    STA OS_ZP_RDDST
    LDA #>(doff)
    STA OS_ZP_RDDST+1
    LDA #<(len)
    STA OS_ZP_SIZELO
    LDA #>(len)
    STA OS_ZP_SIZEHI
    LDA #owner
    LDX src
    LDY dst
    JSR OS_BANK_COPY
.endmacro

; C=1 unless the bytes at offs in bank equal the pattern of offsets from src on.
.macro VERIFY bank, offs, len, src
    LDA bank
    STA chk_bank
    LDA #<(offs)
    STA OS_ZP_OSPTR
    LDA #>((offs) | $8000)
    STA OS_ZP_OSPTR+1
    LDA #<(len)
    STA count
    LDA #>(len)
    STA count+1
    LDA #<(src)
    STA pat
    LDA #>(src)
    STA pat+1
    JSR verify
.endmacro

; Run a test that needs `need` free banks and report it.
.macro STEP test, name, need
.local skip, done, passed
    LDA free_count
    CMP #need
    BCC skip
    JSR test
    BCC passed
    LDA #<name
    LDX #>name
    JMP failed
skip:
    OS_PRINT skip_label
    BRA done
passed:
    OS_PRINT pass_label
done:
    OS_PRINTLN name
.endmacro

.segment "HEADER"
    .res 64, 0

.segment "CODE"
start:
    OS_PRINTLN banner
    JSR OS_EXRAM_INFO
    jcc no_card
    STA banks
    OS_PRINT banks_label
    LDA banks
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL

    LDX #0                  ; loaded as a resident module?
    LDA #0
    JSR OS_MOD_BANK
    BCC @loaded
    OS_PRINTLN not_loaded
    RTS
@loaded:
    STA own_bank
    LDA #0
    JSR OS_BANK_COUNT
    STA free_count
    LDA #BANK_OWNER_P65
    JSR OS_BANK_COUNT
    STA p65_before
    LDA #TEMP
    JSR OS_BANK_COUNT
    STA temp_before
    OS_PRINT free_label
    LDA free_count
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    OS_PRINT confirm_prompt
    JSR ROM_GETC
    CMP #'Y'
    BEQ @yes
    CMP #'y'
    BEQ @yes
    JSR ROM_PUTNL
    OS_PRINTLN cancelled
    RTS
@yes:
    JSR ROM_PUTC
    JSR ROM_PUTNL
    STZ temp_count

    STEP t_capacity, name_capacity, 0
    STEP t_conflicts, name_conflicts, 1
    STEP t_copies, name_copies, 2
    STEP t_overlap, name_overlap, 1
    STEP t_call, name_call, 1
    STEP t_others, name_others, 0

    JSR cleanup
    BCS @leak
    OS_PRINTLN released
    OS_PRINTLN all_passed
    RTS
@leak:
    OS_PRINTLN leaked
    OS_PRINTLN test_failed
    RTS

; A/X = name of the failed test.
failed:
    PHA
    PHX
    OS_PRINT fail_label
    PLX
    PLA
    JSR ROM_PRINTNL
    JSR cleanup
    BCS @leak
    OS_PRINTLN released
    BRA @end
@leak:
    OS_PRINTLN leaked
@end:
    OS_PRINTLN test_failed
    RTS

no_card:
    OS_PRINTLN no_exram
    RTS

; Free every temporary bank; C=1 when the counts did not return to the start.
cleanup:
    LDY #0
@next:
    CPY temp_count
    BEQ @check
    LDX temp_list,Y
    LDA #BANK_OWNER_P65     ; refused for banks we no longer own
    JSR OS_BANK_FREE
    LDA #TEMP
    JSR OS_BANK_FREE
    INY
    BRA @next
@check:
    LDA #0
    JSR OS_BANK_COUNT
    CMP free_count
    BNE @bad
    LDA #BANK_OWNER_P65
    JSR OS_BANK_COUNT
    CMP p65_before
    BNE @bad
    LDA #TEMP
    JSR OS_BANK_COUNT
    CMP temp_before
    BNE @bad
    CLC
    RTS
@bad:
    SEC
    RTS

; Allocate every free bank (highest first), give each a marker, verify that no
; detected bank mirrors another, then release them all and reuse one.
t_capacity:
    LDA #BANK_OWNER_P65
    JSR OS_BANK_ALLOC
    BCS @full
    CMP banks
    BCS @bad
    LDX temp_count
    BEQ @store
    CMP temp_list-1,X       ; descending: each call took the highest free bank
    BCS @bad
@store:
    STA temp_list,X
    INC temp_count
    BRA t_capacity
@full:
    LDA temp_count
    CMP free_count
    BNE @bad
    LDA #0
    JSR OS_BANK_COUNT
    CMP #0
    BNE @bad
    STZ mode                ; remember the banks that belong to others
    JSR others
    JSR write_markers
    JSR check_markers
    BCS @bad
    LDA #$80                ; no write may have reached another owner's bank
    STA mode
    JSR others
    BCS @bad
    LDA free_count
    BEQ @ok
    LDX temp_list
    LDA #TEMP
    JSR OS_BANK_CLAIM       ; taken: refused
    BCC @bad
    JSR cleanup
    BCS @bad
    LDA #BANK_OWNER_P65
    JSR OS_BANK_ALLOC       ; a released bank is allocated again
    BCS @bad
    CMP temp_list
    BNE @bad
    TAX
    LDA #BANK_OWNER_P65
    JSR OS_BANK_FREE
    BCS @bad
@ok:
    CLC
    RTS
@bad:
    SEC
    RTS

write_markers:
    LDY #0
@next:
    CPY temp_count
    BEQ @done
    PHY
    JSR marker_address
    LDA temp_list,Y
    EOR #$A5
    LDX temp_list,Y
    JSR OS_EXRAM_WRITE
    PLY
    INY
    BRA @next
@done:
    RTS

check_markers:
    LDY #0
@next:
    CPY temp_count
    BEQ @ok
    PHY
    JSR marker_address
    LDX temp_list,Y
    JSR OS_EXRAM_READ
    PLY
    EOR #$A5
    CMP temp_list,Y
    BNE @bad
    INY
    BRA @next
@ok:
    CLC
    RTS
@bad:
    SEC
    RTS

; The same offset in every bank, so a mirrored bank overwrites an earlier marker.
marker_address:
    STZ OS_ZP_OSPTR
    LDA #$80
    STA OS_ZP_OSPTR+1
    RTS

; Checksum every bank that is neither a temporary one nor this program's.
others:
    STZ chk_bank
@bank:
    LDA chk_bank
    CMP banks
    BCS @done
    CMP own_bank
    BEQ @next
    JSR listed
    BCS @next
    JSR checksum
    LDA chk_bank
    ASL A
    TAY
    BIT mode
    BMI @compare
    LDA sum
    STA sums,Y
    LDA sum+1
    STA sums+1,Y
    BRA @next
@compare:
    LDA sum
    CMP sums,Y
    BNE @bad
    LDA sum+1
    CMP sums+1,Y
    BNE @bad
@next:
    INC chk_bank
    BRA @bank
@done:
    CLC
    RTS
@bad:
    SEC
    RTS

; A = bank; C=1 when it is one of the temporary banks.
listed:
    LDX temp_count
@next:
    DEX
    BMI @no
    CMP temp_list,X
    BNE @next
    SEC
    RTS
@no:
    CLC
    RTS

checksum:
    STZ OS_ZP_OSPTR
    LDA #$80
    STA OS_ZP_OSPTR+1
    STZ sum
    STZ sum+1
@next:
    LDX chk_bank
    JSR OS_EXRAM_READ
    CLC
    ADC sum
    STA sum
    CLC
    ADC sum+1
    STA sum+1
    INC OS_ZP_OSPTR
    BNE @next
    INC OS_ZP_OSPTR+1
    LDA OS_ZP_OSPTR+1
    CMP #$C0
    BNE @next
    RTS

t_conflicts:
    LDX temp_list
    LDA #TEMP
    JSR OS_BANK_CLAIM
    jcs bad
    JSR OS_BANK_CLAIM       ; already ours
    jcc bad
    LDA #BANK_OWNER_P65
    JSR OS_BANK_CLAIM       ; somebody else's
    jcc bad
    JSR OS_BANK_FREE        ; wrong owner
    jcc bad
    LDA #BANK_OWNER_P65     ; allocation steps over the claimed bank
    JSR OS_BANK_ALLOC
    BCS @none
    CMP temp_list+1
    jne bad
    TAX
    LDA #BANK_OWNER_P65
    JSR OS_BANK_FREE
    jcs bad
    BRA @own
@none:
    LDA free_count
    CMP #1
    jne bad
@own:
    LDX own_bank            ; this program's own bank
    LDA #TEMP
    JSR OS_BANK_CLAIM
    jcc bad
    JSR OS_BANK_FREE
    jcc bad
    LDX banks               ; above the detected capacity
    JSR OS_BANK_CLAIM
    jcc bad
    LDX temp_list
    JSR OS_BANK_FREE
    jcs bad
    JSR OS_BANK_FREE        ; twice
    jcc bad
    LDA #$05                ; reserved owner
    JSR OS_BANK_CLAIM
    jcc bad
    LDA #TEMP
    JSR OS_BANK_CLAIM       ; reuse
    jcs bad
    JSR OS_BANK_FREE
    jcs bad
    CLC
    RTS

bad:
    SEC
    RTS

; Claim the highest free bank for this program.
claim_a:
    LDX temp_list
    STX bank_a
    LDA #BANK_OWNER_P65
    JMP OS_BANK_CLAIM

free_a:
    LDX bank_a
    LDA #BANK_OWNER_P65
    JMP OS_BANK_FREE

t_copies:
    JSR claim_a
    BCS bad
    LDX temp_list+1
    STX bank_b
    LDA #TEMP
    JSR OS_BANK_CLAIM
    BCS bad
    LDA bank_a
    JSR fill
    COPY TEMP, bank_a, 0, bank_b, 0, $4000
    jcs bad
    VERIFY bank_b, 0, $4000, 0
    jcs bad
    COPY BANK_OWNER_P65, bank_a, 0, bank_b, 0, 16
    jcc bad                 ; B belongs to TEMP
    CMP #BANK_ERR_ACCESS
    jne bad
    COPY TEMP, bank_a, $0123, bank_b, $2001, 257
    jcs bad
    VERIFY bank_b, $2001, 257, $0123
    jcs bad
    VERIFY bank_b, $2000, 1, $2000
    jcs bad
    VERIFY bank_b, $2102, 1, $2102
    jcs bad
    VERIFY bank_a, 0, $4000, 0      ; the source is unchanged
    jcs bad
    JSR restored
    jcs bad
    LDX bank_b
    LDA #TEMP
    JSR OS_BANK_FREE
    jcs bad
    JMP free_a

t_overlap:
    JSR claim_a
    jcs bad
    LDA bank_a
    JSR fill
    COPY BANK_OWNER_P65, bank_a, $0100, bank_a, $0105, $0400
    jcs bad
    VERIFY bank_a, $0105, $0400, $0100
    jcs bad
    LDA bank_a
    JSR fill
    COPY BANK_OWNER_P65, bank_a, $0205, bank_a, $0200, $0400
    jcs bad
    VERIFY bank_a, $0200, $0400, $0205
    jcs bad
    JSR restored
    jcs bad
    JMP free_a

; Call code in another bank and continue here afterwards.
t_call:
    JSR claim_a
    jcs bad
    STZ OS_ZP_OSPTR
    LDA #$80
    STA OS_ZP_OSPTR+1
@store:
    LDY OS_ZP_OSPTR
    LDA routine,Y
    LDX bank_a
    JSR OS_EXRAM_WRITE
    INC OS_ZP_OSPTR
    LDA OS_ZP_OSPTR
    CMP #routine_end-routine
    BNE @store
    STZ OS_ZP_OSPTR
    STZ called
    LDA bank_a
    JSR OS_BANK_CALL
    LDA called
    CMP #$5A
    jne bad
    JSR restored
    jcs bad
    JMP free_a

routine:
    LDA #$5A
    STA called
    RTS
routine_end:

t_others:
    LDA #$80
    STA mode
    JMP others

; C=1 unless this program's bank is selected.
restored:
    JSR OS_EXRAM_BANK
    EOR own_bank
    CMP #1
    RTS

; A = bank: fill all 16 KiB with the pattern of their offsets.
fill:
    STA chk_bank
    STZ pat
    STZ pat+1
@next:
    LDA pat
    STA OS_ZP_OSPTR
    LDA pat+1
    ORA #$80
    STA OS_ZP_OSPTR+1
    JSR pattern
    LDX chk_bank
    JSR OS_EXRAM_WRITE
    INC pat
    BNE @next
    INC pat+1
    LDA pat+1
    CMP #$40
    BNE @next
    RTS

pattern:
    LDA pat
    EOR pat+1
    EOR #$3C
    RTS

verify:
    LDA count
    ORA count+1
    BEQ @ok
    LDX chk_bank
    JSR OS_EXRAM_READ
    STA cur
    JSR pattern
    CMP cur
    BNE @bad
    INC OS_ZP_OSPTR
    BNE :+
    INC OS_ZP_OSPTR+1
:
    INC pat
    BNE :+
    INC pat+1
:
    LDA count
    BNE :+
    DEC count+1
:
    DEC count
    BRA verify
@ok:
    CLC
    RTS
@bad:
    SEC
    RTS

; In this program's own bank, so they live inside the image.
temp_list:  .res 32
sums:       .res 64

.segment "RODATA"
banner:         .asciiz "P65 EXRAM ACCEPTANCE TEST"
banks_label:    .asciiz "Detected banks: "
free_label:     .asciiz "Free banks: "
confirm_prompt: .asciiz "Free EXRAM banks will be OVERWRITTEN. Continue? (Y/N) "
cancelled:      .asciiz "Cancelled, nothing was changed"
not_loaded:     .asciiz "FAIL: load this program with XLOAD"
no_exram:       .asciiz "FAIL: no EXRAM detected"
pass_label:     .asciiz "PASS: "
skip_label:     .asciiz "SKIP (too few free banks): "
fail_label:     .asciiz "FAIL: "
name_capacity:  .asciiz "capacity, allocation, exhaustion, reuse"
name_conflicts: .asciiz "claims and ownership conflicts"
name_copies:    .asciiz "bank-to-bank copies"
name_overlap:   .asciiz "same-bank overlapping copies"
name_call:      .asciiz "bank call and restore"
name_others:    .asciiz "other owners' banks unchanged"
released:       .asciiz "Temporary banks released"
leaked:         .asciiz "WARNING: bank counts changed, check XMAP"
all_passed:     .asciiz "ALL EXRAM TESTS PASSED"
test_failed:    .asciiz "EXRAM TEST FAILED"
