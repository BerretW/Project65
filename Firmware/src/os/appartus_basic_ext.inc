; appartus_basic_ext.inc - host for BASIC_EXT modules (EXRAM build only).
;
; Extensions are resident P65 modules of type BASIC_EXT. Their keyword list
; stays in logical bank 0 and is read when a statement is not built in, so no
; keyword registry is kept in fixed RAM:
;   $8040  .byte BASIC_EXT_ABI
;   $8041  "NAME",0 ...,0         ; index = position, at most 255 bytes
; The header entry point is the single handler: A = event (BASIC_EXT_*). It
; reaches the interpreter only through the services of OS_BASIC_EXT.
; See docs/p65/BASIC_EXTENSION_ABI.md.

.if P65_ENABLE_EXRAM

BAS_KW_LIST = $8041

.segment "BSS"
bas_ext_id:     .res 1          ; module whose handler runs, 0 = none
bas_ext_direct: .res 1          ; nonzero: the handler may edit the program
bas_hook:       .res 1          ; module of the line hook, 0 = none
bas_line_ok:    .res 1          ; the last input line was stored
bas_ext_off:    .res 1          ; validation: offset in the keyword list

.segment "ZEROPAGE"
bas_ext_bank:   .res 1          ; selected bank while a handler runs

.segment "CODE"

; Find a resident extension keyword at bas_ip. C=0: A = module ID, X = keyword
; index and the keyword is taken. The selected bank is kept; uses bas_tmp.
_bas_ext_find:
    LDX #0
@slot:
    LDA mod_state,X
    CMP #2                      ; ready
    BCC @next
    LDA mod_type,X
    CMP #P65_TYPE_BASIC_EXT
    BNE @next
    JSR intact
    BCS @next
    PHX
    STZ bas_tmp
    LDX #0
@word:
    LDA BAS_KW_LIST,X
    BEQ @none
    LDY #0
@char:
    LDA BAS_KW_LIST,X
    BEQ @end
    CMP (bas_ip),Y
    BNE @skip
    INX
    INY
    BRA @char
@end:
    JSR _bas_word_end
    BCC @found
@skip:
    INX
    LDA BAS_KW_LIST-1,X
    BNE @skip
    INC bas_tmp
    BRA @word
@none:
    PLX
@next:
    INX
    CPX #MOD_SLOTS
    BNE @slot
    SEC
@ret:
    JMP restore_bank
@found:
    PLX
    INX
    TXA
    LDX bas_tmp
    CLC
    BCC @ret

; Run the handler of bas_ext_id: A = event, X, Y = parameters. Returns the
; handler's A and C. Modules cannot be loaded or removed while it runs.
_bas_ext_call:
    STA gate_a
    STX gate_x
    STY gate_y
    LDY _ex_bank                ; restored by gate_enter, or after an abort
    STY bas_ext_bank
    STZ gate_p
    LDX bas_ext_id
    LDA mod_elo-1,X
    STA gate_vec
    LDA mod_ehi-1,X
    STA gate_vec+1
    INC mod_busy
    LDA mod_ebank-1,X
    JSR gate_enter
    STZ mod_busy
    STZ bas_ext_id
    RTS

; A statement that is not built in. C=1: no extension has the keyword either.
; C=0: the handler ran; continue at bas_ip.
_bas_ext_statement:
    JSR _bas_ext_find
    BCS @done
    STA bas_ext_id
    LDA #>BAS_START-1           ; A = 1 for a direct line, 0 for a program
    CMP bas_lp+1
    LDA #0
    ROL A
    STA bas_ext_direct
    TAY
    LDA #BASIC_EXT_CMD
    JSR _bas_ext_call
    BCS _bas_ext_error          ; C=0 from here on
    BIT bas_ext_direct
    jmi _bas_ready              ; the program was edited
@done:
    RTS

_bas_hook_error:
    STZ bas_hook
; A = BASIC_EXT_ERR_*
_bas_ext_error:
    AND #3
    TAX
    LDA bas_ext_errors,X
    TAX
    JMP _bas_error

; At every prompt: finish a handler that an error left, then let the hook
; print its own prompt. C=0: the hook did, A = maximum line length.
_bas_ext_prompt:
    LDX bas_ext_id
    BEQ @hook
    DEC mod_active-1,X
    STZ mod_busy
    STZ bas_ext_id
    STZ bas_hook
    JSR end_foreground
    LDA bas_ext_bank
    JSR _ex_select
@hook:
    LDX bas_line_ok
    STZ bas_line_ok
    SEC
    LDA bas_hook
    BEQ @done
    STA bas_ext_id
    LDA #BASIC_EXT_PROMPT       ; also allows edits
    STA bas_ext_direct
    JSR _bas_ext_call
    BCS _bas_hook_error
@done:
    RTS

; A line was read: A = $0D or $1B, Y = length. Lets the hook rewrite it; the
; hook returns Y = new length. ESC always turns the hook off.
_bas_ext_line:
    CMP #$1B
    BNE @hook
    STZ bas_hook
@hook:
    LDX bas_hook
    BEQ @done
    STX bas_ext_id
    LDX #<bas_ibuf
    LDY #>bas_ibuf
    LDA #BASIC_EXT_LINE
    JSR _bas_ext_call
    BCS _bas_hook_error
@done:
    RTS

; Called by the loader for a new BASIC_EXT module: X = load_slot, bank 0
; mapped. C=0: the keyword list is accepted (X kept). C=1: A = P65_ERR_*.
_bas_ext_check:
    LDA $8040
    CMP #BASIC_EXT_ABI
    BNE @image
    STZ bas_ext_off
@word:
    LDX bas_ext_off
    LDA BAS_KW_LIST,X
    BEQ @end
    LDY #0
@copy:
    LDA BAS_KW_LIST,X
    STA block,Y
    BEQ @copied
    SEC
    SBC #'A'
    CMP #26
    BCS @image
    INY
    BMI @image                  ; longer than the block buffer
    INX
    BNE @copy
@image:
    LDA #P65_ERR_IMAGE
    SEC
    RTS
@copied:
    CPY #3                      ; shorter words would clash with variables
    BCC @image
    INX
    BEQ @image
    STX bas_ext_off
    LDA #<block
    STA bas_ip
    LDA #>block
    STA bas_ip+1
    LDX #(cmd_direct-commands)
    JSR _bas_find_command
    BCC @conflict
    LDX #(cmd_functions-commands)
    JSR _bas_find_command
    BCC @conflict
    JSR _bas_ext_find           ; other extensions; this one is still loading
    BCC @conflict
    LDX load_slot
    JSR map_module
    BRA @word
@conflict:
    LDA #P65_ERR_CONFLICT
    SEC
    RTS
@end:
    LDA bas_ext_off             ; an empty list is malformed
    BEQ @image
    LDX load_slot
    CLC
    RTS

.segment "RODATA"
bas_ext_errors:                 ; indexed by BASIC_EXT_ERR_*
    .byte str_syntax-bas_msgs, str_range-bas_msgs
    .byte str_full-bas_msgs, str_undef-bas_msgs

; ---------------------------------------------------------------------------
; OS_BASIC_EXT services: X = BX_*, A/Y = argument. Only for a running handler.
; ---------------------------------------------------------------------------
.segment "ROMTAIL"
_bas_ext_api:
    PHA
    LDA bas_ext_id
    BEQ @refuse
    CMP mod_current             ; not from a module the handler called
    BNE @refuse
    CPX #BX_COUNT
    BCS @refuse
    CPX #BX_EDIT
    BCC @run
    CPX #BX_PRINT
    BEQ @run
    LDA bas_ext_direct          ; program access only from a direct line
    BEQ @refuse
@run:
    TXA
    ASL A
    TAX
    PLA
    JMP (bx_table,X)
@refuse:
    PLA
    SEC
    RTS
.segment "RODATA"               ; ROMTAIL has to leave OS_RD_MAINT its slot
bx_table:
    .addr _bas_skip_spaces, _bas_next_char, bx_number, bx_expr, bx_hook
    .addr bx_edit, bx_store, bx_print
.assert (*-bx_table) / 2 = BX_COUNT, error, "OS_BASIC_EXT table"

.segment "ROMTAIL"
bx_number:
    JSR _bas_skip_spaces
    JSR _bas_parse_num          ; C=1: found
    BCS bx_acc
    SEC
    RTS
bx_expr:
    JSR _bas_expr               ; errors leave the handler
bx_acc:
    LDA bas_acc
    LDY bas_acc+1
    CLC
    RTS

.segment "CODE"
; Reuse the standard PRINT parser and route output to PicoVGA. Any interpreter
; error resets con_out in _bas_error before unwinding the handler.
bx_print:
    LDA #$40
    STA con_out
    JSR _bas_print
    STZ con_out
    RTS

; Allow program changes: the statement ends the direct line.
; A/Y = free program bytes.
bx_edit:
    SEC
    ROR bas_ext_direct          ; bit 7: edited
    LDA bas_maxend
    CLC
    SBC bas_ep+1
    TAY
    LDA bas_ep
    EOR #$FF
    CLC
    RTS

; Store "number text" at A/Y like a typed line; the text is read where it is.
; At most 251 characters after the number. C=1: refused.
bx_store:
    STA bas_ip
    STY bas_ip+1
    JSR bx_edit                 ; bas_ip is lost: end the direct line
    JMP _bas_store_at_ip

; A = 0: hook off, else hook the running module.
bx_hook:
    CMP #0
    BEQ @set
    LDA bas_ext_id
@set:
    STA bas_hook
    CLC
    RTS

.endif
