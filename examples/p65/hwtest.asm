.setcpu "65C02"
.include "kernel_api.inc"

; Private zero page. The P65 image itself runs in one EXRAM bank.
bank        = $80
bank_count  = $81
expected    = $82
actual      = $83
tick_lo     = $84
tick_hi     = $85
budget_lo   = $86
budget_hi   = $87
size_lo     = $88
size_hi     = $89
remain_lo   = $8A
remain_hi   = $8B
seed        = $8C
fd          = $8D
size_index  = $8E
byte_value  = $8F
saved_bffe  = $90
saved_bfff  = $91
status      = $92
index       = $93
taken       = $94
own_bank    = $95           ; physical bank holding this program

test_buffer = $3000
test_name   = hw_filename
RDF_DATA    = $00

.segment "HEADER"
    .res 64, 0

.segment "CODE"
start:
    OS_PRINTLN banner
    OS_PRINTLN ramdisk_warning
    OS_PRINTLN exram_warning
    LDX #0
    LDA #0
    JSR OS_MOD_BANK
    BCS failed
    STA own_bank
    JSR test_serial
    BCS failed
    JSR test_tick
    BCS failed
    JSR test_ramdisk
    BCS failed
    JSR test_exram
    BCS failed
    JSR test_sd
    BCS failed
    JSR test_picovga
    BCS failed
    OS_PRINTLN all_passed
    RTS

failed:
    OS_PRINTLN test_failed
    RTS

test_serial:
    OS_PRINT serial_prompt
    JSR ROM_GETC
    CMP #'K'
    BNE @bad
    LDA #'K'
    JSR ROM_PUTC
    JSR ROM_PUTNL
    OS_PRINTLN serial_passed
    CLC
    RTS
@bad:
    JSR ROM_PUTNL
    OS_PRINTLN serial_failed
    SEC
    RTS

test_tick:
    OS_PRINTLN tick_started
    JSR OS_TICK_READ
    STA tick_lo
    STX tick_hi
    STZ budget_lo
    STZ budget_hi
@poll:
    JSR OS_TICK_READ
    CMP tick_lo
    BNE @passed
    CPX tick_hi
    BNE @passed
    INC budget_lo
    BNE @poll
    INC budget_hi
    BNE @poll
    OS_PRINTLN tick_failed
    SEC
    RTS
@passed:
    OS_PRINTLN tick_passed
    CLC
    RTS

test_ramdisk:
    OS_PRINTLN ramdisk_started
    STZ size_index
@next_size:
    LDX size_index
    LDA size_table,X
    STA size_lo
    LDA size_table+1,X
    STA size_hi
    INX
    INX
    STX size_index
    LDA size_lo
    EOR size_hi
    EOR #$5A
    STA seed
    JSR fill_buffer
    JSR save_test_file
    BCS @save_failed
    JSR verify_test_file
    BCS @verify_failed
    LDA size_index
    CMP #12
    BNE @next_size
    OS_PRINTLN ramdisk_passed
    CLC
    RTS
@save_failed:
    OS_PRINTLN ramdisk_save_failed
    SEC
    RTS
@verify_failed:
    OS_PRINTLN ramdisk_verify_failed
    LDA status
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    SEC
    RTS

fill_buffer:
    LDA #<test_buffer
    STA OS_ZP_RDSRC
    LDA #>test_buffer
    STA OS_ZP_RDSRC+1
    LDA size_lo
    STA remain_lo
    LDA size_hi
    STA remain_hi
    LDA seed
    STA byte_value
@loop:
    LDA remain_lo
    ORA remain_hi
    BEQ @done
    LDY #0
    LDA byte_value
    STA (OS_ZP_RDSRC),Y
    INC byte_value
    INC OS_ZP_RDSRC
    BNE :+
    INC OS_ZP_RDSRC+1
:
    LDA remain_lo
    BNE :+
    DEC remain_hi
:
    DEC remain_lo
    BRA @loop
@done:
    RTS

save_test_file:
    LDA #<test_name
    STA OS_ZP_OSPTR
    LDA #>test_name
    STA OS_ZP_OSPTR+1
    LDA #<test_buffer
    STA OS_ZP_RDSRC
    LDA #>test_buffer
    STA OS_ZP_RDSRC+1
    LDA size_lo
    STA OS_ZP_SIZELO
    LDA size_hi
    STA OS_ZP_SIZEHI
    LDA #<test_buffer
    STA OS_ZP_ARG0
    LDA #>test_buffer
    STA OS_ZP_ARG1
    LDA #RDF_DATA
    STA OS_ZP_RDTMP
    JMP OS_RD_SAVE

verify_test_file:
    STZ status
    LDA #<test_name
    LDX #>test_name
    JSR OS_FOPEN
    BCS @open_failed
    STA fd
    LDA size_lo
    STA remain_lo
    LDA size_hi
    STA remain_hi
    LDA seed
    STA byte_value
@read:
    LDA remain_lo
    ORA remain_hi
    BEQ @eof
    LDX fd
    JSR OS_FGETC
    BCS @read_failed
    CMP byte_value
    BNE @mismatch
    INC byte_value
    LDA remain_lo
    BNE :+
    DEC remain_hi
:
    DEC remain_lo
    BRA @read
@eof:
    LDX fd
    JSR OS_FGETC
    BCC @extra_byte
    LDX fd
    JSR OS_FCLOSE
    CLC
    RTS
@read_failed:
    LDA #2
    STA status
    BRA @close_failed
@mismatch:
    STA actual
    LDA #3
    STA status
    BRA @close_failed
@extra_byte:
    LDA #4
    STA status
@close_failed:
    LDX fd
    JSR OS_FCLOSE
@failed:
    SEC
    RTS
@open_failed:
    LDA #1
    STA status
    SEC
    RTS

test_exram:
    OS_PRINTLN exram_started
    JSR OS_EXRAM_INFO
    BCC @failed
    STA bank_count
    PHA
    OS_PRINT exram_bank_count
    PLA
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    JSR test_bank_zero_tail
    BCS @failed
    JSR test_free_banks
    BCS @failed
    JSR test_exram_rejections
    BCS @failed
    LDA own_bank            ; selecting any other bank would unmap this code
    JSR OS_EXRAM_SELECT
    BCS @failed
    JSR ROM_PUTNL
    OS_PRINTLN exram_passed
    CLC
    RTS
@failed:
    OS_PRINTLN exram_failed
    SEC
    RTS

; Only banks allocated here are written, so other owners keep their data. They
; use BANK_OWNER_P65: the kernel frees them when this program returns or on RESET.
test_free_banks:
    STZ taken
@alloc:
    LDA #BANK_OWNER_P65
    JSR OS_BANK_ALLOC
    BCS @allocated
    LDX taken
    STA taken_list,X
    INC taken
    BRA @alloc
@allocated:
    STZ index
@next:
    LDX index
    CPX taken
    BCS @passed
    LDA taken_list,X
    STA bank
    JSR test_full_bank
    BCS release
    INC index
    BRA @next
@passed:
    CLC
release:
    PHP
    LDY taken
@next:
    DEY
    BMI @done
    LDX taken_list,Y
    LDA #BANK_OWNER_P65
    JSR OS_BANK_FREE
    BRA @next
@done:
    PLP
    RTS

test_exram_rejections:
    LDA #$00
    STA OS_ZP_OSPTR
    LDA #$80
    STA OS_ZP_OSPTR+1
    LDX bank_count
    JSR OS_EXRAM_READ
    BCC @failed
    LDA #$FF
    STA OS_ZP_OSPTR
    LDA #$7F
    STA OS_ZP_OSPTR+1
    LDX #0
    JSR OS_EXRAM_READ
    BCC @failed
    LDA #$00
    LDX #0
    JSR OS_EXRAM_WRITE
    BCC @failed
    CLC
    RTS
@failed:
    SEC
    RTS

test_bank_zero_tail:
    LDX own_bank
    LDA #$BF
    STA OS_ZP_OSPTR+1
    LDA #$FE
    STA OS_ZP_OSPTR
    JSR OS_EXRAM_READ
    BCS @failed
    STA saved_bffe
    LDA #$FF
    STA OS_ZP_OSPTR
    LDX own_bank
    JSR OS_EXRAM_READ
    BCS @failed
    STA saved_bfff
    STZ status
    LDA #$FE
    STA OS_ZP_OSPTR
    LDA #$A5
    LDX own_bank
    JSR OS_EXRAM_WRITE
    BCS @restore_fail
    INC OS_ZP_OSPTR
    LDA #$5A
    LDX own_bank
    JSR OS_EXRAM_WRITE
    BCS @restore_fail
    LDA #$FE
    STA OS_ZP_OSPTR
    LDX own_bank
    JSR OS_EXRAM_READ
    BCS @restore_fail
    CMP #$A5
    BNE @restore_fail
    INC OS_ZP_OSPTR
    LDX own_bank
    JSR OS_EXRAM_READ
    BCS @restore_fail
    CMP #$5A
    BNE @restore_fail
    BRA @restore
@restore_fail:
    LDA #1
    STA status
@restore:
    LDA #$FE
    STA OS_ZP_OSPTR
    LDA saved_bffe
    LDX own_bank
    JSR OS_EXRAM_WRITE
    BCS @restore_error
    INC OS_ZP_OSPTR
    LDA saved_bfff
    LDX own_bank
    JSR OS_EXRAM_WRITE
    BCS @failed
    LDA status
    BNE @failed
    CLC
    RTS
@restore_error:
    SEC
    RTS
@failed:
    SEC
    RTS

test_full_bank:
    LDA #$00
    STA OS_ZP_OSPTR
    LDA #$80
    STA OS_ZP_OSPTR+1
@write:
    JSR make_pattern
    LDX bank
    JSR OS_EXRAM_WRITE
    BCS @failed
    JSR advance_address
    BCC @write
    LDA #$00
    STA OS_ZP_OSPTR
    LDA #$80
    STA OS_ZP_OSPTR+1
@verify:
    JSR make_pattern
    LDX bank
    JSR OS_EXRAM_READ
    BCS @failed
    CMP expected
    BNE @mismatch
    JSR advance_address
    BCC @verify
    LDA bank
    JSR ROM_PRINTHEX
    LDA #' '
    JSR ROM_PUTC
    CLC
    RTS
@mismatch:
    STA actual
    OS_PRINT exram_mismatch
    LDA bank
    JSR ROM_PRINTHEX
    LDA #' '
    JSR ROM_PUTC
    LDA OS_ZP_OSPTR+1
    JSR ROM_PRINTHEX
    LDA OS_ZP_OSPTR
    JSR ROM_PRTBYTE
    OS_PRINT expected_label
    LDA expected
    JSR ROM_PRINTHEX
    OS_PRINT actual_label
    LDA actual
    JSR ROM_PRINTHEX
@failed:
    SEC
    RTS

make_pattern:
    LDA OS_ZP_OSPTR
    EOR OS_ZP_OSPTR+1
    EOR bank
    EOR #$A5
    STA expected
    RTS

advance_address:
    INC OS_ZP_OSPTR
    BNE @check
    INC OS_ZP_OSPTR+1
@check:
    LDA OS_ZP_OSPTR+1
    CMP #$C0
    RTS

taken_list: .res 32             ; in this program's own bank

; Optional: EE0:/HWTEST.TXT through the VFS. Request and buffer in fixed RAM.
vfs_req  = $3100
vfs_data = $3120
vfs_path = $3140

test_sd:
    OS_PRINTLN sd_started
    LDX #VFS_REQ_SIZE-1
@clear:
    STZ vfs_req,X
    DEX
    BPL @clear
    LDX #sd_path_end-sd_path-1  ; VFS rejects paths in the banked window
@path:
    LDA sd_path,X
    STA vfs_path,X
    DEX
    BPL @path
    LDA #<vfs_path
    STA vfs_req+VFS_REQ_PATH
    LDA #>vfs_path
    STA vfs_req+VFS_REQ_PATH+1
    LDA #VFS_OPEN_READ
    STA vfs_req+VFS_REQ_FLAGS
    LDX #VFS_OP_OPEN
    JSR @call
    BCC @opened
    CMP #VFS_ERR_NOT_FOUND
    BEQ @unavailable
    PHA
    OS_PRINT sd_error
    PLA
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    SEC
    RTS
@opened:
    LDA #<vfs_data
    STA vfs_req+VFS_REQ_BUFFER
    LDA #>vfs_data
    STA vfs_req+VFS_REQ_BUFFER+1
    LDA #16
    STA vfs_req+VFS_REQ_COUNT
    LDX #VFS_OP_READ
    JSR @call
    BCS @read_failed
    LDA vfs_req+VFS_REQ_DONE
    CMP #11
    BNE @read_failed
    LDY #10
@compare:
    LDA vfs_data,Y
    CMP sd_expected,Y
    BNE @read_failed
    DEY
    BPL @compare
    LDX #VFS_OP_CLOSE
    JSR @call
    BCS @failed
    OS_PRINTLN sd_passed
    CLC
    RTS
@read_failed:
    LDX #VFS_OP_CLOSE
    JSR @call
@failed:
    OS_PRINTLN sd_failed
    SEC
    RTS
@unavailable:
    OS_PRINTLN sd_unavailable
    CLC
    RTS
@call:
    LDA #<vfs_req
    LDY #>vfs_req
    JMP OS_VFS

test_picovga:
    LDA #'P'
    JSR PICO_PUTC
    BCS @unavailable
    LDA #'6'
    JSR PICO_PUTC
    BCS @failed
    LDA #'5'
    JSR PICO_PUTC
    BCS @failed
    LDA #' '
    JSR PICO_PUTC
    BCS @failed
    LDA #'V'
    JSR PICO_PUTC
    BCS @failed
    LDA #'G'
    JSR PICO_PUTC
    BCS @failed
    LDA #'A'
    JSR PICO_PUTC
    BCS @failed
    LDA #' '
    JSR PICO_PUTC
    BCS @failed
    LDA #'P'
    JSR PICO_PUTC
    BCS @failed
    LDA #'A'
    JSR PICO_PUTC
    BCS @failed
    LDA #'S'
    JSR PICO_PUTC
    BCS @failed
    LDA #'S'
    JSR PICO_PUTC
    BCS @failed
    JSR ROM_PUTNL
    OS_PRINTLN pico_passed
    CLC
    RTS
@unavailable:
    OS_PRINTLN pico_unavailable
    CLC
    RTS
@failed:
    OS_PRINTLN pico_failed
    SEC
    RTS

.segment "RODATA"
banner:             .asciiz "P65 REAL-HARDWARE TEST"
ramdisk_warning:    .asciiz "WARNING: replaces RAMDisk file HWTEST"
exram_warning:      .asciiz "WARNING: overwrites all free EXRAM banks"
serial_prompt:      .asciiz "Type K then Enter to test R6551 input: "
serial_passed:      .asciiz "PASS: R6551 input/output"
serial_failed:      .asciiz "FAIL: expected K from serial"
tick_started:       .asciiz "TEST: IRQ tick"
tick_passed:        .asciiz "PASS: IRQ tick advances"
tick_failed:        .asciiz "FAIL: IRQ tick stopped"
ramdisk_started:    .asciiz "TEST: RAMDisk save/replace/readback"
ramdisk_passed:     .asciiz "PASS: RAMDisk 1/255/255/256/257/1 bytes"
ramdisk_save_failed:.asciiz "FAIL: RAMDisk save/replace"
ramdisk_verify_failed:.asciiz "FAIL: RAMDisk readback or EOF"
exram_started:      .asciiz "TEST: EXRAM kernel API"
exram_bank_count:   .asciiz "Detected banks: "
exram_passed:       .asciiz "PASS: own bank tail and all free banks"
exram_failed:       .asciiz "FAIL: EXRAM API or readback"
exram_mismatch:     .asciiz "FAIL bank/address: "
expected_label:     .asciiz " expected "
actual_label:       .asciiz " got "
sd_started:         .asciiz "TEST: optional EE0:/HWTEST.TXT"
sd_passed:          .asciiz "PASS: EE0 file bytes"
sd_failed:          .asciiz "FAIL: EE0 test file/read/close"
sd_error:           .asciiz "FAIL: EE0 open error "
sd_unavailable:     .asciiz "SKIP: no EE0:/HWTEST.TXT"
pico_passed:        .asciiz "PASS: PicoVGA output (visual check required)"
pico_failed:        .asciiz "FAIL: PicoVGA write"
pico_unavailable:   .asciiz "SKIP: optional PicoVGA absent"
all_passed:         .asciiz "ALL REQUIRED P65 TESTS PASSED"
test_failed:        .asciiz "P65 TEST FAILED"
hw_filename:        .asciiz "HWTEST"
sd_path:            .asciiz "EE0:/HWTEST.TXT"
sd_path_end:
sd_expected:        .byte "P65-SD-OK",13,10
size_table:         .word 1,255,255,256,257,1
