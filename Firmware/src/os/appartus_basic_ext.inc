; appartus_basic_ext.inc - optional AUTO and RENUM commands.
;
; Included by appartus_basic.asm. Neither command is part of the EXRAM profile.
; The program editor on the host can do the same without using ROM.

.if P65_ENABLE_AUTO
.segment "BSS"
bas_auto_active: .res 1
bas_auto_next: .res 2
bas_auto_step: .res 2
bas_auto_digits: .res 5
bas_auto_digit_count: .res 1
bas_auto_len:  .res 1
bas_auto_offset: .res 1

.segment "CODE"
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
    JMP _bas_syntax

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
    LDX #(str_range-bas_msgs)
    JSR _bas_msg
@done:
    RTS
.endif

.if P65_ENABLE_RENUM
.segment "BSS"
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

.segment "CODE"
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
    LDX #(str_ready-bas_msgs)
    JMP _bas_reply
@error:
    LDX #(str_range-bas_msgs)
    JMP _bas_reply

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
