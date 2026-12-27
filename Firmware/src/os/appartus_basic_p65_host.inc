; Native application binding for the shared BASIC interpreter.
; No imports from the ROM linker. All kernel access uses kernel_api.inc.
; The application owns this workspace only during its foreground invocation.
.assert P65_ENABLE_EXRAM = 0, error, "ROM BASIC extension dispatcher is not bank-safe"

os_arg0 = OS_ZP_ARG0
os_arg1 = OS_ZP_ARG1
os_ptr = OS_ZP_OSPTR
rd_tmp = OS_ZP_RDTMP
rd_src = OS_ZP_RDSRC
rd_dst = OS_ZP_RDDST
rd_size_lo = OS_ZP_SIZELO
rd_size_hi = OS_ZP_SIZEHI

_acia_print_nl = ROM_PRINTNL
_acia_putc = ROM_PUTC
_acia_puts = ROM_PUTS
_acia_put_newline = ROM_PUTNL
_acia_scan = ROM_SCAN
_tick_read = OS_TICK_READ
_mem_move = OS_RD_CPY
_sd_create = OS_SD_CREATE
_sd_replace = OS_SD_REPLACE
_sd_finish = OS_SD_FINISH

HOST_STAGE = $5000
HOST_STAGE_SIZE = $1800
; One extra byte detects inputs that exceed the staging buffer.
.assert HOST_STAGE+HOST_STAGE_SIZE+1 <= $7EEF, error, "LOAD staging overlaps kernel"

MSG_LONG = 0
MSG_SAVED = 1
MSG_FILEERR = 2

.segment "BSS"
con_out: .res 1                 ; legacy shared core clears this on error
host_max: .res 1
host_req: .res VFS_REQ_SIZE
host_size: .res 2
host_path: .res VFS_PATH_MAX+1
host_error: .res 1

.zeropage
host_cursor: .res 2
host_left: .res 2

.segment "CODE"
; Public entry at $8040. The wrapper's RTS remains below BASIC's REPL stack.
; No clearing of the kernel's BSS, zero page or private registry.
.export basic_p65_entry
basic_p65_entry:
    JSR _basic_main
    RTS

; LIST and PRINT share the native output route. SD writes are buffered in ROM.
_con_putc:
    BIT con_out
    BMI @sd
    JMP ROM_PUTC
@sd:
    JMP OS_SD_PUTC
_con_newline:
    LDA #13
    JSR _con_putc
    LDA #10
    JMP _con_putc

_con_upper:
    CMP #'a'
    BCC @done
    CMP #'z'+1
    BCS @done
    AND #$DF
@done:
    RTS

_con_putc_space:
    JSR ROM_PUTC
    LDA #' '
    JMP ROM_PUTC

; Same line-editing contract as the ROM interpreter's host.
_con_getline:
    STA host_max
    LDY #0
    LDX #0
@key:
    JSR ROM_GETC
    CMP #$0D
    BEQ @end
    CMP #$1B
    BEQ @escape
    CMP #$7F
    BEQ @erase
    CMP #8
    BEQ @erase
    CMP #' '
    BCC @key
    CPY host_max
    BEQ @full
    JSR _con_upper
    STA (os_ptr),Y
    JSR ROM_PUTC
    INY
    BRA @key
@full:
    LDX #1
    BRA @key
@erase:
    TYA
    BEQ @key
    DEY
    LDA #8
    JSR _con_putc_space
    LDA #8
    JSR ROM_PUTC
    BRA @key
@escape:
    LDY #0
    LDX #0
@end:
    PHA
    LDA #0
    STA (os_ptr),Y
    JSR ROM_PUTNL
    CPX #1
    PLA
    RTS

_mem_zero:
    LDX rd_size_hi
    LDY #0
    TYA
    CPX #0
    BEQ @tail
@page:
    STA (rd_dst),Y
    INY
    BNE @page
    INC rd_dst+1
    DEX
    BNE @page
@tail:
    CPY rd_size_lo
    BEQ @done
    STA (rd_dst),Y
    INY
    BRA @tail
@done:
    RTS

_hex_nib:
    CMP #'a'
    BCC @upper
    AND #$DF
@upper:
    SEC
    SBC #'0'
    CMP #10
    BCC @done
    SBC #'A'-'0'-10
    CMP #10
    BCC @bad
    CMP #16
    RTS
@bad:
    SEC
@done:
    RTS

_msg_print:
    CPX #MSG_LONG
    BEQ @long
    CPX #MSG_SAVED
    BEQ @saved
    LDA #<host_file_error
    LDX #>host_file_error
    BRA @print
@long:
    LDA #<host_long
    LDX #>host_long
    BRA @print
@saved:
    LDA #<host_saved
    LDX #>host_saved
@print:
    JMP ROM_PRINTNL

_rd_save:
    JSR OS_RD_SAVE
    LDX #MSG_FILEERR
    RTS

; Fetch a whole file into fixed RAM and close it before handing any bytes
; to the parser. Never overwrite the old BASIC program for a failed read.
; The core validates the binary program before copying it into program RAM.
host_fetch:
    LDA OS_VFS_ABI_BYTE
    CMP #VFS_ABI_VERSION
    BNE @unsupported
    LDX #VFS_REQ_SIZE-1
@clear:
    STZ host_req,X
    DEX
    BPL @clear
    LDA os_ptr
    STA host_req+VFS_REQ_PATH
    LDA os_ptr+1
    STA host_req+VFS_REQ_PATH+1
    LDA #VFS_OPEN_READ
    STA host_req+VFS_REQ_FLAGS
    LDX #VFS_OP_OPEN
    JSR host_vfs
    BCS @done
    LDA #<HOST_STAGE
    STA host_req+VFS_REQ_BUFFER
    LDA #>HOST_STAGE
    STA host_req+VFS_REQ_BUFFER+1
    LDA #<(HOST_STAGE_SIZE+1)
    STA host_req+VFS_REQ_COUNT
    LDA #>(HOST_STAGE_SIZE+1)
    STA host_req+VFS_REQ_COUNT+1
    LDX #VFS_OP_READ
    JSR host_vfs
    BCS @abort
    LDA host_req+VFS_REQ_DONE
    STA host_size
    LDA host_req+VFS_REQ_DONE+1
    STA host_size+1
    CMP #>HOST_STAGE_SIZE
    BCC @close
    BNE @too_big
    LDA host_size
    BNE @too_big
@close:
    LDX #VFS_OP_CLOSE
    JSR host_vfs
    BCS @abort
    CLC
@done:
    RTS
@too_big:
    LDA #VFS_ERR_INVALID
@abort:
    STA host_error
    LDX #VFS_OP_ABORT
    JSR host_vfs
    LDA host_error
    SEC
    RTS
@unsupported:
    LDA #VFS_ERR_UNSUPPORTED
    SEC
    RTS

host_vfs:
    LDA #<host_req
    LDY #>host_req
    JMP OS_VFS

_rd_open:
    JSR host_fetch
    LDX #MSG_FILEERR
    BCS @done
    LDA #<HOST_STAGE
    STA rd_src
    LDA #>HOST_STAGE
    STA rd_src+1
    LDA host_size
    STA rd_size_lo
    LDA host_size+1
    STA rd_size_hi
    CLC
@done:
    RTS

; SDLOAD takes an absolute path and passes it through the public VFS.
; The complete source is staged and the descriptor closed before parsing.
_sd_open:
    CPX #VFS_PATH_MAX-2        ; 3-byte SD: prefix, plus NUL
    BCS @invalid
    LDA #'S'
    STA host_path
    LDA #'D'
    STA host_path+1
    LDA #':'
    STA host_path+2
    LDY #0
@path:
    LDA (os_ptr),Y
    STA host_path+3,Y
    BEQ @fetch
    INY
    BRA @path
@fetch:
    LDA #<host_path
    STA os_ptr
    LDA #>host_path
    STA os_ptr+1
    JSR host_fetch
    BCS @done
    LDA #<HOST_STAGE
    STA host_cursor
    LDA #>HOST_STAGE
    STA host_cursor+1
    LDA host_size
    STA host_left
    LDA host_size+1
    STA host_left+1
    CLC
@done:
    RTS
@invalid:
    LDA #VFS_ERR_INVALID
    SEC
    RTS

_sd_getc:
    LDA host_left
    ORA host_left+1
    BEQ @eof
    LDA (host_cursor)
    INC host_cursor
    BNE :+
    INC host_cursor+1
:
    LDX host_left
    BNE :+
    DEC host_left+1
:
    DEC host_left
    CLC
    RTS
@eof:
    SEC                         ; A=0 distinguishes EOF
    RTS

_sd_close:
    CLC
    RTS
_sd_cleanup:
    LDA #VFS_ERR_INVALID
    SEC
    RTS
_sd_error:
    CMP #VFS_ERR_UNSUPPORTED
    BNE @other
    LDA #<host_unsupported
    LDX #>host_unsupported
    BRA @print
@other:
    LDA #<host_sd_error
    LDX #>host_sd_error
@print:
    JMP ROM_PRINTNL

.segment "RODATA"
host_long: .asciiz "?LINE TOO LONG"
host_saved: .asciiz "Saved."
host_file_error: .asciiz "?FILE ERROR"
host_sd_error: .asciiz "?SD ERROR"
host_unsupported: .asciiz "?VFS OPERATION NOT SUPPORTED"
