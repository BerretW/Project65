; appartus_basic.asm - P65 BASIC v1.2
;
; Integer BASIC for Project65 SBC with PicoVGA text output.
; Entry:  _basic_main  (called from OS shell via BASIC command)
; Return: caller (user typed BYE/EXIT)
;
; Program RAM:    $2000-$4FFF  (sorted lines, 12 KB)
; Program format: [lnum_lo][lnum_hi][text_NUL]...[0x00][0x00]  (sentinel)
;
; Direct commands: NEW LIST RUN LOAD SAVE CLEAR CONT BYE (AUTO/RENUM optional)
; Statements:      PRINT VPRINT INPUT GET WAIT LET DIM IF FOR NEXT WHILE WEND
;                  GOTO GOSUB RETURN END STOP POKE READ DATA REM
;                  VCLS VCOLOR VLOCATE VPUT CLR RUN
; Expressions:     + - * / ^ AND OR  = <> < > <= >= PEEK INT RND TICKS()
;                  vars(A-Z,AA-ZZ,A$-Z$) literals
;
; Operator precedence (low→high): OR → AND → compare → +/- → */ → ^ → primary
; Comparisons return 0 (false) or 1 (true), all 16-bit signed arithmetic.

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on
.macpack    longbranch

.include "../io.inc65"
.include "appartus_features.inc"

.macro bas_check_keyword keyword
    PHX
    LDA #<keyword
    LDX #>keyword
    JSR _bas_check_kw_ax
    PLX
.endmacro

.importzp   os_arg0, os_arg1, os_ptr
.importzp   rd_ptr, rd_idx, rd_tmp, rd_src, rd_dst
.importzp   rd_size_lo, rd_size_hi
.import     _rd_find, _rd_save, _rd_memcpy
.import     _acia_scan, _acia_getc, _tick_read
.import     _picovga_putc, _picovga_clear, _picovga_color, _picovga_cursor
.import     _sd_open, _sd_mount, _sd_fill, _sd_close, _sd_cleanup, _sd_command, sd_buffer

; ---------------------------------------------------------------------------
; Constants
; ---------------------------------------------------------------------------
BAS_START   = $2000     ; program RAM base
BAS_MAXEND  = $4F00     ; program RAM limit (~12 KB)
BAS_MAX_FOR = 8
BAS_MAX_WHL = 8
BAS_MAX_GSB = 8
BAS_ARRAY_START = $5000
BAS_ARRAY_END = $5E00
RD_DATA     = $6110
RD_END_EXCL = $8000
RD_FREE_LO  = $6005
RD_FREE_HI  = $6006
RD_RDE_SIZE_LO = 10
RD_RDE_SIZE_HI = 11
RD_RDE_FLAGS   = 12
RD_RDE_STOR_LO = 13
RD_RDE_STOR_HI = 14
RD_RDE_LOAD_LO = 8
RD_RDE_LOAD_HI = 9
RD_RDF_VALID   = $01

; ---------------------------------------------------------------------------
; Zero page — allocated by the linker, separate from fixed OS ZP ($40-$53)
; ---------------------------------------------------------------------------
.zeropage

bas_ip:   .res 2   ; $54-$55  execution pointer (into current line text)
bas_lp:   .res 2   ; $56-$57  line pointer (to lnum_lo of current line)
bas_ep:   .res 2   ; $58-$59  end-of-program (just past last NUL, before sentinel)
bas_acc:  .res 2   ; $5A-$5B  expression accumulator
bas_rhs:  .res 2   ; $5C-$5D  expression RHS / keyword scan ptr / memmove dst
bas_tmp:  .res 2   ; $5E-$5F  16-bit scratch
bas_tmp2: .res 2   ; $60-$61  16-bit scratch #2 / memmove src
bas_fsp:  .res 1   ; $62      FOR  stack depth (0-8)
bas_gsp:  .res 1   ; $63      GOSUB stack depth (0-8)
bas_wsp:  .res 1   ; $64      WHILE stack depth (0-8)
bas_load_ptr: .res 2
bas_array_ptr: .res 2
bas_string_ptr: .res 2

.exportzp bas_ip, bas_lp, bas_ep, bas_acc, bas_rhs, bas_tmp, bas_tmp2
.exportzp bas_fsp, bas_gsp, bas_wsp

; ---------------------------------------------------------------------------
; BSS — zeroed by crt0 at startup
; ---------------------------------------------------------------------------
.segment "BSS"

bas_vars:      .res 1404 ; 26 single-letter + 676 two-letter numeric variables
bas_array_ptrs:.res 1404
bas_str_vars:  .res 26   ; string lengths A$-Z$
bas_str_ptr_lo:.res 26
bas_str_ptr_hi:.res 26
bas_str_start: .res 2
bas_str_len:   .res 1
bas_str_var:   .res 1
bas_str_old_len: .res 1
bas_str_buffer: .res 255
bas_mid_start: .res 1
bas_mid_count: .res 1
bas_print_vga: .res 1
bas_print_suppress: .res 1
bas_if_type:   .res 1
bas_str_acc:   .res 1
bas_str_left:  .res 1   ; length of left string
bas_str_cmp:   .res 1
bas_frac_left: .res 1
bas_frac_right:.res 1
bas_rnd_frac:  .res 1
bas_rng:       .res 2
bas_mul_hi:    .res 2
bas_pow_base:  .res 2
bas_pow_exp:   .res 2
bas_stmt_sp:   .res 1
bas_stmt_vga:  .res 1
bas_array_end: .res 2
bas_var_index: .res 2
bas_var_first: .res 1
bas_var_second: .res 1
bas_vga_fg:    .res 1
bas_vga_x:     .res 1
bas_vga_y:     .res 1
bas_for_var:   .res 1    ; variable index currently being parsed by FOR
bas_for_stk:   .res 72   ; 8 × 9: var(1)+limit(2)+step(2)+body(2)+line(2)
bas_whl_stk:   .res 32   ; 8 × 4: cond_lo+hi(2)+body_lo+hi(2)
bas_gsb_stk:   .res 32   ; 8 × 4: line pointer + statement pointer
bas_ibuf:      .res 256  ; command lines use 80 chars; string INPUT uses 255
bas_lnum:      .res 2    ; line number parsed from current input
bas_inline_jump: .res 1
bas_data_lp:   .res 2    ; next line to scan for DATA
bas_data_ip:   .res 2    ; next DATA item / statement
bas_data_state: .res 1   ; 0=scan line, 1=read next comma-separated item
bas_read_ip:   .res 2
bas_read_lp:   .res 2
bas_cont_lp:   .res 2
bas_cont_ip:   .res 2
bas_cont_valid: .res 1
bas_run_active: .res 1
bas_stopped:   .res 1
.if P65_ENABLE_AUTO
bas_auto_active: .res 1
bas_auto_esc:  .res 1
bas_auto_next: .res 2
bas_auto_step: .res 2
bas_auto_digits: .res 5
bas_auto_digit_count: .res 1
bas_auto_len:  .res 1
bas_auto_offset: .res 1
.endif
bas_input_neg: .res 1
bas_input_string: .res 1
bas_input_overflow: .res 1
bas_wait_start: .res 2
bas_wait_length: .res 2
bas_filename:  .res 9
bas_file_size: .res 2
bas_file_entry: .res 2
bas_file_dst:  .res 2
bas_file_append: .res 1
bas_load_end:  .res 2
bas_last_line: .res 2
.if P65_ENABLE_RENUM
bas_ren_start: .res 2
bas_ren_step:  .res 2
bas_ren_old:   .res 2
bas_ren_first: .res 2
bas_ren_candidate: .res 2
bas_ren_prev:  .res 2
bas_ren_target: .res 2
bas_ren_outer_lp: .res 2
bas_ren_outer_ip: .res 2
bas_ren_ref_start: .res 2
bas_ren_ref_end: .res 2
bas_ren_new:   .res 2
bas_ren_digits: .res 5
bas_ren_digit_count: .res 1
bas_ren_old_len: .res 1
bas_ren_delta: .res 1
bas_ren_mapped: .res 1
bas_ren_growth: .res 2
bas_ren_dry:   .res 1
.endif
bas_sd_count:  .res 1
bas_sd_index:  .res 1
bas_sd_len:    .res 1
bas_sd_path_len: .res 1
bas_sd_write_len: .res 1
bas_sd_char: .res 1
bas_sd_output_active: .res 1
bas_sd_output_error: .res 1
bas_sd_path: .res 97
bas_sd_upload: .res 130
bas_sd_param: .res 2

; ---------------------------------------------------------------------------
; CODE
; ---------------------------------------------------------------------------
.segment "CODE"
.export _basic_main, _basic_sd_run, _basic_sd_load, _basic_sd_save, _basic_sd_repl, str_sd_loaded

; ============================================================
; _basic_main — entry from OS shell
; ============================================================
_basic_main:
    JSR _bas_init
    JMP _bas_repl

_bas_init:
    LDA #$E1
    STA bas_rng
    LDA #$AC
    STA bas_rng+1
    STZ bas_print_vga
    STZ bas_print_suppress
    JSR _bas_new
    STZ bas_cont_valid
    STZ bas_stopped
.if P65_ENABLE_AUTO
    STZ bas_auto_active
    STZ bas_auto_esc
.endif
    STZ bas_input_string
    LDA #<str_bas_banner
    LDX #>str_bas_banner
    JSR _acia_print_nl
    LDA #<str_bas_hint
    LDX #>str_bas_hint
    JSR _acia_print_nl
    RTS

; Load a numbered ASCII BASIC program from an absolute SD path and run it.
; os_ptr/X = path/length. Returns C=1 on load failure; BYE returns to shell.
_basic_sd_run:
    LDA #34
    JSR _sd_open
    jcs @failed
    JSR _bas_init
    JSR _basic_sd_read
    BCS @failed
    JSR _sd_close
    BCS @failed
    JSR _bas_run
    JMP _bas_repl
@failed:
    SEC
    RTS

; Load a numbered ASCII BASIC program without running it.
; os_ptr/X = path/length. Returns C=1 on load failure.
_basic_sd_load:
    LDA #34
    JSR _sd_open
    BCS @failed
    JSR _bas_new
    JSR _basic_sd_read
    BCS @failed
    JSR _sd_close
    BCS @failed
    CLC
    RTS
@failed:
    SEC
    RTS

_basic_sd_repl:
    JMP _bas_repl

_basic_sd_read:
    STZ bas_sd_len
@refill:
    JSR _sd_fill
    jcs @failed
    STX bas_sd_count
    STZ bas_sd_index
    CPX #0
    BEQ @eof
@byte:
    LDX bas_sd_index
    CPX bas_sd_count
    BEQ @refill
    LDA sd_buffer,X
    INC bas_sd_index
    CMP #13
    BEQ @line
    CMP #10
    BEQ @line
    CMP #32
    BCC @bad
    CMP #127
    BCS @bad
    CMP #'a'
    BCC @store
    CMP #'z'+1
    BCS @store
    AND #$DF
@store:
    LDX bas_sd_len
    CPX #80
    BCS @bad
    STA bas_ibuf,X
    INC bas_sd_len
    BRA @byte
@eof:
    LDA bas_sd_len
    BEQ @execute
    JSR @store_line
    BCS @bad
@execute:
    CLC
    RTS
@failed:
    SEC
    RTS
@line:
    LDA bas_sd_len
    BEQ @byte
    JSR @store_line
    BCC @byte
@bad:
    JSR _sd_cleanup
    SEC
    RTS
@store_line:
    LDX bas_sd_len
    STZ bas_ibuf,X
    LDA bas_ibuf
    CMP #'0'
    BCC @invalid
    CMP #'9'+1
    BCS @invalid
    JSR _bas_store_line
    BCS @invalid
    STZ bas_sd_len
    CLC
    RTS
@invalid:
    SEC
    RTS

_bas_sd_load:
    JSR _bas_parse_sd_path
    BCS @bad_path
    LDA #<bas_sd_path
    STA os_ptr
    LDA #>bas_sd_path
    STA os_ptr+1
    LDX bas_sd_path_len
    JSR _basic_sd_load
    BCS @sd_error
    LDA #<str_sd_loaded
    LDX #>str_sd_loaded
    JSR _acia_print_nl
    CLC
    RTS
@bad_path:
    LDA #<str_sd_path
    LDX #>str_sd_path
    JSR _acia_print_nl
    CLC
    RTS
@sd_error:
    LDA #<str_sd_error
    LDX #>str_sd_error
    JSR _acia_print_nl
    CLC
    RTS

_bas_sd_save:
    JSR _bas_parse_sd_path
    BCS @bad_path
    LDA #<bas_sd_path
    STA os_ptr
    LDA #>bas_sd_path
    STA os_ptr+1
    LDX bas_sd_path_len
    JSR _basic_sd_save
    CLC
    RTS
@bad_path:
    LDA #<str_sd_path
    LDX #>str_sd_path
    JSR _acia_print_nl
    CLC
    RTS

_bas_parse_sd_path:
    JSR _bas_skip_spaces
    STZ bas_tmp
    LDA (bas_ip)
    CMP #'"'
    BNE @start
    INC bas_tmp
    JSR _bas_skip_ip
@start:
    STZ bas_sd_path_len
    LDA (bas_ip)
    CMP #'/'
    BNE @bad
@char:
    LDA (bas_ip)
    BEQ @end
    CMP #' '
    BEQ @end
    LDA bas_tmp
    BEQ @copy
    LDA (bas_ip)
    CMP #'"'
    BEQ @quoted_end
@copy:
    LDA (bas_ip)
    CMP #$21
    BCC @bad
    CMP #$7F
    BCS @bad
    LDX bas_sd_path_len
    CPX #96
    BCS @bad
    STA bas_sd_path,X
    INC bas_sd_path_len
    JSR _bas_skip_ip
    BRA @char
@quoted_end:
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BNE @bad
    BRA @finish
@end:
    LDA bas_tmp
    BNE @bad
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BNE @bad
@finish:
    LDX bas_sd_path_len
    BEQ @bad
    STZ bas_sd_path,X
    CLC
    RTS
@bad:
    SEC
    RTS

; os_ptr/X contains the absolute path; replacement requires an explicit Y.
_basic_sd_save:
    CPX #0
    jeq @error
    CPX #97
    jcs @error
    STX bas_sd_path_len
    LDY #0
@path_copy:
    CPY bas_sd_path_len
    BEQ @path_done
    LDA (os_ptr),Y
    STA bas_sd_path,Y
    INY
    BRA @path_copy
@path_done:
    LDA #0
    STA bas_sd_path,Y
    STZ bas_sd_output_active
    STZ bas_sd_output_error

    LDA bas_ep+1
    CMP #>BAS_START
    jcc @error
    CMP #>BAS_MAXEND
    jcs @error
    LDY #0
    LDA (bas_ep),Y
    jne @error
    INY
    LDA (bas_ep),Y
    jne @error

    JSR _sd_mount
    jcs @error
@create:
    LDA #<bas_sd_path
    STA os_ptr
    LDA #>bas_sd_path
    STA os_ptr+1
    LDX bas_sd_path_len
    LDA #35
    JSR _sd_command
    BCC @created
    CMP #5
    jne @cleanup_error
    JSR _bas_sd_fresult
    jcs @cleanup_error
    CMP #8
    jne @cleanup_error
    JSR _sd_ack
    jcs @cleanup_error
    LDA #<str_sd_overwrite
    LDX #>str_sd_overwrite
    JSR _acia_puts
    JSR _bas_getline
    LDA bas_ibuf
    CMP #'Y'
    BNE @cancel
    LDA #<bas_sd_path
    STA os_ptr
    LDA #>bas_sd_path
    STA os_ptr+1
    LDX bas_sd_path_len
    LDA #46
    JSR _sd_command
    BCS @cleanup_error
    JSR _sd_ack
    BCS @cleanup_error
    BRA @create
@created:
    JSR _sd_ack
    BCS @cleanup_error
    STZ bas_sd_count
    LDA #1
    STA bas_sd_output_active
    JSR _bas_list
    STZ bas_sd_output_active
    LDA bas_sd_output_error
    BNE @cleanup_error
    JSR _bas_sd_flush
    BCS @cleanup_error
    LDX #0
    LDA #40
    JSR _sd_command
    BCS @cleanup_error
    JSR _sd_ack
    BCS @cleanup_error
    LDX #0
    LDA #41
    JSR _sd_command
    BCS @cleanup_error
    JSR _sd_ack
    BCS @cleanup_error
    JSR _sd_close
    BCS @error
    LDA #<str_sd_saved
    LDX #>str_sd_saved
    JSR _acia_print_nl
    CLC
    RTS
@cancel:
    JSR _sd_close
    BCS @error
    LDA #<str_sd_cancelled
    LDX #>str_sd_cancelled
    JSR _acia_print_nl
    CLC
    RTS
@cleanup_error:
    JSR _sd_cleanup
@error:
    STZ bas_sd_output_active
    LDA #<str_sd_error
    LDX #>str_sd_error
    JSR _acia_print_nl
    CLC
    RTS

_bas_sd_fresult:
    LDA #5
    STA bas_sd_param
    LDA #<bas_sd_param
    STA os_ptr
    LDA #>bas_sd_param
    STA os_ptr+1
    LDA #3
    LDX #1
    JSR _sd_command
    BCS @done
    LDA #6
    STA $C0FE
    LDA $C0FE
    CLC
@done:
    RTS

_bas_sd_putc:
    STA bas_sd_char
    PHX
    LDA bas_sd_output_error
    BNE @discard
    LDX bas_sd_count
    LDA bas_sd_char
    STA sd_buffer,X
    INC bas_sd_count
    LDA bas_sd_count
    CMP #128
    BNE @ok
    JSR _bas_sd_flush
    PLX
    RTS
@discard:
    PLX
    CLC
    RTS
@ok:
    PLX
    CLC
    RTS

_bas_sd_flush:
    LDA bas_sd_count
    BEQ @ok
    STA bas_sd_write_len
    LDX #0
    LDA #24
    JSR _sd_command
    BCS @error
    JSR _sd_ack
    BCS @error
    LDX #0
    STZ bas_sd_upload
    STZ bas_sd_upload+1
@copy:
    CPX bas_sd_write_len
    BEQ @upload
    LDA sd_buffer,X
    STA bas_sd_upload+2,X
    INX
    BRA @copy
@upload:
    LDA #<bas_sd_upload
    STA os_ptr
    LDA #>bas_sd_upload
    STA os_ptr+1
    LDA bas_sd_write_len
    CLC
    ADC #2
    TAX
    LDA #25
    JSR _sd_command
    BCS @error
    JSR _sd_ack
    BCS @error
    LDA bas_sd_write_len
    STA bas_sd_param
    STZ bas_sd_param+1
    LDA #<bas_sd_param
    STA os_ptr
    LDA #>bas_sd_param
    STA os_ptr+1
    LDX #2
    LDA #38
    JSR _sd_command
    BCS @error
    JSR _sd_ack
    BCS @error
    STZ bas_sd_count
@ok:
    CLC
    RTS
@error:
    LDA #1
    STA bas_sd_output_error
    SEC
    RTS

; ============================================================
; REPL — Read-Eval-Print Loop (never returns except via BYE)
; ============================================================
_bas_repl:
.if P65_ENABLE_AUTO
    LDA bas_auto_active
    BEQ @normal_prompt
    LDA bas_auto_next
    STA bas_acc
    LDA bas_auto_next+1
    STA bas_acc+1
    JSR _bas_print_uint
    LDA #' '
    JSR _acia_putc
    BRA @read_input
@normal_prompt:
.endif
    LDA #<str_bas_prompt
    LDX #>str_bas_prompt
    JSR _acia_puts
@read_input:
    JSR _bas_getline          ; → bas_ibuf (uppercase)
.if P65_ENABLE_AUTO
    LDA bas_auto_esc
    BEQ @not_auto_esc
    STZ bas_auto_esc
    STZ bas_auto_active
    JMP _bas_repl
@not_auto_esc:
    LDA bas_auto_active
    BEQ @input_ready
    JSR _bas_auto_prefix
    jcs _bas_auto_error
@input_ready:
.endif
    LDA bas_ibuf
    BEQ _bas_repl

    ; Digit first → store/delete program line
    CMP #'0'
    BCC @direct
    CMP #'9'+1
    BCS @direct
    JSR _bas_store_line
.if P65_ENABLE_AUTO
    JSR _bas_auto_advance
.endif
    JMP _bas_repl
@direct:
    JSR _bas_ibuf_to_ip
    JSR _bas_exec_direct
    jcs _bas_run_loop
    JMP _bas_repl

; ============================================================
; _bas_getline — read line from ACIA into bas_ibuf, uppercase
; ============================================================
_bas_getline:
    STZ bas_input_overflow
    LDY #0
@gl:
    JSR _acia_getc
    CMP #$1B
    BEQ @esc   ; ESC → clear
    CMP #$0D
    BEQ @done   ; CR  → done
    CMP #$0A
    BEQ @gl   ; LF  → ignore
    CMP #$7F
    BEQ @bs   ; DEL → backspace
    CMP #$08
    BEQ @bs   ; BS
    STA bas_tmp
    LDA bas_input_string
    BEQ @command_limit
    CPY #255
    BNE @store_input
    LDA #1
    STA bas_input_overflow
    BRA @gl
@command_limit:
.if P65_ENABLE_AUTO
    LDA bas_auto_active
    BEQ @max_normal
    CPY #74
    BEQ @gl
    BRA @store_input
@max_normal:
.endif
    CPY #80
    BEQ @gl   ; buffer full
@store_input:
    LDA bas_tmp
    CMP #'a'
    BCC @st
    CMP #'z'+1
    BCS @st
    AND #$DF                  ; to uppercase
@st:
    STA bas_ibuf,Y
    JSR _acia_putc
    INY
    BRA @gl
@bs:
    CPY #0
    BEQ @gl
    DEY
    LDA #$08
    JSR _acia_putc
    LDA #' '
    JSR _acia_putc
    LDA #$08
    JSR _acia_putc
    BRA @gl
@esc:
    LDA #0
    STA bas_ibuf
.if P65_ENABLE_AUTO
    LDA #1
    STA bas_auto_esc
.endif
    JSR _acia_put_newline
    RTS
@done:
.if P65_ENABLE_AUTO
    STZ bas_auto_esc
.endif
    LDA #0
    STA bas_ibuf,Y
    JSR _acia_put_newline
    RTS

.if P65_ENABLE_AUTO
_bas_auto_error:
    STZ bas_auto_active
    LDA #<str_auto_error
    LDX #>str_auto_error
    JSR _acia_print_nl
    JMP _bas_repl
.endif

; ============================================================
; _bas_new — clear program and reset everything
; ============================================================
_bas_new:
    LDA #<BAS_START
    STA bas_ep
    LDA #>BAS_START
    STA bas_ep+1
    LDA #0
    LDY #1
    STA (bas_ep)        ; sentinel lo
    STA (bas_ep),Y      ; sentinel hi
    JSR _bas_clear_vars
    RTS

_bas_clear_vars:
    STZ bas_fsp
    STZ bas_gsp
    STZ bas_wsp
    STZ bas_cont_valid
    STZ bas_stopped
    STZ bas_data_state
.if P65_ENABLE_AUTO
    STZ bas_auto_active
    STZ bas_auto_esc
.endif
    LDA #<BAS_START
    STA bas_data_lp
    LDA #>BAS_START
    STA bas_data_lp+1
    LDA #<bas_vars
    STA bas_tmp
    LDA #>bas_vars
    STA bas_tmp+1
    LDA #<1404
    STA bas_tmp2
    LDA #>1404
    STA bas_tmp2+1
    JSR _bas_zero_block
    LDX #25
@cvs:
    STZ bas_str_vars,X
    DEX
    BPL @cvs
    LDA #<BAS_ARRAY_END
    STA bas_str_start
    LDA #>BAS_ARRAY_END
    STA bas_str_start+1
    JMP _bas_reset_arrays

_bas_reset_arrays:
    LDA #<BAS_ARRAY_START
    STA bas_array_end
    LDA #>BAS_ARRAY_START
    STA bas_array_end+1
    LDA #<bas_array_ptrs
    STA bas_tmp
    LDA #>bas_array_ptrs
    STA bas_tmp+1
    LDA #<1404
    STA bas_tmp2
    LDA #>1404
    STA bas_tmp2+1
_bas_zero_block:
@cv:
    LDY #0
    LDA #0
    STA (bas_tmp),Y
    INC bas_tmp
    BNE @cv_ptr
    INC bas_tmp+1
@cv_ptr:
    LDA bas_tmp2
    BNE @cv_dec_lo
    DEC bas_tmp2+1
@cv_dec_lo:
    DEC bas_tmp2
    LDA bas_tmp2
    ORA bas_tmp2+1
    BNE @cv
    RTS

; ============================================================
; _bas_list — list program to ACIA
; ============================================================
_bas_list:
    JSR _bas_start_to_lp
@ll:
    ; Check sentinel
    LDA (bas_lp)
    BNE @ldo
    LDY #1
    LDA (bas_lp),Y
    BEQ @ldone
@ldo:
    ; Print line number
    LDA (bas_lp)
    STA bas_acc
    LDY #1
    LDA (bas_lp),Y
    STA bas_acc+1
    JSR _bas_print_uint
    LDA #' '
    JSR _bas_output_putc
    ; Print text (bas_lp+2)
    JSR _bas_line_to_ip
@lchar:
    LDA (bas_ip)
    BEQ @lnl
    JSR _bas_output_putc
    INC bas_ip
    BNE @lchar
    INC bas_ip+1
    BRA @lchar
@lnl:
    JSR _bas_output_newline
    JSR _bas_next_line
    BRA @ll
@ldone: RTS

; ============================================================
; _bas_run — run from first line
; ============================================================
_bas_run:
    JSR _bas_reset_arrays
    STZ bas_cont_valid
    STZ bas_stopped
    LDA #1
    STA bas_run_active
    STZ bas_fsp
    STZ bas_gsp
    STZ bas_wsp
    STZ bas_inline_jump
    STZ bas_data_state
    LDA #<BAS_START
    STA bas_data_lp
    LDA #>BAS_START
    STA bas_data_lp+1
    JSR _bas_start_to_lp
_bas_run_loop:
    LDA bas_inline_jump
    BEQ @line_start
    STZ bas_inline_jump
    JMP @stmt
@line_start:
    LDA (bas_lp)
    BNE @exec
    LDY #1
    LDA (bas_lp),Y
    BEQ @prog_end
@exec:
    JSR _bas_line_to_ip
@stmt:
    JSR _bas_exec_stmt        ; C=0 advance; C=1 bas_lp already set
    LDA bas_stopped
    BNE @pause_return
    BCS _bas_run_loop
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #':'
    BNE @next_line
    JSR _bas_skip_ip
    BRA @stmt
@next_line:
    JSR _bas_next_line
    JMP _bas_run_loop
@prog_end:
    STZ bas_run_active
    LDA #<str_ready
    LDX #>str_ready
    JSR _acia_print_nl
    CLC
    RTS
@pause_return:
    STZ bas_run_active
    CLC
    RTS

; ============================================================
; _bas_next_line — advance bas_lp past current line text+NUL
; ============================================================
_bas_next_line:
    JSR _bas_line_to_ip
@scan:
    LDA (bas_ip)
    BEQ @nl_end
    INC bas_ip
    BNE @scan
    INC bas_ip+1
    BRA @scan
@nl_end:
    JSR _bas_skip_ip
@ok:
    LDA bas_ip
    STA bas_lp
    LDA bas_ip+1
    STA bas_lp+1
    RTS

; ============================================================
; Helpers: skip_spaces, skip_ip
; ============================================================
_bas_skip_spaces:
    LDA (bas_ip)
    CMP #' '
    BNE @done
    INC bas_ip
    BNE _bas_skip_spaces
    INC bas_ip+1
    BRA _bas_skip_spaces
@done: RTS

_bas_skip_ip:
    INC bas_ip
    BNE @ok
    INC bas_ip+1
@ok: RTS

_bas_acc_to_tmp:
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
    RTS

_bas_line_to_ip:
    LDA bas_lp
    CLC
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
    RTS

_bas_neg_acc:
    LDA #0
    SEC
    SBC bas_acc
    STA bas_acc
    LDA #0
    SBC bas_acc+1
    STA bas_acc+1
    RTS

_bas_start_to_lp:
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
    RTS

_bas_ibuf_to_ip:
    LDA #<bas_ibuf
    STA bas_ip
    LDA #>bas_ibuf
    STA bas_ip+1
    RTS

; ============================================================
; _bas_check_kw — keyword match at (bas_ip) vs (bas_rhs)
; C=0 match: bas_ip advanced past keyword + trailing spaces
; C=1 no match: bas_ip unchanged
; Clobbers A, Y. Preserves X.
; ============================================================
_bas_check_kw_ax:
    STA bas_rhs
    STX bas_rhs+1
    BRA _bas_check_kw

_bas_check_kw:
    LDY #0
@cmp:
    LDA (bas_rhs),Y
    BEQ @kw_end
    CMP (bas_ip),Y
    BNE @no
    INY
    BRA @cmp
@kw_end:
    ; Word-boundary check: next char must not be A-Z, 0-9
    LDA (bas_ip),Y
    JSR _bas_is_alnum
    BCS @no
    TYA
    CLC
    ADC bas_ip
    STA bas_ip
    BCC @sp
    INC bas_ip+1
@sp:
    JSR _bas_skip_spaces
    CLC
    RTS
@no:
    SEC
    RTS

_bas_is_alnum:              ; C=1 if A is alphanumeric
    CMP #'0'
    BCC @n
    CMP #'9'+1
    BCC @y
    CMP #'A'
    BCC @n
    CMP #'Z'+1
    BCC @y
@n: CLC
RTS
@y: SEC
RTS

; ============================================================
; _bas_exec_direct — direct command or statement
; ============================================================
_bas_exec_direct:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    jeq @done
    LDX #0
@scan:
    LDA @commands,X
    STA bas_rhs
    LDA @commands+1,X
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @dispatch
    INX
    INX
    INX
    INX
    CPX #(@commands_end-@commands)
    BNE @scan
@d_stmt:
    JSR _bas_exec_stmt
    BCS @done
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #':'
    BNE @done
    JSR _bas_skip_ip
    BRA @d_stmt
@done:
    RTS
@dispatch:
    LDA @commands+2,X
    STA bas_rhs
    LDA @commands+3,X
    STA bas_rhs+1
    JMP (bas_rhs)
@new:
    JSR _bas_new
    LDA #<str_ok
    LDX #>str_ok
    JSR _acia_print_nl
    CLC
    RTS
@clear:
    JSR _bas_clear_vars
    LDA #<str_ok
    LDX #>str_ok
    JSR _acia_print_nl
    CLC
    RTS
@bye:
.if P65_ENABLE_AUTO
    STZ bas_auto_active
.endif
    PLA
    PLA
    CLC
    RTS
@commands:
    .word kw_new, @new
    .word kw_list, _bas_list
    .word kw_run, _bas_run
    .word kw_load, _bas_load
    .word kw_save, _bas_save
    .word kw_sdload, _bas_sd_load
    .word kw_sdsave, _bas_sd_save
    .word kw_clear, @clear
.if P65_ENABLE_AUTO
    .word kw_auto, _bas_auto
.endif
.if P65_ENABLE_RENUM
    .word kw_renum, _bas_renum
.endif
    .word kw_cont, _bas_continue
    .word kw_bye, @bye
@commands_end:

; ============================================================
; BASIC RAMDisk file commands
; ============================================================
_bas_parse_filename:
    JSR _bas_skip_spaces
    STZ bas_tmp
    LDA (bas_ip)
    CMP #'"'
    BNE @unquoted
    LDA #1
    STA bas_tmp
    JSR _bas_skip_ip
@unquoted:
    LDX #0
@name:
    LDA (bas_ip)
    BEQ @name_end
    CMP #' '
    BEQ @name_end
    LDA bas_tmp
    BEQ @plain_char
    LDA (bas_ip)
    CMP #'"'
    BEQ @quoted_end
@plain_char:
    LDA (bas_ip)
    CMP #$21
    BCC @bad
    CMP #','
    BEQ @bad
    CMP #'"'
    BEQ @bad
    CMP #$7F
    BCS @bad
    CPX #8
    BCS @bad
    STA bas_filename,X
    INX
    JSR _bas_skip_ip
    BRA @name
@quoted_end:
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BNE @bad
    BRA @finish
@name_end:
    LDA bas_tmp
    BNE @bad
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BNE @bad
@finish:
    CPX #0
    BEQ @bad
    LDA #0
    STA bas_filename,X
    CLC
    RTS
@bad:
    SEC
    RTS

.if P65_ENABLE_AUTO
_bas_auto:
    LDA #10
    STA bas_auto_next
    STA bas_auto_step
    STZ bas_auto_next+1
    STZ bas_auto_step+1
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @start
    JSR _bas_auto_check_number
    BCS @bad
    JSR _bas_parse_num
    LDA bas_acc
    ORA bas_acc+1
    BEQ @bad
    LDA bas_acc
    STA bas_auto_next
    LDA bas_acc+1
    STA bas_auto_next+1
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @no_step
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    JSR _bas_auto_check_number
    BCS @bad
    JSR _bas_parse_num
    LDA bas_acc
    ORA bas_acc+1
    BEQ @bad
    LDA bas_acc
    STA bas_auto_step
    LDA bas_acc+1
    STA bas_auto_step+1
    JSR _bas_skip_spaces
@no_step:
    LDA (bas_ip)
    BNE @bad
@start:
    LDA #1
    STA bas_auto_active
    CLC
    RTS
@bad:
    LDA #<str_syntax
    LDX #>str_syntax
    JSR _acia_print_nl
    CLC
    RTS

_bas_auto_check_number:
    LDA (bas_ip)
    CMP #'0'
    BCC @hex
    CMP #'9'+1
    BCC @ok
@hex:
    CMP #'$'
    BNE @bad
@ok:
    CLC
    RTS
@bad:
    SEC
    RTS

_bas_auto_prefix:
    LDA bas_auto_next
    STA bas_tmp
    LDA bas_auto_next+1
    STA bas_tmp+1
    LDX #0
@digits:
    JSR _bas_div10_tmp
    ORA #'0'
    STA bas_auto_digits,X
    INX
    LDA bas_tmp
    ORA bas_tmp+1
    BNE @digits
    STX bas_auto_digit_count

    LDX #0
@text_len:
    LDA bas_ibuf,X
    BEQ @text_len_done
    INX
    BRA @text_len
@text_len_done:
    STX bas_auto_len
    LDA bas_auto_digit_count
    INC A
    STA bas_auto_offset
@shift:
    LDA bas_auto_len
    TAX
@shift_loop:
    TXA
    CLC
    ADC bas_auto_offset
    TAY
    LDA bas_ibuf,X
    STA bas_ibuf,Y
    DEX
    BPL @shift_loop

    LDX #0
    LDY bas_auto_digit_count
    DEY
@prefix:
    LDA bas_auto_digits,Y
    STA bas_ibuf,X
    INX
    DEY
    BPL @prefix
    LDA #' '
    STA bas_ibuf,X
    CLC
    RTS

_bas_auto_advance:
    LDA bas_auto_active
    BEQ @done
    CLC
    LDA bas_auto_next
    ADC bas_auto_step
    STA bas_auto_next
    LDA bas_auto_next+1
    ADC bas_auto_step+1
    STA bas_auto_next+1
    BCC @done
    STZ bas_auto_active
    LDA #<str_auto_error
    LDX #>str_auto_error
    JSR _acia_print_nl
@done:
    RTS
.endif

.if P65_ENABLE_RENUM
_bas_renum:
    LDA #10
    STA bas_ren_start
    STA bas_ren_step
    STZ bas_ren_start+1
    STZ bas_ren_step+1
    LDA #1
    STA bas_ren_old
    STZ bas_ren_old+1
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @args_done
    JSR _bas_ren_check_number
    jcs @error
    JSR _bas_parse_num
    LDA bas_acc
    ORA bas_acc+1
    jeq @error
    LDA bas_acc
    STA bas_ren_start
    LDA bas_acc+1
    STA bas_ren_start+1
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @args_done
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    JSR _bas_ren_check_number
    jcs @error
    JSR _bas_parse_num
    LDA bas_acc
    ORA bas_acc+1
    jeq @error
    LDA bas_acc
    STA bas_ren_step
    LDA bas_acc+1
    STA bas_ren_step+1
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @args_done
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    JSR _bas_ren_check_number
    BCS @error
    JSR _bas_parse_num
    LDA bas_acc
    ORA bas_acc+1
    BEQ @error
    LDA bas_acc
    STA bas_ren_old
    LDA bas_acc+1
    STA bas_ren_old+1
    JSR _bas_skip_spaces
@args_done:
    LDA (bas_ip)
    BNE @error
    JSR _bas_ren_validate
    BCS @error
    STZ bas_ren_growth
    STZ bas_ren_growth+1
    LDA #1
    STA bas_ren_dry
    JSR _bas_renum_refs
    BCS @error
    ; Preflight the total growth so an overflow cannot leave a partial rename.
    CLC
    LDA bas_ep
    ADC bas_ren_growth
    STA bas_tmp
    LDA bas_ep+1
    ADC bas_ren_growth+1
    BCS @error
    STA bas_tmp+1
    CLC
    LDA bas_tmp
    ADC #2
    STA bas_tmp
    LDA bas_tmp+1
    ADC #0
    CMP #>BAS_MAXEND
    BCC @growth_ok
    BNE @error
    LDA bas_tmp
    BNE @error
@growth_ok:
    STZ bas_ren_dry
    JSR _bas_renum_refs
    BCS @error
    JSR _bas_renum_headers
    BCS @error
    STZ bas_cont_valid
    LDA #<str_ready
    LDX #>str_ready
    JSR _acia_print_nl
    CLC
    RTS
@error:
    LDA #<str_renum_error
    LDX #>str_renum_error
    JSR _acia_print_nl
    CLC
    RTS

_bas_ren_check_number:
    LDA (bas_ip)
    CMP #'0'
    BCC @hex
    CMP #'9'+1
    BCC @ok
@hex:
    CMP #'$'
    BNE @bad
@ok:
    CLC
    RTS
@bad:
    SEC
    RTS

_bas_ren_validate:
    JSR _bas_start_to_lp
    STZ bas_ren_prev
    STZ bas_ren_prev+1
@seek:
    LDA (bas_lp)
    BNE @seek_line
    LDY #1
    LDA (bas_lp),Y
    BEQ @invalid
@seek_line:
    LDY #1
    LDA (bas_lp),Y
    CMP bas_ren_old+1
    BCC @before
    BNE @first
    LDA (bas_lp)
    CMP bas_ren_old
    BCS @first
@before:
    LDA (bas_lp)
    STA bas_ren_prev
    LDY #1
    LDA (bas_lp),Y
    STA bas_ren_prev+1
    JSR _bas_next_line
    BRA @seek
@first:
    LDA bas_lp
    STA bas_ren_first
    LDA bas_lp+1
    STA bas_ren_first+1
    LDA bas_ren_start+1
    CMP bas_ren_prev+1
    BCC @invalid
    BNE @start_order_ok
    LDA bas_ren_start
    CMP bas_ren_prev
    BCC @invalid
    BEQ @invalid
@start_order_ok:
    LDA bas_ren_start
    STA bas_ren_candidate
    LDA bas_ren_start+1
    STA bas_ren_candidate+1
@check_tail:
    LDA (bas_lp)
    BNE @check_line
    LDY #1
    LDA (bas_lp),Y
    BEQ @valid
@check_line:
    JSR _bas_next_line
    LDA (bas_lp)
    BNE @step_line
    LDY #1
    LDA (bas_lp),Y
    BEQ @valid
@step_line:
    CLC
    LDA bas_ren_candidate
    ADC bas_ren_step
    STA bas_ren_candidate
    LDA bas_ren_candidate+1
    ADC bas_ren_step+1
    BCS @invalid
    STA bas_ren_candidate+1
    BRA @check_tail
@valid:
    CLC
    RTS
@invalid:
    SEC
    RTS

_bas_renum_refs:
    JSR _bas_start_to_lp
@line:
    LDA (bas_lp)
    BNE @line_start
    LDY #1
    LDA (bas_lp),Y
    BEQ @done
@line_start:
    JSR _bas_line_to_ip
@statement:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @next_line
    bas_check_keyword kw_rem
    BCC @next_line
    bas_check_keyword kw_if
    BCC @if_then
    bas_check_keyword kw_goto
    BCC @reference
    bas_check_keyword kw_gosub
    BCC @reference
    BRA @skip_statement
@if_then:
    LDA (bas_ip)
    BEQ @next_line
    CMP #':'
    BEQ @skip_statement
    bas_check_keyword kw_then
    BCC @reference
    JSR _bas_skip_ip
    BRA @if_then
@reference:
    JSR _bas_renum_reference
    BCS @error
@skip_statement:
    JSR _bas_ren_skip_statement
    BCC @statement
@next_line:
    JSR _bas_next_line
    BRA @line
@done:
    CLC
    RTS
@error:
    SEC
    RTS

_bas_ren_skip_statement:
    STZ bas_tmp
@scan:
    LDA (bas_ip)
    BEQ @line_end
    CMP #'"'
    BNE @check_colon
    LDA bas_tmp
    EOR #1
    STA bas_tmp
    JSR _bas_skip_ip
    BRA @scan
@check_colon:
    CMP #':'
    BNE @advance
    LDA bas_tmp
    BNE @advance
    JSR _bas_skip_ip
    CLC
    RTS
@advance:
    JSR _bas_skip_ip
    BRA @scan
@line_end:
    SEC
    RTS

_bas_renum_reference:
    LDA (bas_ip)
    CMP #'0'
    BCC @check_hex
    CMP #'9'+1
    BCC @parse
@check_hex:
    CMP #'$'
    jne @done
@parse:
    STZ bas_ren_mapped
    LDA bas_ip
    STA bas_ren_ref_start
    LDA bas_ip+1
    STA bas_ren_ref_start+1
    JSR _bas_parse_num
    LDA bas_acc
    STA bas_ren_target
    LDA bas_acc+1
    STA bas_ren_target+1
    LDA bas_ip
    STA bas_ren_ref_end
    LDA bas_ip+1
    STA bas_ren_ref_end+1
    LDA bas_lp
    STA bas_ren_outer_lp
    LDA bas_lp+1
    STA bas_ren_outer_lp+1
    LDA bas_ip
    STA bas_ren_outer_ip
    LDA bas_ip+1
    STA bas_ren_outer_ip+1
    LDA bas_ren_first
    STA bas_lp
    LDA bas_ren_first+1
    STA bas_lp+1
    LDA bas_ren_start
    STA bas_ren_candidate
    LDA bas_ren_start+1
    STA bas_ren_candidate+1
@map:
    LDA (bas_lp)
    CMP bas_ren_target
    BNE @map_compare
    LDY #1
    LDA (bas_lp),Y
    CMP bas_ren_target+1
    BEQ @mapped
@map_compare:
    LDY #1
    LDA (bas_lp),Y
    CMP bas_ren_target+1
    BCC @map_next
    jne @unmapped
    LDA (bas_lp)
    CMP bas_ren_target
    jcs @unmapped
@map_next:
    JSR _bas_next_line
    LDA (bas_lp)
    BNE @map_step
    LDY #1
    LDA (bas_lp),Y
    jeq @unmapped
@map_step:
    CLC
    LDA bas_ren_candidate
    ADC bas_ren_step
    STA bas_ren_candidate
    LDA bas_ren_candidate+1
    ADC bas_ren_step+1
    BCS @unmapped
    STA bas_ren_candidate+1
    BRA @map
@mapped:
    LDA #1
    STA bas_ren_mapped
    LDA bas_ren_ref_end
    SEC
    SBC bas_ren_ref_start
    STA bas_ren_old_len
    LDA bas_ren_ref_end+1
    SBC bas_ren_ref_start+1
    BNE @unmapped
    LDA bas_ren_candidate
    STA bas_ren_new
    LDA bas_ren_candidate+1
    STA bas_ren_new+1
    LDA bas_ren_new
    STA bas_tmp
    LDA bas_ren_new+1
    STA bas_tmp+1
    LDX #0
@format:
    JSR _bas_div10_tmp
    ORA #'0'
    STA bas_ren_digits,X
    INX
    LDA bas_tmp
    ORA bas_tmp+1
    BNE @format
    STX bas_ren_digit_count
    LDA bas_ren_dry
    BEQ @apply
    LDA bas_ren_digit_count
    CMP bas_ren_old_len
    BCC @restore
    BEQ @restore
    SEC
    SBC bas_ren_old_len
    STA bas_ren_delta
    LDA bas_ren_dry
    BEQ @apply
    CLC
    LDA bas_ren_growth
    ADC bas_ren_delta
    STA bas_ren_growth
    LDA bas_ren_growth+1
    ADC #0
    BCS @error
    STA bas_ren_growth+1
    BRA @restore
@apply:
    JSR _bas_ren_replace
    BRA @restore
@unmapped:
@restore:
    LDA bas_ren_outer_lp
    STA bas_lp
    LDA bas_ren_outer_lp+1
    STA bas_lp+1
    LDA bas_ren_outer_ip
    STA bas_ip
    LDA bas_ren_outer_ip+1
    STA bas_ip+1
    LDA bas_ren_dry
    BNE @done
    LDA bas_ren_mapped
    BEQ @done
    LDA bas_ren_ref_start
    CLC
    ADC bas_ren_digit_count
    STA bas_ip
    LDA bas_ren_ref_start+1
    ADC #0
    STA bas_ip+1
    JMP @done
@done:
    CLC
    RTS
@error:
    LDA bas_ren_outer_lp
    STA bas_lp
    LDA bas_ren_outer_lp+1
    STA bas_lp+1
    LDA bas_ren_outer_ip
    STA bas_ip
    LDA bas_ren_outer_ip+1
    STA bas_ip+1
    SEC
    RTS

_bas_ren_replace:
    LDA bas_ren_digit_count
    CMP bas_ren_old_len
    jeq @write
    BCC @shrink
    SEC
    SBC bas_ren_old_len
    STA bas_ren_delta
    ; Move the suffix (including the sentinel) backward to make room.
    CLC
    LDA bas_ep
    ADC #2
    STA bas_acc
    LDA bas_ep+1
    ADC #0
    STA bas_acc+1
    LDA bas_acc
    SEC
    SBC bas_ren_ref_end
    STA bas_tmp
    LDA bas_acc+1
    SBC bas_ren_ref_end+1
    STA bas_tmp+1
    ; Source last byte = first byte after the program's sentinel.
    LDA bas_ep
    CLC
    ADC #1
    STA bas_tmp2
    LDA bas_ep+1
    ADC #0
    STA bas_tmp2+1
    LDA bas_tmp2
    CLC
    ADC bas_ren_delta
    STA bas_rhs
    LDA bas_tmp2+1
    ADC #0
    STA bas_rhs+1
@grow_copy:
    LDA bas_tmp
    ORA bas_tmp+1
    BEQ @grow_done
    LDA (bas_tmp2)
    STA (bas_rhs)
    LDA bas_tmp2
    BNE @grow_src_dec
    DEC bas_tmp2+1
@grow_src_dec:
    DEC bas_tmp2
    LDA bas_rhs
    BNE @grow_dst_dec
    DEC bas_rhs+1
@grow_dst_dec:
    DEC bas_rhs
    LDA bas_tmp
    BNE @grow_count_dec
    DEC bas_tmp+1
@grow_count_dec:
    DEC bas_tmp
    BRA @grow_copy
@grow_done:
    CLC
    LDA bas_ep
    ADC bas_ren_delta
    STA bas_ep
    LDA bas_ep+1
    ADC #0
    STA bas_ep+1
    BRA @write
@shrink:
    LDA bas_ren_old_len
    SEC
    SBC bas_ren_digit_count
    STA bas_ren_delta
    CLC
    LDA bas_ep
    ADC #2
    STA bas_acc
    LDA bas_ep+1
    ADC #0
    STA bas_acc+1
    LDA bas_acc
    SEC
    SBC bas_ren_ref_end
    STA bas_tmp
    LDA bas_acc+1
    SBC bas_ren_ref_end+1
    STA bas_tmp+1
    LDA bas_ren_ref_end
    STA bas_tmp2
    LDA bas_ren_ref_end+1
    STA bas_tmp2+1
    SEC
    LDA bas_tmp2
    SBC bas_ren_delta
    STA bas_rhs
    LDA bas_tmp2+1
    SBC #0
    STA bas_rhs+1
@shrink_copy:
    LDA bas_tmp
    ORA bas_tmp+1
    BEQ @shrink_done
    LDA (bas_tmp2)
    STA (bas_rhs)
    INC bas_tmp2
    BNE @shrink_src_next
    INC bas_tmp2+1
@shrink_src_next:
    INC bas_rhs
    BNE @shrink_dst_next
    INC bas_rhs+1
@shrink_dst_next:
    LDA bas_tmp
    BNE @shrink_count_dec
    DEC bas_tmp+1
@shrink_count_dec:
    DEC bas_tmp
    BRA @shrink_copy
@shrink_done:
    SEC
    LDA bas_ep
    SBC bas_ren_delta
    STA bas_ep
    LDA bas_ep+1
    SBC #0
    STA bas_ep+1
@write:
    LDA bas_ren_ref_start
    STA bas_ip
    LDA bas_ren_ref_start+1
    STA bas_ip+1
    LDX bas_ren_digit_count
    DEX
    LDY #0
@write_digit:
    LDA bas_ren_digits,X
    STA (bas_ip),Y
    INY
    DEX
    BPL @write_digit
    LDA bas_ren_ref_start
    CLC
    ADC bas_ren_digit_count
    STA bas_ip
    LDA bas_ren_ref_start+1
    ADC #0
    STA bas_ip+1
    RTS

_bas_renum_headers:
    LDA bas_ren_first
    STA bas_lp
    LDA bas_ren_first+1
    STA bas_lp+1
    LDA bas_ren_start
    STA bas_ren_candidate
    LDA bas_ren_start+1
    STA bas_ren_candidate+1
@header:
    LDA (bas_lp)
    BNE @write_header
    LDY #1
    LDA (bas_lp),Y
    BEQ @done
@write_header:
    LDA bas_ren_candidate
    STA (bas_lp)
    LDY #1
    LDA bas_ren_candidate+1
    STA (bas_lp),Y
    JSR _bas_next_line
    LDA (bas_lp)
    BNE @increment
    LDY #1
    LDA (bas_lp),Y
    BEQ @done
@increment:
    CLC
    LDA bas_ren_candidate
    ADC bas_ren_step
    STA bas_ren_candidate
    LDA bas_ren_candidate+1
    ADC bas_ren_step+1
    BCS @error
    STA bas_ren_candidate+1
    BRA @header
@done:
    CLC
    RTS
@error:
    SEC
    RTS

.endif

_bas_save:
    JSR _bas_parse_filename
    jcs @bad_args
    LDA bas_ep
    SEC
    SBC #<BAS_START
    STA bas_file_size
    LDA bas_ep+1
    SBC #>BAS_START
    STA bas_file_size+1
    CLC
    LDA bas_file_size
    ADC #2
    STA bas_file_size
    LDA bas_file_size+1
    ADC #0
    STA bas_file_size+1

    LDA #<bas_filename
    STA os_ptr
    LDA #>bas_filename
    STA os_ptr+1
    JSR _rd_find
    jcs @save_new

    ; Reuse the old data block when it fits; otherwise append a new block.
    LDA rd_ptr
    STA bas_file_entry
    LDA rd_ptr+1
    STA bas_file_entry+1
    LDY #RD_RDE_SIZE_HI
    LDA (rd_ptr),Y
    CMP bas_file_size+1
    BCC @save_append
    BNE @save_reuse
    LDY #RD_RDE_SIZE_LO
    LDA (rd_ptr),Y
    CMP bas_file_size
    BCC @save_append
@save_reuse:
    LDY #RD_RDE_STOR_LO
    LDA (rd_ptr),Y
    STA rd_src
    STA bas_file_dst
    LDY #RD_RDE_STOR_HI
    LDA (rd_ptr),Y
    STA rd_src+1
    STA bas_file_dst+1
    LDY #RD_RDE_SIZE_LO
    LDA (rd_ptr),Y
    STA rd_size_lo
    LDY #RD_RDE_SIZE_HI
    LDA (rd_ptr),Y
    STA rd_size_hi
    JSR _bas_validate_file_range
    jcs @save_error
    LDA #0
    STA bas_file_append
    BRA @save_copy
@save_append:
    LDA RD_FREE_LO
    STA bas_file_dst
    LDA RD_FREE_HI
    STA bas_file_dst+1
    CMP #>RD_DATA
    jcc @save_error
    BNE @append_start_ok
    LDA bas_file_dst
    CMP #<RD_DATA
    jcc @save_error
@append_start_ok:
    CMP #>RD_END_EXCL
    BCC @append_end
    jne @save_error
    LDA bas_file_dst
    jne @save_error
@append_end:
    CLC
    LDA bas_file_dst
    ADC bas_file_size
    STA bas_load_end
    LDA bas_file_dst+1
    ADC bas_file_size+1
    jcs @save_error
    STA bas_load_end+1
    CMP #>RD_END_EXCL
    BCC @append_valid
    jne @save_error
    LDA bas_load_end
    jne @save_error
@append_valid:
    LDA #1
    STA bas_file_append
@save_copy:
    LDA #<BAS_START
    STA rd_src
    LDA #>BAS_START
    STA rd_src+1
    LDA bas_file_dst
    STA rd_dst
    LDA bas_file_dst+1
    STA rd_dst+1
    LDA bas_file_size
    STA rd_size_lo
    LDA bas_file_size+1
    STA rd_size_hi
    JSR _rd_memcpy
    LDA bas_file_entry
    STA rd_ptr
    LDA bas_file_entry+1
    STA rd_ptr+1
    LDY #RD_RDE_SIZE_LO
    LDA bas_file_size
    STA (rd_ptr),Y
    LDY #RD_RDE_SIZE_HI
    LDA bas_file_size+1
    STA (rd_ptr),Y
    LDY #RD_RDE_LOAD_LO
    LDA #<BAS_START
    STA (rd_ptr),Y
    LDY #RD_RDE_LOAD_HI
    LDA #>BAS_START
    STA (rd_ptr),Y
    LDY #RD_RDE_FLAGS
    LDA #RD_RDF_VALID
    STA (rd_ptr),Y
    LDA bas_file_append
    BEQ @save_updated
    LDY #RD_RDE_STOR_LO
    LDA bas_file_dst
    STA (rd_ptr),Y
    LDY #RD_RDE_STOR_HI
    LDA bas_file_dst+1
    STA (rd_ptr),Y
    LDA bas_load_end
    STA RD_FREE_LO
    LDA bas_load_end+1
    STA RD_FREE_HI
@save_updated:
    LDA #<str_saved
    LDX #>str_saved
    JSR _acia_print_nl
    CLC
    RTS

@save_new:
    LDA #<BAS_START
    STA rd_src
    LDA #>BAS_START
    STA rd_src+1
    LDA bas_file_size
    STA rd_size_lo
    LDA bas_file_size+1
    STA rd_size_hi
    LDA #<BAS_START
    STA os_arg0
    LDA #>BAS_START
    STA os_arg1
    STZ rd_tmp
    JSR _rd_save
    BCS @save_error
    LDA #<str_saved
    LDX #>str_saved
    JSR _acia_print_nl
    CLC
    RTS
@bad_args:
    LDA #<str_file_args
    LDX #>str_file_args
    JSR _acia_print_nl
    CLC
    RTS
@save_error:
    LDA #<str_file_error
    LDX #>str_file_error
    JSR _acia_print_nl
    CLC
    RTS

_bas_load:
    JSR _bas_parse_filename
    jcs @bad_args
    LDA #<bas_filename
    STA os_ptr
    LDA #>bas_filename
    STA os_ptr+1
    JSR _rd_find
    jcs @not_found
    LDA rd_ptr
    STA bas_file_entry
    LDA rd_ptr+1
    STA bas_file_entry+1
    LDY #RD_RDE_STOR_LO
    LDA (rd_ptr),Y
    STA rd_src
    LDY #RD_RDE_STOR_HI
    LDA (rd_ptr),Y
    STA rd_src+1
    LDY #RD_RDE_SIZE_LO
    LDA (rd_ptr),Y
    STA rd_size_lo
    STA bas_file_size
    LDY #RD_RDE_SIZE_HI
    LDA (rd_ptr),Y
    STA rd_size_hi
    STA bas_file_size+1
    ; The BASIC line store must fit in $2000-$4EFF and contain a valid sentinel.
    LDA rd_size_hi
    CMP #>(BAS_MAXEND-BAS_START)
    BCC @load_size_ok
    BNE @load_error
    LDA rd_size_lo
    BNE @load_error
@load_size_ok:
    LDA rd_size_hi
    BNE @load_min_ok
    LDA rd_size_lo
    CMP #2
    BCC @load_error
@load_min_ok:
    JSR _bas_validate_file_range
    BCS @load_error
    JSR _bas_validate_program_file
    BCS @load_error
    LDA #<BAS_START
    STA rd_dst
    LDA #>BAS_START
    STA rd_dst+1
    LDA bas_file_size
    STA rd_size_lo
    LDA bas_file_size+1
    STA rd_size_hi
    JSR _rd_memcpy
    LDA bas_file_size
    SEC
    SBC #2
    STA bas_tmp
    LDA bas_file_size+1
    SBC #0
    STA bas_tmp+1
    CLC
    LDA #<BAS_START
    ADC bas_tmp
    STA bas_ep
    LDA #>BAS_START
    ADC bas_tmp+1
    STA bas_ep+1
    JSR _bas_clear_vars
.if P65_ENABLE_AUTO
    STZ bas_auto_active
.endif
    LDA #<str_loaded
    LDX #>str_loaded
    JSR _acia_print_nl
    CLC
    RTS
@bad_args:
    LDA #<str_file_args
    LDX #>str_file_args
    JSR _acia_print_nl
    CLC
    RTS
@not_found:
    LDA #<str_file_missing
    LDX #>str_file_missing
    JSR _acia_print_nl
    CLC
    RTS
@load_error:
    LDA #<str_file_error
    LDX #>str_file_error
    JSR _acia_print_nl
    CLC
    RTS

_bas_validate_file_range:
    LDA rd_size_lo
    ORA rd_size_hi
    BEQ @invalid
    LDA rd_src+1
    CMP #>RD_DATA
    BCC @invalid
    BNE @start_ok
    LDA rd_src
    CMP #<RD_DATA
    BCC @invalid
@start_ok:
    CLC
    LDA rd_src
    ADC rd_size_lo
    STA bas_load_end
    LDA rd_src+1
    ADC rd_size_hi
    BCS @invalid
    STA bas_load_end+1
    CMP #>RD_END_EXCL
    BCC @valid
    jne @invalid
    LDA bas_load_end
    BNE @invalid
@valid:
    CLC
    RTS
@invalid:
    SEC
    RTS

_bas_validate_program_file:
    LDA rd_src
    STA bas_load_ptr
    LDA rd_src+1
    STA bas_load_ptr+1
    STZ bas_last_line
    STZ bas_last_line+1
@line:
    ; Ensure that the complete 2-byte line number is inside the file.
    CLC
    LDA bas_load_ptr
    ADC #2
    STA bas_tmp2
    LDA bas_load_ptr+1
    ADC #0
    STA bas_tmp2+1
    LDA bas_tmp2+1
    CMP bas_load_end+1
    BCC @header_ok
    jne @invalid
    LDA bas_tmp2
    CMP bas_load_end
    BCC @header_ok
    BNE @invalid
@header_ok:
    LDY #0
    LDA (bas_load_ptr),Y
    STA bas_tmp
    INY
    LDA (bas_load_ptr),Y
    STA bas_tmp+1
    LDA bas_tmp
    ORA bas_tmp+1
    BNE @program_line
    LDA bas_tmp2
    CMP bas_load_end
    BNE @invalid
    LDA bas_tmp2+1
    CMP bas_load_end+1
    BNE @invalid
    CLC
    RTS
@program_line:
    LDA bas_tmp+1
    CMP bas_last_line+1
    BCC @invalid
    BNE @line_number_ok
    LDA bas_tmp
    CMP bas_last_line
    BCC @invalid
    BEQ @invalid
@line_number_ok:
    LDA bas_tmp
    STA bas_last_line
    LDA bas_tmp+1
    STA bas_last_line+1
    LDA bas_tmp2
    STA bas_load_ptr
    LDA bas_tmp2+1
    STA bas_load_ptr+1
@text_first:
    LDA bas_load_ptr+1
    CMP bas_load_end+1
    BCC @text_read
    BNE @invalid
    LDA bas_load_ptr
    CMP bas_load_end
    BCS @invalid
@text_read:
    LDA (bas_load_ptr)
    BEQ @invalid
@text_scan:
    INC bas_load_ptr
    BNE @text_check
    INC bas_load_ptr+1
@text_check:
    LDA bas_load_ptr+1
    CMP bas_load_end+1
    BCC @text_char
    BNE @invalid
    LDA bas_load_ptr
    CMP bas_load_end
    BCS @invalid
@text_char:
    LDA (bas_load_ptr)
    BNE @text_scan
    INC bas_load_ptr
    jne @line
    INC bas_load_ptr+1
    JMP @line
@invalid:
    SEC
    RTS

; ============================================================
; _bas_exec_stmt — execute one statement at bas_ip
; C=0 normal advance; C=1 control flow changed (bas_lp set)
; ============================================================
_bas_exec_stmt:
    TSX
    STX bas_stmt_sp
    LDA bas_print_vga
    STA bas_stmt_vga
    JSR _bas_skip_spaces
    LDA (bas_ip)
    jeq @eol
    LDX #0
@scan:
    LDA @commands,X
    STA bas_rhs
    LDA @commands+1,X
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @dispatch
    INX
    INX
    INX
    INX
    CPX #(@commands_end-@commands)
    BNE @scan
    LDA (bas_ip)
    CMP #'A'
    BCC @err
    CMP #'Z'+1
    BCS @err
    JSR _bas_stmt_assign
    CLC
    RTS
@err:
    LDA #<str_syntax
    LDX #>str_syntax
    JSR _acia_print_nl
    JSR _bas_go_end
    SEC
    RTS
@eol:
    CLC
    RTS
@dispatch:
    LDA @commands+2,X
    STA bas_rhs
    LDA @commands+3,X
    STA bas_rhs+1
    JMP (bas_rhs)
@rem:
    LDA (bas_ip)
    BEQ @eol
    JSR _bas_skip_ip
    BRA @rem
@print:
    JSR _bas_stmt_print
    CLC
    RTS
@input:
    JSR _bas_stmt_input
    CLC
    RTS
@let:
    JSR _bas_skip_spaces
    JSR _bas_stmt_assign
    CLC
    RTS
@clear:
    JSR _bas_clear_vars
    CLC
    RTS
@vprint:
    LDA bas_print_vga
    PHA
    LDA #1
    STA bas_print_vga
    JSR _bas_stmt_print
    PLA
    STA bas_print_vga
    CLC
    RTS
@vcls:
    JSR _picovga_clear
    CLC
    RTS
@poke:
    JSR _bas_stmt_poke
    CLC
    RTS
@commands:
    .word kw_rem, @rem
    .word kw_print, @print
    .word kw_input, @input
    .word kw_dim, _bas_stmt_dim
    .word kw_let, @let
    .word kw_if, _bas_stmt_if
    .word kw_for, _bas_stmt_for
    .word kw_next, _bas_stmt_next
    .word kw_while, _bas_stmt_while_fix
    .word kw_wend, _bas_stmt_wend
    .word kw_goto, _bas_stmt_goto
    .word kw_stop, _bas_stmt_stop
    .word kw_gosub, _bas_stmt_gosub
    .word kw_return, _bas_stmt_return
    .word kw_end, _bas_stmt_end
    .word kw_clr, @clear
    .word kw_clear, @clear
    .word kw_run, _bas_stmt_run
    .word kw_get, _bas_stmt_get
    .word kw_vprint, @vprint
    .word kw_vcls, @vcls
    .word kw_vcolor, _bas_stmt_vcolor
    .word kw_vlocate, _bas_stmt_vlocate
    .word kw_vput, _bas_stmt_vput
    .word kw_wait, _bas_stmt_wait
    .word kw_poke, @poke
    .word kw_read, _bas_stmt_read
    .word kw_data, @rem
@commands_end:

_bas_stmt_run:
    JSR _bas_clear_vars
    JSR _bas_start_to_lp
    STZ bas_inline_jump
    SEC
    RTS

; WAIT n uses the 100 Hz tick, with elapsed time computed modulo 65536.
_bas_stmt_wait:
    LDA (bas_ip)
    BEQ @syntax
    CMP #':'
    BEQ @syntax
    JSR _bas_expr
    LDA bas_acc+1
    BMI @range
    STA bas_wait_length+1
    LDA bas_acc
    STA bas_wait_length
    ORA bas_wait_length+1
    BEQ @done
    JSR _tick_read
    STA bas_wait_start
    STX bas_wait_start+1
@loop:
    JSR _tick_read
    SEC
    SBC bas_wait_start
    STA bas_tmp
    TXA
    SBC bas_wait_start+1
    CMP bas_wait_length+1
    BCC @loop
    BNE @done
    LDA bas_tmp
    CMP bas_wait_length
    BCC @loop
@done:
    CLC
    RTS
@syntax:
    JMP _bas_syntax_error
@range:
    JMP _bas_vga_error

_bas_stmt_get:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'A'
    jcc _bas_syntax_error
    CMP #'Z'+1
    jcs _bas_syntax_error
    SEC
    SBC #'A'
    STA bas_for_var
    JSR _bas_skip_ip
@get_dollar:
    LDA (bas_ip)
    CMP #'$'
    jne _bas_syntax_error
    JSR _bas_skip_ip
@get_scan:
    JSR _acia_scan
    CMP #'a'
    BCC @get_store
    CMP #'z'+1
    BCS @get_store
    AND #$DF
@get_store:
    STA bas_str_acc
    LDA bas_for_var
    STA bas_str_var
    LDA #<bas_str_acc
    STA bas_string_ptr
    LDA #>bas_str_acc
    STA bas_string_ptr+1
    STZ bas_str_len
    LDA bas_str_acc
    BEQ @get_save
    INC bas_str_len
@get_save:
    JMP _bas_string_set

_bas_stmt_vcolor:
    JSR _bas_expr
    LDA bas_acc+1
    jne _bas_syntax_error
    LDA bas_acc
    CMP #8
    jcs _bas_vga_error
    STA bas_vga_fg
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @vc_keep_bg
    JSR _bas_skip_ip
    JSR _bas_expr
    LDA bas_acc+1
    jne _bas_vga_error
    LDA bas_acc
    CMP #8
    jcs _bas_vga_error
    ASL
    ASL
    ASL
    ASL
    ORA bas_vga_fg
    JSR _picovga_color
    CLC
    RTS
@vc_keep_bg:
    LDA PICOVGA_COLOR
    AND #$70
    ORA bas_vga_fg
    JSR _picovga_color
    CLC
    RTS

_bas_stmt_vlocate:
    JSR _bas_parse_vga_xy
    BCS _bas_vga_error
    LDX bas_vga_x
    LDY bas_vga_y
    JSR _picovga_cursor
    CLC
    RTS

_bas_stmt_vput:
    JSR _bas_parse_vga_xy
    BCS _bas_vga_error
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE _bas_vga_error
    JSR _bas_skip_ip
    JSR _bas_expr
    LDA bas_acc+1
    BNE _bas_vga_error
    LDA bas_acc
    PHA
    LDX bas_vga_x
    LDY bas_vga_y
    JSR _picovga_cursor
    PLA
    JSR _picovga_putc
    CLC
    RTS

_bas_parse_vga_xy:
    JSR _bas_expr
    LDA bas_acc+1
    BNE @vxy_error
    LDA bas_acc
    CMP #40
    BCS @vxy_error
    STA bas_vga_x
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @vxy_error
    JSR _bas_skip_ip
    JSR _bas_expr
    LDA bas_acc+1
    BNE @vxy_error
    LDA bas_acc
    CMP #25
    BCS @vxy_error
    STA bas_vga_y
    CLC
    RTS
@vxy_error:
    SEC
    RTS

_bas_vga_error:
    LDA #<str_range
    LDX #>str_range
    JSR _acia_print_nl
    JSR _bas_go_end
    SEC
    RTS

_bas_syntax_error:
    LDA #<str_syntax
    LDX #>str_syntax
    JSR _acia_print_nl
    JSR _bas_go_end
    SEC
    RTS

; ===========================================================
; Statement handlers
; ===========================================================

; --- PRINT ---
; PRINT["str"|expr] [;|,] ...
_bas_stmt_print:
    STZ bas_print_suppress
    JSR _bas_skip_spaces
    LDA (bas_ip)
    jeq @pr_finish
    CMP #':'
    jeq @pr_finish
@pr_item:
    LDA (bas_ip)
    jeq @pr_finish
    CMP #'"'
    BNE @pr_expr
    JSR _bas_skip_ip
@pr_sc:
@pr_str:
    LDA (bas_ip)
    BEQ @pr_after
    CMP #'"'
    BEQ @pr_qend
    JSR _bas_output_putc
    INC bas_ip
    BNE @pr_str
    INC bas_ip+1
    BRA @pr_str
@pr_qend:
    INC bas_ip
    BNE @pr_after
    INC bas_ip+1
    BRA @pr_after
@pr_expr:
    JSR _bas_is_string_expr
    BCS @pr_numeric
    JSR _bas_parse_string_expr
    LDY #0
@pr_string:
    CPY bas_str_len
    BEQ @pr_after
    LDA (bas_string_ptr),Y
    JSR _bas_output_putc
    INY
    BRA @pr_string
@pr_numeric:
    JSR _bas_expr
    JSR _bas_print_int
@pr_after:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @pr_finish
    CMP #';'
    BEQ @pr_semi
    CMP #','
    BNE @pr_finish
    JSR _bas_skip_ip
@pr_cm:
    LDA #1
    STA bas_print_suppress
    LDA #' '
    JSR _bas_output_putc
    JSR _bas_output_putc
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @pr_finish
    CMP #':'
    BEQ @pr_finish
    STZ bas_print_suppress
    JMP @pr_item
@pr_semi:
    JSR _bas_skip_ip
@pr_se:
    LDA #1
    STA bas_print_suppress
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @pr_finish
    CMP #':'
    BEQ @pr_finish
    STZ bas_print_suppress
    JMP @pr_item
@pr_finish:
    LDA bas_print_suppress
    BNE @pr_done
    JMP _bas_output_newline
@pr_done:
    RTS

_bas_is_string_expr:
    LDA (bas_ip)
    CMP #'"'
    BEQ @is_yes
    CMP #'A'
    BCC @is_chr
    CMP #'Z'+1
    BCS @is_chr
    LDY #1
    LDA (bas_ip),Y
    CMP #'$'
    BEQ @is_yes
@is_chr:
    JSR _bas_is_chr
    BCC @is_yes
    JMP _bas_is_mid
@is_yes:
    CLC
    RTS

_bas_is_chr:
    LDY #0
    LDA (bas_ip),Y
    CMP #'C'
    BNE @not_chr
    INY
    LDA (bas_ip),Y
    CMP #'H'
    BNE @not_chr
    INY
    LDA (bas_ip),Y
    CMP #'R'
    BNE @not_chr
    INY
    LDA (bas_ip),Y
    CMP #'$'
    BNE @not_chr
    CLC
    RTS
@not_chr:
    SEC
    RTS

_bas_is_mid:
    LDY #0
    LDA (bas_ip),Y
    CMP #'M'
    BNE @no
    INY
    LDA (bas_ip),Y
    CMP #'I'
    BNE @no
    INY
    LDA (bas_ip),Y
    CMP #'D'
    BNE @no
    INY
    LDA (bas_ip),Y
    CMP #'$'
    BNE @no
    CLC
    RTS
@no:
    SEC
    RTS

_bas_parse_string_expr:
    LDA (bas_ip)
    CMP #'"'
    BEQ @parse_literal
    JSR _bas_is_chr
    BCS @check_mid
    LDA bas_ip
    CLC
    ADC #4
    STA bas_ip
    BCC @parse_chr
    INC bas_ip+1
@parse_chr:
    JMP _bas_parse_chr
@check_mid:
    JSR _bas_is_mid
    BCS @parse_var
    LDA bas_ip
    CLC
    ADC #4
    STA bas_ip
    BCC @parse_mid
    INC bas_ip+1
@parse_mid:
    JMP _bas_parse_mid
@parse_var:
    LDA (bas_ip)
    SEC
    SBC #'A'
    TAX
    JSR _bas_skip_ip
@var_dollar:
    JSR _bas_skip_ip
@var_read:
    LDA bas_str_vars,X
    STA bas_str_len
    LDA bas_str_ptr_lo,X
    STA bas_string_ptr
    LDA bas_str_ptr_hi,X
    STA bas_string_ptr+1
    CLC
    RTS
@parse_literal:
    JSR _bas_skip_ip
    LDA bas_ip
    STA bas_string_ptr
    LDA bas_ip+1
    STA bas_string_ptr+1
    STZ bas_str_len
@literal_skip:
    LDA (bas_ip)
    jeq _bas_abort_syntax
    CMP #'"'
    BEQ @literal_close
    INC bas_str_len
    jeq _bas_abort_range
    JSR _bas_skip_ip
    BRA @literal_skip
@literal_close:
    JSR _bas_skip_ip
    CLC
    RTS

_bas_parse_chr:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    JSR _bas_expr
    LDA bas_acc
    STA bas_str_acc
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    LDA #<bas_str_acc
    STA bas_string_ptr
    LDA #>bas_str_acc
    STA bas_string_ptr+1
    LDA #1
    STA bas_str_len
    CLC
    RTS

_bas_parse_mid:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    JSR _bas_is_string_expr
    jcs _bas_abort_syntax
    JSR _bas_parse_string_expr
    LDA bas_string_ptr
    CMP #<bas_str_acc
    BNE @regular_source
    LDA bas_string_ptr+1
    CMP #>bas_str_acc
    BNE @regular_source
    LDA bas_str_acc
    PHA
    TSX
    TXA
    CLC
    ADC #1
    STA bas_string_ptr
    LDA #1
    STA bas_string_ptr+1
    PHA
    BRA @save_source
@regular_source:
    LDA #0
    PHA
@save_source:
    LDA bas_str_len
    PHA
    LDA bas_string_ptr
    PHA
    LDA bas_string_ptr+1
    PHA
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    JSR _bas_expr
    LDA bas_acc+1
    jne _bas_abort_range
    LDA bas_acc
    jeq _bas_abort_range
    DEC
    PHA
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @default_count
    JSR _bas_skip_ip
    JSR _bas_expr
    LDA bas_acc+1
    jne _bas_abort_range
    LDA bas_acc
    BRA @count
@default_count:
    LDA #255
@count:
    PHA
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    PLA
    STA bas_mid_count
    PLA
    STA bas_mid_start
    PLA
    STA bas_string_ptr+1
    PLA
    STA bas_string_ptr
    PLA
    STA bas_str_len
    LDA bas_mid_start
    CMP bas_str_len
    BCC @slice
    STZ bas_str_len
    BRA @source_done
@slice:
    CLC
    ADC bas_string_ptr
    STA bas_string_ptr
    BCC @length
    INC bas_string_ptr+1
@length:
    LDA bas_str_len
    SEC
    SBC bas_mid_start
    CMP bas_mid_count
    BCC @set_length
    LDA bas_mid_count
@set_length:
    STA bas_str_len
@source_done:
    PLA
    BEQ @done
    PLA
    STA bas_str_acc
    LDA #<bas_str_acc
    STA bas_string_ptr
    LDA #>bas_str_acc
    STA bas_string_ptr+1
@done:
    CLC
    RTS

; Replace one string, compacting the shared array/string heap.
_bas_string_set:
    LDX bas_str_var
    LDA bas_str_vars,X
    STA bas_str_old_len
    SEC
    LDA bas_str_start
    SBC bas_array_end
    STA bas_tmp
    LDA bas_str_start+1
    SBC bas_array_end+1
    STA bas_tmp+1
    CLC
    LDA bas_tmp
    ADC bas_str_old_len
    STA bas_tmp
    BCC @capacity
    INC bas_tmp+1
@capacity:
    LDA bas_tmp+1
    BNE @copy_source
    LDA bas_tmp
    CMP bas_str_len
    jcc _bas_abort_range
@copy_source:
    LDY #0
@copy_loop:
    CPY bas_str_len
    BEQ @remove
    LDA (bas_string_ptr),Y
    STA bas_str_buffer,Y
    INY
    BRA @copy_loop
@remove:
    LDA bas_str_old_len
    BEQ @allocate
    LDA bas_str_ptr_lo,X
    STA bas_rhs
    STA bas_tmp
    LDA bas_str_ptr_hi,X
    STA bas_rhs+1
    STA bas_tmp+1
    CLC
    LDA bas_tmp
    ADC bas_str_old_len
    STA bas_tmp2
    LDA bas_tmp+1
    ADC #0
    STA bas_tmp2+1
@move:
    LDA bas_tmp
    CMP bas_str_start
    BNE @move_byte
    LDA bas_tmp+1
    CMP bas_str_start+1
    BEQ @adjust
@move_byte:
    LDA bas_tmp
    BNE @src_low
    DEC bas_tmp+1
@src_low:
    DEC bas_tmp
    LDA bas_tmp2
    BNE @dst_low
    DEC bas_tmp2+1
@dst_low:
    DEC bas_tmp2
    LDA (bas_tmp)
    STA (bas_tmp2)
    BRA @move
@adjust:
    LDX #25
@adjust_loop:
    LDA bas_str_vars,X
    BEQ @adjust_next
    LDA bas_str_ptr_hi,X
    CMP bas_rhs+1
    BCC @adjust_ptr
    BNE @adjust_next
    LDA bas_str_ptr_lo,X
    CMP bas_rhs
    BCS @adjust_next
@adjust_ptr:
    CLC
    LDA bas_str_ptr_lo,X
    ADC bas_str_old_len
    STA bas_str_ptr_lo,X
    BCC @adjust_next
    INC bas_str_ptr_hi,X
@adjust_next:
    DEX
    BPL @adjust_loop
    CLC
    LDA bas_str_start
    ADC bas_str_old_len
    STA bas_str_start
    BCC @allocate
    INC bas_str_start+1
@allocate:
    SEC
    LDA bas_str_start
    SBC bas_str_len
    STA bas_str_start
    STA bas_string_ptr
    LDA bas_str_start+1
    SBC #0
    STA bas_str_start+1
    STA bas_string_ptr+1
    LDX bas_str_var
    LDA bas_str_len
    STA bas_str_vars,X
    LDA bas_string_ptr
    STA bas_str_ptr_lo,X
    LDA bas_string_ptr+1
    STA bas_str_ptr_hi,X
    LDY #0
@store:
    CPY bas_str_len
    BEQ @done
    LDA bas_str_buffer,Y
    STA (bas_string_ptr),Y
    INY
    BRA @store
@done:
    CLC
    RTS

_bas_output_putc:
    PHA
    LDA bas_sd_output_active
    BEQ @not_sd
    PLA
    JMP _bas_sd_putc
@not_sd:
    LDA bas_print_vga
    BEQ @serial
    PLA
    JMP _picovga_putc
@serial:
    PLA
    JMP _acia_putc

_bas_output_newline:
    LDA bas_sd_output_active
    BEQ @not_sd
    LDA #$0D
    JSR _bas_sd_putc
    LDA #$0A
    JMP _bas_sd_putc
@not_sd:
    LDA bas_print_vga
    BEQ @serial
    LDA #$0D
    JMP _picovga_putc
@serial:
    JMP _acia_put_newline

; --- INPUT ---
; INPUT ["prompt",|;] var
_bas_stmt_input:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'"'
    BNE @inp_var
    JSR _bas_skip_ip
@inp_pl:
@inp_ploop:
    LDA (bas_ip)
    BEQ @inp_pe
    CMP #'"'
    BEQ @inp_pe
    JSR _acia_putc
    INC bas_ip
    BNE @inp_ploop
    INC bas_ip+1
    BRA @inp_ploop
@inp_pe:
    LDA (bas_ip)
    CMP #'"'
    BNE @inp_var
    JSR _bas_skip_ip
@inp_sk:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BEQ @inp_sep
    CMP #';'
    BNE @inp_var
@inp_sep:
    JSR _bas_skip_ip
@inp_v2:
    JSR _bas_skip_spaces
@inp_var:
    LDA (bas_ip)
    CMP #'A'
    jcc @inp_err
    CMP #'Z'+1
    jcs @inp_err
    SEC
    SBC #'A'
    PHA   ; var_id
    JSR _bas_skip_ip
@inp_rd:
    LDA (bas_ip)
    CMP #'$'
    jeq @inp_string
    LDA bas_ip
    PHA
    LDA bas_ip+1
    PHA
@inp_retry:
    LDA #'?'
    JSR _acia_putc
    LDA #' '
    JSR _acia_putc
    JSR _bas_getline
    JSR _bas_ibuf_to_ip
    JSR _bas_skip_spaces
    STZ bas_input_neg
    LDA (bas_ip)
    CMP #'-'
    BNE @inp_first
    INC bas_input_neg
    JSR _bas_skip_ip
@inp_first:
    LDA (bas_ip)
    CMP #'$'
    BEQ @inp_hex
    CMP #'0'
    BCC @inp_invalid
    CMP #'9'+1
    BCS @inp_invalid
    CMP #'0'
    BNE @inp_parse
    LDY #1
    LDA (bas_ip),Y
    CMP #'B'
    BNE @inp_parse
    INY
    LDA (bas_ip),Y
    CMP #'0'
    BCC @inp_invalid
    CMP #'1'+1
    BCS @inp_invalid
    BRA @inp_parse
@inp_hex:
    LDY #1
    LDA (bas_ip),Y
    CMP #'0'
    BCC @inp_invalid
    CMP #'9'+1
    BCC @inp_parse
    CMP #'A'
    BCC @inp_invalid
    CMP #'F'+1
    BCS @inp_invalid
@inp_parse:
    JSR _bas_parse_num      ; → bas_acc
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BNE @inp_invalid
    LDA bas_input_neg
    BEQ @inp_done
    JSR _bas_neg_acc
@inp_done:
    PLA
    STA bas_ip+1
    PLA
    STA bas_ip
    PLA
    JSR _bas_set_var
    RTS
@inp_invalid:
    LDA #<str_syntax
    LDX #>str_syntax
    JSR _acia_print_nl
    JMP @inp_retry
@inp_string:
    JSR _bas_skip_ip
    LDA bas_ip
    PHA
    LDA bas_ip+1
    PHA
@inp_string_retry:
    LDA #'?'
    JSR _acia_putc
    LDA #' '
    JSR _acia_putc
    LDA #1
    STA bas_input_string
    JSR _bas_getline
    STZ bas_input_string
    LDA bas_input_overflow
    BEQ @inp_string_count
    LDA #<str_range
    LDX #>str_range
    JSR _acia_print_nl
    BRA @inp_string_retry
@inp_string_count:
    LDY #0
@inp_string_length:
    LDA bas_ibuf,Y
    BEQ @inp_string_done
    INY
    BRA @inp_string_length
@inp_string_done:
    STY bas_str_len
    PLA
    STA bas_ip+1
    PLA
    STA bas_ip
    PLA
    STA bas_str_var
    LDA #<bas_ibuf
    STA bas_string_ptr
    LDA #>bas_ibuf
    STA bas_string_ptr+1
    JMP _bas_string_set
@inp_err:
    LDA #<str_syntax
    LDX #>str_syntax
    JMP _acia_print_nl

; --- LET/implicit assignment: var = expr ---
_bas_stmt_assign:
    LDY #1
    LDA (bas_ip),Y
    CMP #'$'
    jeq @string
    JSR _bas_parse_var_index
    BCS @aerr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    BEQ @array
    LDA (bas_ip)
    CMP #'='
    BNE @aerr
    JSR _bas_skip_ip
@aex:
    JSR _bas_skip_spaces
    LDA bas_var_index
    PHA
    LDA bas_var_index+1
    PHA
    JSR _bas_expr
    PLA
    STA bas_var_index+1
    PLA
    STA bas_var_index
    JMP _bas_set_var_index
@array:
    JSR _bas_array_ref
    LDA bas_array_ptr
    PHA
    LDA bas_array_ptr+1
    PHA
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    BNE @array_err
    JSR _bas_skip_ip
    JSR _bas_expr
    PLA
    STA bas_array_ptr+1
    PLA
    STA bas_array_ptr
    LDY #0
    LDA bas_acc
    STA (bas_array_ptr),Y
    INY
    LDA bas_acc+1
    STA (bas_array_ptr),Y
    CLC
    RTS
@array_err:
    PLA
    PLA
@aerr:
    LDA #<str_syntax
    LDX #>str_syntax
    JMP _acia_print_nl
@string:
    LDA (bas_ip)
    CMP #'A'
    jcc _bas_abort_syntax
    CMP #'Z'+1
    jcs _bas_abort_syntax
    SEC
    SBC #'A'
    STA bas_str_var
    JSR _bas_skip_ip
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    JSR _bas_is_string_expr
    jcs _bas_abort_syntax
    JSR _bas_parse_string_expr
    JMP _bas_string_set

_bas_stmt_dim:
@next:
    JSR _bas_skip_spaces
    JSR _bas_parse_var_index
    jcs _bas_abort_syntax
    JSR _bas_skip_spaces
    JSR _bas_array_index
    JSR _bas_array_table_addr
    LDY #0
    LDA (bas_tmp),Y
    INY
    ORA (bas_tmp),Y
    jne _bas_abort_range
    CLC
    LDA bas_acc
    ADC #1
    STA bas_tmp2
    LDA bas_acc+1
    ADC #0
    STA bas_tmp2+1
    ASL bas_tmp2
    ROL bas_tmp2+1
    jcs _bas_abort_range
    CLC
    LDA bas_tmp2
    ADC #2
    STA bas_tmp2
    LDA bas_tmp2+1
    ADC #0
    jcs _bas_abort_range
    STA bas_tmp2+1
    CLC
    LDA bas_array_end
    ADC bas_tmp2
    STA bas_rhs
    LDA bas_array_end+1
    ADC bas_tmp2+1
    jcs _bas_abort_range
    STA bas_rhs+1
    CMP bas_str_start+1
    BCC @fits
    jne _bas_abort_range
    LDA bas_rhs
    CMP bas_str_start
    BCC @fits
    BNE @no_space
    BRA @fits
@no_space:
    JMP _bas_abort_range
@fits:
    LDY #0
    LDA bas_array_end
    STA (bas_tmp),Y
    STA bas_array_ptr
    INY
    LDA bas_array_end+1
    STA (bas_tmp),Y
    STA bas_array_ptr+1
    LDY #0
    LDA bas_acc
    STA (bas_array_ptr),Y
    INY
    LDA bas_acc+1
    STA (bas_array_ptr),Y
    CLC
    LDA bas_array_ptr
    ADC #2
    STA bas_array_ptr
    BCC @clear
    INC bas_array_ptr+1
@clear:
    LDY #0
    LDA #0
    STA (bas_array_ptr),Y
    INC bas_array_ptr
    BNE @check_end
    INC bas_array_ptr+1
@check_end:
    LDA bas_array_ptr
    CMP bas_rhs
    BNE @clear
    LDA bas_array_ptr+1
    CMP bas_rhs+1
    BNE @clear
    STA bas_array_end+1
    LDA bas_rhs
    STA bas_array_end
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @done
    JSR _bas_skip_ip
    JMP @next
@done:
    CLC
    RTS

_bas_array_index:
    LDA (bas_ip)
    CMP #'('
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    LDA bas_var_index
    PHA
    LDA bas_var_index+1
    PHA
    JSR _bas_expr
    PLA
    STA bas_var_index+1
    PLA
    STA bas_var_index
    LDA bas_acc+1
    jmi _bas_abort_range
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_abort_syntax
    JMP _bas_skip_ip

_bas_array_table_addr:
    LDA bas_var_index
    ASL
    STA bas_tmp
    LDA bas_var_index+1
    ROL
    STA bas_tmp+1
    CLC
    LDA bas_tmp
    ADC #<bas_array_ptrs
    STA bas_tmp
    LDA bas_tmp+1
    ADC #>bas_array_ptrs
    STA bas_tmp+1
    RTS

_bas_array_ref:
    JSR _bas_array_index
    JSR _bas_array_table_addr
    LDY #0
    LDA (bas_tmp),Y
    STA bas_array_ptr
    INY
    LDA (bas_tmp),Y
    STA bas_array_ptr+1
    ORA bas_array_ptr
    jeq _bas_abort_range
    LDY #0
    LDA (bas_array_ptr),Y
    CMP bas_acc
    INY
    LDA (bas_array_ptr),Y
    SBC bas_acc+1
    jcc _bas_abort_range
    LDA bas_acc
    ASL
    STA bas_tmp2
    LDA bas_acc+1
    ROL
    STA bas_tmp2+1
    CLC
    LDA bas_array_ptr
    ADC bas_tmp2
    STA bas_array_ptr
    LDA bas_array_ptr+1
    ADC bas_tmp2+1
    STA bas_array_ptr+1
    CLC
    LDA bas_array_ptr
    ADC #2
    STA bas_array_ptr
    BCC @done
    INC bas_array_ptr+1
@done:
    RTS

_bas_abort_syntax:
    LDA #<str_syntax
    LDX #>str_syntax
    BRA _bas_abort
_bas_abort_range:
    LDA #<str_range
    LDX #>str_range
_bas_abort:
    JSR _acia_print_nl
    JSR _bas_go_end
    LDA bas_stmt_vga
    STA bas_print_vga
    LDX bas_stmt_sp
    TXS
    LDA bas_run_active
    BNE @run_error
@skip_direct:
    LDA (bas_ip)
    BEQ @direct_error
    JSR _bas_skip_ip
    BRA @skip_direct
@direct_error:
    CLC
    RTS
@run_error:
    SEC
    RTS

; --- IF: IF expr THEN line-number or statement ---
_bas_stmt_if:
    JSR _bas_is_string_expr
    jcs @if_numeric
    JSR _bas_parse_string_expr
    LDA bas_str_len
    STA bas_str_left
    LDY #0
@if_str_copy:
    CPY bas_str_left
    BEQ @if_str_operator
    LDA (bas_string_ptr),Y
    STA bas_str_buffer,Y
    INY
    BRA @if_str_copy
@if_str_operator:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    BEQ @if_str_eq
    CMP #'<'
    jne _bas_syntax_error
    JSR _bas_skip_ip
    LDA (bas_ip)
    CMP #'>'
    jne _bas_syntax_error
    JSR _bas_skip_ip
    LDA #1
    STA bas_str_cmp
    BRA @if_str_rhs
@if_str_eq:
    JSR _bas_skip_ip
    STZ bas_str_cmp
@if_str_rhs:
    JSR _bas_skip_spaces
    JSR _bas_is_string_expr
    jcs _bas_syntax_error
    JSR _bas_parse_string_expr
    LDA bas_str_left
    CMP bas_str_len
    BNE @if_str_different
    LDY #0
@if_str_compare:
    CPY bas_str_left
    BEQ @if_str_equal
    LDA bas_str_buffer,Y
    CMP (bas_string_ptr),Y
    BNE @if_str_different
    INY
    BRA @if_str_compare
@if_str_equal:
    LDA bas_str_cmp
    BNE @if_str_false
    BRA @if_str_true
@if_str_different:
    LDA bas_str_cmp
    BEQ @if_str_false
@if_str_true:
    LDA #1
    STA bas_acc
    STZ bas_acc+1
    BRA @if_condition_ready
@if_str_false:
    STZ bas_acc
    STZ bas_acc+1
    BRA @if_condition_ready
@if_numeric:
    JSR _bas_expr           ; condition → bas_acc
@if_condition_ready:
    ; Save condition
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_skip_spaces
    ; Skip optional THEN
    bas_check_keyword kw_then
    JSR _bas_skip_spaces
    STZ bas_if_type
    bas_check_keyword kw_goto
    BCC @if_target_line
    bas_check_keyword kw_gosub
    BCS @if_check_return
    LDA #1
    STA bas_if_type
    BRA @if_target_line
@if_check_return:
    bas_check_keyword kw_return
    BCC @if_do_return
    LDA (bas_ip)
    CMP #'A'
    BCC @if_target_line
    CMP #'Z'+1
    BCS @if_target_line
    BRA @if_inline
@if_do_return:
    LDA #2
    STA bas_if_type
    BRA @if_condition_saved
@if_target_line:
    JSR _bas_skip_spaces
    JSR _bas_parse_num      ; target line → bas_acc
    JSR _bas_acc_to_tmp
    BRA @if_condition_saved
@if_inline:
    PLA
    STA bas_acc+1
    PLA
    STA bas_acc
    LDA bas_acc
    ORA bas_acc+1
    BEQ @if_skip_tail
    JMP _bas_exec_stmt
@if_skip_tail:
    LDA (bas_ip)
    BEQ @if_false
    INC bas_ip
    BNE @if_skip_tail
    INC bas_ip+1
    BRA @if_skip_tail
@if_condition_saved:
    ; Restore condition
    PLA
    STA bas_acc+1
    PLA
    STA bas_acc
    ; If false → advance normally
    LDA bas_acc
    ORA bas_acc+1
    BEQ @if_false
    LDA bas_if_type
    CMP #2
    BEQ @if_return
    CMP #1
    BEQ @if_gosub
    ; IF true → GOTO target line
    JSR _bas_find_line
    BCC @if_jmp
    LDA #<str_undef
    LDX #>str_undef
    JSR _acia_print_nl
    JSR _bas_go_end
@if_jmp:
    SEC
    RTS
@if_return:
    JMP _bas_stmt_return
@if_gosub:
    LDA bas_gsp
    CMP #BAS_MAX_GSB
    BCS @if_gosub_overflow
    JSR _bas_push_gosub
    JSR _bas_find_line
    BCC @if_jmp
    LDA #<str_undef
    LDX #>str_undef
    JSR _acia_print_nl
    JSR _bas_go_end
    SEC
    RTS
@if_gosub_overflow:
    LDA #<str_gsb_ov
    LDX #>str_gsb_ov
    JSR _acia_print_nl
    CLC
    RTS
@if_false:
    CLC
    RTS

; --- FOR: FOR var = from TO to [STEP step] ---
_bas_stmt_for:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'A'
    jcc @for_err
    CMP #'Z'+1
    jcs @for_err
    SEC
    SBC #'A'
    STA bas_for_var
    JSR _bas_skip_ip
@for_eq:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    jne @for_err
    JSR _bas_skip_ip
@for_fr:
    JSR _bas_skip_spaces
    JSR _bas_expr   ; from → bas_acc
    LDA bas_for_var
    JSR _bas_set_var   ; var = from
    JSR _bas_skip_spaces
    ; TO
    bas_check_keyword kw_to
    jcs @for_err
    JSR _bas_skip_spaces
    JSR _bas_expr   ; to → bas_acc
    LDA bas_acc
    STA bas_tmp2   ; save to in bas_tmp2
    LDA bas_acc+1
    STA bas_tmp2+1
    ; STEP (default 1)
    bas_check_keyword kw_step
    BCS @for_defstep
    JSR _bas_skip_spaces
    JSR _bas_expr   ; step → bas_acc
    BRA @for_got_step
@for_defstep:
    LDA #1
    STA bas_acc
    STZ bas_acc+1
@for_got_step:
    ; Check stack overflow
    LDA bas_fsp
    CMP #BAS_MAX_FOR
    jcs @for_ov
    ; Compute offset = fsp * 9
    LDA bas_fsp
    ASL
    ASL
    ASL
    CLC
    ADC bas_fsp
    TAX
    ; A colon starts an inline body; otherwise the body starts next line.
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #':'
    BEQ @for_inline
    LDA bas_lp
    PHA
    LDA bas_lp+1
    PHA
    JSR _bas_next_line
    LDA bas_lp
    STA bas_for_stk+5,X
    LDA bas_lp+1
    STA bas_for_stk+6,X
    PLA
    STA bas_lp+1
    PLA
    STA bas_lp
    BRA @for_body_saved
@for_inline:
    LDA bas_lp
    STA bas_for_stk+7,X
    LDA bas_lp+1
    STA bas_for_stk+8,X
    LDA bas_ip
    STA bas_rhs
    LDA bas_ip+1
    STA bas_rhs+1
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    LDA bas_ip
    STA bas_for_stk+5,X
    LDA bas_ip+1
    STA bas_for_stk+6,X
    LDA bas_rhs
    STA bas_ip
    LDA bas_rhs+1
    STA bas_ip+1
    LDA bas_for_var
    ORA #$80
    STA bas_for_var
    BRA @for_body_saved
@for_body_saved:
    ; Push entry to bas_for_stk[X]
    LDA bas_for_var
    STA bas_for_stk,X   ; var_id
    LDA bas_tmp2
    STA bas_for_stk+1,X   ; to_lo
    LDA bas_tmp2+1
    STA bas_for_stk+2,X   ; to_hi
    LDA bas_acc
    STA bas_for_stk+3,X   ; step_lo
    LDA bas_acc+1
    STA bas_for_stk+4,X   ; step_hi
    INC bas_fsp
    CLC
    RTS   ; advance normally into body
@for_err:
    LDA #<str_syntax
    LDX #>str_syntax
    JSR _acia_print_nl
    CLC
    RTS
@for_ov:
    LDA #<str_for_ov
    LDX #>str_for_ov
    JSR _acia_print_nl
    CLC
    RTS

; --- NEXT ---
_bas_stmt_next:
    ; Skip optional var name (we always use top of stack)
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'A'
    BCC @nx_check
    CMP #'Z'+1
    BCS @nx_check
    JSR _bas_skip_ip
@nx_check:
    LDA bas_fsp
    jeq @nx_err
    ; Top-of-stack offset = (fsp-1)*9
    LDA bas_fsp
    DEA                 ; OPRAVA 4: DEC -> DEA (pro 65C02)
    STA bas_tmp         ; temp = fsp-1
    ASL
    ASL
    ASL                 ; temp*8
    CLC
    ADC bas_tmp         ; temp*8 + temp = temp*9
    TAX
    ; Load var_id, get current var value
    LDA bas_for_stk,X
    AND #$7F
    STA bas_tmp   ; var_id
    LDA bas_tmp
    ASL
    TAY
    LDA bas_vars,Y
    STA bas_acc
    LDA bas_vars+1,Y
    STA bas_acc+1
    ; Add step
    LDA bas_acc
    CLC
    ADC bas_for_stk+3,X
    STA bas_acc
    LDA bas_acc+1
    ADC bas_for_stk+4,X
    STA bas_acc+1
    ; Store new value
    LDA bas_tmp
    PHX
    JSR _bas_set_var
    PLX

    ; OPRAVA 3: Znaménkové porovnání mezí
    LDA bas_for_stk+4,X
    BMI @nx_neg_step

@nx_pos_step:
    ; Positive step: done if bas_acc > to (které znamená 'to < bas_acc')
    LDA bas_for_stk+1,X
    CMP bas_acc
    LDA bas_for_stk+2,X
    SBC bas_acc+1
    BVC @nx_ps_nv
    EOR #$80
@nx_ps_nv:
    BMI @nx_done
    BRA @nx_cont

@nx_neg_step:
    ; Negative step: done if bas_acc < to
    LDA bas_acc
    CMP bas_for_stk+1,X
    LDA bas_acc+1
    SBC bas_for_stk+2,X
    BVC @nx_ns_nv
    EOR #$80
@nx_ns_nv:
    BMI @nx_done

@nx_cont:
    ; Inline loops resume inside the current line; other loops resume next line.
    LDA bas_for_stk,X
    BMI @nx_inline
    LDA bas_for_stk+5,X
    STA bas_lp
    LDA bas_for_stk+6,X
    STA bas_lp+1
    SEC
    RTS
@nx_inline:
    LDA bas_for_stk+7,X
    STA bas_lp
    LDA bas_for_stk+8,X
    STA bas_lp+1
    LDA bas_for_stk+5,X
    STA bas_ip
    LDA bas_for_stk+6,X
    STA bas_ip+1
    LDA #1
    STA bas_inline_jump
    SEC
    RTS
@nx_done:
    DEC bas_fsp
    CLC
    RTS
@nx_err:
    LDA #<str_next_wo
    LDX #>str_next_wo
    JSR _acia_print_nl
    CLC
    RTS

; --- WHILE: WHILE expr ---
_bas_stmt_while_fix:
    LDA bas_ip
    STA bas_tmp2
    LDA bas_ip+1
    STA bas_tmp2+1
    JSR _bas_expr
    LDA bas_acc
    ORA bas_acc+1
    BEQ @whlf_skip
    ; True: compute body lp
    LDA bas_wsp
    CMP #BAS_MAX_WHL
    BCS @whlf_ov
    LDA bas_lp
    PHA
    LDA bas_lp+1
    PHA
    JSR _bas_next_line       ; bas_lp → next line (body)
    LDA bas_lp
    STA bas_rhs
    LDA bas_lp+1
    STA bas_rhs+1   ; save body lp
    PLA
    STA bas_lp+1
    PLA
    STA bas_lp   ; restore WHILE lp
    ; Push entry
    LDA bas_wsp
    ASL
    ASL
    TAX
    LDA bas_tmp2
    STA bas_whl_stk,X
    LDA bas_tmp2+1
    STA bas_whl_stk+1,X
    LDA bas_rhs
    STA bas_whl_stk+2,X
    LDA bas_rhs+1
    STA bas_whl_stk+3,X
    INC bas_wsp
    CLC
    RTS   ; advance into body
@whlf_skip:
    JMP _bas_skip_to_wend
@whlf_ov:
    LDA #<str_whl_ov
    LDX #>str_whl_ov
    JSR _acia_print_nl
    CLC
    RTS

; --- WEND ---
_bas_stmt_wend:
    LDA bas_wsp
    BEQ @wend_err
    LDA bas_wsp
    DEA                 ; OPRAVA 4: DEC -> DEA (pro 65C02)
    ASL
    ASL
    TAX   ; offset = (wsp-1)*4
    ; Save current bas_ip, set to condition ptr
    LDA bas_ip
    PHA
    LDA bas_ip+1
    PHA
    LDA bas_whl_stk,X
    STA bas_ip
    LDA bas_whl_stk+1,X
    STA bas_ip+1
    JSR _bas_expr           ; re-evaluate condition → bas_acc
    PLA
    STA bas_ip+1
    PLA
    STA bas_ip
    LDA bas_acc
    ORA bas_acc+1
    BEQ @wend_false
    ; True: jump to body
    LDA bas_whl_stk+2,X
    STA bas_lp
    LDA bas_whl_stk+3,X
    STA bas_lp+1
    SEC
    RTS
@wend_false:
    DEC bas_wsp
    CLC
    RTS
@wend_err:
    LDA #<str_wend_wo
    LDX #>str_wend_wo
    JSR _acia_print_nl
    CLC
    RTS

; --- _bas_skip_to_wend: scan forward to matching WEND, set bas_lp after it ---
_bas_skip_to_wend:
    LDA #1
    STA bas_tmp   ; nesting depth
@stw_next:
    JSR _bas_next_line
    LDA (bas_lp)
    BNE @stw_chk
    LDY #1
    LDA (bas_lp),Y
    BEQ @stw_eof
@stw_chk:
    JSR _bas_line_to_ip
    JSR _bas_skip_spaces
    ; Check WHILE → depth++
    bas_check_keyword kw_while
    BCS @stw_chk_wend
    INC bas_tmp
    BRA @stw_next
@stw_chk_wend:
    ; Re-setup bas_ip for WEND check (check_kw didn't match, bas_ip unchanged)
    bas_check_keyword kw_wend
    BCS @stw_next   ; not WEND
    DEC bas_tmp
    BNE @stw_next   ; depth>0, keep going
    ; Found matching WEND — advance past it
    JSR _bas_next_line
    SEC
    RTS
@stw_eof:
    LDA #<str_wend_wo
    LDX #>str_wend_wo
    JSR _acia_print_nl
    JSR _bas_go_end
    SEC
    RTS

; --- GOTO ---
_bas_stmt_goto:
    JSR _bas_skip_spaces
    JSR _bas_parse_num
    JSR _bas_acc_to_tmp
    JSR _bas_find_line
    BCC @gt_ok
    LDA #<str_undef
    LDX #>str_undef
    JSR _acia_print_nl
    JSR _bas_go_end
@gt_ok:
    SEC
    RTS

; --- GOSUB ---
_bas_stmt_gosub:
    LDA bas_gsp
    CMP #BAS_MAX_GSB
    BCS @gsb_ov
    ; OPRAVA 1: Zpracujeme cílové číslo řádku jako první
    JSR _bas_skip_spaces
    JSR _bas_parse_num
    JSR _bas_acc_to_tmp
    JSR _bas_push_gosub
    JSR _bas_find_line
    BCC @gsb_ok
    LDA #<str_undef
    LDX #>str_undef
    JSR _acia_print_nl
    JSR _bas_go_end
@gsb_ok:
    SEC
    RTS
@gsb_ov:
    LDA #<str_gsb_ov
    LDX #>str_gsb_ov
    JSR _acia_print_nl
    CLC
    RTS

_bas_push_gosub:
    LDA bas_gsp
    ASL
    ASL
    TAX
    LDA bas_lp
    STA bas_gsb_stk,X
    LDA bas_lp+1
    STA bas_gsb_stk+1,X
    LDA bas_ip
    STA bas_gsb_stk+2,X
    LDA bas_ip+1
    STA bas_gsb_stk+3,X
    INC bas_gsp
    RTS

; --- RETURN ---
_bas_stmt_return:
    LDA bas_gsp
    BEQ @ret_err
    DEC bas_gsp
    LDA bas_gsp
    ASL
    ASL
    TAX
    LDA bas_gsb_stk,X
    STA bas_lp
    LDA bas_gsb_stk+1,X
    STA bas_lp+1
    LDA bas_gsb_stk+2,X
    STA bas_ip
    LDA bas_gsb_stk+3,X
    STA bas_ip+1
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #':'
    BNE @ret_next_line
    JSR _bas_skip_ip
    LDA #1
    STA bas_inline_jump
    SEC
    RTS
@ret_next_line:
    JSR _bas_next_line
    SEC
    RTS
@ret_err:
    LDA #<str_ret_wo
    LDX #>str_ret_wo
    JSR _acia_print_nl
    CLC
    RTS

; --- END ---
_bas_stmt_end:
    STZ bas_cont_valid
    JSR _bas_go_end
    SEC
    RTS

; --- STOP ---
_bas_stmt_stop:
    LDA bas_run_active
    BNE @stop_run
    LDA #<str_no_cont
    LDX #>str_no_cont
    JSR _acia_print_nl
    CLC
    RTS
@stop_run:
    LDA bas_lp
    STA bas_cont_lp
    LDA bas_lp+1
    STA bas_cont_lp+1
    LDA bas_ip
    STA bas_cont_ip
    LDA bas_ip+1
    STA bas_cont_ip+1
    LDA #1
    STA bas_cont_valid
    STA bas_stopped
    LDA #<str_break
    LDX #>str_break
    JSR _acia_puts
    LDY #0
    LDA (bas_lp),Y
    STA bas_acc
    LDY #1
    LDA (bas_lp),Y
    STA bas_acc+1
    JSR _bas_print_uint
    JSR _acia_put_newline
    CLC
    RTS

_bas_continue:
    LDA bas_cont_valid
    BNE @cont_ok
    LDA #<str_no_cont
    LDX #>str_no_cont
    JSR _acia_print_nl
    CLC
    RTS
@cont_ok:
    LDA bas_cont_lp
    STA bas_lp
    LDA bas_cont_lp+1
    STA bas_lp+1
    LDA bas_cont_ip
    STA bas_ip
    LDA bas_cont_ip+1
    STA bas_ip+1
    STZ bas_cont_valid
    STZ bas_stopped
    LDA #1
    STA bas_run_active
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #':'
    BNE @cont_next_line
    JSR _bas_skip_ip
    LDA #1
    STA bas_inline_jump
    JMP _bas_run_loop
@cont_next_line:
    JSR _bas_next_line
    JMP _bas_run_loop

; --- POKE addr, val ---
_bas_stmt_poke:
    JSR _bas_expr           ; Vypočítá adresu -> výsledek v bas_acc
    LDA bas_acc
    PHA                     ; Uloží dolní bajt adresy na zásobník
    LDA bas_acc+1
    PHA                     ; Uloží horní bajt adresy na zásobník

    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @pk_err_stack
    JSR _bas_skip_ip        ; Přeskočí čárku
    
    JSR _bas_skip_spaces
    JSR _bas_expr           ; Vypočítá hodnotu -> výsledek v bas_acc

    ; Teď musíme bezpečně přenést hodnotu z bas_acc do paměti,
    ; ale nejdřív obnovit adresu ze zásobníku.
    LDA bas_acc             ; Hodnotu z výrazu načteme z bas_acc
    TAY                     ; Schováme si hodnotu k zápisu do registru Y
    PLA
    STA bas_tmp+1           ; Obnovíme horní bajt adresy
    PLA
    STA bas_tmp             ; Obnovíme dolní bajt adresy

    TYA                     ; Hodnotu k zápisu dáme zpět do A
    STA (bas_tmp)           ; PROVEDEME ZÁPIS NA SPRÁVNOU ADRESU
    RTS

@pk_err_stack:
    PLA                     ; Vyčistit zásobník v případě chyby
    PLA
@pk_err:
    LDA #<str_syntax
    LDX #>str_syntax
    JMP _acia_print_nl

; --- READ var ---
_bas_stmt_read:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'A'
    jcc @read_arg_err
    CMP #'Z'+1
    jcs @read_arg_err
    SEC
    SBC #'A'
    STA bas_for_var
    JSR _bas_skip_ip
@read_save_exec:
    LDA bas_ip
    STA bas_read_ip
    LDA bas_ip+1
    STA bas_read_ip+1
    LDA bas_lp
    STA bas_read_lp
    LDA bas_lp+1
    STA bas_read_lp+1

    LDA bas_data_state
    BEQ @read_find_line

    LDA bas_data_lp
    STA bas_lp
    LDA bas_data_lp+1
    STA bas_lp+1
    LDA bas_data_ip
    STA bas_ip
    LDA bas_data_ip+1
    STA bas_ip+1
    BRA @read_parse

@read_find_line:
    LDA bas_data_lp
    STA bas_lp
    LDA bas_data_lp+1
    STA bas_lp+1
    LDA (bas_lp)
    BNE @read_line
    LDY #1
    LDA (bas_lp),Y
    jeq @read_out
@read_line:
    JSR _bas_line_to_ip
    JSR _bas_skip_spaces
    bas_check_keyword kw_data
    BCC @read_parse

@read_next_line:
    JSR _bas_next_line
    LDA bas_lp
    STA bas_data_lp
    LDA bas_lp+1
    STA bas_data_lp+1
    STZ bas_data_state
    BRA @read_find_line

@read_parse:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'$'
    BEQ @read_parse_number
    CMP #'0'
    jcc @read_syntax
    CMP #'9'+1
    jcs @read_syntax
@read_parse_number:
    JSR _bas_parse_num
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BEQ @read_more_items
    CMP #':'
    BEQ @read_done_line
    LDA (bas_ip)
    BNE @read_syntax
@read_done_line:
    JSR _bas_next_line
    LDA bas_lp
    STA bas_data_lp
    LDA bas_lp+1
    STA bas_data_lp+1
    STZ bas_data_state
    BRA @read_store_var
@read_more_items:
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    LDA bas_ip
    STA bas_data_ip
    LDA bas_ip+1
    STA bas_data_ip+1
    LDA bas_lp
    STA bas_data_lp
    LDA bas_lp+1
    STA bas_data_lp+1
    LDA #1
    STA bas_data_state
@read_store_var:
    LDA bas_for_var
    JSR _bas_set_var
    LDA bas_read_lp+1
    STA bas_lp+1
    LDA bas_read_lp
    STA bas_lp
    LDA bas_read_ip+1
    STA bas_ip+1
    LDA bas_read_ip
    STA bas_ip
    CLC
    RTS

@read_syntax:
    LDA #<str_syntax
    LDX #>str_syntax
    BRA @read_error
@read_out:
    LDA #<str_out_data
    LDX #>str_out_data
@read_error:
    JSR _acia_print_nl
    JSR _bas_go_end
    SEC
    RTS
@read_arg_err:
    LDA #<str_syntax
    LDX #>str_syntax
    JSR _acia_print_nl
    JSR _bas_go_end
    SEC
    RTS

; ============================================================
; Expression evaluator
; ============================================================

; Logical operators have lower precedence than comparisons; AND binds tighter
; than OR, matching the integer bitwise behavior used by classic BASIC.
_bas_expr:
    JSR _bas_and
@or_loop:
    bas_check_keyword kw_or
    BCS @or_done
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_and
    PLA
    ORA bas_acc+1
    STA bas_acc+1
    PLA
    ORA bas_acc
    STA bas_acc
    BRA @or_loop
@or_done:
    RTS

_bas_and:
    JSR _bas_compare
@and_loop:
    bas_check_keyword kw_and
    BCS @and_done
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_compare
    PLA
    AND bas_acc+1
    STA bas_acc+1
    PLA
    AND bas_acc
    STA bas_acc
    BRA @and_loop
@and_done:
    RTS

; Comparisons =, <>, <, >, <=, >=
_bas_compare:
    JSR _bas_addsub
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    BEQ @eq
    CMP #'<'
    BEQ @lt
    CMP #'>'
    BEQ @gt
    RTS
@eq:
    JSR _bas_skip_ip
    LDA #2
    BRA @eval
@lt:
    JSR _bas_skip_ip
    LDA (bas_ip)
    CMP #'>'
    BEQ @ne
    CMP #'='
    BEQ @le
    LDA #1
    BRA @eval
@ne:
    JSR _bas_skip_ip
    LDA #5
    BRA @eval
@le:
    JSR _bas_skip_ip
    LDA #3
    BRA @eval
@gt:
    JSR _bas_skip_ip
    LDA (bas_ip)
    CMP #'='
    BEQ @ge
    LDA #4
    BRA @eval
@ge:
    JSR _bas_skip_ip
    LDA #6
@eval:
    PHA                     ; accepted relations: less=1, equal=2, greater=4
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_addsub
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    LDA bas_rhs
    CMP bas_acc
    BNE @different
    LDA bas_rhs+1
    CMP bas_acc+1
    BEQ @equal
@different:
    LDA bas_rhs
    CMP bas_acc
    LDA bas_rhs+1
    SBC bas_acc+1
    BVC @signed
    EOR #$80
@signed:
    BMI @less
    LDA #4
    BRA @result
@less:
    LDA #1
    BRA @result
@equal:
    LDA #2
@result:
    STA bas_tmp
    PLA
    AND bas_tmp
    BEQ _bas_cmp_false
_bas_cmp_true:
    LDA #1
    STA bas_acc
    STZ bas_acc+1
    RTS
_bas_cmp_false:
    LDA #0
    STA bas_acc
    STA bas_acc+1
    RTS

; Level 1: add/subtract
_bas_addsub:
    JSR _bas_muldiv
@as_loop:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'+'
    BEQ @as_add
    CMP #'-'
    BEQ @as_sub
    RTS
@as_add:
    JSR _bas_skip_ip
@as_ar:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_muldiv
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    LDA bas_rhs
    CLC
    ADC bas_acc
    STA bas_acc
    LDA bas_rhs+1
    ADC bas_acc+1
    STA bas_acc+1
    BRA @as_loop
@as_sub:
    JSR _bas_skip_ip
@as_sr:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_muldiv
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    LDA bas_rhs
    SEC
    SBC bas_acc
    STA bas_acc
    LDA bas_rhs+1
    SBC bas_acc+1
    STA bas_acc+1
    BRA @as_loop

; Level 2: multiply/divide
_bas_muldiv:
    STZ bas_rnd_frac
    JSR _bas_power
@md_loop:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'*'
    BEQ @md_mul
    CMP #'/'
    BEQ @md_div
    STZ bas_rnd_frac
    RTS
@md_mul:
    JSR _bas_skip_ip
@md_mr:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    LDA bas_rnd_frac
    PHA
    STZ bas_rnd_frac
    JSR _bas_power
    LDA bas_rnd_frac
    STA bas_frac_right
    JSR _bas_acc_to_tmp
    PLA
    STA bas_frac_left
    PLA
    STA bas_acc+1
    PLA
    STA bas_acc
    LDA bas_frac_left
    ORA bas_frac_right
    BEQ @md_mul_integer
    LDA bas_frac_left
    BNE @md_mul_scaled
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    LDA bas_tmp
    STA bas_acc
    LDA bas_tmp+1
    STA bas_acc+1
    PLA
    STA bas_tmp+1
    PLA
    STA bas_tmp
@md_mul_scaled:
    JSR _bas_mul16_high
    STZ bas_rnd_frac
    JMP @md_loop
@md_mul_integer:
    JSR _bas_mul16
    STZ bas_rnd_frac
    JMP @md_loop
@md_div:
    JSR _bas_skip_ip
@md_dr:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_power
    JSR _bas_acc_to_tmp
    PLA
    STA bas_acc+1
    PLA
    STA bas_acc
    JSR _bas_div16
    JMP @md_loop

; Level 3: exponentiation, right associative
_bas_power:
    JSR _bas_primary
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'^'
    BNE @done
    JSR _bas_skip_ip
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_power
    LDA bas_acc+1
    BMI @range
    STA bas_pow_exp+1
    LDA bas_acc
    STA bas_pow_exp
    PLA
    STA bas_pow_base+1
    PLA
    STA bas_pow_base
    LDA #1
    STA bas_acc
    STZ bas_acc+1
@loop:
    LDA bas_pow_exp
    ORA bas_pow_exp+1
    BEQ @done
    LDA bas_pow_base
    STA bas_tmp
    LDA bas_pow_base+1
    STA bas_tmp+1
    JSR _bas_mul16
    LDA bas_pow_exp
    BNE @dec_low
    DEC bas_pow_exp+1
@dec_low:
    DEC bas_pow_exp
    BRA @loop
@range:
    JMP _bas_abort_range
@done:
    RTS

; Level 4: primary
_bas_primary:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    ; Unary minus
    CMP #'-'
    BNE @pr_not_neg
    JSR _bas_skip_ip
@pr_neg:
    JSR _bas_primary
    JSR _bas_neg_acc
    RTS
@pr_not_neg:
    ; Parenthesis
    CMP #'('
    BNE @pr_not_paren
    JSR _bas_skip_ip
@pr_pe:
    JSR _bas_expr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    BNE @pr_pok
    JSR _bas_skip_ip
@pr_pok:
    RTS
@pr_not_paren:
    bas_check_keyword kw_ticks
    BCS @pr_not_ticks
    LDA (bas_ip)
    CMP #'('
    jne _bas_syntax_error
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_syntax_error
    JSR _bas_skip_ip
    JSR _tick_read
    STA bas_acc
    STX bas_acc+1
    RTS
@pr_not_ticks:
    bas_check_keyword kw_len
    BCS @pr_not_len
    LDA #0
    JMP _bas_parse_string_number
@pr_not_len:
    bas_check_keyword kw_asc
    BCS @pr_not_asc
    LDA #1
    JMP _bas_parse_string_number
@pr_not_asc:
    bas_check_keyword kw_int
    BCS @pr_not_int
    JMP _bas_parse_int
@pr_not_int:
    bas_check_keyword kw_rnd
    BCS @pr_not_rnd
    JMP _bas_parse_rnd
@pr_not_rnd:
    ; PEEK
    bas_check_keyword kw_peek
    BCS @pr_not_peek
    LDA (bas_ip)
    CMP #'('
    BNE @pr_peek_e
    JSR _bas_skip_ip
@pr_pk:
    JSR _bas_expr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    BNE @pr_peek_e
    JSR _bas_skip_ip
@pr_pk2:
    JSR _bas_acc_to_tmp
    LDA (bas_tmp)
    STA bas_acc
    STZ bas_acc+1
    RTS
@pr_peek_e:
    LDA #<str_syntax
    LDX #>str_syntax
    JSR _acia_print_nl
    STZ bas_acc
    STZ bas_acc+1
    RTS
@pr_not_peek:
    ; One- or two-letter numeric variable
    LDA (bas_ip)
    CMP #'A'
    BCC @pr_num
    CMP #'Z'+1
    BCS @pr_num
    JSR _bas_parse_var_index
    BCS @pr_num
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    BNE @pr_scalar
    JSR _bas_array_ref
    LDY #0
    LDA (bas_array_ptr),Y
    STA bas_acc
    INY
    LDA (bas_array_ptr),Y
    STA bas_acc+1
    RTS
@pr_scalar:
    JMP _bas_get_var_index
@pr_num:
    JMP _bas_parse_num

_bas_parse_string_number:
    PHA
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    JSR _bas_skip_spaces
    JSR _bas_is_string_expr
    jcs _bas_abort_syntax
    JSR _bas_parse_string_expr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_abort_syntax
    JSR _bas_skip_ip
    PLA
    BNE @asc
    LDA bas_str_len
    BRA @result
@asc:
    LDA bas_str_len
    jeq _bas_abort_range
    LDA (bas_string_ptr)
@result:
    STA bas_acc
    STZ bas_acc+1
    RTS

_bas_parse_int:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    jne _bas_syntax_error
    JSR _bas_skip_ip
    JSR _bas_expr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_syntax_error
    JSR _bas_skip_ip
    RTS

_bas_parse_rnd:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    jne _bas_syntax_error
    JSR _bas_skip_ip
    JSR _bas_expr
    JSR _bas_acc_to_tmp
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_syntax_error
    JSR _bas_skip_ip
    JSR _bas_random_next
    LDA bas_tmp+1
    BNE @rnd_not_one
    LDA bas_tmp
    CMP #1
    BEQ @rnd_fraction
@rnd_not_one:
    LDA bas_tmp+1
    BMI @rnd_fraction
    LDA bas_tmp
    ORA bas_tmp+1
    BEQ @rnd_fraction
    JSR _bas_mul16_high
    STZ bas_rnd_frac
    RTS
@rnd_fraction:
    LDA #1
    STA bas_rnd_frac
    RTS

_bas_random_next:
    LDA bas_rng
    AND #1
    BEQ @rng_shift
    LSR bas_rng+1
    ROR bas_rng
    LDA bas_rng+1
    EOR #$B4
    STA bas_rng+1
    BRA @rng_done
@rng_shift:
    LSR bas_rng+1
    ROR bas_rng
@rng_done:
    LDA bas_rng
    STA bas_acc
    LDA bas_rng+1
    STA bas_acc+1
    RTS

; ============================================================
; _bas_parse_num — parse decimal (or $hex) integer at bas_ip → bas_acc
; ============================================================
_bas_parse_num:
    STZ bas_acc
    STZ bas_acc+1
    LDA (bas_ip)
    CMP #'$'
    BEQ _bas_parse_hex
    CMP #'0'
    BNE @pn
    LDY #1
    LDA (bas_ip),Y
    CMP #'B'
    BEQ _bas_parse_bin
@pn:
    LDA (bas_ip)
    CMP #'0'
    BCC @pn_done
    CMP #'9'+1
    BCS @pn_done
    SEC
    SBC #'0'
    PHA
    ; acc * 10 = acc*8 + acc*2
    ASL bas_acc
    ROL bas_acc+1   ; *2
    JSR _bas_acc_to_tmp
    ASL bas_acc
    ROL bas_acc+1   ; *4
    ASL bas_acc
    ROL bas_acc+1   ; *8
    LDA bas_acc
    CLC
    ADC bas_tmp
    STA bas_acc
    LDA bas_acc+1
    ADC bas_tmp+1
    STA bas_acc+1   ; *10
    PLA
    CLC
    ADC bas_acc
    STA bas_acc
    BCC @pn_ni
    INC bas_acc+1
@pn_ni:
    INC bas_ip
    BNE @pn
    INC bas_ip+1
    BRA @pn
@pn_done: RTS

_bas_parse_bin:
    JSR _bas_skip_ip
@pb_prefix:
    JSR _bas_skip_ip
@pb_loop:
    LDA (bas_ip)
    CMP #'0'
    BCC @pb_done
    CMP #'1'+1
    BCS @pb_done
    ASL bas_acc
    ROL bas_acc+1
    LDA (bas_ip)
    CMP #'1'
    BNE @pb_next
    INC bas_acc
@pb_next:
    INC bas_ip
    BNE @pb_loop
    INC bas_ip+1
    BRA @pb_loop
@pb_done:
    RTS

; ============================================================
; _bas_parse_hex — parse $XXXX hex literal at bas_ip → bas_acc
; Called from _bas_parse_num when '$' detected; bas_acc already zero
; ============================================================
_bas_parse_hex:
    INC bas_ip          ; skip '$'
    BNE @ph_loop
    INC bas_ip+1
@ph_loop:
    LDA (bas_ip)
    CMP #'0'
    BCC @ph_done
    CMP #'9'+1
    BCC @ph_digit
    CMP #'A'
    BCC @ph_done
    CMP #'F'+1
    BCS @ph_done
    SEC
    SBC #'A'-10         ; A-F → 10-15
    BRA @ph_got
@ph_digit:
    SEC
    SBC #'0'            ; 0-9 → 0-9
@ph_got:
    PHA
    ASL bas_acc         ; acc <<= 4
    ROL bas_acc+1
    ASL bas_acc
    ROL bas_acc+1
    ASL bas_acc
    ROL bas_acc+1
    ASL bas_acc
    ROL bas_acc+1
    PLA
    CLC
    ADC bas_acc
    STA bas_acc
    BCC @ph_ni
    INC bas_acc+1
@ph_ni:
    INC bas_ip
    BNE @ph_loop
    INC bas_ip+1
    BRA @ph_loop
@ph_done: RTS

; ============================================================
; Variable helpers
; ============================================================
_bas_parse_var_index:       ; parse A-Z or AA-ZZ; C=0 valid, index in bas_var_index
    LDA (bas_ip)
    CMP #'A'
    BCC @vi_bad
    CMP #'Z'+1
    BCS @vi_bad
    SEC
    SBC #'A'
    STA bas_var_first
    JSR _bas_skip_ip
@vi_second:
    LDA (bas_ip)
    CMP #'A'
    BCC @vi_single
    CMP #'Z'+1
    BCS @vi_single
    SEC
    SBC #'A'
    STA bas_var_second
    JSR _bas_skip_ip
@vi_pair:
    LDA bas_var_first
    STA bas_acc
    STZ bas_acc+1
    LDA #26
    STA bas_tmp
    STZ bas_tmp+1
    JSR _bas_mul16
    LDA bas_acc
    CLC
    ADC #26
    STA bas_acc
    BCC @vi_add_second
    INC bas_acc+1
@vi_add_second:
    CLC
    LDA bas_acc
    ADC bas_var_second
    STA bas_var_index
    LDA bas_acc+1
    ADC #0
    STA bas_var_index+1
    CLC
    RTS
@vi_single:
    LDA bas_var_first
    STA bas_var_index
    STZ bas_var_index+1
    CLC
    RTS
@vi_bad:
    SEC
    RTS

_bas_get_var_by_id:     ; A = var index 0-25 → bas_acc
    ASL
    TAX
    LDA bas_vars,X
    STA bas_acc
    LDA bas_vars+1,X
    STA bas_acc+1
    RTS

_bas_get_var_index:
    JSR _bas_var_address
    LDY #0
    LDA (bas_tmp),Y
    STA bas_acc
    INY
    LDA (bas_tmp),Y
    STA bas_acc+1
    RTS

_bas_set_var:           ; A = var index 0-25, store bas_acc
    ASL
    TAX
    LDA bas_acc
    STA bas_vars,X
    LDA bas_acc+1
    STA bas_vars+1,X
    RTS

_bas_set_var_index:
    JSR _bas_var_address
    LDY #0
    LDA bas_acc
    STA (bas_tmp),Y
    INY
    LDA bas_acc+1
    STA (bas_tmp),Y
    RTS

_bas_var_address:
    LDA bas_var_index
    ASL
    STA bas_tmp
    LDA bas_var_index+1
    ROL
    STA bas_tmp+1
    CLC
    LDA bas_tmp
    ADC #<bas_vars
    STA bas_tmp
    LDA bas_tmp+1
    ADC #>bas_vars
    STA bas_tmp+1
    RTS

; ============================================================
; _bas_print_int — signed decimal from bas_acc
; ============================================================
_bas_print_int:
    LDA bas_acc+1
    BPL _bas_print_uint
    LDA #'-'
    JSR _bas_output_putc
    JSR _bas_neg_acc
    ; fall through

; ============================================================
; _bas_print_uint — unsigned decimal from bas_acc
; ============================================================
_bas_print_uint:
    ; Copy to bas_tmp for digit extraction (preserves bas_acc)
    JSR _bas_acc_to_tmp
    LDX #0
@pu_loop:
    JSR _bas_div10_tmp      ; bas_tmp /= 10, remainder → A
    PHA
    INX
    LDA bas_tmp
    ORA bas_tmp+1
    BNE @pu_loop
@pu_print:
    PLA
    ORA #'0'
    JSR _bas_output_putc
    DEX
    BNE @pu_print
    RTS

; _bas_div10_tmp — bas_tmp / 10 → quotient in bas_tmp, remainder in A
; Uses bas_rhs as work area. Does NOT touch bas_acc.
_bas_div10_tmp:
    PHX
    STZ bas_rhs
    STZ bas_rhs+1
    LDX #16
@dt:
    ASL bas_tmp
    ROL bas_tmp+1
    ROL bas_rhs
    ROL bas_rhs+1
    LDA bas_rhs
    CMP #10
    LDA bas_rhs+1
    SBC #0
    BCC @dt_no
    LDA bas_rhs
    SEC
    SBC #10
    STA bas_rhs
    BCS @dt_hi
    DEC bas_rhs+1
@dt_hi:
    INC bas_tmp
    BNE @dt_no
    INC bas_tmp+1
@dt_no: DEX
BNE @dt
    LDA bas_rhs
    PLX
    RTS   ; remainder

; ============================================================
; _bas_mul16 — bas_acc × bas_tmp → bas_acc (low 16 bits)
; ============================================================
_bas_mul16:
    LDA #0
    STA bas_rhs
    STA bas_rhs+1
    LDX #16
@ml:
    LSR bas_tmp+1
    ROR bas_tmp
    BCC @ml_no
    LDA bas_rhs
    CLC
    ADC bas_acc
    STA bas_rhs
    LDA bas_rhs+1
    ADC bas_acc+1
    STA bas_rhs+1
@ml_no:
    ASL bas_acc
    ROL bas_acc+1
    DEX
    BNE @ml
    LDA bas_rhs
    STA bas_acc
    LDA bas_rhs+1
    STA bas_acc+1
    RTS

; Multiply a 16-bit fraction by an unsigned integer and return the high word.
; Used by RND(1)*N to compute a value in [0,N).
_bas_mul16_high:
    STZ bas_rhs
    STZ bas_rhs+1
    STZ bas_mul_hi
    STZ bas_tmp2
    STZ bas_tmp2+1
    LDX #16
@mh:
    LSR bas_tmp+1
    ROR bas_tmp
    BCC @mh_no_add
    LDA bas_rhs
    CLC
    ADC bas_acc
    STA bas_rhs
    LDA bas_rhs+1
    ADC bas_tmp2
    STA bas_rhs+1
    LDA bas_mul_hi
    ADC #0
    STA bas_mul_hi
    LDA bas_mul_hi+1
    ADC #0
    STA bas_mul_hi+1
@mh_no_add:
    ASL bas_acc
    ROL bas_tmp2
    DEX
    BNE @mh
    LDA bas_mul_hi
    STA bas_acc
    LDA bas_mul_hi+1
    STA bas_acc+1
    RTS

; ============================================================
; _bas_div16 — bas_acc / bas_tmp → quotient in bas_acc
; OPRAVA 2: Dělení nyní podporuje znaménka (Signed Division)
; ============================================================
_bas_div16:
    LDA bas_tmp
    ORA bas_tmp+1
    BNE @dv_chk_sign
    LDA #<str_divz
    LDX #>str_divz
    JSR _acia_print_nl
    STZ bas_acc
    STZ bas_acc+1
    RTS
@dv_chk_sign:
    ; Výsledné znaménko schováme na zásobník (XOR obou hodnot)
    LDA bas_acc+1
    EOR bas_tmp+1
    PHA

    ; Absolutní hodnota (bas_acc)
    LDA bas_acc+1
    BPL @dv_acc_pos
    JSR _bas_neg_acc
@dv_acc_pos:

    ; Absolutní hodnota (bas_tmp)
    LDA bas_tmp+1
    BPL @dv_tmp_pos
    LDA #0
    SEC
    SBC bas_tmp
    STA bas_tmp
    LDA #0
    SBC bas_tmp+1
    STA bas_tmp+1
@dv_tmp_pos:

    ; Vlastní Unsigned dělení
    LDA #0
    STA bas_rhs
    STA bas_rhs+1
    LDX #16
@dv:
    ASL bas_acc
    ROL bas_acc+1
    ROL bas_rhs
    ROL bas_rhs+1
    LDA bas_rhs
    CMP bas_tmp
    LDA bas_rhs+1
    SBC bas_tmp+1
    BCC @dv_no
    LDA bas_rhs
    SEC
    SBC bas_tmp
    STA bas_rhs
    LDA bas_rhs+1
    SBC bas_tmp+1
    STA bas_rhs+1
    INC bas_acc
    BNE @dv_no
    INC bas_acc+1
@dv_no:
    DEX
    BNE @dv

    ; Obnova znaménka výsledku ze zásobníku
    PLA
    BPL @dv_done
    JSR _bas_neg_acc
@dv_done:
    RTS

; ============================================================
; Program management helpers
; ============================================================
_bas_go_end:
    LDA bas_ep
    STA bas_lp
    LDA bas_ep+1
    STA bas_lp+1
    RTS

_bas_find_line:             ; find bas_tmp line → bas_lp, C=0 found
    JSR _bas_start_to_lp
@fl:
    LDA (bas_lp)
    BNE @fl_chk
    LDY #1
    LDA (bas_lp),Y
    BEQ @fl_no   ; sentinel
@fl_chk:
    LDA (bas_lp)
    CMP bas_tmp
    BNE @fl_nx
    LDY #1
    LDA (bas_lp),Y
    CMP bas_tmp+1
    BEQ @fl_yes
@fl_nx:
    JSR _bas_next_line
    BRA @fl
@fl_yes: CLC
RTS
@fl_no:  SEC
RTS

; ============================================================
; _bas_store_line — store/replace line from bas_ibuf
; bas_ibuf: decimal line number then text
; ============================================================
_bas_store_line:
    JSR _bas_ibuf_to_ip
    JSR _bas_parse_num                  ; line number → bas_acc
    LDA bas_acc
    STA bas_lnum
    LDA bas_acc+1
    STA bas_lnum+1
    JSR _bas_skip_spaces                ; skip spaces after number → bas_ip = text start

    ; _bas_find_line clobbers bas_ip (via _bas_next_line) — save it first
    LDA bas_ip
    PHA
    LDA bas_ip+1
    PHA
    ; Delete existing line with same number
    LDA bas_lnum
    STA bas_tmp
    LDA bas_lnum+1
    STA bas_tmp+1
    JSR _bas_find_line
    BCS @sl_no_del
    JSR _bas_del_at_lp                  ; removes line at bas_lp, updates bas_ep
@sl_no_del:
    PLA
    STA bas_ip+1
    PLA
    STA bas_ip                          ; restore text pointer in bas_ibuf
    ; If no text remains, just delete (bare line number = delete)
    LDA bas_ip
    STA bas_rhs
    LDA bas_ip+1
    STA bas_rhs+1
    LDA (bas_ip)
    jeq @sl_done

    ; Compute new_line_size = 2 + strlen(text) + 1
    LDY #0
@sl_len:
    LDA (bas_ip),Y
    BEQ @sl_len_done
    INY
    BRA @sl_len
@sl_len_done:
    INY
    INY
    INY   ; +2 lnum, +1 NUL
    TYA
    STA bas_tmp   ; size in bas_tmp (1 byte, max ~82)
    STZ bas_tmp+1

    ; Check space
    LDA bas_ep
    CLC
    ADC bas_tmp
    STA bas_acc
    LDA bas_ep+1
    ADC bas_tmp+1
    STA bas_acc+1
    LDA bas_acc+1
    CMP #>BAS_MAXEND
    jcs @sl_full
    LDA bas_acc+1
    CMP #>BAS_MAXEND
    jne @sl_fit
    LDA bas_acc
    CMP #<BAS_MAXEND
    jcs @sl_full
@sl_fit:
    ; Find insertion point (sorted): first line with lnum >= bas_lnum
    JSR _bas_start_to_lp
@sl_find:
    LDA (bas_lp)
    BNE @sl_fi_chk
    LDY #1
    LDA (bas_lp),Y
    BEQ @sl_ins   ; sentinel
@sl_fi_chk:
    ; Compare bas_lp line number vs bas_lnum
    LDY #1
    LDA (bas_lp),Y
    CMP bas_lnum+1
    BCC @sl_fi_next   ; this line < target: skip
    BNE @sl_ins       ; this line > target: insert here
    LDA (bas_lp)
    CMP bas_lnum
    BCS @sl_ins
@sl_fi_next:
    JSR _bas_next_line
    BRA @sl_find
@sl_ins:
    ; bas_lp = insertion point
    ; Shift bytes from [bas_lp .. bas_ep+1] forward by bas_tmp bytes (reverse copy)
    ; Count to move = bas_ep - bas_lp + 2 (sentinel is 2 bytes past bas_ep-1)
    ; Actually bas_ep points to first byte of sentinel (=0x00), so move [bas_lp..bas_ep+1]
    ; count = bas_ep - bas_lp + 2
    LDA bas_ep
    SEC
    SBC bas_lp
    STA bas_rhs
    LDA bas_ep+1
    SBC bas_lp+1
    STA bas_rhs+1
    LDA bas_rhs
    CLC
    ADC #2
    STA bas_rhs
    BCC @sl_mv
    INC bas_rhs+1
@sl_mv:
    ; src = bas_lp + count - 1  (high end of block)
    ; dst = src + bas_tmp
    LDA bas_lp
    CLC
    ADC bas_rhs
    STA bas_tmp2
    LDA bas_lp+1
    ADC bas_rhs+1
    STA bas_tmp2+1
    LDA bas_tmp2        ; proper 16-bit decrement (DEC doesn't affect carry)
    BNE @sl_dec_lo
    DEC bas_tmp2+1
@sl_dec_lo:
    DEC bas_tmp2        ; src = bas_lp+count-1
    ; dst = bas_tmp2 + bas_tmp (note bas_tmp2 used as src ptr, bas_acc as dst ptr)
    LDA bas_tmp2
    CLC
    ADC bas_tmp
    STA bas_acc
    LDA bas_tmp2+1
    ADC bas_tmp+1
    STA bas_acc+1
    ; Reverse copy: count bytes from src downward to dst
    ; Simple loop: copy bas_rhs (16-bit) bytes from bas_tmp2 to bas_acc, decrement both, decrement count
@sl_copy:
    LDA bas_rhs
    ORA bas_rhs+1
    BEQ @sl_copy_done
    ; Count-1 is already in bas_rhs after the loop
    LDA (bas_tmp2)
    STA (bas_acc)
    LDA bas_tmp2
    BNE @sl_ds
    DEC bas_tmp2+1
@sl_ds: DEC bas_tmp2
    LDA bas_acc
    BNE @sl_dd
    DEC bas_acc+1
@sl_dd: DEC bas_acc
    LDA bas_rhs
    BNE @sl_dc
    DEC bas_rhs+1
@sl_dc: DEC bas_rhs
    BRA @sl_copy
@sl_copy_done:
    ; Save line size — _bas_parse_num below clobbers bas_tmp
    LDA bas_tmp
    PHA
    ; Re-point bas_ip to bas_ibuf text (after line number + spaces)
    JSR _bas_ibuf_to_ip
    JSR _bas_parse_num
    JSR _bas_skip_spaces
    ; Write at bas_lp
    LDY #0
    LDA bas_lnum
    STA (bas_lp),Y
    INY
    LDA bas_lnum+1
    STA (bas_lp),Y
    INY
@sl_wtext:
    LDA (bas_ip)
    STA (bas_lp),Y
    BEQ @sl_wdone
    JSR _bas_skip_ip
@sl_wnxt: INY
BRA @sl_wtext
@sl_wdone:
    ; Update bas_ep — restore line size saved before re-parse
    PLA
    STA bas_tmp
    LDA bas_ep
    CLC
    ADC bas_tmp
    STA bas_ep
    BCC @sl_done
    INC bas_ep+1
@sl_done:
    CLC
    RTS
@sl_full:
    LDA #<str_pfull
    LDX #>str_pfull
    JSR _acia_print_nl
    SEC
    RTS

; ============================================================
; _bas_del_at_lp — delete line at bas_lp, update bas_ep
; Uses bas_tmp2 as src ptr, bas_rhs as count (forward copy)
; ============================================================
_bas_del_at_lp:
    ; Compute line size (2 + strlen + 1)
    LDA bas_lp
    CLC
    ADC #2
    STA bas_tmp2
    LDA bas_lp+1
    ADC #0
    STA bas_tmp2+1
@dl_scan:
    LDA (bas_tmp2)
    BEQ @dl_scan_done
    INC bas_tmp2
    BNE @dl_scan
    INC bas_tmp2+1
    BRA @dl_scan
@dl_scan_done:
    INC bas_tmp2
    BNE @dl_s2
    INC bas_tmp2+1   ; past NUL → src = next line
@dl_s2:
    ; line_size = bas_tmp2 - bas_lp
    LDA bas_tmp2
    SEC
    SBC bas_lp
    STA bas_rhs
    LDA bas_tmp2+1
    SBC bas_lp+1
    STA bas_rhs+1
    ; Count to copy = bas_ep - bas_tmp2 + 2 (sentinel)
    LDA bas_ep
    SEC
    SBC bas_tmp2
    STA bas_acc
    LDA bas_ep+1
    SBC bas_tmp2+1
    STA bas_acc+1
    LDA bas_acc
    CLC
    ADC #2
    STA bas_acc
    BCC @dl_copy
    INC bas_acc+1
@dl_copy:
    ; Forward copy: bas_tmp2 → bas_lp, bas_acc bytes
    LDA bas_acc
    ORA bas_acc+1
    BEQ @dl_done
    LDA (bas_tmp2)
    STA (bas_lp)
    INC bas_tmp2
    BNE @dl_nt
    INC bas_tmp2+1
@dl_nt:
    INC bas_lp
    BNE @dl_nl
    INC bas_lp+1
@dl_nl:
    LDA bas_acc
    BNE @dl_dc
    DEC bas_acc+1
@dl_dc: DEC bas_acc
BRA @dl_copy
@dl_done:
    ; Subtract line_size from bas_ep
    LDA bas_ep
    SEC
    SBC bas_rhs
    STA bas_ep
    LDA bas_ep+1
    SBC bas_rhs+1
    STA bas_ep+1
    ; Restore bas_lp (was advanced during copy — restore to original = bas_ep)
    ; Actually bas_lp was advanced to the position of old next line,
    ; which is now at the deletion point. Caller doesn't rely on bas_lp value.
    RTS

; ============================================================
; RODATA — strings and keywords
; ============================================================
.segment "RODATA"

str_bas_banner: .byte "P65 BASIC v1.3",0
str_bas_hint:   .byte "NEW LIST RUN LOAD SAVE SDLOAD SDSAVE CLEAR "
.if P65_ENABLE_AUTO
                .byte "AUTO "
.endif
.if P65_ENABLE_RENUM
                .byte "RENUM "
.endif
                .byte "CONT BYE",0
kw_bye:         .byte "BYE",0
str_bas_prompt: .byte "BASIC> ",0
str_ok:         .byte "OK",0
str_ready:      .byte "Ready.",0
str_saved:      .byte "Saved.",0
str_loaded:     .byte "Loaded.",0
str_sd_loaded:  .byte "Loaded from SD.",0
str_sd_saved:   .byte "Saved to SD.",0
str_sd_overwrite: .byte "File exists. Replace? (Y/N): ",0
str_sd_cancelled: .byte "Cancelled.",0
str_sd_error:   .byte "?SD ERROR",0
str_sd_path:    .byte "?SD PATH (ABSOLUTE 8.3)",0
str_file_args:  .byte "?FILE NAME (1-8 CHARS)",0
str_file_error: .byte "?BAD FILE OR RAMDISK FULL",0
str_file_missing: .byte "?FILE NOT FOUND",0
str_break:      .byte "Break in ",0
str_no_cont:    .byte "?CAN'T CONTINUE",0
.if P65_ENABLE_RENUM
str_renum_error: .byte "?RENUM ERROR",0
.endif
.if P65_ENABLE_AUTO
str_auto_error: .byte "?AUTO OVERFLOW",0
.endif
str_syntax:     .byte "?SYNTAX ERROR",0
str_out_data:   .byte "?OUT OF "
kw_data:        .byte "DATA",0
str_undef:      .byte "?UNDEFINED LINE",0
str_for_ov:     .byte "?FOR OVF",0
str_next_wo:    .byte "?NEXT WO "
kw_for:         .byte "FOR",0
str_whl_ov:     .byte "?WHILE OVF",0
str_wend_wo:    .byte "?WEND WO "
kw_while:       .byte "WHILE",0
str_gsb_ov:     .byte "?GOSUB OVF",0
str_ret_wo:     .byte "?RET WO "
kw_gosub:       .byte "GOSUB",0
str_divz:       .byte "?DIV/0",0
str_pfull:      .byte "?PROG FULL",0
str_range:      .byte "?RANGE ERROR",0
kw_sdload:      .byte "SDLOAD",0
kw_sdsave:      .byte "SDSAVE",0

.segment "ROMTAIL"
kw_new:    .byte "NEW",0
kw_list:   .byte "LIST",0
kw_run:    .byte "RUN",0
kw_load:   .byte "LOAD",0
kw_save:   .byte "SAVE",0
kw_clear:  .byte "CLEAR",0
kw_clr:    .byte "CLR",0
.if P65_ENABLE_AUTO
kw_auto:   .byte "AUTO",0
.endif
.if P65_ENABLE_RENUM
kw_renum:  .byte "RENUM",0
.endif
kw_cont:   .byte "CONT",0
kw_rem:    .byte "REM",0
kw_input:  .byte "INPUT",0
kw_get:    .byte "GET",0
kw_wait:   .byte "WAIT",0
kw_ticks:  .byte "TICKS",0
kw_let:    .byte "LET",0
kw_dim:    .byte "DIM",0
kw_if:     .byte "IF",0
.if P65_ENABLE_EXRAM
.segment "RODATA"
.endif
kw_then:   .byte "THEN",0
kw_step:   .byte "STEP",0
kw_next:   .byte "NEXT",0
kw_wend:   .byte "WEND",0
kw_goto:   .byte "GOTO",0
kw_stop:   .byte "STOP",0
kw_poke:   .byte "POKE",0
kw_peek:   .byte "PEEK",0
kw_len:    .byte "LEN",0
.segment "RODATA"
kw_return: .byte "RETURN",0
kw_asc:    .byte "ASC",0
kw_rnd:    .byte "RND",0
kw_and:    .byte "AND",0
kw_vprint: .byte "V"
kw_print:  .byte "PR"
kw_int:    .byte "INT",0
kw_vcls:   .byte "VCLS",0
kw_vcolor: .byte "VCOLOR",0
kw_vlocate:.byte "VLOCATE",0
kw_vput:   .byte "VPUT",0
kw_read:   .byte "READ",0
kw_to = kw_goto+2
kw_end = kw_wend+1
kw_or = kw_for+1