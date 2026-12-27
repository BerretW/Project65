; appartus_basic.asm - P65 BASIC v1.5
;
; Integer BASIC for Project65. Entry: _basic_main (JSR); BYE returns from it.
;
; BASIC contains the language only. Files belong to appartus_ramdisk.asm, the
; SD card to appartus_sd.asm, the screen to picovga.asm, and line input and
; output routing to appartus_console.asm. PEEK and POKE are the only statements
; that reach hardware registers directly. Parts of this module:
;   appartus_basic_expr.inc    expressions, strings, numbers
;   appartus_basic_tables.inc  command tables, keywords, messages
;   appartus_basic_ext.inc     BASIC_EXT modules (EXRAM build)
;
; Program RAM:    $2000-$4EFF  (sorted lines)
; Program format: [lnum_lo][lnum_hi][text_NUL]...[0x00][0x00]  (sentinel)
; Arrays/strings: $5000-$5DFF  (arrays grow up, strings grow down)
;
; Direct commands: NEW LIST RUN LOAD SAVE SDLOAD SDSAVE CLEAR CONT BYE
; Statements:      PRINT INPUT GET WAIT LET DIM IF FOR NEXT WHILE WEND
;                  GOTO GOSUB RETURN END STOP POKE READ DATA REM CLR CLEAR RUN
;                  and keywords of resident BASIC_EXT modules
; Expressions:     + - * / ^ AND OR  = <> < > <= >= PEEK INT RND LEN ASC TICKS()
;                  vars(A-Z,AA-ZZ,A$-Z$) literals
;
; Operator precedence (low→high): OR → AND → compare → +/- → */ → ^ → primary
; Comparisons return 0 (false) or 1 (true), all 16-bit signed arithmetic.
;
; Conventions:
;   bas_ip       next character; bas_lp = start of its line
;   statements   return C=0 to continue at bas_ip, or C=1 to continue with the
;                line at bas_lp
;   errors       _bas_syntax, _bas_range and _bas_error (X = message) are
;                entered with JMP and never return: they print the message and
;                _bas_ready resets the stack, so nothing has to be unwound
;   direct mode  a typed line runs as a one-line program in bas_ibuf, so bas_lp
;                below BAS_START means that no stored program is running

.setcpu     "65C02"
.smart      on
.autoimport off
.case       on
.macpack    longbranch

.include "appartus_features.inc"
.if P65_EXTERNAL_BASIC
; The old callback ABI directly enters the ROM interpreter. Until a bank-safe
; host bridge is installed, reject BASIC_EXT modules rather than accept a
; dangling registration. ABI slots remain callable and return failure.
.export _bas_ext_check, _bas_ext_api
.segment "CODE"
_bas_ext_check:
    LDA #1                      ; P65_ERR_IMAGE
_bas_ext_api:
    SEC
    RTS
.else
.ifndef P65_BASIC_APP
P65_BASIC_APP = 0
.endif
.if P65_ENABLE_EXRAM .or P65_BASIC_APP
.include "../kernel_api.inc"
.endif

.if P65_BASIC_APP
.include "appartus_basic_p65_host.inc"
.else
.include "appartus_basic_host.inc"
.endif

.export     _basic_main, _basic_sd_run, _basic_sd_load, _basic_sd_save
.export     _basic_sd_repl
.if P65_ENABLE_EXRAM
.export     _bas_ext_check, _bas_ext_api
.endif

.if P65_BASIC_APP
; Fixed foreground workspace, with separate staging for validated LOAD.
; Requires a real EXRAM card; the kernel's RAMDisk metadata is above $7EEF.
BAS_START       = $2800
BAS_MAXEND      = $4000
BAS_ARRAY_START = $4100
BAS_ARRAY_END   = $4F00
.else
BAS_START   = $2000     ; program RAM base
BAS_MAXEND  = $4F00     ; program RAM limit
BAS_ARRAY_START = $5000
BAS_ARRAY_END = $5E00
.endif
BAS_MAX_NEST = 8        ; depth of each of FOR, WHILE and GOSUB
BAS_LINE_MAX = 80
BAS_NAME_MAX = 96       ; longest SD path
.assert <BAS_START = 0 .and <BAS_MAXEND = 0, error, "Program area must be page aligned"

; With EXRAM the whole area moves up into the internal RAMDisk: _bas_init
; derives the limits from mem_top, the end of the array area.
.if P65_ENABLE_EXRAM
.define BAS_LIMIT_HI bas_maxend
.assert BAS_ARRAY_START = BAS_MAXEND + $100, error, "Arrays follow the program area"
.else
.define BAS_LIMIT_HI #>BAS_MAXEND
.endif

.zeropage
bas_ip:   .res 2        ; bas_ip and bas_lp are saved together as a position
bas_lp:   .res 2
bas_ep:   .res 2        ; end of program = address of the sentinel
bas_acc:  .res 2        ; expression accumulator
bas_rhs:  .res 2        ; left operand / product high word / remainder
bas_tmp:  .res 2
bas_tmp2: .res 2
bas_ptr:  .res 2        ; address of a numeric variable or array element
bas_str:  .res 2        ; address of the current string value
bas_fsp:  .res 1        ; FOR, GOSUB and WHILE nesting
bas_gsp:  .res 1
bas_wsp:  .res 1

.segment "BSS"

BAS_TABLE_BYTES = 2 * (26 + 26 * 26)
bas_vars:       .res BAS_TABLE_BYTES ; 26 single-letter + 676 two-letter variables
bas_array_ptrs: .res BAS_TABLE_BYTES ; same order as bas_vars
bas_str_lens:   .res 26
bas_str_ptr_lo: .res 26
bas_str_ptr_hi: .res 26
bas_str_start:  .res 2  ; lowest used string byte
bas_array_end:  .res 2  ; first free byte behind the arrays
bas_str_len:    .res 1  ; length of the current string value
bas_str_var:    .res 1
bas_str_old:    .res 1
bas_str_left:   .res 1  ; length of the left string in IF
bas_str_acc:    .res 1  ; one-character value of CHR$ and GET
bas_str_buffer: .res 255
bas_rng:        .res 2
bas_pow_base:   .res 2
bas_pow_exp:    .res 2
bas_digits:     .res 1
bas_wait_start: .res 2
bas_sp:         .res 1  ; stack level of the REPL
bas_want:       .res 1
bas_name_msg:   .res 1
bas_cont_valid: .res 1
bas_last_line:  .res 2
bas_file_end:   .res 2
.if P65_ENABLE_EXRAM
bas_maxend:     .res 1  ; high byte of the program RAM limit
.endif

; Saved positions (bas_ip, bas_lp), addressed by byte offset.
POS_GOSUB = 0
POS_WHILE = 4*BAS_MAX_NEST
POS_FOR   = 8*BAS_MAX_NEST
POS_TEMP  = 12*BAS_MAX_NEST
POS_CONT  = POS_TEMP+4
POS_DATA  = POS_CONT+4  ; bas_ip+1 = 0: look for DATA from this line on
bas_pos:        .res POS_DATA+4

bas_for_ptr_lo: .res BAS_MAX_NEST
bas_for_ptr_hi: .res BAS_MAX_NEST
bas_for_lim_lo: .res BAS_MAX_NEST
bas_for_lim_hi: .res BAS_MAX_NEST
bas_for_stp_lo: .res BAS_MAX_NEST
bas_for_stp_hi: .res BAS_MAX_NEST

bas_name:       .res BAS_NAME_MAX+1
bas_direct:     .res 2  ; unused line number in front of a direct line
bas_ibuf:       .res 256 ; commands use 80 characters, string INPUT 255

.segment "CODE"

; Take a keyword; see _bas_kw.
.macro bas_check_keyword word
    LDA #(word-keywords)
    JSR _bas_kw
.endmacro

; ============================================================
; Entry points for the shell
; ============================================================
_basic_main:
    JSR _bas_init
    LDA #<str_banner
    LDX #>str_banner
    JSR _acia_print_nl
_basic_sd_repl:
    TSX
    STX bas_sp
    JMP _bas_ready

_bas_init:
.if P65_ENABLE_EXRAM
    LDA mem_top
    SEC
    SBC #>(BAS_ARRAY_END-BAS_MAXEND)
    STA bas_maxend
    STZ bas_ext_id              ; a reset may have left a handler
.endif
    LDA #$E1                    ; the random generator must not start at 0
    STA bas_rng
    LDA #$AC
    STA bas_rng+1
    JMP _bas_new

; os_ptr/X = path. Returns after BYE with C=0, or C=1 and an SD error code.
_basic_sd_run:
    JSR _bas_load_sd
    BCS @done
    TSX
    STX bas_sp
    JSR _bas_run
    JMP _bas_line
@done:
    RTS

; os_ptr/X = path. Replaces the program in memory. C=1 and an SD error code on
; failure.
_basic_sd_load:
    JSR _bas_load_sd
    BCS @done
    LDX #(str_sd_loaded-bas_msgs)
    JSR _bas_msg
    CLC
@done:
    RTS

_bas_load_sd:
    LDA #34
    JSR _sd_open
    BCS @done
    JSR _bas_init
@line:
    STZ bas_str_len
@char:
    JSR _sd_getc
    BCS @end
    CMP #13
    BEQ @store
    CMP #10
    BEQ @store
    CMP #' '
    BCC @bad
    CMP #127
    BCS @bad
    JSR _con_upper
    LDX bas_str_len
    CPX #BAS_LINE_MAX
    BCS @bad
    STA bas_ibuf,X
    INC bas_str_len
    BRA @char
@store:
    JSR @put_line
    BCC @line
@bad:
    JMP _sd_cleanup             ; C=1, A = operation failed
@end:
    CMP #0
    SEC
    BNE @done                   ; the driver has already cleaned up
    JSR @put_line
    BCS @bad
    JMP _sd_close
@put_line:
    LDX bas_str_len
    CLC
    BEQ @done                   ; ignore empty lines
    STZ bas_ibuf,X
    LDA bas_ibuf
    JSR _bas_is_digit
    BCS @done
    JMP _bas_store_line
@done:
    RTS

; os_ptr/X = path. Writes the program as text; asks before replacing a file.
; C=1 and an SD error code on failure.
_basic_sd_save:
.if P65_BASIC_APP
    ; Native SD write is exposed only by the experimental kernel.
    LDA OS_SD_WRITE_ABI
    CMP #SD_WRITE_ABI_VERSION
    BNE @unsupported
    LDA OS_SD_CREATE
    CMP #$4C
    BNE @unsupported
.endif
    LDA bas_ep+1                ; BASIC may not have been started yet
    CMP #>BAS_START
    BCC @no_program
    JSR _sd_create
    BCC @write
    CMP #8                      ; file exists
    SEC
    BNE @done
    LDA #<str_sd_overwrite
    LDX #>str_sd_overwrite
    JSR _acia_puts
    LDA #1
    JSR _bas_getline
    LDA bas_ibuf
    CMP #'Y'
    BNE @cancel
    JSR _sd_replace
    BCS @done
@write:
    LDA #$80
    STA con_out
    JSR _bas_list
    STZ con_out
    JSR _sd_finish
    BCS @done
    LDX #(str_sd_saved-bas_msgs)
    BRA @message
@cancel:
.if P65_BASIC_APP
    JSR OS_SD_CANCEL
.else
    JSR _sd_close
.endif
    BCS @done
    LDX #(str_sd_cancelled-bas_msgs)
@message:
    JSR _bas_msg
    CLC
@done:
    RTS
@no_program:
    LDA #2
    SEC
    RTS
.if P65_BASIC_APP
@unsupported:
    LDA #VFS_ERR_UNSUPPORTED
    SEC
    RTS
.endif

; ============================================================
; REPL and program loop
; ============================================================
_bas_range:
    LDX #(str_range-bas_msgs)
    .byte $2C                   ; BIT abs: skip the next two bytes
_bas_syntax:
    LDX #(str_syntax-bas_msgs)
_bas_error:
    STZ con_out
    JSR _bas_msg
_bas_finished:
    LDA bas_lp+1
    CMP #>BAS_START
    BCC _bas_ready
    LDX #(str_ready-bas_msgs)
_bas_reply:                     ; X = message
    JSR _bas_msg
    BRA _bas_ready

_bas_long_line:
    LDX #MSG_LONG
_bas_kernel_reply:              ; X = kernel message
    JSR _msg_print
_bas_ready:
    LDX bas_sp
    TXS
    STZ con_out
.if P65_ENABLE_EXRAM
    JSR _bas_ext_prompt
    BCC @read                   ; a line hook printed its prompt
.elseif P65_BASIC_APP
    JSR _bas_native_prompt
    BCC @read
.endif
    LDX #(str_prompt-bas_msgs)
    JSR _bas_puts
    LDA #BAS_LINE_MAX
@read:
    JSR _bas_getline
    BCS _bas_long_line          ; never store or run a truncated line
.if P65_ENABLE_EXRAM
    JSR _bas_ext_line
.elseif P65_BASIC_APP
    JSR _bas_native_line
.endif
    LDA bas_ibuf
    BEQ _bas_ready
    JSR _bas_is_digit
    BCS @direct
    JSR _bas_store_line
.if P65_ENABLE_EXRAM
    BCS _bas_ready
    INC bas_line_ok
.elseif P65_BASIC_APP
    BCS _bas_ready
    INC native_line_ok
.endif
    BRA _bas_ready

@direct:                        ; Y = length: append a sentinel
    LDA #0
    STA bas_ibuf+1,Y
    STA bas_ibuf+2,Y
    LDA #<bas_direct
    STA bas_lp
    LDA #>bas_direct
    STA bas_lp+1
    JSR _bas_line_to_ip
    LDX #(cmd_direct-commands)
    BRA _bas_first

; Run the line at bas_lp and everything that follows.
_bas_line:
    JSR _bas_at_end
    BEQ _bas_finished
    JSR _bas_line_to_ip
_bas_next_stmt:
    LDX #(cmd_statements-commands)
_bas_first:
    JSR _bas_exec
    BCS _bas_line
    JSR _bas_skip_spaces
    BEQ @line_end
    CMP #':'
    BNE @skip
    JSR _bas_skip_ip
    BRA _bas_next_stmt
@skip:
    JSR _bas_rem                ; ignore anything behind a complete statement
@line_end:                      ; bas_ip is at the terminating NUL
    SEC
    LDA bas_ip
    ADC #0
    STA bas_lp
    LDA bas_ip+1
    ADC #0
    STA bas_lp+1
    BRA _bas_line

; Print BASIC message X on the terminal; _bas_msg also ends the line.
; Clobbers A and X.
_bas_msg:
    JSR _bas_puts
    JMP _acia_put_newline
_bas_puts:
    LDA bas_msgs,X
    BEQ @done
    JSR _acia_putc
    INX
    BRA _bas_puts
@done:
    RTS

; Read a line of up to A characters into bas_ibuf; see _con_getline.
_bas_getline:
    LDX #<bas_ibuf
    STX os_ptr
    LDX #>bas_ibuf
    STX os_ptr+1
    JMP _con_getline

; ============================================================
; Program memory
; ============================================================
_bas_new:
    STZ bas_ep
    LDA #>BAS_START
    STA bas_ep+1
    LDA #0
    STA (bas_ep)
    LDY #1
    STA (bas_ep),Y

; Clear variables, arrays, strings, loops and the DATA position.
_bas_clear_vars:
    STZ bas_fsp
    STZ bas_gsp
    STZ bas_wsp
    STZ bas_cont_valid
.if P65_ENABLE_EXRAM
    STZ bas_hook
.elseif P65_BASIC_APP
    STZ native_hook
    STZ native_line_ok
.endif
    STZ bas_pos+POS_DATA+1      ; no current DATA item
    STZ bas_pos+POS_DATA+2      ; search from BAS_START
    LDA #>BAS_START
    STA bas_pos+POS_DATA+3
    STZ bas_str_start
.if P65_ENABLE_EXRAM
    LDA mem_top
.else
    LDA #>BAS_ARRAY_END
.endif
    STA bas_str_start+1
    STZ bas_array_end
.if P65_ENABLE_EXRAM
    LDA bas_maxend
    INC A
.else
    LDA #>BAS_ARRAY_START
.endif
    STA bas_array_end+1
.assert <BAS_ARRAY_START = 0 .and <BAS_ARRAY_END = 0, error, "Array area must be page aligned"
    LDA #<bas_vars
    STA rd_dst
    LDA #>bas_vars
    STA rd_dst+1
    LDA #<(bas_str_ptr_lo-bas_vars)
    STA rd_size_lo
    LDA #>(bas_str_ptr_lo-bas_vars)
    STA rd_size_hi
    JMP _mem_zero

; Print the program through _con_putc.
_bas_list:
    JSR _bas_start_to_lp
@line:
    JSR _bas_at_end
    BEQ @done
    JSR _bas_line_number_to_acc
    JSR _bas_print_uint
    LDA #' '
    JSR _con_putc
    JSR _bas_line_to_ip
@char:
    LDA (bas_ip)
    BEQ @end
    JSR _con_putc
    JSR _bas_skip_ip
    BRA @char
@end:
    JSR _con_newline
    JSR _bas_next_line
    BRA @line
@done:
    RTS

_bas_line_number_to_acc:
    LDA (bas_lp)
    STA bas_acc
    LDY #1
    LDA (bas_lp),Y
    STA bas_acc+1
    RTS

; Z=1 when bas_lp is at the sentinel. Returns Y=1.
_bas_at_end:
    LDY #1
    LDA (bas_lp)
    ORA (bas_lp),Y
    RTS

; Advance bas_lp to the next line. Clobbers A and Y.
_bas_next_line:
    LDY #2
@scan:
    LDA (bas_lp),Y
    BEQ @end
    INY
    BNE @scan
    INC bas_lp+1
    BRA @scan
@end:
    TYA
    SEC
    ADC bas_lp
    STA bas_lp
    BCC @done
    INC bas_lp+1
@done:
    RTS

_bas_line_to_ip:
    CLC
    LDA bas_lp
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
    RTS

_bas_start_to_lp:
    STZ bas_lp
    LDA #>BAS_START
    STA bas_lp+1
    RTS

; Find line bas_tmp. C=0 found; C=1 bas_lp is where it would be inserted.
_bas_find_line:
    JSR _bas_start_to_lp
@line:
    LDY #1
    LDA (bas_lp),Y              ; the high byte decides most comparisons
    CMP bas_tmp+1
    BCC @lower
    BNE @done                   ; higher: C=1
    LDA (bas_lp)
    CMP bas_tmp
    BCC @lower
    BNE @done
    CLC
@done:
    RTS
@lower:
    ORA (bas_lp)                ; Y=1; A is the high byte or the low byte
    ORA (bas_lp),Y
    SEC
    BEQ @done                   ; sentinel
    JSR _bas_next_line
    BRA @line

; Store, replace or delete the numbered line in bas_ibuf.
; C=1 when it was refused; the reason has been printed.
_bas_store_line:
    LDA #<bas_ibuf
    STA bas_ip
    LDA #>bas_ibuf
    STA bas_ip+1
_bas_store_at_ip:               ; the same for a line at bas_ip
    STZ bas_cont_valid          ; saved positions would no longer be right
    JSR _bas_parse_num
    LDX #(str_syntax-bas_msgs)
    LDA bas_acc
    ORA bas_acc+1
    jeq @refuse                 ; line 0 would look like the sentinel
    JSR _bas_acc_to_tmp
    JSR _bas_skip_spaces
    JSR _bas_find_line
    BCS @insert

    LDA bas_lp                  ; remove the old line: move the rest down
    PHA
    LDA bas_lp+1
    PHA
    JSR _bas_next_line
    LDA bas_lp
    STA rd_src
    LDA bas_lp+1
    STA rd_src+1
    JSR @size_to_end
    PLA
    STA bas_lp+1
    STA rd_dst+1
    PLA
    STA bas_lp
    STA rd_dst
    SEC                         ; Y:X = destination - source
    SBC rd_src
    TAX
    LDA rd_dst+1
    SBC rd_src+1
    TAY
    JSR @move_end

@insert:
    LDY #0
    LDA (bas_ip),Y
    BEQ @done                   ; a number alone only deletes
@length:
    INY
    LDA (bas_ip),Y
    BNE @length
    INY                         ; + NUL + line number
    INY
    INY
    STY bas_str_len
    TYA
    CLC
    ADC bas_ep
    LDA bas_ep+1
    ADC #0
    CMP BAS_LIMIT_HI
    LDX #(str_full-bas_msgs)
    BCS @refuse
    LDA bas_lp                  ; C=0
    STA rd_src
    ADC bas_str_len
    STA rd_dst
    LDA bas_lp+1
    STA rd_src+1
    ADC #0
    STA rd_dst+1
    JSR @size_to_end
    LDX bas_str_len
    LDY #0
    JSR @move_end
    LDA bas_tmp
    STA (bas_lp)
    LDY #1
    LDA bas_tmp+1
    STA (bas_lp),Y
@text:
    INY
    LDA (bas_ip)
    STA (bas_lp),Y
    BEQ @done
    JSR _bas_skip_ip
    BRA @text
@done:
    CLC
    RTS
@refuse:
    JSR _bas_msg
    SEC
    RTS

; rd_size = bytes from rd_src up to and including the sentinel at bas_ep.
@size_to_end:
    SEC
    LDA bas_ep
    SBC rd_src
    TAX
    LDA bas_ep+1
    SBC rd_src+1
    TAY
    INX
    BNE @second
    INY
@second:
    INX
    BNE @size
    INY
@size:
    STX rd_size_lo
    STY rd_size_hi
    RTS
; Move the block and add Y:X to bas_ep.
@move_end:
    CLC
    TXA
    ADC bas_ep
    STA bas_ep
    TYA
    ADC bas_ep+1
    STA bas_ep+1
    JMP _mem_move

; ============================================================
; Scanner
; ============================================================

; Require the given character (after spaces) and move to the next non-space.
; Returns like _bas_skip_spaces.
_bas_lparen:
    LDA #'('
    .byte $2C
_bas_rparen:
    LDA #')'
    .byte $2C
_bas_equals:
    LDA #'='
    .byte $2C
_bas_comma:
    LDA #','
    STA bas_want
    JSR _bas_skip_spaces
    CMP bas_want
    jne _bas_syntax
; Step over the current character, then over spaces.
_bas_next_char:
    INC bas_ip
    BNE _bas_skip_spaces
    INC bas_ip+1
; Skip spaces. A = character at bas_ip, Z=1 at the end of the line.
; Preserves X and Y.
_bas_skip_spaces:
    LDA (bas_ip)
    CMP #' '
    BEQ _bas_next_char
    CMP #0
    RTS

_bas_skip_ip:
    INC bas_ip
    BNE @done
    INC bas_ip+1
@done:
    RTS

; Z=1 at the end of a statement; A = character at bas_ip.
_bas_stmt_end:
    JSR _bas_skip_spaces
    BEQ @done
    CMP #':'
@done:
    RTS

; C=0 and A = value when A is a decimal digit. Preserves X and Y.
_bas_is_digit:
    SEC
    SBC #'0'
    CMP #10
    RTS

; Take one letter: C=0 and A=0..25, or C=1 and bas_ip unchanged.
; Preserves X and Y.
_bas_letter:
    LDA (bas_ip)
    SEC
    SBC #'A'
    CMP #26
    BCS @done
    JMP _bas_skip_ip
@done:
    RTS

; Take keyword A (offset in keywords) at bas_ip, and the spaces behind it.
; C=0 taken; C=1 no match and bas_ip unchanged. A longer word does not match.
; Preserves X; clobbers A and Y.
_bas_kw:
    PHX
    TAX
    LDY #0
@compare:
    LDA keywords,X
    BEQ @word_end
    CMP (bas_ip),Y
    BNE @no
    INX
    INY
    BRA @compare
@word_end:
    JSR _bas_word_end
    PLX
    RTS
@no:
    PLX
    SEC
    RTS

; Y = length of a matched keyword at bas_ip. C=0: taken, with the spaces
; behind it. C=1: it is only the start of a longer word.
_bas_word_end:
    LDA (bas_ip),Y
    CMP #'0'
    BCC @yes
    CMP #'9'+1
    BCC @no
    CMP #'A'
    BCC @yes
    CMP #'Z'+1
    BCC @no
@yes:
    TYA
    CLC
    ADC bas_ip
    STA bas_ip
    BCC @spaces
    INC bas_ip+1
@spaces:
    JSR _bas_skip_spaces
    CLC
    RTS
@no:
    SEC
    RTS

; Search the command table from entry X up to the next zero offset.
; C=0: the keyword was taken and X is its entry. C=1: no match.
_bas_find_command:
    LDY commands,X
    BEQ @none
    LDA keywords,Y
    CMP (bas_ip)
    BNE @next
    TYA
    JSR _bas_kw
    BCC @done
@next:
    INX
    INX
    INX
    BRA _bas_find_command
@none:
    SEC
@done:
    RTS

; Execute the statement at bas_ip; X = first command table entry to try.
_bas_exec:
    JSR _bas_skip_spaces
    CLC
    BEQ @empty
    LDY #1
    LDA (bas_ip),Y
    CMP #'='
    BEQ @assignment
    JSR _bas_find_command
.if P65_ENABLE_EXRAM
    BCS @extension
.else
    BCS @assignment
.endif
    JMP (commands+1,X)
.if P65_ENABLE_EXRAM
@extension:
    JSR _bas_ext_statement
    BCS @assignment
    RTS
.endif
@assignment:
    JMP _bas_let
@empty:
    RTS

; Save bas_ip and bas_lp at offset A of bas_pos. Returns X=4; clobbers A and Y.
_bas_save_temp:
    LDA #POS_TEMP
_bas_save_pos:
    TAY
    LDX #0
@byte:
    LDA bas_ip,X
    STA bas_pos,Y
    INY
    INX
    CPX #4
    BNE @byte
    RTS

; Restore them from offset A. Returns C=0; clobbers A, X and Y.
_bas_load_temp:
    LDA #POS_TEMP
_bas_load_pos:
    TAY
    LDX #0
@byte:
    LDA bas_pos,Y
    STA bas_ip,X
    INY
    INX
    CPX #4
    BNE @byte
    CLC
    RTS
.assert bas_lp = bas_ip+2, error, "bas_ip and bas_lp must be adjacent"

; ============================================================
; Direct commands. They end in _bas_ready instead of returning, because they
; may change the memory that bas_ip and bas_lp point to.
; ============================================================
_bas_cmd_new:
    JSR _bas_new
    BRA _bas_say_ok
_bas_cmd_clear:
    JSR _bas_clear_vars
_bas_say_ok:
    LDX #(str_ok-bas_msgs)
_bas_say:
    JMP _bas_reply

_bas_cmd_list:
    JSR _bas_list
    JMP _bas_ready

_bas_bye:
    LDX bas_sp
    TXS
    CLC
    RTS

_bas_cmd_save:
.if P65_BASIC_APP
    JSR _bas_native_file_name
    BCC @ram
    JMP _bas_native_sd_save
@ram:
.else
    JSR _bas_file_name
.endif
    STZ rd_src
    STZ os_arg0
    LDA #>BAS_START
    STA rd_src+1
    STA os_arg1
    CLC                         ; size = bas_ep + 2 - BAS_START
    LDA bas_ep
    ADC #2
    STA rd_size_lo
    LDA bas_ep+1
    SBC #(>BAS_START)-1
    STA rd_size_hi
    STZ rd_tmp                  ; data, not a machine-code program
    JSR _rd_save
    BCS @reply
    LDX #MSG_SAVED
@reply:
    JMP _bas_kernel_reply

_bas_cmd_load:
.if P65_BASIC_APP
    JSR _bas_native_file_name
    BCC @ram
    JMP _bas_native_sd_load
@ram:
.else
    JSR _bas_file_name
.endif
    JSR _rd_open
    BCS @failed
    JSR _bas_check_program
    LDX #(str_bad_file-bas_msgs)
    BCS _bas_say                ; the program in memory is still intact
    STZ rd_dst
    LDA #>BAS_START
    STA rd_dst+1
.if P65_ENABLE_EXRAM
    JSR _rd_load
.else
    JSR _mem_move
.endif
    SEC                         ; bas_ep = BAS_START + size - 2
    LDA rd_size_lo
    SBC #2
    STA bas_ep
    LDA rd_size_hi
    SBC #0
    CLC
    ADC #>BAS_START
    STA bas_ep+1
    JSR _bas_clear_vars
    LDX #(str_loaded-bas_msgs)
    BRA _bas_say
@failed:
    JMP _bas_kernel_reply

; Check that rd_src/rd_size holds a BASIC program that fits in program RAM.
; C=1 when it does not. Preserves rd_src and rd_size.
_bas_check_program:
    LDA #0
    CMP rd_size_lo
.if P65_ENABLE_EXRAM
    LDA bas_maxend
    SBC rd_size_hi
    BCC @bad
    SBC #>BAS_START             ; C=1
.else
    LDA #>(BAS_MAXEND-BAS_START)
    SBC rd_size_hi
.endif
    BCC @bad
.if P65_ENABLE_EXRAM
    STZ bas_tmp2                ; bas_tmp2 = offset in the file
    STZ bas_tmp2+1
    LDA rd_size_lo              ; C=1: bas_file_end = end + 1
    ADC #0
    STA bas_file_end
    LDA rd_size_hi
    ADC #0
    STA bas_file_end+1
.else
    LDA rd_src                  ; C=1: bas_file_end = end + 1
    STA bas_tmp2
    ADC rd_size_lo
    STA bas_file_end
    LDA rd_src+1
    STA bas_tmp2+1
    ADC rd_size_hi
    STA bas_file_end+1
.endif
    STZ bas_last_line
    STZ bas_last_line+1
@line:
    JSR @byte
    STA bas_tmp
    JSR @byte
    STA bas_tmp+1
    ORA bas_tmp
    BEQ @sentinel
    LDA bas_last_line           ; line numbers must rise
    CMP bas_tmp
    LDA bas_last_line+1
    SBC bas_tmp+1
    BCS @bad
    LDA bas_tmp
    STA bas_last_line
    LDA bas_tmp+1
    STA bas_last_line+1
    JSR @byte                   ; no empty lines
    BEQ @bad
@text:
    JSR @byte
    BNE @text
    BRA @line
@sentinel:                      ; must be the end of the file
    JSR @at_end
    CLC
    BEQ @done
@bad:
    SEC
@done:
    RTS
@past_end:
    PLA                         ; drop the return address of @byte
    PLA
    BRA @bad
; Next file byte; Z=1 when it is NUL.
@byte:
    JSR @at_end
    BEQ @past_end
.if P65_ENABLE_EXRAM
    LDA rd_src
    STA io_buf
    LDA rd_src+1
    STA io_buf+1
    PHX
    PHY
    LDX bas_tmp2
    LDY bas_tmp2+1
    JSR _rd_peek
    PLY
    PLX
.else
    LDA (bas_tmp2)
.endif
    STX bas_tmp2
    STY bas_tmp2+1
    CMP #0
    RTS
; Y:X = bas_tmp2 + 1; Z=1 when bas_tmp2 is the end of the file.
@at_end:
    LDX bas_tmp2
    LDY bas_tmp2+1
    INX
    BNE @same_page
    INY
@same_page:
    CPX bas_file_end
    BNE @compared
    CPY bas_file_end+1
@compared:
    RTS

_bas_cmd_sdload:
    JSR _bas_path
    JSR _basic_sd_load
    BRA _bas_sd_result
_bas_cmd_sdsave:
    JSR _bas_path
    JSR _basic_sd_save
_bas_sd_result:
    BCC @done
    JSR _sd_error
@done:
    JMP _bas_ready

; Take the last argument of a direct command, with or without quotes, as an SD
; path or a RAMDisk file name. Returns os_ptr = bas_name and X = length.
_bas_path:
    LDY #(str_sd_path-bas_msgs)
    LDA #BAS_NAME_MAX
    JSR _bas_parse_name
    LDA bas_name
    CMP #'/'
.if P65_BASIC_APP
    jne _bas_name_error
.else
    BNE _bas_name_error
.endif
    RTS
.if P65_BASIC_APP
_bas_native_sd_load:
    JSR _basic_sd_load
    BRA _bas_sd_result
_bas_native_sd_save:
    JSR _basic_sd_save
    BRA _bas_sd_result

; C=0 RAMDisk (bare NAME or RAM:/NAME), C=1 SD (SD:/path).
; X is the actual backend path length, os_ptr points to the backend path.
_bas_native_file_name:
    LDY #(str_file_name-bas_msgs)
    LDA #BAS_NAME_MAX
    JSR _bas_parse_name
    LDA bas_name
    CMP #'S'
    BNE @ram_prefix
    LDA bas_name+1
    CMP #'D'
    BNE @ram_prefix
    LDA bas_name+2
    CMP #':'
    BNE @ram_prefix
    LDA bas_name+3
    CMP #'/'
    jne _bas_name_error
    CPX #5
    jcc _bas_name_error
    TXA
    SEC
    SBC #3
    TAX
    LDY #3
    JSR @offset
    SEC
    RTS
@ram_prefix:
    LDA bas_name
    CMP #'R'
    BNE @bare
    LDA bas_name+1
    CMP #'A'
    BNE @bare
    LDA bas_name+2
    CMP #'M'
    BNE @bare
    LDA bas_name+3
    CMP #':'
    BNE @bare
    LDA bas_name+4
    CMP #'/'
    jne _bas_name_error
    TXA
    SEC
    SBC #5
    TAX
    LDY #5
    JSR @offset
@bare:
    CPX #1
    jcc _bas_name_error
    CPX #9
    jcs _bas_name_error
    LDY #0
@char:
    LDA (os_ptr),Y
    BEQ @done
    CMP #':'
    jeq _bas_name_error
    CMP #'/'
    jeq _bas_name_error
    CMP #'.'
    jeq _bas_name_error
    INY
    BRA @char
@done:
    CLC
    RTS
@offset:
    TYA
    CLC
    ADC #<bas_name
    STA os_ptr
    LDA #>bas_name
    ADC #0
    STA os_ptr+1
    RTS
.endif

_bas_file_name:
    LDY #(str_file_name-bas_msgs)
    LDA #8
_bas_parse_name:
    STY bas_name_msg
    STA bas_want                ; maximum length
    LDX #0
    JSR _bas_skip_spaces
    CMP #'"'
    BNE @char
    JSR _bas_skip_ip
@char:
    LDA (bas_ip)
    CMP #'!'
    BCC @end
    CMP #'"'
    BEQ @quote
    CMP #$7F
    BCS _bas_name_error
    CPX bas_want
    BCS _bas_name_error
    STA bas_name,X
    INX
    JSR _bas_skip_ip
    BRA @char
@quote:
    JSR _bas_skip_ip
@end:
    JSR _bas_skip_spaces
    BNE _bas_name_error
    TXA
    BEQ _bas_name_error
    STZ bas_name,X
    LDA #<bas_name
    STA os_ptr
    LDA #>bas_name
    STA os_ptr+1
    RTS
_bas_name_error:
    LDX bas_name_msg
    JMP _bas_reply

_bas_cont:
    LDA bas_cont_valid
    BEQ _bas_no_cont
    STZ bas_cont_valid
    LDA #POS_CONT
    JMP _bas_load_pos

; ============================================================
; Program flow
; ============================================================
_bas_stop:
    LDA bas_lp+1
    CMP #>BAS_START
    BCC _bas_no_cont            ; nothing is running
    LDA #POS_CONT
    JSR _bas_save_pos
    STX bas_cont_valid
    LDX #(str_break-bas_msgs)
    JSR _bas_puts
    JSR _bas_line_number_to_acc
    JSR _bas_print_uint
    JSR _acia_put_newline
    JMP _bas_ready
_bas_no_cont:
    LDX #(str_no_cont-bas_msgs)
    JMP _bas_error

_bas_clr:
    JSR _bas_clear_vars
    CLC
    RTS

_bas_run:
    JSR _bas_clear_vars
    JSR _bas_start_to_lp
    SEC
    RTS

_bas_end:
    STZ bas_cont_valid
    LDA bas_ep
    STA bas_lp
    LDA bas_ep+1
    STA bas_lp+1
    SEC
    RTS

_bas_goto:
    JSR _bas_line_number
_bas_jump:
    JSR _bas_find_line
    LDX #(str_undef-bas_msgs)
    BCS _bas_flow_error
    SEC
    RTS

_bas_line_number:               ; → bas_tmp
    JSR _bas_parse_num
    BCC _bas_flow_syntax
    JMP _bas_acc_to_tmp

_bas_gosub:
    JSR _bas_line_number
    LDA bas_gsp
    JSR _bas_check_nesting
    INC bas_gsp
    JSR _bas_save_pos
    BRA _bas_jump

_bas_return:
    LDX #(str_ret_wo-bas_msgs)
    LDA bas_gsp
    BEQ _bas_flow_error
    DEC A
    STA bas_gsp
    ASL
    ASL
    JMP _bas_load_pos

; A = nesting level → A = 4 * level, C=0. Stops when the level is too deep.
_bas_check_nesting:
    LDX #(str_nesting-bas_msgs)
    CMP #BAS_MAX_NEST
    BCS _bas_flow_error
    ASL
    ASL
    RTS

_bas_flow_syntax:
    JMP _bas_syntax
_bas_flow_error:
    JMP _bas_error

; IF number | string=string | string<>string [THEN] line | statement
_bas_if:
    JSR _bas_try_string
    BCS @number
    LDY bas_str_len             ; keep the left string
    STY bas_str_left
@copy:
    DEY
    CPY #$FF
    BEQ @operator
    LDA (bas_str),Y
    STA bas_str_buffer,Y
    BRA @copy
@operator:
    JSR _bas_skip_spaces
    LDX #1                      ; result when equal: 1 for =, 0 for <>
    CMP #'='
    BEQ @right
    CMP #'<'
    BNE _bas_flow_syntax
    JSR _bas_next_char
    CMP #'>'
    BNE _bas_flow_syntax
    DEX
@right:
    PHX
    JSR _bas_next_char
    JSR _bas_need_string
    PLX
    LDY bas_str_left
    CPY bas_str_len
    BNE @different
@compare:
    DEY
    CPY #$FF
    BEQ @compared
    LDA bas_str_buffer,Y
    CMP (bas_str),Y
    BEQ @compare
@different:
    TXA
    EOR #1
    TAX
@compared:
    TXA
    BRA @decided
@number:
    JSR _bas_condition
@decided:
    PHA
    JSR _bas_skip_spaces        ; a string operand ends before them
    bas_check_keyword kw_then
    LDA (bas_ip)
    CMP #'A'
    BCC @target                 ; IF ... THEN 100
    PLA
    BEQ @false
    LDX #(cmd_statements-commands)
    JMP _bas_exec
@target:
    PLA
    jne _bas_goto
    BRA _bas_skip_stmt
@false:                         ; a jump is skipped alone, others with the line
    bas_check_keyword kw_goto
    BCC _bas_skip_stmt
    bas_check_keyword kw_gosub
    BCC _bas_skip_stmt
    bas_check_keyword kw_return
    BCC _bas_skip_stmt
; REM and DATA: skip the rest of the line.
_bas_rem:
    LDA (bas_ip)
    BEQ _bas_skipped
    JSR _bas_skip_ip
    BRA _bas_rem
_bas_skip_stmt:
    JSR _bas_stmt_end
    BEQ _bas_skipped
    JSR _bas_skip_ip
    BRA _bas_skip_stmt
_bas_skipped:
    CLC
    RTS

; FOR variable = start TO limit [STEP step]
; NEXT continues at the position saved behind the FOR statement.
_bas_for:
    JSR _bas_let_number
    LDA bas_fsp
    JSR _bas_check_nesting
    LDX bas_fsp
    LDA bas_ptr
    STA bas_for_ptr_lo,X
    LDA bas_ptr+1
    STA bas_for_ptr_hi,X
    bas_check_keyword kw_to
    jcs _bas_syntax
    JSR _bas_expr
    LDX bas_fsp
    LDA bas_acc
    STA bas_for_lim_lo,X
    LDA bas_acc+1
    STA bas_for_lim_hi,X
    LDA #1
    STA bas_acc
    STZ bas_acc+1
    bas_check_keyword kw_step
    BCS @step
    JSR _bas_expr
@step:
    LDX bas_fsp
    LDA bas_acc
    STA bas_for_stp_lo,X
    LDA bas_acc+1
    STA bas_for_stp_hi,X
    INC bas_fsp
    TXA
    ASL
    ASL
    ADC #POS_FOR
    JSR _bas_save_pos
    CLC
    RTS

; NEXT [variable]: the name is not checked.
_bas_next:
    JSR _bas_var
    LDX #(str_next_wo-bas_msgs)
    LDY bas_fsp
    jeq _bas_loop_error
    DEY
    TYA
    TAX
    LDA bas_for_ptr_lo,X
    STA bas_ptr
    LDA bas_for_ptr_hi,X
    STA bas_ptr+1
    LDY #1
    CLC
    LDA (bas_ptr)
    ADC bas_for_stp_lo,X
    STA (bas_ptr)
    STA bas_acc
    LDA (bas_ptr),Y
    ADC bas_for_stp_hi,X
    STA (bas_ptr),Y
    STA bas_acc+1
    LDA bas_for_stp_hi,X
    BMI @down
    LDA bas_for_lim_lo,X
    CMP bas_acc
    LDA bas_for_lim_hi,X
    SBC bas_acc+1
    BRA @compared
@down:
    LDA bas_acc
    CMP bas_for_lim_lo,X
    LDA bas_acc+1
    SBC bas_for_lim_hi,X
@compared:
    BVC @signed
    EOR #$80
@signed:
    BMI @done
    TXA
    ASL
    ASL
    ADC #POS_FOR
    JMP _bas_load_pos
@done:
    STX bas_fsp
    CLC
    RTS

; WHILE saves the position of its condition; WEND evaluates it again there.
_bas_while:
    LDA bas_wsp
    JSR _bas_check_nesting
    ADC #POS_WHILE
    JSR _bas_save_pos
    JSR _bas_condition
    BEQ @skip
    INC bas_wsp
    CLC
    RTS
@skip:                          ; find the matching WEND at a line start
    LDX #1
@line:
    JSR _bas_next_line
    JSR _bas_at_end
    BEQ _bas_wend_error
    JSR _bas_line_to_ip
    JSR _bas_skip_spaces
    bas_check_keyword kw_while
    BCS @not_while
    INX
    BRA @line
@not_while:
    bas_check_keyword kw_wend
    BCS @line
    DEX
    BNE @line
    RTS                         ; C=0

_bas_wend:
    LDA bas_wsp
    BEQ _bas_wend_error
    JSR _bas_save_temp
    LDA bas_wsp
    ASL
    ASL
    ADC #POS_WHILE-4
    JSR _bas_load_pos
    JSR _bas_condition
    CLC
    BNE @done
    DEC bas_wsp
    JMP _bas_load_temp
@done:
    RTS
_bas_wend_error:
    LDX #(str_wend_wo-bas_msgs)
_bas_loop_error:
    JMP _bas_error

; Evaluate a number; Z=1 and A=0 when it is 0.
_bas_condition:
    JSR _bas_expr
    LDA bas_acc
    ORA bas_acc+1
    RTS

; WAIT n uses the 100 Hz tick, with elapsed time computed modulo 65536.
_bas_wait:
    JSR _bas_expr
    LDA bas_acc+1
    jmi _bas_range
    JSR _tick_read
    STA bas_wait_start
    STX bas_wait_start+1
@loop:
    JSR _tick_read
    SEC
    SBC bas_wait_start
    TAY
    TXA
    SBC bas_wait_start+1
    CPY bas_acc
    SBC bas_acc+1
    BCC @loop                   ; elapsed < wanted
    CLC
    RTS

; READ takes numbers (or any numeric primary) from DATA lines.
_bas_read:
    JSR _bas_variable
    LDA bas_ptr
    PHA
    LDA bas_ptr+1
    PHA
    JSR _bas_save_temp
    LDA #POS_DATA
    JSR _bas_load_pos
    LDA bas_ip+1
    BNE @item
@line:
    JSR _bas_at_end
    BNE @search
    LDX #(str_out_data-bas_msgs)
    BRA _bas_loop_error
@search:
    JSR _bas_line_to_ip
    JSR _bas_skip_spaces
    bas_check_keyword kw_data
    BCC @item
    JSR _bas_next_line
    BRA @line
@item:
    JSR _bas_primary
    JSR _bas_stmt_end
    BEQ @last
    JSR _bas_comma
    BRA @save
@last:
    JSR _bas_next_line
    STZ bas_ip+1
@save:
    LDA #POS_DATA
    JSR _bas_save_pos
    JSR _bas_load_temp
    BRA _bas_pull_store

; ============================================================
; Assignment and variables
; ============================================================
_bas_let:
    JSR _bas_string_var
    BCS _bas_let_number
    STX bas_str_var
    JSR _bas_equals
    JSR _bas_need_string
    JMP _bas_string_set
_bas_let_number:
    JSR _bas_variable
    LDA bas_ptr
    PHA
    LDA bas_ptr+1
    PHA
    JSR _bas_equals
    JSR _bas_expr
_bas_pull_store:
    PLA
    STA bas_ptr+1
    PLA
    STA bas_ptr
; Store bas_acc in the variable at bas_ptr. Returns C=0.
_bas_store:
    LDA bas_acc
    STA (bas_ptr)
    LDY #1
    LDA bas_acc+1
    STA (bas_ptr),Y
    CLC
    RTS

; Take a string variable name: C=0 and X=0..25, or C=1 and nothing taken.
_bas_string_var:
    LDY #1
    LDA (bas_ip),Y
    CMP #'$'
    SEC
    BNE @done
    JSR _bas_letter
    BCS @done
    TAX
    JSR _bas_skip_ip
@done:
    RTS

; Take a numeric variable name A-Z or AA-ZZ. C=0: bas_ptr = its address.
; C=1: no name. Clobbers A and bas_tmp.
_bas_var:
    JSR _bas_letter
    BCS @done
    STA bas_ptr
    STZ bas_ptr+1
    JSR _bas_letter
    BCS @index
    STA bas_tmp                 ; index = 26 * n + second, n = first + 1
    INC bas_ptr
    LDA bas_ptr
    ASL A
    ADC bas_ptr                 ; 3n
    ASL A
    ASL A                       ; 12n, up to 312
    ROL bas_ptr+1
    ADC bas_ptr                 ; 13n
    BCC @no_carry
    INC bas_ptr+1
@no_carry:
    ASL A
    ROL bas_ptr+1
    ADC bas_tmp
    STA bas_ptr
    BCC @index
    INC bas_ptr+1
@index:
    ASL bas_ptr
    ROL bas_ptr+1
    CLC
    LDA bas_ptr
    ADC #<bas_vars
    STA bas_ptr
    LDA bas_ptr+1
    ADC #>bas_vars
    STA bas_ptr+1               ; C=0
@done:
    RTS

; Take a numeric variable or array element: bas_ptr = address of its value.
_bas_variable:
    JSR _bas_var
    jcs _bas_syntax
    JSR _bas_skip_spaces
    CMP #'('
    BNE _bas_variable_done
    JSR _bas_subscript
    LDY #1
    LDA (bas_ptr),Y             ; the table holds the address of the array
    TAX
    LDA (bas_ptr)
    STA bas_ptr
    STX bas_ptr+1
    ORA bas_ptr+1
    BEQ _bas_array_error        ; not dimensioned
    LDA (bas_ptr)               ; highest subscript, then the elements
    CMP bas_acc
    LDA (bas_ptr),Y
    SBC bas_acc+1
    BCC _bas_array_error
    INC bas_acc
    BNE @offset
    INC bas_acc+1
@offset:
    ASL bas_acc
    ROL bas_acc+1
    CLC
    LDA bas_acc
    ADC bas_ptr
    STA bas_ptr
    LDA bas_acc+1
    ADC bas_ptr+1
    STA bas_ptr+1
_bas_variable_done:
    RTS
_bas_array_error:
    JMP _bas_range

; Evaluate (subscript) into bas_acc and turn the variable address in bas_ptr
; into the address of the matching bas_array_ptrs entry.
_bas_subscript:
    CLC
    LDA bas_ptr
    ADC #<BAS_TABLE_BYTES
    PHA
    LDA bas_ptr+1
    ADC #>BAS_TABLE_BYTES
    PHA
    JSR _bas_paren
    PLA
    STA bas_ptr+1
    PLA
    STA bas_ptr
    LDA bas_acc+1
    BMI _bas_array_error
    RTS

; DIM variable(highest subscript)[,...]
_bas_dim:
    JSR _bas_var
    jcs _bas_syntax
    JSR _bas_subscript
    LDY #1
    LDA (bas_ptr)
    ORA (bas_ptr),Y
    BNE _bas_array_error        ; already dimensioned
    CLC                         ; bytes = 2 * (subscript + 2)
    LDA bas_acc
    ADC #2
    STA rd_size_lo
    LDA bas_acc+1
    ADC #0
    ASL rd_size_lo
    ROL
    STA rd_size_hi
    BCS _bas_array_error
    LDA bas_array_end
    STA rd_dst
    ADC rd_size_lo
    STA bas_tmp
    LDA bas_array_end+1
    STA rd_dst+1
    ADC rd_size_hi
    STA bas_tmp+1
    BCS _bas_array_error
    LDA bas_str_start
    CMP bas_tmp
    LDA bas_str_start+1
    SBC bas_tmp+1
    BCC _bas_array_error        ; would run into the strings
    JSR _mem_zero
    LDA bas_array_end
    STA (bas_ptr)
    TAX
    LDY #1
    LDA bas_array_end+1
    STA (bas_ptr),Y
    STX bas_ptr
    STA bas_ptr+1
    JSR _bas_store              ; highest subscript
    LDA bas_tmp
    STA bas_array_end
    LDA bas_tmp+1
    STA bas_array_end+1
    JSR _bas_skip_spaces
    CMP #','
    CLC
    jne _bas_variable_done
    JSR _bas_next_char
    BRA _bas_dim

; ============================================================
; Input and output
; ============================================================
; PRINT items separated by ; (nothing) or , (two spaces); a separator at the
; end suppresses the line break. Returns C=0.
_bas_print:
    JSR _bas_stmt_end
    BEQ @newline
@item:
    CMP #';'
    BEQ @semicolon
    CMP #','
    BEQ @comma
    JSR _bas_try_string
    BCS @number
    JSR _bas_print_string
    BRA @after
@number:
    JSR _bas_expr
    JSR _bas_print_int
@after:
    JSR _bas_skip_spaces
    CMP #';'
    BEQ @semicolon
    CMP #','
    BNE @newline
@comma:
    LDA #' '
    JSR _con_putc
    JSR _con_putc
@semicolon:
    JSR _bas_next_char
    JSR _bas_stmt_end
    BNE @item
    CLC
    RTS
@newline:
    JSR _con_newline
    CLC
    RTS

; Print the current string to the selected console. Shared by PRINT and INPUT.
_bas_print_string:
    LDY #0
@char:
    CPY bas_str_len
    BEQ @done
    LDA (bas_str),Y
    JSR _con_putc
    INY
    BRA @char
@done:
    RTS

; INPUT ["prompt"[;|,]] variable
_bas_input:
    LDA (bas_ip)
    CMP #'"'
    BNE @variable
    JSR _bas_try_string
    JSR _bas_print_string
    JSR _bas_skip_spaces
    CMP #','
    BEQ @separator
    CMP #';'
    BNE @variable
@separator:
    JSR _bas_next_char
@variable:
    JSR _bas_string_var
    BCC @string
    JSR _bas_variable
    JSR _bas_save_temp
@number_retry:
    LDA #BAS_LINE_MAX
    JSR @read_line
    BCS @number_bad
    LDA os_ptr
    STA bas_ip
    LDA os_ptr+1
    STA bas_ip+1
    JSR _bas_skip_spaces
    PHA                         ; remember a minus sign
    CMP #'-'
    BNE @digits
    JSR _bas_next_char
@digits:
    JSR _bas_parse_num
    PLX
    BCC @number_bad
    JSR _bas_skip_spaces
    BNE @number_bad
    CPX #'-'
    BNE @positive
    JSR _bas_neg_acc
@positive:
    JSR _bas_load_temp
    JSR _bas_store
    BRA @finished
@number_bad:
    LDX #(str_syntax-bas_msgs)
    JSR _bas_msg
    BRA @number_retry

@string:
    STX bas_str_var
@string_retry:
    LDA #255
    JSR @read_line
    BCC @string_ok
    LDX #(str_range-bas_msgs)
    JSR _bas_msg
    BRA @string_retry
@string_ok:
    STY bas_str_len
    LDA os_ptr
    STA bas_str
    LDA os_ptr+1
    STA bas_str+1
    JSR _bas_string_set
@finished:
    LDA bas_lp+1                ; the answer has overwritten a direct line
    CMP #>BAS_START
    jcc _bas_ready
    CLC
    RTS

@read_line:                     ; A = maximum length
    PHA
    LDA #'?'
    JSR _con_putc_space
    PLA
    JMP _bas_getline

; GET letter$: a waiting character, or an empty string.
_bas_get:
    JSR _bas_string_var
    jcs _bas_syntax
    STX bas_str_var
    LDX #0
    JSR _acia_scan
    JSR _con_upper
    CMP #0
    BEQ @set
    INX
@set:
    JSR _bas_char_string
    JMP _bas_string_set

_bas_poke:
    JSR _bas_expr
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_comma
    JSR _bas_expr
    PLA
    STA bas_tmp+1
    PLA
    STA bas_tmp
.if P65_BASIC_APP
    ; A bank switch would remove the executing interpreter; reject writes
    ; into the current application image and the hardware bank latch.
    LDA bas_tmp+1
    CMP #$80
    BCC @allow
    CMP #$C0
    jcc _bas_range
    BNE @allow
    LDA bas_tmp
    CMP #$80
    BCC @allow
    CMP #$A0
    jcc _bas_range
@allow:
.endif
    LDA bas_acc
    STA (bas_tmp)               ; PROVEDEME ZAPIS (the tests look for this)
    CLC
    RTS

.include "appartus_basic_expr.inc"
.include "appartus_basic_ext.inc"
.include "appartus_basic_tables.inc"

.if P65_BASIC_APP
.include "appartus_basic_native_tools.inc"
.endif

.endif ; P65_EXTERNAL_BASIC
