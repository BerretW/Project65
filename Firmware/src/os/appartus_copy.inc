; Foreground COPY client of OS_VFS. No native device-specific branches.
; Two paths in the shell's 63-character line; quotes permit spaces.
; External shell permits explicit /Y (TRUNCATE); legacy COPY is create-only.
; Do not publish a transactional destination
; until EOF and successful CLOSE of the source.
;
; Local offsets mirror kernel_api.inc (which clashes with io.inc65 here).
CP_FD       = 0
CP_FLAGS    = 1
CP_PATH     = 2
CP_BUFFER   = 4
CP_COUNT    = 6
CP_DONE     = 8
CP_REQ_SIZE = 16
CP_OPEN     = 0
CP_CLOSE    = 1
CP_READ     = 2
CP_WRITE    = 3
CP_ABORT    = 12
CP_CHUNK    = 128

.segment "BSS"
copy_req:   .res CP_REQ_SIZE
copy_src:   .res 1
copy_dst:   .res 1
copy_path:  .res 2
copy_start: .res 1
copy_quote: .res 1
copy_buf:   .res CP_CHUNK
.ifdef SHELL_FILE_REPLACE
copy_flags: .res 1
.endif

.segment "CODE"
_cmd_copy:
    LDX #CP_REQ_SIZE-1
@clear:
    STZ copy_req,X
    DEX
    BPL @clear
    STZ copy_src
    STZ copy_dst
    .ifdef SHELL_FILE_REPLACE
    JSR path_arg
    .else
    JSR copy_arg
    .endif
    jcs _shell_bad_args
    STA copy_req+CP_PATH
    STY copy_req+CP_PATH+1
    .ifdef SHELL_FILE_REPLACE
    JSR path_arg
    .else
    JSR copy_arg
    .endif
    jcs _shell_bad_args
    STA copy_path
    STY copy_path+1
    .ifdef SHELL_FILE_REPLACE
    JSR shell_write_mode
    jcs _shell_bad_args
    .else
    JSR _tok_next
    jne _shell_bad_args
    .endif
    LDA #1                 ; READ
    STA copy_req+CP_FLAGS
    LDX #CP_OPEN
    JSR copy_call
    jcs copy_fail
    LDA copy_req+CP_FD
    STA copy_src
    LDA copy_path
    STA copy_req+CP_PATH
    LDA copy_path+1
    STA copy_req+CP_PATH+1
    .ifdef SHELL_FILE_REPLACE
    LDA copy_flags
    .else
    LDA #6                 ; WRITE | CREATE, never TRUNCATE
    .endif
    STA copy_req+CP_FLAGS
    LDX #CP_OPEN
    JSR copy_call
    jcs copy_fail
    LDA copy_req+CP_FD
    STA copy_dst
    LDA #<copy_buf
    STA copy_req+CP_BUFFER
    LDA #>copy_buf
    STA copy_req+CP_BUFFER+1
@read:
    LDA copy_src
    STA copy_req+CP_FD
    LDA #CP_CHUNK
    STA copy_req+CP_COUNT
    STZ copy_req+CP_COUNT+1
    LDX #CP_READ
    JSR copy_call
    BCS copy_fail
    LDA copy_req+CP_DONE+1
    BNE @short
    LDA copy_req+CP_DONE
    BEQ @eof               ; short nonzero reads are not EOF
    CMP #CP_CHUNK+1
    BCS @short
    STA copy_req+CP_COUNT
    LDA copy_dst
    STA copy_req+CP_FD
    LDX #CP_WRITE
    JSR copy_call
    BCS copy_fail
    LDA copy_req+CP_DONE+1
    BNE @short
    LDA copy_req+CP_DONE
    CMP copy_req+CP_COUNT
    BNE @short
    BRA @read
@short:
    LDA #9                 ; defensive: incomplete successful write
    BRA copy_fail
@eof:
    LDA copy_src
    STA copy_req+CP_FD
    LDX #CP_CLOSE
    JSR copy_call
    BCS copy_fail
    STZ copy_src
    LDA copy_dst
    STA copy_req+CP_FD
    LDX #CP_CLOSE
    JSR copy_call
    BCS copy_fail
    STZ copy_dst
    LDA #<copy_ok
    LDX #>copy_ok
    JSR _acia_print_nl
    JMP _shell_loop

copy_fail:
    .ifdef SHELL_FILE_REPLACE
    STZ auto_active
    .endif
    PHA
    LDA copy_dst
    JSR copy_abort
    BCS :+
    STZ copy_dst
:
    LDA copy_src
    JSR copy_abort
    BCS :+
    STZ copy_src
:
    LDA #<str_xload_vfs
    LDX #>str_xload_vfs
    JSR _acia_puts
    PLA
    JSR _print_byte
    LDA copy_src
    JSR copy_open_fd
    LDA copy_dst
    JSR copy_open_fd
    JSR _acia_put_newline
    JMP _shell_loop

copy_abort:
    CMP #0
    BEQ @none
    STA copy_req+CP_FD
    LDX #CP_ABORT
    BRA copy_call
@none:
    CLC
    RTS

copy_open_fd:
    BEQ @done
    PHA
    LDA #<str_xload_fd
    LDX #>str_xload_fd
    JSR _acia_puts
    PLA
    JMP _print_byte
@done:
    RTS

copy_call:
    LDA #<copy_req
    LDY #>copy_req
    JMP _vfs

; Return A/Y = pointer to nonempty NUL-terminated argument within cmd_buf.
; Consume exactly one argument, respecting optional paired quotes. Reject
; missing quote, embedded quote in an unquoted token and glued suffix.
copy_arg:
    LDX parse_idx
@skip:
    LDA cmd_buf,X
    BEQ @bad
    CMP #' '
    BNE @begin
    INX
    BRA @skip
@begin:
    STZ copy_quote
    CMP #'"'
    BNE @start
    INC copy_quote
    INX
@start:
    STX copy_start
@scan:
    LDA cmd_buf,X
    BEQ @eol
    CMP #'"'
    BEQ @quoted
    CMP #' '
    BNE @next
    LDA copy_quote
    BEQ @space
@next:
    INX
    BRA @scan
@quoted:
    LDA copy_quote
    BEQ @bad
    CPX copy_start
    BEQ @bad
    STZ cmd_buf,X
    INX
    LDA cmd_buf,X
    BEQ @finish
    CMP #' '
    BNE @bad
    BRA @finish
@space:
    STZ cmd_buf,X
    INX
    BRA @finish
@eol:
    LDA copy_quote
    BNE @bad
    CPX copy_start
    BEQ @bad
@finish:
    STX parse_idx
    CLC
    LDA #<cmd_buf
    ADC copy_start
    LDY #>cmd_buf
    BCC :+
    INY
:
    CLC
    RTS
@bad:
    SEC
    RTS

; DIR path shares the foreground COPY request/buffer, no overlapping calls.
shell_vfs_dir:
    LDX #CP_REQ_SIZE-1
:
    STZ copy_req,X
    DEX
    BPL :-
    STZ copy_src
    STZ copy_dst
    .ifdef SHELL_FILE_REPLACE
    JSR dir_path_arg
    .else
    JSR copy_arg
    .endif
    jcs _shell_bad_args
    STA copy_req+CP_PATH
    STY copy_req+CP_PATH+1
    JSR _tok_next
    jne _shell_bad_args
    LDX #5
    JSR copy_call
    jcs copy_fail
    LDA copy_req+CP_FD
    STA copy_src
    LDA #<copy_buf
    STA copy_req+CP_BUFFER
    LDA #>copy_buf
    STA copy_req+CP_BUFFER+1
    LDA #102
    STA copy_req+CP_COUNT
@next:
    LDX #6
    JSR copy_call
    jcs copy_fail
    LDA copy_req+CP_DONE
    BEQ @end
    CMP #102
    BNE @bad
    LDA copy_buf+1
    BEQ @bad
    CMP #96
    BCS @bad
    LDA copy_buf
    AND #1
    BEQ @file
    LDA #'D'
    BRA @type
@file:
    LDA #'F'
@type:
    JSR _con_putc_space
    LDX #0
@name:
    LDA copy_buf+6,X
    CMP #32
    BCC @unknown
    CMP #127
    BCC @print
@unknown:
    LDA #'?'
@print:
    JSR _acia_putc
    INX
    CPX copy_buf+1
    BNE @name
    JSR _con_space
    LDA #'$'
    JSR _acia_putc
    LDX #5
@size:
    LDA copy_buf,X
    PHX
    JSR _print_byte
    PLX
    DEX
    CPX #1
    BNE @size
    JSR _acia_put_newline
    BRA @next
@end:
    LDX #CP_CLOSE
    JSR copy_call
    jcs copy_fail
    STZ copy_src
    JMP _shell_loop
@bad:
    LDA #9
    JMP copy_fail

.segment "RODATA"
copy_ok: .asciiz "Copied."
