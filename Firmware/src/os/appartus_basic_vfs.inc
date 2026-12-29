; Native BASIC text files use the common VFS. Bare and RAM:/ names retain
; the binary RAMDisk program format; AP3 allows 12.3 filenames.
; All mutable state belongs to this foreground application.
.segment "BSS"
host_io_pos: .res 1
host_io_count: .res 1
host_line_len: .res 1
host_is_sd: .res 1
host_quoted: .res 1
bas_data_fds: .res 3
bas_seek_tmp: .res 4
bas_seek_digit: .res 1
.segment "CODE"

; C=0 legacy RAM name; C=1 device-qualified text file.
_bas_native_file_name:
    JSR native_parse_path
    LDY #0
@colon:
    LDA bas_name,Y
    BEQ @bare
    CMP #':'
    BEQ @qualified
    INY
    BRA @colon
@qualified:
    ; Preserve legacy RAMDisk format and existing bare-name interoperability.
    CPY #3
    BNE @text
    LDA bas_name
    CMP #'R'
    BNE @text
    LDA bas_name+1
    CMP #'A'
    BNE @text
    LDA bas_name+2
    CMP #'M'
    BNE @text
    LDA bas_name+4
    CMP #'/'
    jne native_name_error
    LDA #<(bas_name+5)
    STA os_ptr
    LDA #>(bas_name+5)
    STA os_ptr+1
    BRA @validate
@bare:
    LDA #<bas_name
    STA os_ptr
    LDA #>bas_name
    STA os_ptr+1
@validate:
    ; The AP3 kernel validates complete 12.3 names itself. Retain the AP2
    ; limit when this same BASIC.P65 runs against an older kernel.
    LDA RD_EXRAM_HDR+2
    CMP #'3'
    BNE :+
    CLC
    RTS
:
    LDY #0
@ram_char:
    LDA (os_ptr),Y
    BEQ @ram_end
    CPY #8
    jcs native_name_error
    CMP #' '
    jeq native_name_error
    CMP #'/'
    jeq native_name_error
    CMP #'.'
    jeq native_name_error
    CMP #':'
    jeq native_name_error
    INY
    BRA @ram_char
@ram_end:
    CPY #0
    jeq native_name_error
    CLC
    RTS
@text:
    INY
    LDA bas_name,Y
    CMP #'/'
    jne native_name_error
    INY
    LDA bas_name,Y
    jeq native_name_error
    LDX #0
@copy:
    LDA bas_name,X
    STA host_path,X
    INX
    CMP #0
    BNE @copy
    JSR native_sd_flag
    SEC
    RTS

; Full quoted paths preserve spaces. An unquoted argument may end only at
; whitespace/NUL (colon is part of the device prefix); a quoted path may
; be followed by a statement separator. Never accept a missing quote.
native_parse_path:
    STZ host_quoted
    JSR _bas_skip_spaces
    CMP #'"'
    BNE :+
    INC host_quoted
    JSR _bas_skip_ip
:
    LDX #0
@char:
    LDA (bas_ip)
    BEQ @end
    CMP #'"'
    BEQ @quote
    CMP #$20
    BCC native_name_error
    CMP #$7F
    BCS native_name_error
    CMP #' '
    BNE @append
    LDY host_quoted
    BEQ @end
@append:
    CPX #VFS_PATH_MAX
    BCS native_name_error
    STA bas_name,X
    INX
    JSR _bas_skip_ip
    BRA @char
@quote:
    LDY host_quoted
    BEQ native_name_error
    STZ host_quoted
    JSR _bas_skip_ip
@end:
    LDA host_quoted
    BNE native_name_error
    CPX #0
    BEQ native_name_error
    STZ bas_name,X
    JSR _bas_stmt_end
    BNE native_name_error
    RTS
native_name_error:
    LDX #(str_file_name-bas_msgs)
    JMP _bas_reply

native_sd_flag:
    STZ host_is_sd
    LDA host_path
    CMP #'S'
    BNE @done
    LDA host_path+1
    CMP #'D'
    BNE @done
    LDA host_path+2
    CMP #':'
    BNE @done
    INC host_is_sd
@done:
    RTS

; Legacy aliases share the same implementation (no private SD transport).
_bas_cmd_sdload:
    JSR native_alias_path
    JMP native_vfs_load
_bas_cmd_sdsave:
    JSR native_alias_path
    JMP native_vfs_save
native_alias_path:
    JSR native_parse_path
    LDA bas_name
    CMP #'/'
    jne native_name_error
    CPX #VFS_PATH_MAX-2
    jcs native_name_error
    LDA #'S'
    STA host_path
    LDA #'D'
    STA host_path+1
    LDA #':'
    STA host_path+2
    LDX #0
:
    LDA bas_name,X
    STA host_path+3,X
    INX
    CMP #0
    BNE :-
    LDA #1
    STA host_is_sd
    RTS

; Open host_path with requested flags. No private SD write ABI involved.
native_open:
    PHA
    LDA OS_VFS_ABI_BYTE
    CMP #VFS_ABI_VERSION
    BEQ :+
    PLA
    LDA #VFS_ERR_UNSUPPORTED
    SEC
    RTS
:

    LDX #VFS_REQ_SIZE-1
:
    STZ host_req,X
    DEX
    BPL :-
    PLA
    STA host_req+VFS_REQ_FLAGS
    LDA #<host_path
    STA host_req+VFS_REQ_PATH
    LDA #>host_path
    STA host_req+VFS_REQ_PATH+1
    LDA #<HOST_IO
    STA host_req+VFS_REQ_BUFFER
    LDA #>HOST_IO
    STA host_req+VFS_REQ_BUFFER+1
    STZ host_error
    STZ host_io_count
    STZ host_io_pos
    LDX #VFS_OP_OPEN
    JMP host_vfs

; Text LOAD: stream bounded chunks and stage validated binary records.
; Never touch the current program or variables until EOF and successful CLOSE.
native_vfs_load:
    LDA #VFS_OPEN_READ
    JSR native_open
    jcs native_file_error
    LDA #<HOST_STAGE
    STA host_cursor
    LDA #>HOST_STAGE
    STA host_cursor+1
    STZ bas_last_line
    STZ bas_last_line+1
@line:
    STZ host_line_len
@byte:
    JSR native_getc
    BCS @end
    CMP #13
    BEQ @store
    CMP #10
    BEQ @store
    CMP #' '
    jcc native_bad_text
    CMP #127
    jcs native_bad_text
    JSR _con_upper
    LDX host_line_len
    CPX #BAS_LINE_MAX+5          ; RENUM can grow the printed line number
    jcs native_bad_text
    STA bas_ibuf,X
    INC host_line_len
    BRA @byte
@store:
    JSR native_stage_line
    BRA @line
@end:
    CMP #0
    jne native_abort_error
    JSR native_stage_line
    LDA #0
    JSR native_stage_byte
    LDA #0
    JSR native_stage_byte
    LDX #VFS_OP_CLOSE
    JSR host_vfs
    jcs native_abort_error
    ; Stage now contains sorted binary program and its sentinel.
    SEC
    LDA host_cursor
    SBC #<HOST_STAGE
    STA rd_size_lo
    LDA host_cursor+1
    SBC #>HOST_STAGE
    STA rd_size_hi
    SEC
    LDA rd_size_lo
    SBC #2
    STA bas_ep
    LDA rd_size_hi
    SBC #0
    CLC
    ADC #>BAS_START
    STA bas_ep+1
    LDA #<HOST_STAGE
    STA rd_src
    LDA #>HOST_STAGE
    STA rd_src+1
    LDA #<BAS_START
    STA rd_dst
    LDA #>BAS_START
    STA rd_dst+1
    JSR _mem_move
    JSR _bas_clear_vars
    LDX #(str_loaded-bas_msgs)
    LDA host_is_sd
    BEQ :+
    LDX #(str_sd_loaded-bas_msgs)
:
    JMP _bas_reply

; Read at most 128 bytes per VFS call, accepting legal short transfers.
native_getc:
    LDX host_io_pos
    CPX host_io_count
    BCC @have
    LDA #128
    STA host_req+VFS_REQ_COUNT
    STZ host_req+VFS_REQ_COUNT+1
    LDX #VFS_OP_READ
    JSR host_vfs
    BCS @done
    LDA host_req+VFS_REQ_DONE
    BEQ @eof
    STA host_io_count
    STZ host_io_pos
    LDX #0
@have:
    LDA HOST_IO,X
    INC host_io_pos
    CLC
@done:
    RTS
@eof:
    SEC
    RTS

; Parse decimal line number without allowing 16-bit overflow, require
; strictly increasing nonzero line numbers and nonempty statement text.
; Any structural failure aborts before the old program can be changed.
native_stage_line:
    LDX host_line_len
    jeq @done
    STZ bas_acc
    STZ bas_acc+1
    LDX #0
@digit:
    CPX host_line_len
    jeq native_bad_text
    LDA bas_ibuf,X
    JSR _bas_is_digit
    BCS @number_end
    TAY
    LDA bas_acc+1               ; max before multiplying: 6553 ($1999)
    CMP #$19
    BCC @mul
    jne native_bad_text
    LDA bas_acc
    CMP #$99
    BCC @mul
    jne native_bad_text
    CPY #6
    jcs native_bad_text
@mul:
    ASL bas_acc
    ROL bas_acc+1
    LDA bas_acc+1
    PHA
    LDA bas_acc
    PHA
    ASL bas_acc
    ROL bas_acc+1
    ASL bas_acc
    ROL bas_acc+1
    CLC
    PLA
    ADC bas_acc
    STA bas_acc
    PLA
    ADC bas_acc+1
    STA bas_acc+1
    TYA
    CLC
    ADC bas_acc
    STA bas_acc
    BCC :+
    INC bas_acc+1
:
    INX
    BRA @digit
@number_end:
    LDA bas_last_line
    CMP bas_acc
    LDA bas_last_line+1
    SBC bas_acc+1
    jcs native_bad_text
    LDA bas_acc
    STA bas_last_line
    JSR native_stage_byte
    LDA bas_acc+1
    STA bas_last_line+1
    JSR native_stage_byte
@space:
    CPX host_line_len
    jeq native_bad_text
    LDA bas_ibuf,X
    CMP #' '
    BNE @text
    INX
    BRA @space
@text:
    JSR native_stage_byte
    INX
    CPX host_line_len
    BEQ @terminate
    LDA bas_ibuf,X
    BRA @text
@terminate:
    LDA #0
    JSR native_stage_byte
@done:
    RTS

native_stage_byte:
    PHA
    LDA host_cursor+1
    CMP #>(HOST_STAGE+HOST_STAGE_SIZE)
    BCS @full
    PLA
    STA (host_cursor)
    INC host_cursor
    BNE :+
    INC host_cursor+1
:
    RTS
@full:
    PLA
native_bad_text:
    LDA #VFS_ERR_CORRUPT
    JMP native_abort_error

; Text SAVE: reuse LIST formatter with VFS-backed buffered output. Preserve
; execution position (including stored-program SAVE) and all variable/loop
; state. Existing files are replaced only after direct-mode confirmation.
native_vfs_save:
    LDA #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    JSR native_open
    BCC @write
    CMP #VFS_ERR_EXISTS
    jne native_file_error
    LDA bas_lp+1
    CMP #>BAS_START
    jcc @prompt
    LDA #VFS_ERR_EXISTS         ; no interactive overwrite during RUN
    JMP native_file_error
@prompt:
    LDA #<str_sd_overwrite
    LDX #>str_sd_overwrite
    JSR _acia_puts
    LDA #<HOST_IO
    STA os_ptr
    LDA #>HOST_IO
    STA os_ptr+1
    LDA #1
    JSR _con_getline
    BCS @cancel
    LDA HOST_IO
    CMP #'Y'
    BNE @cancel
    LDA #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    JSR native_open
    jcs native_file_error
@write:
    LDA bas_ip
    PHA
    LDA bas_ip+1
    PHA
    LDA bas_lp
    PHA
    LDA bas_lp+1
    PHA
    LDA #$80
    STA con_out
    JSR _bas_list
    STZ con_out
    PLA
    STA bas_lp+1
    PLA
    STA bas_lp
    PLA
    STA bas_ip+1
    PLA
    STA bas_ip
    JSR host_flush
    jcs native_abort_error
    LDX #VFS_OP_CLOSE
    JSR host_vfs
    jcs native_abort_error
    LDA host_is_sd
    BEQ @saved
    LDX #(str_sd_saved-bas_msgs)
    BRA @reply
@cancel:
    LDX #(str_sd_cancelled-bas_msgs)
@reply:
    JSR _bas_msg
    CLC
    RTS
@saved:
    LDX #MSG_SAVED
    JSR _msg_print
    CLC
    RTS

; _con_putc redirects LIST to this block accumulator while con_out is set.
; Preserve X and Y across flushes, including the decimal formatter's X.
host_putc:
    PHX
    PHY
    PHA
    LDA host_error
    BNE @skip
    LDX host_io_count
    PLA
    STA HOST_IO,X
    INC host_io_count
    LDA host_io_count
    CMP #128
    BNE @done
    JSR host_flush
    BRA @done
@skip:
    PLA
@done:
    PLY
    PLX
    RTS

host_flush:
    LDA host_error
    BNE @failed
    LDA host_io_count
    BEQ @done
    STA host_req+VFS_REQ_COUNT
    STZ host_req+VFS_REQ_COUNT+1
    LDX #VFS_OP_WRITE
    JSR host_vfs
    BCS @error
    STZ host_io_count
@done:
    CLC
    RTS
@error:
    STA host_error
@failed:
    SEC
    RTS

native_abort_error:
    STA host_error
    STZ con_out
    LDX #VFS_OP_ABORT
    JSR host_vfs
    BCC :+
    ; Preserve the descriptor on refused cleanup; report it explicitly.
    LDA #<native_open_fd
    LDX #>native_open_fd
    JSR ROM_PUTS
    LDA host_req+VFS_REQ_FD
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL
:
    LDA host_error
native_file_error:
    CMP #VFS_ERR_UNSUPPORTED
    BNE @code
    LDA #<host_unsupported
    LDX #>host_unsupported
    JSR ROM_PRINTNL
    JMP _bas_ready
@code:
    PHA
    LDA host_is_sd
    BEQ :+
    LDA #<host_sd_error
    LDX #>host_sd_error
    JSR ROM_PRINTNL
:
    LDA #<native_vfs_error
    LDX #>native_vfs_error
    JSR ROM_PUTS
    PLA
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL
    JMP _bas_ready

.segment "RODATA"
native_vfs_error: .asciiz "?VFS "
native_open_fd: .asciiz "?OPEN FD "
.segment "CODE"


; Data files are independent of LOAD/SAVE and use logical channels 1..3.
; All opens are read-only; GET(channel) returns -1 at EOF, 0..255 otherwise.
bas_file_channel:
    JSR _bas_expr
bas_file_acc_channel:
    LDA bas_acc+1
    jne _bas_range
    LDX bas_acc
    jeq _bas_range
    CPX #4
    jcs _bas_range
    DEX
    RTS

bas_data_request:
    PHX
    LDX #VFS_REQ_SIZE-1
@clear:
    STZ host_req,X
    DEX
    BPL @clear
    PLX
    LDA bas_data_fds,X
    STA host_req+VFS_REQ_FD
    RTS

_bas_file_open:
    JSR bas_file_channel
    LDA bas_data_fds,X
    BNE @busy
    PHX
    JSR _bas_comma
    JSR native_parse_path
    LDX #0
@path:
    LDA bas_name,X
    STA host_path,X
    INX
    CMP #0
    BNE @path
    JSR native_sd_flag
    LDA #VFS_OPEN_READ
    JSR native_open
    jcs native_file_error
    PLX
    LDA host_req+VFS_REQ_FD
    STA bas_data_fds,X
    CLC
    RTS
@busy:
    LDA #VFS_ERR_BUSY
    JMP bas_data_error

bas_data_error:
    STZ host_is_sd
    JMP native_file_error

bas_data_open_channel:
    JSR bas_data_request
    BNE :+
    LDA #VFS_ERR_BADF
    JMP bas_data_error
:
    RTS

_bas_file_close:
    JSR bas_file_channel
    PHX
    JSR _bas_stmt_end
    jne _bas_syntax
    PLX
bas_close_channel:
    JSR bas_data_open_channel
    PHX
    LDX #VFS_OP_CLOSE
    JSR host_vfs
    PLX
    jcs bas_data_error
    STZ bas_data_fds,X
    CLC
    RTS

bas_close_all:
    LDX #2
@next:
    LDA bas_data_fds,X
    BEQ :+
    JSR bas_close_channel
:
    DEX
    BPL @next
    RTS

_bas_fn_file_get:
    JSR _bas_paren
    JSR bas_file_acc_channel
    JSR bas_data_open_channel
    LDA #>HOST_IO
    STA host_req+VFS_REQ_BUFFER+1
    LDA #1
    STA host_req+VFS_REQ_COUNT
    LDX #VFS_OP_READ
    JSR host_vfs
    jcs bas_data_error
    LDA host_req+VFS_REQ_DONE
    BEQ @eof
    LDA HOST_IO
    STA bas_acc
    STZ bas_acc+1
    RTS
@eof:
    LDA #$FF
    STA bas_acc
    STA bas_acc+1
    RTS

; SEEK ch,offset: full unsigned decimal literal, or SEEK ch,(lo),(hi)
; using two unsigned 16-bit expressions (high word optional).
_bas_file_seek:
    JSR bas_file_channel
    PHX
    JSR _bas_comma
    CMP #'('
    BEQ @words
    PLX
    JSR bas_data_open_channel
    LDA (bas_ip)
    JSR _bas_is_digit
    jcs _bas_syntax
@digit:
    STA bas_seek_digit
    ; 10*n = 2*n + 8*n, check every carry to reject uint32 overflow.
    LDX #3
@copy:
    LDA host_req+VFS_REQ_OFFSET,X
    STA bas_seek_tmp,X
    DEX
    BPL @copy
    JSR @double
    LDX #3
@shift:
    ASL bas_seek_tmp
    ROL bas_seek_tmp+1
    ROL bas_seek_tmp+2
    ROL bas_seek_tmp+3
    jcs _bas_range
    DEX
    BNE @shift
    CLC
    LDX #0
    LDY #4
@add:
    LDA host_req+VFS_REQ_OFFSET,X
    ADC bas_seek_tmp,X
    STA host_req+VFS_REQ_OFFSET,X
    INX
    DEY
    BNE @add
    jcs _bas_range
    CLC
    LDA host_req+VFS_REQ_OFFSET
    ADC bas_seek_digit
    STA host_req+VFS_REQ_OFFSET
    LDX #1
    LDY #3
@carry:
    LDA host_req+VFS_REQ_OFFSET,X
    ADC #0
    STA host_req+VFS_REQ_OFFSET,X
    INX
    DEY
    BNE @carry
    jcs _bas_range
    JSR _bas_skip_ip
    LDA (bas_ip)
    JSR _bas_is_digit
    BCC @digit
    BRA @finish
@words:
    JSR _bas_paren
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_skip_spaces
    CMP #','
    BNE @zero
    JSR _bas_comma
    JSR _bas_paren
    BRA @word_done
@zero:
    STZ bas_acc
    STZ bas_acc+1
@word_done:
    PLA
    TAY
    PLA
    PLX
    PHA
    PHY
    JSR bas_data_open_channel
    PLY
    PLA
    STA host_req+VFS_REQ_OFFSET
    STY host_req+VFS_REQ_OFFSET+1
    LDA bas_acc
    STA host_req+VFS_REQ_OFFSET+2
    LDA bas_acc+1
    STA host_req+VFS_REQ_OFFSET+3
@finish:
    JSR _bas_stmt_end
    jne _bas_syntax
    LDX #VFS_OP_SEEK
    JSR host_vfs
    jcs bas_data_error
    CLC
    RTS
@double:
    ASL host_req+VFS_REQ_OFFSET
    ROL host_req+VFS_REQ_OFFSET+1
    ROL host_req+VFS_REQ_OFFSET+2
    ROL host_req+VFS_REQ_OFFSET+3
    jcs _bas_range
    RTS
