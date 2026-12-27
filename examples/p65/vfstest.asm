; VFSTEST.P65 - hardware acceptance of OS_VFS native reading.
; Reads RAM:/VFSTEST and SD:/VFSTEST.P65 (this program on the card), prints the
; size and 16-bit byte sum of each and checks the error codes. Create the RAM
; file first, for example: SAVE VFSTEST 1800 0300 DATA
; The request, path and buffer are in fixed RAM at $1800-$1A7F.
; XRUN does not report the program's carry: read the final PASS/FAIL line.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

REQ     = $1800
PATH    = $1810
BUFFER  = $1A00
CHUNK   = 128

fd      = $80
size    = $81       ; 2 bytes
sum     = $83       ; 2 bytes
fails   = $85
src     = $86       ; 2 bytes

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
    LDA OS_VFS_ABI_BYTE
    CMP #VFS_ABI_VERSION
    BEQ :+
    OS_PRINTLN no_vfs
    RTS
:
    OPENPATH bad_volume, VFS_ERR_VOLUME
    OPENPATH missing, VFS_ERR_NOT_FOUND
    OPENPATH long_name, VFS_ERR_INVALID

    OS_PRINT ram_name
    OPENPATH ram_path, 0
    BNE ram_done
    JSR read_all
ram_done:

    OS_PRINT sd_name
    OPENPATH sd_path, 0
    BNE sd_done
    LDA fd
    PHA
    OPENPATH sd_path, VFS_ERR_BUSY
    PLA
    STA fd
    JSR read_all
sd_done:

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

; Read fd to the end, close it and check that it is closed.
read_all:
    STZ size
    STZ size+1
    STZ sum
    STZ sum+1
@chunk:
    JSR read
    BNE @error
    LDA REQ+VFS_REQ_DONE
    BEQ @end                ; done is at most CHUNK
    TAX
    CLC
    ADC size
    STA size
    BCC :+
    INC size+1
:
    LDY #0
@byte:
    CLC
    LDA BUFFER,Y
    ADC sum
    STA sum
    BCC :+
    INC sum+1
:
    INY
    DEX
    BNE @byte
    BRA @chunk
@error:
    LDX #0
    JSR expect
@end:
    OS_PRINT size_label
    LDA size+1
    JSR hex
    LDA size
    JSR hex
    OS_PRINT sum_label
    LDA sum+1
    JSR hex
    LDA sum
    JSR hex
    OS_PRINT crlf
    LDX #VFS_OP_CLOSE
    JSR fd_call
    LDX #0
    JSR expect
    JSR read
    LDX #VFS_ERR_BADF
    JMP expect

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
no_vfs:     .asciiz "VFSTEST: NO VFS IN THIS ROM"
bad_volume: .asciiz "FD0:/VFSTEST"
missing:    .asciiz "RAM:/NOFILE"
long_name:  .asciiz "RAM:/VFSTEST123"
ram_path:   .asciiz "RAM:/VFSTEST"
sd_path:    .asciiz "SD:/VFSTEST.P65"
ram_name:   .asciiz "RAM "
sd_name:    .asciiz "SD "
size_label: .asciiz "SIZE "
sum_label:  .asciiz " SUM "
error_label:
            .asciiz "?VFS "
crlf:       .byte 13, 10, 0
pass:       .asciiz "VFSTEST PASS"
fail:       .asciiz "VFSTEST FAIL"
