; appartus_basic.asm - P65 BASIC v1.2
;
; Integer BASIC for Project65 SBC with PicoVGA text output.
; Entry:  _basic_main  (called from OS shell via BASIC command)
; Return: caller (user typed BYE/EXIT)
;
; Program RAM:    $2000-$4FFF  (sorted lines, 12 KB)
; Program format: [lnum_lo][lnum_hi][text_NUL]...[0x00][0x00]  (sentinel)
;
; Direct commands: NEW LIST RUN LOAD SAVE CLEAR AUTO RENUM CONT BYE
; Statements:      PRINT VPRINT INPUT GET LET IF FOR NEXT WHILE WEND
;                  GOTO GOSUB RETURN END STOP POKE READ DATA REM
;                  VCLS VCOLOR VLOCATE VPUT CLR RUN
; Expressions:     + - * / AND OR  = <> < > <= >= PEEK INT RND
;                  vars(A-Z,AA-ZZ,A$-Z$) literals
;
; Operator precedence (low→high): OR → AND → compare → +/- → */ → primary
; Comparisons return 0 (false) or 1 (true), all 16-bit signed arithmetic.

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on
.macpack    longbranch

.include "../io.inc65"

.importzp   os_arg0, os_arg1, os_ptr
.importzp   rd_ptr, rd_idx, rd_tmp, rd_src, rd_dst
.importzp   rd_size_lo, rd_size_hi
.import     _rd_find, _rd_save, _rd_memcpy
.import     _acia_scan
.import     _picovga_putc, _picovga_clear, _picovga_color, _picovga_cursor

; ---------------------------------------------------------------------------
; Constants
; ---------------------------------------------------------------------------
BAS_START   = $2000     ; program RAM base
BAS_MAXEND  = $4F00     ; program RAM limit (~12 KB)
BAS_MAX_FOR = 8
BAS_MAX_WHL = 8
BAS_MAX_GSB = 8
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
; Zero page  ($54-$66) — free of cc65($00-$1F), ihex($36-$3F), OS($40-$53)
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

.exportzp bas_ip, bas_lp, bas_ep, bas_acc, bas_rhs, bas_tmp, bas_tmp2
.exportzp bas_fsp, bas_gsp, bas_wsp

; ---------------------------------------------------------------------------
; BSS — zeroed by crt0 at startup
; ---------------------------------------------------------------------------
.segment "BSS"

bas_vars:      .res 1404 ; 26 single-letter + 676 two-letter numeric variables
bas_str_vars:  .res 26   ; single-character string variables A$-Z$
bas_print_vga: .res 1
bas_print_suppress: .res 1
bas_if_type:   .res 1
bas_str_acc:   .res 1
bas_str_left:  .res 1
bas_str_cmp:   .res 1
bas_frac_left: .res 1
bas_frac_right:.res 1
bas_rnd_frac:  .res 1
bas_rng:       .res 2
bas_mul_hi:    .res 2
bas_var_index: .res 2
bas_var_first: .res 1
bas_var_second: .res 1
bas_vga_fg:    .res 1
bas_vga_x:     .res 1
bas_vga_y:     .res 1
bas_for_var:   .res 1    ; variable index currently being parsed by FOR
bas_for_stk:   .res 56   ; 8 × 7: var(1)+limit(2)+step(2)+body pointer(2)
bas_whl_stk:   .res 32   ; 8 × 4: cond_lo+hi(2)+body_lo+hi(2)
bas_gsb_stk:   .res 32   ; 8 × 4: line pointer + statement pointer
bas_ibuf:      .res 82   ; BASIC line input buffer (80 chars + NUL + 1)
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
bas_auto_active: .res 1
bas_auto_esc:  .res 1
bas_auto_next: .res 2
bas_auto_step: .res 2
bas_auto_digits: .res 5
bas_auto_digit_count: .res 1
bas_auto_len:  .res 1
bas_auto_offset: .res 1
bas_input_neg: .res 1
bas_filename:  .res 9
bas_file_size: .res 2
bas_file_entry: .res 2
bas_file_dst:  .res 2
bas_file_append: .res 1
bas_load_end:  .res 2
bas_last_line: .res 2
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

; ---------------------------------------------------------------------------
; CODE
; ---------------------------------------------------------------------------
.segment "CODE"
.export _basic_main

; ============================================================
; _basic_main — entry from OS shell
; ============================================================
_basic_main:
    LDA #$E1
    STA bas_rng
    LDA #$AC
    STA bas_rng+1
    STZ bas_print_vga
    STZ bas_print_suppress
    JSR _bas_new
    STZ bas_cont_valid
    STZ bas_stopped
    STZ bas_auto_active
    STZ bas_auto_esc
    LDA #<str_bas_banner
    LDX #>str_bas_banner
    JSR _acia_print_nl
    LDA #<str_bas_hint
    LDX #>str_bas_hint
    JSR _acia_print_nl

; ============================================================
; REPL — Read-Eval-Print Loop (never returns except via BYE)
; ============================================================
_bas_repl:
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
    LDA #<str_bas_prompt
    LDX #>str_bas_prompt
    JSR _acia_puts
@read_input:
    JSR _bas_getline          ; → bas_ibuf (uppercase)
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
    LDA bas_ibuf
    BEQ _bas_repl

    ; Digit first → store/delete program line
    CMP #'0'
    BCC @direct
    CMP #'9'+1
    BCS @direct
    JSR _bas_store_line
    JSR _bas_auto_advance
    JMP _bas_repl
@direct:
    LDA #<bas_ibuf
    STA bas_ip
    LDA #>bas_ibuf
    STA bas_ip+1
    JSR _bas_exec_direct
    jcs _bas_run_loop
    JMP _bas_repl

; ============================================================
; _bas_getline — read line from ACIA into bas_ibuf, uppercase
; ============================================================
_bas_getline:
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
    LDA bas_auto_active
    BEQ @max_normal
    CPY #74
    BEQ @gl
    BRA @store_input
@max_normal:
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
    LDA #1
    STA bas_auto_esc
    JSR _acia_put_newline
    RTS
@done:
    STZ bas_auto_esc
    LDA #0
    STA bas_ibuf,Y
    JSR _acia_put_newline
    RTS

_bas_auto_error:
    STZ bas_auto_active
    LDA #<str_auto_error
    LDX #>str_auto_error
    JSR _acia_print_nl
    JMP _bas_repl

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
    LDX #25
@cvs:
    STZ bas_str_vars,X
    DEX
    BPL @cvs
    RTS

; ============================================================
; _bas_list — list program to ACIA
; ============================================================
_bas_list:
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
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
    JSR _acia_putc
    ; Print text (bas_lp+2)
    LDA bas_lp
    CLC
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
@lchar:
    LDA (bas_ip)
    BEQ @lnl
    JSR _acia_putc
    INC bas_ip
    BNE @lchar
    INC bas_ip+1
    BRA @lchar
@lnl:
    JSR _acia_put_newline
    JSR _bas_next_line
    BRA @ll
@ldone: RTS

; ============================================================
; _bas_run — run from first line
; ============================================================
_bas_run:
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
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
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
    LDA bas_lp
    CLC
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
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
    LDA bas_lp
    CLC
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
@scan:
    LDA (bas_ip)
    BEQ @nl_end
    INC bas_ip
    BNE @scan
    INC bas_ip+1
    BRA @scan
@nl_end:
    INC bas_ip
    BNE @ok
    INC bas_ip+1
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

; ============================================================
; _bas_check_kw — keyword match at (bas_ip) vs (bas_rhs)
; C=0 match: bas_ip advanced past keyword + trailing spaces
; C=1 no match: bas_ip unchanged
; Clobbers A, Y. Preserves X.
; ============================================================
_bas_check_kw:
    LDA bas_ip
    PHA
    LDA bas_ip+1
    PHA   ; save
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
    PLA
    PLA   ; discard saved ip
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
    PLA
    STA bas_ip+1
    PLA
    STA bas_ip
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

    LDA #<kw_new
    STA bas_rhs
    LDA #>kw_new
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d1
    JSR _bas_new
    LDA #<str_ok
    LDX #>str_ok
    JSR _acia_print_nl
    CLC
    RTS
@d1:
    LDA #<kw_list
    STA bas_rhs
    LDA #>kw_list
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d2
    JMP _bas_list
@d2:
    LDA #<kw_run
    STA bas_rhs
    LDA #>kw_run
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d3
    JMP _bas_run
@d3:
    LDA #<kw_load
    STA bas_rhs
    LDA #>kw_load
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d3a
    JMP _bas_load
@d3a:
    LDA #<kw_save
    STA bas_rhs
    LDA #>kw_save
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d3b
    JMP _bas_save
@d3b:
    LDA #<kw_clear
    STA bas_rhs
    LDA #>kw_clear
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d3c
    JSR _bas_clear_vars
    LDA #<str_ok
    LDX #>str_ok
    JSR _acia_print_nl
    CLC
    RTS
@d3c:
    LDA #<kw_auto
    STA bas_rhs
    LDA #>kw_auto
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d3d
    JMP _bas_auto
@d3d:
    LDA #<kw_renum
    STA bas_rhs
    LDA #>kw_renum
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d3e
    JMP _bas_renum
@d3e:
    LDA #<kw_cont
    STA bas_rhs
    LDA #>kw_cont
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d3f
    JMP _bas_continue
@d3f:
    LDA #<kw_bye
    STA bas_rhs
    LDA #>kw_bye
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @d40
    STZ bas_auto_active
    RTS                     ; return to _basic_main → back to shell
@d40:
@d_stmt:
    JSR _bas_exec_stmt      ; fall through to statement exec
    BCS @done
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #':'
    BNE @done
    JSR _bas_skip_ip
    BRA @d_stmt
@done: RTS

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
    LDA #<str_renum_ok
    LDX #>str_renum_ok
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
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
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
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
@line:
    LDA (bas_lp)
    BNE @line_start
    LDY #1
    LDA (bas_lp),Y
    BEQ @done
@line_start:
    LDA bas_lp
    CLC
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
@statement:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @next_line
    LDA #<kw_rem
    STA bas_rhs
    LDA #>kw_rem
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @next_line
    LDA #<kw_if
    STA bas_rhs
    LDA #>kw_if
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @if_then
    LDA #<kw_goto
    STA bas_rhs
    LDA #>kw_goto
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @reference
    LDA #<kw_gosub
    STA bas_rhs
    LDA #>kw_gosub
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @reference
    BRA @skip_statement
@if_then:
    LDA (bas_ip)
    BEQ @next_line
    CMP #':'
    BEQ @skip_statement
    LDA #<kw_then
    STA bas_rhs
    LDA #>kw_then
    STA bas_rhs+1
    JSR _bas_check_kw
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
    STZ bas_auto_active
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
    JSR _bas_skip_spaces
    LDA (bas_ip)
    jeq @eol

    LDA #<kw_rem
    STA bas_rhs
    LDA #>kw_rem
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s1
@rem_skip:
    LDA (bas_ip)
    BEQ @rem_done
    INC bas_ip
    BNE @rem_skip
    INC bas_ip+1
    BRA @rem_skip
@rem_done:
    CLC
    RTS
@s1:
    LDA #<kw_print
    STA bas_rhs
    LDA #>kw_print
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s2
    JSR _bas_stmt_print
    CLC
    RTS
@s2:
    LDA #<kw_input
    STA bas_rhs
    LDA #>kw_input
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s3
    JSR _bas_stmt_input
    CLC
    RTS
@s3:
    LDA #<kw_let
    STA bas_rhs
    LDA #>kw_let
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s4
    JSR _bas_skip_spaces
    JSR _bas_stmt_assign
    CLC
    RTS
@s4:
    LDA #<kw_if
    STA bas_rhs
    LDA #>kw_if
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s5
    JMP _bas_stmt_if
@s5:
    LDA #<kw_for
    STA bas_rhs
    LDA #>kw_for
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s6
    JMP _bas_stmt_for
@s6:
    LDA #<kw_next
    STA bas_rhs
    LDA #>kw_next
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s7
    JMP _bas_stmt_next
@s7:
    LDA #<kw_while
    STA bas_rhs
    LDA #>kw_while
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s8
    JMP _bas_stmt_while_fix
@s8:
    LDA #<kw_wend
    STA bas_rhs
    LDA #>kw_wend
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s9
    JMP _bas_stmt_wend
@s9:
    LDA #<kw_goto
    STA bas_rhs
    LDA #>kw_goto
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s10
    JMP _bas_stmt_goto
@s10:
    LDA #<kw_stop
    STA bas_rhs
    LDA #>kw_stop
    STA bas_rhs+1
    JSR _bas_check_kw
    jcc _bas_stmt_stop
    LDA #<kw_gosub
    STA bas_rhs
    LDA #>kw_gosub
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s11
    JMP _bas_stmt_gosub
@s11:
    LDA #<kw_return
    STA bas_rhs
    LDA #>kw_return
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s12
    JMP _bas_stmt_return
@s12:
    LDA #<kw_end
    STA bas_rhs
    LDA #>kw_end
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13
    JMP _bas_stmt_end
@s13:
    LDA #<kw_clr
    STA bas_rhs
    LDA #>kw_clr
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13a
    JSR _bas_clear_vars
    CLC
    RTS
@s13a:
    LDA #<kw_clear
    STA bas_rhs
    LDA #>kw_clear
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13b
    JSR _bas_clear_vars
    CLC
    RTS
@s13b:
    LDA #<kw_run
    STA bas_rhs
    LDA #>kw_run
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13c
    JMP _bas_stmt_run
@s13c:
    LDA #<kw_get
    STA bas_rhs
    LDA #>kw_get
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13d
    JMP _bas_stmt_get
@s13d:
    LDA #<kw_vprint
    STA bas_rhs
    LDA #>kw_vprint
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13e
    LDA bas_print_vga
    PHA
    LDA #1
    STA bas_print_vga
    JSR _bas_stmt_print
    PLA
    STA bas_print_vga
    CLC
    RTS
@s13e:
    LDA #<kw_vcls
    STA bas_rhs
    LDA #>kw_vcls
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13f
    JSR _picovga_clear
    CLC
    RTS
@s13f:
    LDA #<kw_vcolor
    STA bas_rhs
    LDA #>kw_vcolor
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13g
    JMP _bas_stmt_vcolor
@s13g:
    LDA #<kw_vlocate
    STA bas_rhs
    LDA #>kw_vlocate
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13h
    JMP _bas_stmt_vlocate
@s13h:
    LDA #<kw_vput
    STA bas_rhs
    LDA #>kw_vput
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @s13i
    JMP _bas_stmt_vput
@s13i:
    LDA #<kw_poke
    STA bas_rhs
    LDA #>kw_poke
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @do_poke
    LDA #<kw_read
    STA bas_rhs
    LDA #>kw_read
    STA bas_rhs+1
    JSR _bas_check_kw
    jcc _bas_stmt_read
    LDA #<kw_data
    STA bas_rhs
    LDA #>kw_data
    STA bas_rhs+1
    JSR _bas_check_kw
    jcc @rem_skip
    BRA @s14
@do_poke:
    JSR _bas_stmt_poke
    CLC
    RTS
@s14:
    ; Implicit assignment: var = expr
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

_bas_stmt_run:
    JSR _bas_clear_vars
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
    STZ bas_inline_jump
    SEC
    RTS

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
    INC bas_ip
    BNE @get_dollar
    INC bas_ip+1
@get_dollar:
    LDA (bas_ip)
    CMP #'$'
    jne _bas_syntax_error
    INC bas_ip
    BNE @get_scan
    INC bas_ip+1
@get_scan:
    JSR _acia_scan
    CMP #'a'
    BCC @get_store
    CMP #'z'+1
    BCS @get_store
    AND #$DF
@get_store:
    LDX bas_for_var
    STA bas_str_vars,X
    CLC
    RTS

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
@pr_item:
    LDA (bas_ip)
    jeq @pr_finish
    CMP #'"'
    BNE @pr_expr
    INC bas_ip
    BNE @pr_sc
    INC bas_ip+1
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
    LDA bas_str_acc
    JSR _bas_output_putc
    BRA @pr_after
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
    INC bas_ip
    BNE @pr_cm
    INC bas_ip+1
@pr_cm:
    LDA #1
    STA bas_print_suppress
    LDA #' '
    JSR _bas_output_putc
    JSR _bas_output_putc
    JSR _bas_skip_spaces
    LDA (bas_ip)
    BEQ @pr_finish
    STZ bas_print_suppress
    JMP @pr_item
@pr_semi:
    INC bas_ip
    BNE @pr_se
    INC bas_ip+1
@pr_se:
    LDA #1
    STA bas_print_suppress
    JSR _bas_skip_spaces
    LDA (bas_ip)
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
    JMP _bas_is_chr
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

_bas_parse_string_expr:
    LDA (bas_ip)
    CMP #'"'
    BEQ @parse_literal
    JSR _bas_is_chr
    BCS @parse_var
    LDA bas_ip
    CLC
    ADC #4
    STA bas_ip
    BCC @parse_chr
    INC bas_ip+1
@parse_chr:
    JMP _bas_parse_chr
@parse_var:
    LDA (bas_ip)
    SEC
    SBC #'A'
    TAX
    INC bas_ip
    BNE @var_dollar
    INC bas_ip+1
@var_dollar:
    INC bas_ip
    BNE @var_read
    INC bas_ip+1
@var_read:
    LDA bas_str_vars,X
    STA bas_str_acc
    CLC
    RTS
@parse_literal:
    INC bas_ip
    BNE @literal_first
    INC bas_ip+1
@literal_first:
    LDA (bas_ip)
    CMP #'"'
    BEQ @literal_empty
    STA bas_str_acc
    BRA @literal_skip
@literal_empty:
    STZ bas_str_acc
@literal_skip:
    LDA (bas_ip)
    BEQ @literal_done
    CMP #'"'
    BEQ @literal_close
    INC bas_ip
    BNE @literal_skip
    INC bas_ip+1
    BRA @literal_skip
@literal_close:
    INC bas_ip
    BNE @literal_done
    INC bas_ip+1
@literal_done:
    CLC
    RTS

_bas_parse_chr:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'('
    jne _bas_syntax_error
    JSR _bas_skip_ip
    JSR _bas_expr
    LDA bas_acc
    STA bas_str_acc
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    jne _bas_syntax_error
    JSR _bas_skip_ip
    CLC
    RTS

_bas_output_putc:
    PHA
    LDA bas_print_vga
    BEQ @serial
    PLA
    JMP _picovga_putc
@serial:
    PLA
    JMP _acia_putc

_bas_output_newline:
    LDA bas_print_vga
    BEQ @serial
    LDA #$0D
    JMP _picovga_putc
@serial:
    JMP _acia_put_newline

; --- INPUT ---
; INPUT ["prompt",] var
_bas_stmt_input:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'"'
    BNE @inp_var
    INC bas_ip
    BNE @inp_pl
    INC bas_ip+1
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
    INC bas_ip
    BNE @inp_sk
    INC bas_ip+1
@inp_sk:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #','
    BNE @inp_var
    INC bas_ip
    BNE @inp_v2
    INC bas_ip+1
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
    INC bas_ip
    BNE @inp_rd
    INC bas_ip+1
@inp_rd:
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
    LDA #<bas_ibuf
    STA bas_ip
    LDA #>bas_ibuf
    STA bas_ip+1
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
    LDA #0
    SEC
    SBC bas_acc
    STA bas_acc
    LDA #0
    SBC bas_acc+1
    STA bas_acc+1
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
@inp_err:
    LDA #<str_syntax
    LDX #>str_syntax
    JMP _acia_print_nl

; --- LET/implicit assignment: var = expr ---
_bas_stmt_assign:
    JSR _bas_parse_var_index
    BCS @aerr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    BNE @aerr
    INC bas_ip
    BNE @aex
    INC bas_ip+1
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
@aerr:
    LDA #<str_syntax
    LDX #>str_syntax
    JMP _acia_print_nl

; --- IF: IF expr THEN line-number or statement ---
_bas_stmt_if:
    JSR _bas_is_string_expr
    BCS @if_numeric
    JSR _bas_parse_string_expr
    LDA bas_str_acc
    STA bas_str_left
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
    JSR _bas_is_string_expr
    jcs _bas_syntax_error
    JSR _bas_parse_string_expr
    LDA bas_str_cmp
    BNE @if_str_ne
    LDA bas_str_left
    CMP bas_str_acc
    BNE @if_str_false
    BRA @if_str_true
@if_str_ne:
    LDA bas_str_left
    CMP bas_str_acc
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
    LDA #<kw_then
    STA bas_rhs
    LDA #>kw_then
    STA bas_rhs+1
    JSR _bas_check_kw
    JSR _bas_skip_spaces
    STZ bas_if_type
    LDA #<kw_goto
    STA bas_rhs
    LDA #>kw_goto
    STA bas_rhs+1
    JSR _bas_check_kw
    BCC @if_target_line
    LDA #<kw_gosub
    STA bas_rhs
    LDA #>kw_gosub
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @if_check_return
    LDA #1
    STA bas_if_type
    BRA @if_target_line
@if_check_return:
    LDA #<kw_return
    STA bas_rhs
    LDA #>kw_return
    STA bas_rhs+1
    JSR _bas_check_kw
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
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    INC bas_ip
    BNE @for_eq
    INC bas_ip+1
@for_eq:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    jne @for_err
    INC bas_ip
    BNE @for_fr
    INC bas_ip+1
@for_fr:
    JSR _bas_skip_spaces
    JSR _bas_expr   ; from → bas_acc
    LDA bas_for_var
    JSR _bas_set_var   ; var = from
    JSR _bas_skip_spaces
    ; TO
    LDA #<kw_to
    STA bas_rhs
    LDA #>kw_to
    STA bas_rhs+1
    JSR _bas_check_kw
    jcs @for_err
    JSR _bas_skip_spaces
    JSR _bas_expr   ; to → bas_acc
    LDA bas_acc
    STA bas_tmp2   ; save to in bas_tmp2
    LDA bas_acc+1
    STA bas_tmp2+1
    ; STEP (default 1)
    LDA #<kw_step
    STA bas_rhs
    LDA #>kw_step
    STA bas_rhs+1
    JSR _bas_check_kw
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
    ; Compute offset = fsp * 7
    LDA bas_fsp
    ASL
    ASL
    ASL
    SEC
    SBC bas_fsp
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
    INC bas_ip
    BNE @nx_check
    INC bas_ip+1
@nx_check:
    LDA bas_fsp
    jeq @nx_err
    ; Top-of-stack offset = (fsp-1)*7
    LDA bas_fsp
    DEA                 ; OPRAVA 4: DEC -> DEA (pro 65C02)
    STA bas_tmp         ; temp = fsp-1
    ASL
    ASL
    ASL                 ; temp*8
    SEC
    SBC bas_tmp         ; temp*8 - temp = temp*7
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
    LDA bas_lp
    CLC
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
    JSR _bas_skip_spaces
    ; Check WHILE → depth++
    LDA #<kw_while
    STA bas_rhs
    LDA #>kw_while
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @stw_chk_wend
    INC bas_tmp
    BRA @stw_next
@stw_chk_wend:
    ; Re-setup bas_ip for WEND check (check_kw didn't match, bas_ip unchanged)
    LDA #<kw_wend
    STA bas_rhs
    LDA #>kw_wend
    STA bas_rhs+1
    JSR _bas_check_kw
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
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    INC bas_ip
    BNE @read_save_exec
    INC bas_ip+1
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
    LDA bas_lp
    CLC
    ADC #2
    STA bas_ip
    LDA bas_lp+1
    ADC #0
    STA bas_ip+1
    JSR _bas_skip_spaces
    LDA #<kw_data
    STA bas_rhs
    LDA #>kw_data
    STA bas_rhs+1
    JSR _bas_check_kw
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
    LDA #<kw_or
    STA bas_rhs
    LDA #>kw_or
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @or_done
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_and
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    LDA bas_rhs
    ORA bas_tmp
    STA bas_acc
    LDA bas_rhs+1
    ORA bas_tmp+1
    STA bas_acc+1
    BRA @or_loop
@or_done:
    RTS

_bas_and:
    JSR _bas_compare
@and_loop:
    LDA #<kw_and
    STA bas_rhs
    LDA #>kw_and
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @and_done
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_compare
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    LDA bas_rhs
    AND bas_tmp
    STA bas_acc
    LDA bas_rhs+1
    AND bas_tmp+1
    STA bas_acc+1
    BRA @and_loop
@and_done:
    RTS

; Comparisons =, <>, <, >, <=, >=
_bas_compare:
    JSR _bas_addsub
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #'='
    BNE @chk_lt
       ; == : save left, eval right, compare
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    INC bas_ip
    BNE @ceq_r
    INC bas_ip+1
@ceq_r:
    JSR _bas_skip_spaces
    JSR _bas_addsub
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    LDA bas_rhs
    CMP bas_acc
    jne _bas_cmp_false
    LDA bas_rhs+1
    CMP bas_acc+1
    jne _bas_cmp_false
    JMP _bas_cmp_true
@chk_lt:
    CMP #'<'
    jne @chk_gt
    INC bas_ip
    BNE @clt_ok
    INC bas_ip+1
@clt_ok:
    LDA (bas_ip)
    CMP #'>'
    BEQ @cne
    CMP #'='
    BEQ @clte
    ; pure <
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_addsub
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs   ; rhs=left, acc=right
    ; left < right?  i.e. rhs < acc
    LDA bas_rhs
    CMP bas_acc
    LDA bas_rhs+1
    SBC bas_acc+1
    BVC @clt_nv
    EOR #$80
@clt_nv:
    jmi _bas_cmp_true
    JMP _bas_cmp_false
@cne:
    INC bas_ip
    BNE @cne_r
    INC bas_ip+1
@cne_r:
    JSR _bas_skip_spaces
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
    jne _bas_cmp_true
    LDA bas_rhs+1
    CMP bas_acc+1
    jne _bas_cmp_true
    JMP _bas_cmp_false
@clte:
    INC bas_ip
    BNE @clte_r
    INC bas_ip+1
@clte_r:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_addsub
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    ; left <= right? i.e. NOT (left > right)
    LDA bas_acc
    CMP bas_rhs
    LDA bas_acc+1
    SBC bas_rhs+1
    BVC @clte_nv
    EOR #$80
@clte_nv:
    jmi _bas_cmp_false
    JMP _bas_cmp_true   ; right < left → false; right >= left → true
@chk_gt:
    CMP #'>'
    BNE @no_cmp
    INC bas_ip
    BNE @cgt_ok
    INC bas_ip+1
@cgt_ok:
    LDA (bas_ip)
    CMP #'='
    BEQ @cgte
    ; pure >
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_addsub
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    ; left > right? i.e. rhs > acc  where rhs=left, acc=right
    LDA bas_acc
    CMP bas_rhs
    LDA bas_acc+1
    SBC bas_rhs+1
    BVC @cgt_nv
    EOR #$80
@cgt_nv:
    jmi _bas_cmp_true
    JMP _bas_cmp_false
@cgte:
    INC bas_ip
    BNE @cgte_r
    INC bas_ip+1
@cgte_r:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_addsub
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    ; left >= right? i.e. NOT (left < right)
    LDA bas_rhs
    CMP bas_acc
    LDA bas_rhs+1
    SBC bas_acc+1
    BVC @cgte_nv
    EOR #$80
@cgte_nv:
    jmi _bas_cmp_false
    JMP _bas_cmp_true
@no_cmp:
    RTS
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
    INC bas_ip
    BNE @as_ar
    INC bas_ip+1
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
    INC bas_ip
    BNE @as_sr
    INC bas_ip+1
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
    JSR _bas_primary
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
    INC bas_ip
    BNE @md_mr
    INC bas_ip+1
@md_mr:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    LDA bas_rnd_frac
    PHA
    STZ bas_rnd_frac
    JSR _bas_primary
    LDA bas_rnd_frac
    STA bas_frac_right
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    INC bas_ip
    BNE @md_dr
    INC bas_ip+1
@md_dr:
    JSR _bas_skip_spaces
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_primary
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
    PLA
    STA bas_acc+1
    PLA
    STA bas_acc
    JSR _bas_div16
    JMP @md_loop

; Level 3: primary
_bas_primary:
    JSR _bas_skip_spaces
    LDA (bas_ip)
    ; Unary minus
    CMP #'-'
    BNE @pr_not_neg
    INC bas_ip
    BNE @pr_neg
    INC bas_ip+1
@pr_neg:
    JSR _bas_primary
    LDA #0
    SEC
    SBC bas_acc
    STA bas_acc
    LDA #0
    SBC bas_acc+1
    STA bas_acc+1
    RTS
@pr_not_neg:
    ; Parenthesis
    CMP #'('
    BNE @pr_not_paren
    INC bas_ip
    BNE @pr_pe
    INC bas_ip+1
@pr_pe:
    JSR _bas_expr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    BNE @pr_pok
    INC bas_ip
    BNE @pr_pok
    INC bas_ip+1
@pr_pok:
    RTS
@pr_not_paren:
    LDA #<kw_int
    STA bas_rhs
    LDA #>kw_int
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @pr_not_int
    JMP _bas_parse_int
@pr_not_int:
    LDA #<kw_rnd
    STA bas_rhs
    LDA #>kw_rnd
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @pr_not_rnd
    JMP _bas_parse_rnd
@pr_not_rnd:
    ; PEEK
    LDA #<kw_peek
    STA bas_rhs
    LDA #>kw_peek
    STA bas_rhs+1
    JSR _bas_check_kw
    BCS @pr_not_peek
    LDA (bas_ip)
    CMP #'('
    BNE @pr_peek_e
    INC bas_ip
    BNE @pr_pk
    INC bas_ip+1
@pr_pk:
    JSR _bas_expr
    JSR _bas_skip_spaces
    LDA (bas_ip)
    CMP #')'
    BNE @pr_peek_e
    INC bas_ip
    BNE @pr_pk2
    INC bas_ip+1
@pr_pk2:
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    JMP _bas_get_var_index
@pr_num:
    JMP _bas_parse_num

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
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    INC bas_ip
    BNE @pb_prefix
    INC bas_ip+1
@pb_prefix:
    INC bas_ip
    BNE @pb_loop
    INC bas_ip+1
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
    INC bas_ip
    BNE @vi_second
    INC bas_ip+1
@vi_second:
    LDA (bas_ip)
    CMP #'A'
    BCC @vi_single
    CMP #'Z'+1
    BCS @vi_single
    SEC
    SBC #'A'
    STA bas_var_second
    INC bas_ip
    BNE @vi_pair
    INC bas_ip+1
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
    LDA #0
    SEC
    SBC bas_acc
    STA bas_acc
    LDA #0
    SBC bas_acc+1
    STA bas_acc+1
    ; fall through

; ============================================================
; _bas_print_uint — unsigned decimal from bas_acc
; ============================================================
_bas_print_uint:
    ; Copy to bas_tmp for digit extraction (preserves bas_acc)
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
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
    LDA #0
    SEC
    SBC bas_acc
    STA bas_acc
    LDA #0
    SBC bas_acc+1
    STA bas_acc+1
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
    LDA #0
    SEC
    SBC bas_acc
    STA bas_acc
    LDA #0
    SBC bas_acc+1
    STA bas_acc+1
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
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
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
    LDA #<bas_ibuf
    STA bas_ip
    LDA #>bas_ibuf
    STA bas_ip+1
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
    LDA #<BAS_START
    STA bas_lp
    LDA #>BAS_START
    STA bas_lp+1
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
    LDA #<bas_ibuf
    STA bas_ip
    LDA #>bas_ibuf
    STA bas_ip+1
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
    INC bas_ip
    BNE @sl_wnxt
    INC bas_ip+1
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
@sl_done: RTS
@sl_full:
    LDA #<str_pfull
    LDX #>str_pfull
    JMP _acia_print_nl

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
str_bas_hint:   .byte "NEW LIST RUN LOAD SAVE CLEAR AUTO RENUM CONT BYE",0
str_bas_prompt: .byte "BASIC> ",0
str_ok:         .byte "OK",0
str_ready:      .byte "Ready.",0
str_saved:      .byte "Saved.",0
str_loaded:     .byte "Loaded.",0
str_file_args:  .byte "?FILE NAME (1-8 CHARS)",0
str_file_error: .byte "?BAD FILE OR RAMDISK FULL",0
str_file_missing: .byte "?FILE NOT FOUND",0
str_break:      .byte "Break in ",0
str_no_cont:    .byte "?CAN'T CONTINUE",0
str_renum_error: .byte "?RENUM ERROR",0
str_auto_error: .byte "?AUTO OVERFLOW",0
str_renum_ok:   .byte "Ready.",0
str_syntax:     .byte "?SYNTAX ERROR",0
str_out_data:   .byte "?OUT OF DATA",0
str_undef:      .byte "?UNDEFINED LINE",0
str_for_ov:     .byte "?FOR OVF",0
str_next_wo:    .byte "?NEXT WO FOR",0
str_whl_ov:     .byte "?WHILE OVF",0
str_wend_wo:    .byte "?WEND WO WHILE",0
str_gsb_ov:     .byte "?GOSUB OVF",0
str_ret_wo:     .byte "?RET WO GOSUB",0
str_divz:       .byte "?DIV/0",0
str_pfull:      .byte "?PROG FULL",0
str_range:      .byte "?RANGE ERROR",0

kw_new:    .byte "NEW",0
kw_list:   .byte "LIST",0
kw_run:    .byte "RUN",0
kw_load:   .byte "LOAD",0
kw_save:   .byte "SAVE",0
kw_clear:  .byte "CLEAR",0
kw_clr:    .byte "CLR",0
kw_auto:   .byte "AUTO",0
kw_renum:  .byte "RENUM",0
kw_cont:   .byte "CONT",0
kw_bye:    .byte "BYE",0
kw_rem:    .byte "REM",0
kw_print:  .byte "PRINT",0
kw_input:  .byte "INPUT",0
kw_get:    .byte "GET",0
kw_let:    .byte "LET",0
kw_if:     .byte "IF",0
kw_then:   .byte "THEN",0
kw_for:    .byte "FOR",0
kw_to:     .byte "TO",0
kw_step:   .byte "STEP",0
kw_next:   .byte "NEXT",0
kw_while:  .byte "WHILE",0
kw_wend:   .byte "WEND",0
kw_goto:   .byte "GOTO",0
kw_gosub:  .byte "GOSUB",0
kw_stop:   .byte "STOP",0
kw_return: .byte "RETURN",0
kw_end:    .byte "END",0
kw_poke:   .byte "POKE",0
kw_peek:   .byte "PEEK",0
kw_chr:    .byte "CHR$",0
kw_int:    .byte "INT",0
kw_rnd:    .byte "RND",0
kw_and:    .byte "AND",0
kw_or:     .byte "OR",0
kw_vprint: .byte "VPRINT",0
kw_vcls:   .byte "VCLS",0
kw_vcolor: .byte "VCOLOR",0
kw_vlocate:.byte "VLOCATE",0
kw_vput:   .byte "VPUT",0
kw_read:   .byte "READ",0
kw_data:   .byte "DATA",0