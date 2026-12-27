; Native bindings for the shared BASIC editing tools. No bank gate is needed:
; the tools run in the same bank as the interpreter.
.segment "BSS"
native_hook: .res 1
native_line_ok: .res 1

.segment "CODE"
_bas_cmd_auto:
    JSR edit_tools::auto
    BRA _bas_native_result
_bas_cmd_renum:
    JSR edit_tools::renum
_bas_native_result:
    BCC @ready
    AND #3
    TAX
    LDA native_errors,X
    TAX
    JMP _bas_error
@ready:
    JMP _bas_ready

_bas_native_prompt:
    LDX native_line_ok
    STZ native_line_ok
    LDA native_hook
    BEQ @none
    JSR edit_tools::auto_prompt
    BCS @error
    RTS
@error:
    STZ native_hook
    JMP _bas_native_result
@none:
    SEC
    RTS

_bas_native_line:
    CMP #$1B
    BNE @hook
    STZ native_hook
@hook:
    LDA native_hook
    BEQ @done
    LDX #<bas_ibuf
    LDY #>bas_ibuf
    JSR edit_tools::auto_line
    BCS _bas_native_result
@done:
    RTS

; Only the common editing algorithms call this local dispatcher.
native_api:
    CPX #BX_PEEK
    BEQ @peek
    CPX #BX_SKIP
    BEQ @skip
    CPX #BX_NUMBER
    BEQ @number
    CPX #BX_HOOK
    BEQ @hook
    CPX #BX_EDIT
    BEQ @edit
    CPX #BX_STORE
    BEQ @store
    SEC
    RTS
@peek:
    JMP _bas_skip_spaces
@skip:
    JMP _bas_next_char
@number:
    JSR _bas_skip_spaces
    JSR _bas_parse_num
    BCC @missing
    LDA bas_acc
    LDY bas_acc+1
    CLC
    RTS
@missing:
    SEC
    RTS
@hook:
    STA native_hook
    CLC
    RTS
@edit:
    STZ bas_cont_valid
    LDA #>BAS_MAXEND
    CLC
    SBC bas_ep+1
    TAY
    LDA bas_ep
    EOR #$FF
    CLC
    RTS
@store:
    STA bas_ip
    STY bas_ip+1
    JMP _bas_store_at_ip

native_errors:
    .byte str_syntax-bas_msgs, str_range-bas_msgs
    .byte str_full-bas_msgs, str_undef-bas_msgs

.scope edit_tools
TOOLS_API = native_api
TOOLS_PROGRAM = BAS_START
AUTO_MAX = BAS_LINE_MAX-6
TEXT_MAX = 251
.zeropage
ptr:    .res 2
src:    .res 2
out:    .res 2
value:  .res 2
kwp:    .res 2
len:    .res 2
.segment "CODE"
syntax:
    LDA #BASIC_EXT_ERR_SYNTAX
    SEC
    RTS
range:
    LDA #BASIC_EXT_ERR_RANGE
    SEC
    RTS
full:
    LDA #BASIC_EXT_ERR_FULL
    SEC
    RTS
.include "basic_edit_tools.inc"
.endscope
