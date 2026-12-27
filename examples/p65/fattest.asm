; Read-only hardware acceptance: verify VFSFIX.BIN on FD0, size and CRC.
; Scratch $1800-$1A7F. No floppy writes.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

REQ     = $1800
PATH    = $1810
BUFFER  = $1A00
FIXTURE = $2000
CHUNK   = 128
PASSES  = 1

fd      = $80
size    = $81       ; 2 bytes
crc     = $83       ; 2 bytes
fails   = $85
src     = $86       ; 2 bytes
count   = $88       ; passes done
value   = $89
page    = $8A

; Open path and expect the VFS error code (0 = success).
.macro OPENPATH path, code
    LDA #<path
    LDX #>path
    JSR open
    LDX #code
    JSR expect
.endmacro

.segment "HEADER"
    .res 64, 0

.segment "CODE"
    STZ fails
    STZ count
    LDA OS_VFS_ABI_BYTE
    CMP #VFS_ABI_VERSION
    BEQ :+
    OS_PRINTLN no_vfs
    RTS
:
    OPENPATH fd_path, 0
    BNE finished
    JSR verify
    BCS finished
    JSR report
finished:
    LDA fails
    BNE :+
    OS_PRINTLN pass
    RTS
:
    OS_PRINTLN fail
    SEC
    RTS

; A/X = path in this bank: copy it to PATH and open it. A = result, fd set.
open:
    STA src
    STX src+1
    LDY #0
:
    LDA (src),Y
    STA PATH,Y
    BEQ :+
    INY
    BRA :-
:
    JSR clear
    LDA #VFS_OPEN_READ
    STA REQ+VFS_REQ_FLAGS
    LDA #<PATH
    STA REQ+VFS_REQ_PATH
    LDA #>PATH
    STA REQ+VFS_REQ_PATH+1
    LDX #VFS_OP_OPEN
    JSR call
    PHA
    LDA REQ+VFS_REQ_FD
    STA fd
    PLA
    RTS

; Read fd to the end and close it. C=1 if size, CRC or a status is wrong.
verify:
    STZ size
    STZ size+1
    STZ crc
    STZ crc+1
@chunk:
    LDY #CHUNK-1            ; stale data must not look like file data
    LDA #$AA
:
    STA BUFFER,Y
    DEY
    BPL :-
    JSR read
    BNE @error
    LDA REQ+VFS_REQ_DONE+1
    BNE @bad
    LDA REQ+VFS_REQ_DONE
    BEQ @end
    CMP #CHUNK+1
    BCS @bad
    TAX
    CLC
    ADC size
    STA size
    BCC :+
    INC size+1
:
    LDY #0
@byte:
    LDA BUFFER,Y
    PHX
    JSR crc_byte
    PLX
    INY
    DEX
    BNE @byte
    LDA size+1
    CMP #>FIX_SIZE+1        ; never ends: longer than the fixture
    BCC @chunk
    BRA @bad
@error:
    LDX #0
    JSR expect
    BRA @bad
@end:
    JSR read                ; end of file is stable
    BNE @error
    LDA REQ+VFS_REQ_DONE
    ORA REQ+VFS_REQ_DONE+1
    BNE @bad
    LDX #VFS_OP_CLOSE
    JSR fd_call
    LDX #0
    JSR expect
    BNE @report
    JSR read
    LDX #VFS_ERR_BADF
    JSR expect
    BNE @report
    LDA size
    CMP #<FIX_SIZE
    BNE @report
    LDA size+1
    CMP #>FIX_SIZE
    BNE @report
    LDA crc
    CMP #<FIX_CRC
    BNE @report
    LDA crc+1
    CMP #>FIX_CRC
    BNE @report
    CLC
    RTS
@bad:
    LDX #VFS_OP_CLOSE
    JSR fd_call
@report:
    INC fails
    OS_PRINT bad_label
    LDA count
    JSR hex
    OS_PRINT space
    JSR report
    SEC
    RTS

; CRC-16/XMODEM of A.
crc_byte:
    EOR crc+1
    STA crc+1
    LDX #8
@bit:
    ASL crc
    ROL crc+1
    BCC :+
    LDA crc+1
    EOR #$10
    STA crc+1
    LDA crc
    EOR #$21
    STA crc
:
    DEX
    BNE @bit
    RTS

report:
    OS_PRINT size_label
    LDA size+1
    JSR hex
    LDA size
    JSR hex
    OS_PRINT crc_label
    LDA crc+1
    JSR hex
    LDA crc
    JSR hex
    OS_PRINT crlf
    RTS

read:
    JSR clear
    LDA #<BUFFER
    STA REQ+VFS_REQ_BUFFER
    LDA #>BUFFER
    STA REQ+VFS_REQ_BUFFER+1
    LDA #CHUNK
    STA REQ+VFS_REQ_COUNT
    LDX #VFS_OP_READ
    BRA with_fd

fd_call:
    JSR clear               ; keeps X
with_fd:
    LDA fd
    STA REQ+VFS_REQ_FD
call:
    LDA #<REQ
    LDY #>REQ
    JSR OS_VFS
    CMP #0
    RTS

clear:
    LDY #VFS_REQ_SIZE-1
:
    LDA #0
    STA REQ,Y
    DEY
    BPL :-
    RTS

; A = result, X = expected code. Z=1 if they match.
expect:
    STX src
    CMP src
    BEQ :+
    PHA
    INC fails
    OS_PRINT error_label
    PLA
    JSR hex
    OS_PRINT crlf
    LDA #1                  ; Z=0
:
    RTS

hex:
    PHA
    LSR
    LSR
    LSR
    LSR
    JSR nibble
    PLA
    AND #$0F
nibble:
    CMP #10
    BCC :+
    ADC #6                  ; C=1: 'A' - '0' - 10
:
    ADC #'0'
    STA digit
    LDA #<digit
    LDX #>digit
    JMP ROM_PUTS

.segment "RODATA"           ; the bank is RAM
digit:      .byte 0, 0
no_vfs:     .asciiz "FATTEST: NO VFS IN THIS ROM"
fd_path:    .asciiz "FD0:/VFSFIX.BIN"
size_label: .asciiz "FD0 SIZE "
crc_label:  .asciiz " CRC "
bad_label:  .asciiz " BAD PASS "
space:      .asciiz " "
error_label: .asciiz "?VFS "
crlf:       .byte 13, 10, 0
pass:       .asciiz "FATTEST PASS"
fail:       .asciiz "FATTEST FAIL"
