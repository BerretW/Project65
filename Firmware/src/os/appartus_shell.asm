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
.importzp   parse_idx, rd_src, rd_size_lo, rd_size_hi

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

    ; One entry = exact NUL-terminated token followed by a handler address.
    ; X indexes the whole table, Y indexes the current input token.
    LDX #0
.if P65_ENABLE_EXRAM
    CMP #'X'
    BNE @next
    LDA cmd_overflow
    jne @error
    LDX #(@xcommands-@commands)
.endif
@next:
    LDY #0
@compare:
    LDA @commands,X
    CMP cmd_token,Y
    BNE @skip
    CMP #0
    BEQ @match
    INX
    INY
    BRA @compare
@match:
    JMP (@commands+1,X)     ; X points to the matched NUL
@skip:
    LDA @commands,X
    BEQ @advance
    INX
    BRA @skip
@advance:
    INX
    INX
    INX
    CPX #(@commands_end-@commands)
    BNE @next
.if P65_ENABLE_EXRAM
    LDA cmd_token
    CMP #'X'
    jeq @error
.endif
    LDA #<str_unknown
    LDX #>str_unknown
    JSR _acia_puts
    LDA #<cmd_token
    LDX #>cmd_token
    JMP _shell_reply

.macro shell_entry token, handler
    .byte token, 0
    .word handler
.endmacro
@commands:
    shell_entry "HELP", _cmd_help
    shell_entry "?", _cmd_help
    shell_entry "VER", _cmd_ver
    shell_entry "DIR", _cmd_dir
    shell_entry "FREE", _cmd_free
.if P65_ENABLE_PACK
    shell_entry "PACK", _cmd_pack
.endif
    shell_entry "DUMP", _cmd_dump
    shell_entry "SDDIR", _cmd_sddir
    shell_entry "SDRUN", _cmd_sdrun
    shell_entry "SDLOAD", _cmd_sdload
    shell_entry "SDSAVE", _cmd_sdsave
    shell_entry "FORMAT", _cmd_format
    shell_entry "LOAD", _cmd_load
    shell_entry "SAVE", _cmd_save
    shell_entry "DEL", _cmd_del
    shell_entry "RUN", _cmd_run
    shell_entry "GO", _cmd_go
    shell_entry "BASIC", _cmd_basic
    shell_entry "RESET", _cmd_reset
.if P65_ENABLE_EXRAM
@xcommands:
    shell_entry "XLOAD", @load
    shell_entry "XBANK", @bank
    shell_entry "XRUN", @run
    shell_entry "XINFO", @info
    shell_entry "XTEST", @test
.endif
@commands_end:
.assert @commands_end-@commands < 256, error, "Shell command table exceeds X index"

.if P65_ENABLE_EXRAM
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
    ; Keep X at the first path character for optional slash insertion.
    LDY #0
@check_serial:
    LDA (os_ptr),Y
    CMP @serial_name,Y
    BNE @file
    CMP #0
    BEQ @serial
    INY
    BRA @check_serial
@serial_name:
    .byte "SERIAL",0
@file:
    LDY #0
    LDA (os_ptr)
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
    JMP _shell_reply
@info:
    JSR _ex_probe
    LDA _ex_bank
    JSR _print_byte
    LDA #'/'
    JSR _acia_putc
    LDA _ex_count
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

_shell_bad_args:
    LDA #<str_bad_args
    LDX #>str_bad_args
; Tail entry for handlers returning a NUL-terminated message in A/X.
_shell_reply:
    JSR _acia_print_nl
    JMP _shell_loop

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
    JMP _shell_reply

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
    JMP _shell_reply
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
    JMP _shell_reply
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
    JMP _shell_reply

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
    JMP _shell_reply
_cmd_cancelled:
    LDA #<str_cancelled
    LDX #>str_cancelled
    JMP _shell_reply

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
    JMP _shell_reply
@esc:
    LDA #<str_cancelled
    LDX #>str_cancelled
    JMP _shell_reply
@ok:
    LDA #<str_load_ok
    LDX #>str_load_ok
    JMP _shell_reply

_cmd_save:
    ; SAVE <name> <addr> <size> [DATA]
    ; Token: name (up to 8 chars)
    JSR _tok_next
    LDA cmd_token
    BEQ @bad_args
    ; Copy name to os_name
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
    LDX #0
@check_data:
    LDA cmd_token,X
    CMP @data_name,X
    BNE @save_runnable
    INX
    CMP #0
    BNE @check_data
    BRA @set_flags
@data_name:
    .byte "DATA",0
@save_runnable:
    LDA #RDF_RUN
@set_flags:
    STA rd_tmp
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
    JMP _shell_reply
@bad_args:
    JMP _shell_bad_args
@save_err:
    LDA #<str_save_err
    LDX #>str_save_err
    JMP _shell_reply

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
    JMP _shell_reply
@notfound:
    LDA #<str_notfound
    LDX #>str_notfound
    JMP _shell_reply
@bad:
    JMP _shell_bad_args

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
    JMP _shell_reply
@call:
    JMP (os_ptr)
@bad:
    JMP _shell_bad_args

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
    JMP _shell_reply
@notfound:
    LDA #<str_notfound
    LDX #>str_notfound
    JMP _shell_reply
@run_err:
    LDA #<str_run_err
    LDX #>str_run_err
    JMP _shell_reply
@bad:
    JMP _shell_bad_args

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
    .byte "AppartusOS v2.0",0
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
    .byte "XINFO (hex): bank/count name banks size[4] entry[3] ABI HW",13,10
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
