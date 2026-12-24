; appartus_shell.asm - AppartusOS interactive shell + kernel main
;
; Entry point: _os_main (called from main_appartus.c after HW init)
;
; Supported commands (case-insensitive input):
;   HELP / ?         - show command list
;   VER              - OS version
;   DIR              - list RAMDisk files
;   FREE             - show RAMDisk free space
;   PACK             - compact RAMDisk files
;   DUMP <start> <end> - display RAM or ROM in hex and ASCII
;   FORMAT           - re-initialise RAMDisk (clears all files)
;   LOAD             - receive Intel HEX via ACIA to RAM
;   SAVE <n> <a> <s> [DATA] - save RAM to RAMDisk, optionally marked as data
;   DEL  <name>      - delete file from RAMDisk
;   RUN  <name>      - run file from RAMDisk (program may RTS back)
;   GO <hex>         - call a program in working RAM without a disk copy
;   RESET            - soft reset (jump to $FF00)
;
; Command-line syntax notes:
;   <name>  up to 8 alphanumeric chars, no spaces
;   <a>     4-digit hex address in internal RAM, e.g. 4000
;   <s>     4-digit hex size, e.g. 0100
;
; Example session:
;   > LOAD
;   (send intel hex file over serial)
;   > SAVE HELLO 4000 0100
;   > DIR
;   > RUN HELLO

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on
.macpack    longbranch

.include "../io.inc65"
.include "appartus_features.inc"

.importzp   os_arg0, os_arg1, os_ptr
.importzp   rd_ptr, rd_idx, rd_tmp
.importzp   parse_idx, rd_src, rd_dst, rd_size_lo, rd_size_hi

; cc65 ZP imports (used by acia/utils)
.importzp   tmp1, ptr1

.export _os_main
.export _IRQ_Event, _NMI_Event
.import _basic_main, _basic_sd_run, _basic_sd_load, _basic_sd_save, _basic_sd_repl, _tick_irq, _sd_list
.if P65_ENABLE_PACK
.import _rd_pack, _fio_files_open
.endif

; ---------------------------------------------------------------------------
; BSS – OS buffers (in RAM, zeroed at startup by crt0)
; ---------------------------------------------------------------------------

.segment "BSS"

cmd_buf:    .res 64         ; raw input line
cmd_token:  .res 9          ; current parsed token (8 chars + NUL)
os_name:    .res 9          ; filename parsed from command line
dump_end:   .res 2
dump_bytes: .res 16
dump_count: .res 1
dump_done:  .res 1
cmd_overflow: .res 1
sd_action: .res 1

; ---------------------------------------------------------------------------
; CODE
; ---------------------------------------------------------------------------

.segment "CODE"

; ---------------------------------------------------------------------------
; VIA T1 is the only IRQ source enabled by the OS at boot.
; ---------------------------------------------------------------------------

_IRQ_Event:
    JMP _tick_irq
_NMI_Event:
    RTS

; ---------------------------------------------------------------------------
; _os_main - OS entry point (never returns)
; ---------------------------------------------------------------------------

_os_main:
    ; Check RAMDisk – format if no valid signature found
    JSR _rd_check
    BCC @rd_ok
    LDA #<str_rd_fmt
    LDX #>str_rd_fmt
    JSR _acia_print_nl
    JSR _rd_init
@rd_ok:
.if P65_ENABLE_EXRAM
    JSR _p65_reset
.endif
    ; Banner
    LDA #<str_banner
    LDX #>str_banner
    JSR _acia_print_nl
    LDA #<str_sub
    LDX #>str_sub
    JSR _acia_print_nl
    JSR _acia_put_newline

; ---------------------------------------------------------------------------
; Main shell loop
; ---------------------------------------------------------------------------

_shell_loop:
    ; Print prompt
    LDA #<str_prompt
    LDX #>str_prompt
    JSR _acia_puts

    ; Read input line into cmd_buf
    JSR _getline

    ; Skip empty lines
    LDA cmd_buf
    BEQ _shell_loop

    ; Initialise parse index
    STZ parse_idx

    ; Get first token (command name) into cmd_token
    JSR _tok_next
    LDA cmd_token
    BEQ _shell_loop         ; blank line after trim

    ; --- Dispatch table (compare and branch) ---

    LDA #<cmd_token
    LDX #>cmd_token
    STA os_ptr
    STX os_ptr+1

    ; HELP / ?
    JSR _str_cmp_P
    .byte "HELP",0
    BNE @no_help
    JMP _cmd_help
@no_help:
    JSR _str_cmp_P
    .byte "?",0
    BNE @no_help2
    JMP _cmd_help
@no_help2:

    ; VER
    JSR _str_cmp_P
    .byte "VER",0
    BNE @no_ver
    JMP _cmd_ver
@no_ver:

    ; DIR
    JSR _str_cmp_P
    .byte "DIR",0
    BNE @no_dir
    JMP _cmd_dir
@no_dir:

    ; FREE
    JSR _str_cmp_P
    .byte "FREE",0
    BNE @no_free
    JMP _cmd_free
@no_free:
.if P65_ENABLE_PACK
    JSR _str_cmp_P
    .byte "PACK",0
    BNE @no_pack
    JMP _cmd_pack
@no_pack:
.endif
    JSR _str_cmp_P
    .byte "DUMP",0
    BNE @no_dump
    JMP _cmd_dump
@no_dump:
    JSR _str_cmp_P
    .byte "SDDIR",0
    BNE @no_sddir
    JMP _cmd_sddir
@no_sddir:
    JSR _str_cmp_P
    .byte "SDRUN",0
    BNE @no_sdrun
    JMP _cmd_sdrun
@no_sdrun:
    JSR _str_cmp_P
    .byte "SDLOAD",0
    BNE @no_sdload
    JMP _cmd_sdload
@no_sdload:
    JSR _str_cmp_P
    .byte "SDSAVE",0
    BNE @no_sdsave
    JMP _cmd_sdsave
@no_sdsave:
    ; FORMAT
    JSR _str_cmp_P
    .byte "FORMAT",0
    BNE @no_fmt
    JMP _cmd_format
@no_fmt:

    ; LOAD
    JSR _str_cmp_P
    .byte "LOAD",0
    BNE @no_load
    JMP _cmd_load
@no_load:

    ; SAVE
    JSR _str_cmp_P
    .byte "SAVE",0
    BNE @no_save
    JMP _cmd_save
@no_save:

    ; DEL
    JSR _str_cmp_P
    .byte "DEL",0
    BNE @no_del
    JMP _cmd_del
@no_del:

    ; RUN
    JSR _str_cmp_P
    .byte "RUN",0
    BNE @no_run
    JMP _cmd_run
@no_run:
    JSR _str_cmp_P
    .byte "GO",0
    BNE @no_go
    JMP _cmd_go
@no_go:

    ; BASIC
    JSR _str_cmp_P
    .byte "BASIC",0
    BNE @no_basic
    JMP _cmd_basic
@no_basic:

    ; RESET
    JSR _str_cmp_P
    .byte "RESET",0
    BNE @no_reset
    JMP _cmd_reset
@no_reset:

.if P65_ENABLE_EXRAM
    LDA cmd_token
    CMP #'X'
    BNE :+
    JMP _cmd_x
:
.endif
    ; Unknown command
    LDA #<str_unknown
    LDX #>str_unknown
    JSR _acia_puts
    LDA #<cmd_token
    LDX #>cmd_token
    JSR _acia_print_nl
    JMP _shell_loop

; ---------------------------------------------------------------------------
; Command handlers
; ---------------------------------------------------------------------------

.if P65_ENABLE_EXRAM
_cmd_x:
    LDA cmd_overflow
    jne @error
    JSR _str_cmp_P
    .byte "XLOAD",0
    jeq @load
    JSR _str_cmp_P
    .byte "XBANK",0
    BEQ @bank
    JSR _str_cmp_P
    .byte "XRUN",0
    jeq @run
    JSR _str_cmp_P
    .byte "XINFO",0
    jeq @info
    JSR _str_cmp_P
    .byte "XTEST",0
    jeq @test
    JMP @error
@bank:
    JSR _tok_next
    LDY #0
    LDA cmd_token
    jeq @error
    LDA #0
@digit:
    STA os_arg0
    LDA cmd_token,Y
    BEQ @bank_end
    CPY #2
    jcs @error
    SEC
    SBC #'0'
    CMP #10
    jcs @error
    STA os_arg1
    LDA os_arg0
    CMP #4
    jcs @error
    ASL A
    STA os_arg0
    ASL A
    ASL A
    ADC os_arg0
    ADC os_arg1
    INY
    BRA @digit
@bank_end:
    JSR _tok_next
    LDA cmd_token
    jne @error
    LDA os_arg0
    JSR _ex_select
    JMP @result
@load:
    LDX parse_idx
@space:
    LDA cmd_buf,X
    CMP #' '
    BNE @path
    INX
    BRA @space
@path:
    CMP #0
    jeq @error
    TXA
    CLC
    ADC #<cmd_buf
    STA os_ptr
    LDA #>cmd_buf
    ADC #0
    STA os_ptr+1
    JSR _str_cmp_P
    .byte "SERIAL",0
    BEQ @serial
    LDX parse_idx
:
    LDA cmd_buf,X
    INX
    CMP #' '
    BEQ :-
    DEX
    LDY #0
    LDA (os_ptr)
    jeq @error
    CMP #'/'
    BEQ @length
    DEX
    LDA #'/'
    STA cmd_buf,X
    LDA os_ptr
    BNE :+
    DEC os_ptr+1
:
    DEC os_ptr
@length:
    LDA (os_ptr),Y
    BEQ @sd
    CMP #' '
    BEQ @error
    INY
    BRA @length
@sd:
    TYA
    TAX
    JSR _p65_sd
    BRA @result
@serial:
    JSR _p65_serial
    BRA @result
@run:
    JSR _p65_run
    BRA @result
@test:
    LDA #<str_xtest
    LDX #>str_xtest
    JSR _acia_print_nl
@answer:
    JSR _acia_getc
    CMP #$0D
    BEQ @answer
    CMP #$0A
    BEQ @answer
    AND #$DF
    CMP #'Y'
    BEQ @confirm
    CMP #'N'
    BNE @test
    JMP _cmd_cancelled
@confirm:
    STZ p65_valid
    JSR _ex_test
@result:
    BCS @error
    LDA #<str_xok
    LDX #>str_xok
    BRA @message
@error:
    LDA #<str_xerror
    LDX #>str_xerror
@message:
    JSR _acia_print_nl
    JMP _shell_loop
@info:
    LDA _ex_bank
    JSR _print_byte
    LDA p65_valid
    BNE @loaded
    LDA #<str_xnone
    LDX #>str_xnone
    BRA @message
@loaded:
    LDA #' '
    JSR _acia_putc
    LDA #<(p65_header+24)
    LDX #>(p65_header+24)
    JSR _acia_puts
    LDX #7
@fields:
    LDA #' '
    JSR _acia_putc
    LDA p65_header,X
    JSR _print_byte
    INX
    CPX #16
    BNE @fields
    LDA #' '
    JSR _acia_putc
    LDA p65_header+20
    JSR _print_byte
    JSR _acia_put_newline
    JMP _shell_loop
.endif

_cmd_sddir:
    STZ sd_action
    BRA _cmd_sd_path
_cmd_sdrun:
    LDA #1
    STA sd_action
    BRA _cmd_sd_path
_cmd_sdload:
    LDA #2
    STA sd_action
    BRA _cmd_sd_path
_cmd_sdsave:
    LDA #3
    STA sd_action
    BRA _cmd_sd_path
_cmd_sd_path:
    LDA cmd_overflow
    BNE @error
    LDX parse_idx
@spaces:
    LDA cmd_buf,X
    CMP #' '
    BNE @path
    INX
    BRA @spaces
@path:
    CMP #0
    BNE @have_path
    LDA sd_action
    BNE @error
    LDA #<str_sd_root
    STA os_ptr
    LDA #>str_sd_root
    STA os_ptr+1
    LDX #1
    BRA @list
@have_path:
    CMP #'/'
    BNE @error
    TXA
    CLC
    ADC #<cmd_buf
    STA os_ptr
    LDA #>cmd_buf
    ADC #0
    STA os_ptr+1
    LDY #0
@length:
    LDA (os_ptr),Y
    BEQ @length_done
    CMP #' '
    BEQ @error
    INY
    BRA @length
@length_done:
    TYA
    TAX
@list:
    LDA sd_action
    CMP #0
    BEQ @directory
    CMP #1
    BEQ @run
    CMP #2
    BEQ @load
    JSR _basic_sd_save
    JMP _shell_loop
@load:
    JSR _basic_sd_load
    BCS @error
    LDA #<str_sd_loaded
    LDX #>str_sd_loaded
    JSR _acia_print_nl
    JMP _basic_sd_repl
@run:
    JSR _basic_sd_run
    BRA @result
@directory:
    JSR _sd_list
@result:
    STZ $C0FE
    BCC @done
@error:
    LDA #<str_sd_error
    LDX #>str_sd_error
    JSR _acia_print_nl
@done:
    JMP _shell_loop

_cmd_help:
    LDA #<str_help
    LDX #>str_help
    JSR _acia_puts
    JMP _shell_loop

_cmd_ver:
    LDA #<str_banner
    LDX #>str_banner
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_dir:
    JSR _rd_list
    JMP _shell_loop

_cmd_free:
    JSR _rd_free
    JMP _shell_loop

.if P65_ENABLE_PACK
_cmd_pack:
    JSR _tok_next
    LDA cmd_token
    BNE @bad_args
    JSR _fio_files_open
    BCS @open
    JSR _rd_pack
    BCS @invalid
    LDA #<str_packed
    LDX #>str_packed
    JSR _acia_print_nl
    JMP _shell_loop
@bad_args:
    LDA #<str_bad_args
    LDX #>str_bad_args
    BRA @error
@open:
    LDA #<str_pack_open
    LDX #>str_pack_open
    BRA @error
@invalid:
    LDA #<str_pack_invalid
    LDX #>str_pack_invalid
@error:
    JSR _acia_print_nl
    JMP _shell_loop
.endif

; DUMP start end, inclusive; only internal RAM and ROM are read.
_cmd_dump:
    JSR _hex_arg
    jcs @bad
    STA rd_src
    STX rd_src+1
    JSR _hex_arg
    jcs @bad
    STA dump_end
    STX dump_end+1
    JSR _tok_next
    LDA cmd_token
    jne @bad
    LDA rd_src+1
    CMP #$80
    BCC @ram
    CMP #$C1
    jcc @bad
    LDA dump_end+1
    CMP #$C1
    jcc @bad
    BRA @order
@ram:
    LDA dump_end+1
    CMP #$80
    jcs @bad
@order:
    LDA dump_end
    CMP rd_src
    LDA dump_end+1
    SBC rd_src+1
    BCC @bad
    STZ dump_done
@row:
    LDA rd_src+1
    JSR _print_byte
    LDA rd_src
    JSR _print_byte
    LDA #':'
    JSR _acia_putc
    STZ dump_count
@byte:
    LDA #' '
    JSR _acia_putc
    LDA (rd_src)
    LDX dump_count
    STA dump_bytes,X
    JSR _print_byte
    INC dump_count
    LDA rd_src
    CMP dump_end
    BNE @advance
    LDA rd_src+1
    CMP dump_end+1
    BNE @advance
    INC dump_done
    BRA @ascii
@advance:
    INC rd_src
    BNE @advanced
    INC rd_src+1
@advanced:
    LDA dump_count
    CMP #16
    BNE @byte
@ascii:
    LDA #' '
    JSR _acia_putc
    LDA #'|'
    JSR _acia_putc
    LDX #0
@ascii_byte:
    LDA dump_bytes,X
    CMP #$20
    BCC @dot
    CMP #$7F
    BCC @print
@dot:
    LDA #'.'
@print:
    JSR _acia_putc
    INX
    CPX dump_count
    BNE @ascii_byte
    LDA #'|'
    JSR _acia_putc
    JSR _acia_put_newline
    LDA dump_done
    BEQ @row
    JMP _shell_loop
@bad:
    LDA #<str_dump_error
    LDX #>str_dump_error
    JSR _acia_print_nl
    JMP _shell_loop

_hex_arg:
    JSR _tok_next
    LDX #0
@check:
    LDA cmd_token,X
    BEQ @end
    CPX #4
    BCS @bad
    INX
    BRA @check
@end:
    CPX #0
    BEQ @bad
    JMP _parse_hex4
@bad:
    SEC
    RTS

_cmd_format:
    LDA #<str_fmt_confirm
    LDX #>str_fmt_confirm
    JSR _acia_puts
    JSR _acia_getc
    JSR _acia_put_newline
    CMP #'Y'
    BEQ @do_fmt
    CMP #'y'
    BNE _cmd_cancelled
@do_fmt:
    JSR _rd_init
    LDA #<str_prog_ret
    LDX #>str_prog_ret
    JSR _acia_print_nl
    JMP _shell_loop
_cmd_cancelled:
    LDA #<str_cancelled
    LDX #>str_cancelled
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_load:
    LDA #<str_load_wait
    LDX #>str_load_wait
    JSR _acia_print_nl
    JSR _ihex_load
    CMP #0
    BEQ @ok
    CMP #$FF
    BEQ @esc
    LDA #<str_load_warn
    LDX #>str_load_warn
    JSR _acia_print_nl
    JMP _shell_loop
@esc:
    LDA #<str_cancelled
    LDX #>str_cancelled
    JSR _acia_print_nl
    JMP _shell_loop
@ok:
    LDA #<str_load_ok
    LDX #>str_load_ok
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_save:
    ; SAVE <name> <addr> <size> [DATA]
    ; Token: name (up to 8 chars)
    JSR _tok_next
    LDA cmd_token
    BEQ @bad_args
    ; Copy name to os_name
    LDA #<cmd_token
    LDX #>cmd_token
    JSR _strcpy_to_osname
    ; Token: address (4 hex digits)
    JSR _tok_next
    LDA cmd_token
    BEQ @bad_args
    JSR _parse_hex4
    BCS @bad_args
    STA os_arg0             ; load addr lo
    STX os_arg1             ; load addr hi
    STA rd_src              ; also source addr (program sits at its load addr)
    STX rd_src+1
    ; Token: size (4 hex digits)
    JSR _tok_next
    LDA cmd_token
    BEQ @bad_args
    JSR _parse_hex4
    BCS @bad_args
    STA rd_size_lo
    STX rd_size_hi
    ; Parsing size reuses os_arg0/1; restore the load address for _rd_save.
    LDA rd_src
    STA os_arg0
    LDA rd_src+1
    STA os_arg1
    ; BASIC uploads are data, not machine-code executables.
    JSR _tok_next
    LDA #<cmd_token
    STA os_ptr
    LDA #>cmd_token
    STA os_ptr+1
    JSR _str_cmp_P
    .byte "DATA",0
    BNE @save_runnable
    STZ rd_tmp
    BRA @save_flags_ready
@save_runnable:
    LDA #RDF_RUN
    STA rd_tmp
@save_flags_ready:
    ; Set up os_ptr → os_name
    LDA #<os_name
    LDX #>os_name
    STA os_ptr
    STX os_ptr+1
    ; Call _rd_save
    JSR _rd_save
    BCS @save_err
    LDA #<str_save_ok
    LDX #>str_save_ok
    JSR _acia_print_nl
    JMP _shell_loop
@bad_args:
    LDA #<str_bad_args
    LDX #>str_bad_args
    JSR _acia_print_nl
    JMP _shell_loop
@save_err:
    LDA #<str_save_err
    LDX #>str_save_err
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_del:
    ; DEL <name>
    JSR _tok_next
    LDA cmd_token
    BEQ @bad
    ; Find file
    LDA #<cmd_token
    LDX #>cmd_token
    STA os_ptr
    STX os_ptr+1
    JSR _rd_find
    BCS @notfound
    JSR _rd_del
    BCS @bad
    LDA #<str_del_ok
    LDX #>str_del_ok
    JSR _acia_print_nl
    JMP _shell_loop
@notfound:
    LDA #<str_notfound
    LDX #>str_notfound
    JSR _acia_print_nl
    JMP _shell_loop
@bad:
    LDA #<str_bad_args
    LDX #>str_bad_args
    JSR _acia_print_nl
    JMP _shell_loop

.import __BSS_RUN__, __BSS_SIZE__
.assert __BSS_RUN__ + __BSS_SIZE__ <= $1800, lderror, "OS overlaps GO program area"
_cmd_go:
    LDA cmd_overflow
    BNE @bad
    JSR _hex_arg
    BCS @bad
    CPX #$18
    BCC @bad
    CPX #$5E
    BCS @bad
    STA os_ptr
    STX os_ptr+1
    JSR _tok_next
    LDA cmd_token
    BNE @bad
    LDA #<str_start
    LDX #>str_start
    JSR _acia_print_nl
    JSR @call
    LDA #<str_prog_ret
    LDX #>str_prog_ret
    JSR _acia_print_nl
    JMP _shell_loop
@call:
    JMP (os_ptr)
@bad:
    LDA #<str_bad_args
    LDX #>str_bad_args
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_run:
    ; RUN <name>
    JSR _tok_next
    LDA cmd_token
    BEQ @bad
    LDA #<cmd_token
    LDX #>cmd_token
    STA os_ptr
    STX os_ptr+1
    JSR _rd_find
    BCS @notfound
    ; rd_idx now has entry index
    JSR _rd_run
    BCS @run_err
    LDA #<str_prog_ret
    LDX #>str_prog_ret
    JSR _acia_print_nl
    JMP _shell_loop
@notfound:
    LDA #<str_notfound
    LDX #>str_notfound
    JSR _acia_print_nl
    JMP _shell_loop
@run_err:
    LDA #<str_run_err
    LDX #>str_run_err
    JSR _acia_print_nl
    JMP _shell_loop
@bad:
    LDA #<str_bad_args
    LDX #>str_bad_args
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_basic:
    JSR _basic_main
    JMP _shell_loop

_cmd_reset:
    JMP _RST

; ---------------------------------------------------------------------------
; _getline - Read one line from ACIA into cmd_buf (max 63 chars)
; Echo characters, handle backspace/DEL.
; Converts lowercase to uppercase.
; Null-terminates result.  Modifies A, X, Y.
; ---------------------------------------------------------------------------

_getline:
    STZ cmd_overflow
    LDY #0
@loop:
    JSR _acia_getc
.if P65_ENABLE_EXRAM
    CMP #$18                ; ignore the trailing CAN after XMODEM cancellation
    BEQ @loop
.endif
    CMP #$0D                ; CR = end of line
    BEQ @done
    CMP #$0A                ; LF = ignore
    BEQ @loop
    CMP #$7F                ; DEL = backspace
    BEQ @backspace
    CMP #$08                ; BS
    BEQ @backspace
    CPY #63                 ; buffer full?
    BEQ @too_long
    ; Convert to uppercase
    CMP #'a'
    BCC @store
    CMP #'z'+1
    BCS @store
    AND #$DF
@store:
    STA cmd_buf,Y
    JSR _acia_putc
    INY
    BRA @loop
@too_long:
    LDA #1
    STA cmd_overflow
    BRA @loop
@backspace:
    CPY #0
    BEQ @loop
    DEY
    LDA #$08
    JSR _acia_putc
    LDA #' '
    JSR _acia_putc
    LDA #$08
    JSR _acia_putc
    BRA @loop
@done:
    LDA #0
    STA cmd_buf,Y           ; null terminate
    JSR _acia_put_newline
    RTS

; ---------------------------------------------------------------------------
; _tok_next - Extract next whitespace-delimited token from cmd_buf
; Uses/advances parse_idx.
; Result placed in cmd_token (up to 8 chars + NUL).
; If no more tokens, cmd_token[0] = 0.
; Modifies A, X, Y.
; ---------------------------------------------------------------------------

_tok_next:
    LDX parse_idx
    ; Skip leading spaces
@skip_sp:
    LDA cmd_buf,X
    BEQ @empty
    CMP #' '
    BNE @copy
    INX
    BRA @skip_sp
@empty:
    STX parse_idx
    STZ cmd_token
    RTS
@copy:
    LDY #0
@copy_loop:
    LDA cmd_buf,X
    BEQ @end_tok
    CMP #' '
    BEQ @end_tok
    CPY #8                  ; token too long → truncate (entry will not match)
    BEQ @skip_rest
    STA cmd_token,Y
    INY
    INX
    BRA @copy_loop
@skip_rest:
    INX
    LDA cmd_buf,X
    BEQ @end_tok
    CMP #' '
    BNE @skip_rest
@end_tok:
    LDA #0
    STA cmd_token,Y         ; null terminate
    STX parse_idx
    RTS

; ---------------------------------------------------------------------------
; _parse_hex4 - Parse 4-character hex string in cmd_token → 16-bit value
; Output: A = lo byte, X = hi byte
; C=0 OK, C=1 parse error (non-hex character found)
; Modifies A, X, Y, tmp1.
; ---------------------------------------------------------------------------

_parse_hex4:
    LDY #0
    LDA #0
    STA tmp1                ; accumulator lo
    STA tmp1+1              ; not used, use os_arg0/1 temporarly
    LDY #0
    LDA #0
    STA os_arg0             ; result lo
    STA os_arg1             ; result hi (temporary)
@loop:
    CPY #4
    BEQ @done
    LDA cmd_token,Y
    BEQ @done               ; early null = ok if we got some digits
    JSR _hex_nib
    BCS @err
    ; shift result left 4 bits and OR in nibble
    ; result = result << 4 | nibble
    ; current result in os_arg1:os_arg0 (big endian for shift)
    ASL os_arg0
    ROL os_arg1
    ASL os_arg0
    ROL os_arg1
    ASL os_arg0
    ROL os_arg1
    ASL os_arg0
    ROL os_arg1
    ORA os_arg0
    STA os_arg0
    INY
    BRA @loop
@done:
    LDA os_arg0
    LDX os_arg1
    CLC
    RTS
@err:
    SEC
    RTS

; ---------------------------------------------------------------------------
; _hex_nib - Convert ASCII hex char in A to value 0-15
; C=0 OK (value in A), C=1 not a hex char
; ---------------------------------------------------------------------------

_hex_nib:
    CMP #'0'
    BCC @bad
    CMP #'9'+1
    BCC @digit
    CMP #'A'
    BCC @bad
    CMP #'F'+1
    BCC @upper
    CMP #'a'
    BCC @bad
    CMP #'f'+1
    BCS @bad
    SEC
    SBC #'a' - 10
    CLC
    RTS
@upper:
    SEC
    SBC #'A' - 10
    CLC
    RTS
@digit:
    SEC
    SBC #'0'
    CLC
    RTS
@bad:
    SEC
    RTS

; ---------------------------------------------------------------------------
; _str_cmp_P - Compare (os_ptr) string with inline literal after JSR
; Call:  JSR _str_cmp_P
;        .byte "STRING",0
; Sets Z=1 if strings equal, Z=0 if not.
; Returns to byte after null terminator of inline string.
; Modifies A, Y; preserves X.
; ---------------------------------------------------------------------------

_str_cmp_P:
    ; Return address on stack points to the inline literal
    PLA
    STA rd_dst              ; lo of return addr (pointing to byte before literal)
    PLA
    STA rd_dst+1            ; hi
    ; rd_dst+1 now points to JSR target-1; actual literal is at rd_dst+1
    INC rd_dst
    BNE @go
    INC rd_dst+1
@go:
    LDY #0
@loop:
    LDA (os_ptr),Y          ; char from token
    STA rd_tmp              ; save
    LDA (rd_dst),Y          ; char from inline literal
    BEQ @lit_end
    CMP rd_tmp
    BNE @no_match
    INY
    BRA @loop
@lit_end:
    ; literal ended; match only if token also ended
    LDA (os_ptr),Y
    BNE @no_match
    ; Point the return address at the literal's terminating NUL.
    TYA
    CLC
    ADC rd_dst
    STA rd_dst
    BCC @push
    INC rd_dst+1
@push:
    LDA rd_dst+1
    PHA
    LDA rd_dst
    PHA
    LDA #0                  ; Z=1 → equal
    RTS                     ; return past the literal

@no_match:
    ; Skip to end of literal
@skip:
    LDA (rd_dst),Y
    BEQ @skip_done
    INY
    BRA @skip
@skip_done:
    ; Point the return address at the literal's terminating NUL.
    TYA
    CLC
    ADC rd_dst
    STA rd_dst
    BCC @skip2
    INC rd_dst+1
@skip2:
    LDA rd_dst+1
    PHA
    LDA rd_dst
    PHA
    LDA #1                  ; Z=0 → not equal
    RTS

; ---------------------------------------------------------------------------
; _strcpy_to_osname - Copy cmd_token to os_name (up to 8 chars + NUL)
; Modifies A, Y.
; ---------------------------------------------------------------------------

_strcpy_to_osname:
    LDY #0
@loop:
    LDA cmd_token,Y
    STA os_name,Y
    BEQ @done
    INY
    CPY #8
    BNE @loop
    LDA #0
    STA os_name,Y
@done:
    RTS

; ---------------------------------------------------------------------------
; Strings (RODATA)
; ---------------------------------------------------------------------------

.segment "RODATA"

.if P65_ENABLE_EXRAM
str_xtest:  .byte "ERASE ALL EXRAM? Y/N",0
str_xok:    .byte "EXRAM OK",0
str_xerror: .byte "?EXRAM/P65 ERROR",0
.endif
; Define RDF_RUN here for the SAVE command handler
RDF_RUN = $02

str_banner:
    .byte "AppartusOS v1.9 ExRAM",0
str_sub:
    .byte "HELP for help.",0
str_prompt:
    .byte "> ",0
str_sd_root:
    .byte "/",0
str_sd_error:
    .byte "?SD ERROR",0
str_rd_fmt:
    .byte "RAMDisk init...",0
str_help:
    .byte "HELP VER DIR SDDIR SDRUN SDLOAD SDSAVE FREE "
.if P65_ENABLE_PACK
    .byte "PACK "
.endif
    .byte "DUMP FORMAT LOAD",13,10
    .byte "SAVE DEL RUN GO <1800-5DFF> BASIC RESET",13,10
    .byte "SDLOAD /path  SDSAVE /path (BASIC source)",13,10
    .byte "SAVE <n> <a> <sz> [DATA]",13,10
.if P65_ENABLE_EXRAM
    .byte "XLOAD file|SERIAL XRUN XBANK 0-31 XTEST XINFO",13,10
    .byte "XINFO (hex): bank name banks size[4] entry[3] ABI HW",13,10
.endif
    .byte 0
str_fmt_confirm:
    .byte "Format? (Y/N): ",0
str_cancelled:
    .byte "Cancel.",0
.if P65_ENABLE_PACK
str_packed:
    .byte "RAMDisk packed.",0
str_pack_open:
    .byte "?CLOSE FILES FIRST",0
str_pack_invalid:
    .byte "?INVALID RAMDISK",0
.endif
str_dump_error:
    .byte "?DUMP RANGE",0
str_load_wait:
    .byte "Send iHEX for internal RAM $0000-$7FFF (ESC=abort)...",0
str_load_ok:
    .byte "iHEX OK.",0
str_load_warn:
    .byte "?iHEX record or address.",0
str_save_ok:
    .byte "Saved.",0
str_save_err:
    .byte "?RAMDisk full or bad args.",0
str_del_ok:
    .byte "Deleted.",0
str_notfound:
    .byte "Not found.",0
str_run_err:
    .byte "?Run error.",0
str_prog_ret:
    .byte "Done.",0
str_start:
    .byte "Starting RAM.",0
str_bad_args:
    .byte "?Args.",0
str_unknown:
    .byte "?Cmd: ",0

.if P65_ENABLE_EXRAM
.segment "ROMTAIL"
str_xnone: .byte " NO P65",0
.endif
