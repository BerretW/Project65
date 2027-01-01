; VFSTEST.P65 - hardware acceptance of OS_VFS native reading.
; Writes the fixture to RAM:/VFSFIX, then reads it and EE0:/VFSFIX.BIN (copy
; VFSFIX.BIN from the example output to the card) PASSES times each. Every
; pass must return exactly FIX_SIZE bytes with CRC-16/XMODEM FIX_CRC and then
; end of file; FIX_SIZE and FIX_CRC come from build_examples.py.
; The request, path and buffer are in fixed RAM at $1800-$1A7F, the generated
; fixture at $2000.
; XRUN does not report the program's carry: read the final PASS/FAIL line.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

REQ     = $1800
PATH    = $1810
BUFFER  = $1A00
FIXTURE = $2000
CHUNK   = 128
PASSES  = 100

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
    LDA OS_VFS_ABI_BYTE
    CMP #VFS_ABI_VERSION
    BEQ :+
    OS_PRINTLN no_vfs
    RTS
:
    OPENPATH bad_volume, VFS_ERR_VOLUME
    OPENPATH missing, VFS_ERR_NOT_FOUND
    OPENPATH long_name, VFS_ERR_INVALID
    JSR save_fixture

    OS_PRINT ram_name
    STZ count
ram_pass:
    OPENPATH ram_path, 0
    BNE ram_done
    JSR verify
    BCS ram_done
    JSR progress
    BNE ram_pass
    JSR report
ram_done:

    OS_PRINT sd_name
    STZ count
sd_pass:
    OPENPATH sd_path, 0
    BNE sd_done
    LDA fd
    PHA
    OPENPATH sd_path, VFS_ERR_BUSY
    PLA
    STA fd
    JSR verify
    BCS sd_done
    JSR progress
    BNE sd_pass
    JSR report
sd_done:

    LDA fails
    BNE :+
    OS_PRINTLN pass
    RTS
:
    OS_PRINTLN fail
    SEC
    RTS

; Generate byte i = lo(i*13+5) EOR hi(i) and save it to the RAMDisk.
save_fixture:
    LDA #<FIXTURE
    STA src
    LDA #>FIXTURE
    STA src+1
    LDA #5
    STA value
    STZ page
    LDY #0
@fill:
    LDA value
    EOR page
    STA (src),Y
    LDA value
    CLC
    ADC #13
    STA value
    INY
    BNE :+
    INC page
    INC src+1
:
    CPY #<FIX_SIZE
    BNE @fill
    LDA page
    CMP #>FIX_SIZE
    BNE @fill
    LDX #ram_name_end-ram_file-1
:
    LDA ram_file,X          ; the name must not be in the banked window
    STA PATH,X
    DEX
    BPL :-
    LDA #<PATH
    STA OS_ZP_OSPTR
    LDA #>PATH
    STA OS_ZP_OSPTR+1
    LDA #<FIXTURE
    STA OS_ZP_RDSRC
    STA OS_ZP_ARG0
    LDA #>FIXTURE
    STA OS_ZP_RDSRC+1
    STA OS_ZP_ARG1
    LDA #<FIX_SIZE
    STA OS_ZP_SIZELO
    LDA #>FIX_SIZE
    STA OS_ZP_SIZEHI
    STZ OS_ZP_RDTMP         ; data file
    JSR OS_RD_SAVE
    BCC :+
    INC fails
    OS_PRINTLN no_save
:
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

; Count a good pass, a dot for every tenth. Z=1 after the last one.
progress:
    INC count
    LDA count
:
    SEC
    SBC #10
    BEQ :+
    BCS :-
    BRA @last
:
    OS_PRINT dot
@last:
    LDA count
    CMP #PASSES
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
no_vfs:     .asciiz "VFSTEST: NO VFS IN THIS ROM"
bad_volume: .asciiz "FD0:/VFSFIX"
missing:    .asciiz "RAM:/NOFILE"
long_name:  .asciiz "RAM:/VFSTEST123"
ram_file:   .asciiz "VFSFIX"
ram_name_end:
ram_path:   .asciiz "RAM:/VFSFIX"
sd_path:    .asciiz "EE0:/VFSFIX.BIN"
ram_name:   .asciiz "RAM "
sd_name:    .asciiz "EE0"
dot:        .asciiz "."
space:      .asciiz " "
size_label: .asciiz " SIZE "
crc_label:  .asciiz " CRC "
bad_label:  .asciiz " BAD PASS "
no_save:    .asciiz "RAM SAVE FAILED"
error_label:
            .asciiz "?VFS "
crlf:       .byte 13, 10, 0
pass:       .asciiz "VFSTEST PASS"
fail:       .asciiz "VFSTEST FAIL"
