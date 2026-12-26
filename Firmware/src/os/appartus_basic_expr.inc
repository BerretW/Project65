; appartus_basic_expr.inc - expressions, strings and numbers of P65 BASIC.
; Included by appartus_basic.asm.
;
; Each expression level leaves its value in bas_acc and bas_ip at the next
; non-space. bas_rhs, bas_tmp, bas_tmp2 and bas_ptr are not preserved.

; ============================================================
; Strings
; ============================================================
_bas_need_string:
    JSR _bas_skip_spaces
    JSR _bas_try_string
    jcs _bas_syntax
    RTS

; Make the X (0 or 1) characters in A the current string. Returns C=0.
_bas_char_string:
    STA bas_str_acc
    STX bas_str_len
    LDA #<bas_str_acc
    STA bas_str
    LDA #>bas_str_acc
    STA bas_str+1
    CLC
    RTS

; Take a string value: C=0, bas_str = address, bas_str_len = length.
; C=1: bas_ip is not at a string and has not moved.
_bas_try_string:
    LDA (bas_ip)
    CMP #'"'
    BEQ @literal
    JSR _bas_string_var
    BCC @variable
    bas_check_keyword kw_chr
    BCC @chr
    bas_check_keyword kw_mid
    BCC @mid
    RTS

@variable:
    LDA bas_str_lens,X
    STA bas_str_len
    LDA bas_str_ptr_lo,X
    STA bas_str
    LDA bas_str_ptr_hi,X
    STA bas_str+1
    RTS

@literal:                       ; the closing quote may be missing
    JSR _bas_skip_ip
    LDA bas_ip
    STA bas_str
    LDA bas_ip+1
    STA bas_str+1
    LDY #0
@scan:
    LDA (bas_ip),Y
    CLC
    BEQ @literal_end
    CMP #'"'
    BEQ @literal_end            ; C=1 also skips the quote
    INY
    BNE @scan
    JMP _bas_range
@literal_end:
    STY bas_str_len
    TYA
    ADC bas_ip
    STA bas_ip
    BCC @literal_done
    INC bas_ip+1
@literal_done:
    CLC
    RTS

@chr:
    JSR _bas_paren
    LDA bas_acc
    LDX #1
    BRA _bas_char_string

@mid:                           ; MID$(string,start[,count])
    JSR _bas_lparen
    JSR _bas_need_string
    LDA bas_str_acc             ; the arguments may use CHR$ themselves
    PHA
    LDA bas_str_len
    PHA
    LDA bas_str
    PHA
    LDA bas_str+1
    PHA
    JSR _bas_comma
    JSR _bas_byte
    jeq _bas_range              ; characters are counted from 1
    DEC A
    PHA
    LDA #255
    PHA
    JSR _bas_skip_spaces
    CMP #','
    BNE @no_count
    JSR _bas_next_char
    JSR _bas_byte
    PLX
    PHA
@no_count:
    JSR _bas_rparen
    PLA
    STA bas_str_len             ; wanted length
    PLX                         ; characters to skip
    PLA
    STA bas_str+1
    PLA
    STA bas_str
    PLA
    STA bas_tmp                 ; length of the source
    PLA
    STA bas_str_acc
    STX bas_tmp+1
    SEC
    LDA bas_tmp
    SBC bas_tmp+1               ; characters available
    BCS @inside
    LDA #0
@inside:
    CMP bas_str_len
    BCS @length_ok
    STA bas_str_len
@length_ok:
    CLC
    TXA
    ADC bas_str
    STA bas_str
    BCC @mid_done
    INC bas_str+1
@mid_done:
    CLC
    RTS

; Assign the current string to string variable bas_str_var. Returns C=0.
; The heap has no holes: removing a value moves all lower strings up.
_bas_string_set:
    LDX bas_str_var
    CLC                         ; is there room, counting the old value as free?
    LDA bas_array_end
    ADC bas_str_len
    STA bas_tmp
    LDA bas_array_end+1
    ADC #0
    STA bas_tmp+1
    CLC
    LDA bas_str_start
    ADC bas_str_lens,X
    TAY
    LDA bas_str_start+1
    ADC #0
    CPY bas_tmp
    SBC bas_tmp+1
    jcc _bas_range

    LDY bas_str_len             ; the source may be about to move
@save:
    DEY
    CPY #$FF
    BEQ @remove
    LDA (bas_str),Y
    STA bas_str_buffer,Y
    BRA @save

@remove:
    LDA bas_str_lens,X
    BEQ @allocate
    STA bas_str_old
    SEC                         ; move [bas_str_start, old value) up
    LDA bas_str_ptr_lo,X
    STA bas_rhs
    SBC bas_str_start
    STA rd_size_lo
    LDA bas_str_ptr_hi,X
    STA bas_rhs+1
    SBC bas_str_start+1
    STA rd_size_hi
    CLC
    LDA bas_str_start
    STA rd_src
    ADC bas_str_old
    STA rd_dst
    STA bas_str_start
    LDA bas_str_start+1
    STA rd_src+1
    ADC #0
    STA rd_dst+1
    STA bas_str_start+1
    JSR _mem_move
    LDX #25
@adjust:
    LDA bas_str_ptr_lo,X
    CMP bas_rhs
    LDA bas_str_ptr_hi,X
    SBC bas_rhs+1
    BCS @adjusted
    LDA bas_str_ptr_lo,X        ; C=0
    ADC bas_str_old
    STA bas_str_ptr_lo,X
    BCC @adjusted
    INC bas_str_ptr_hi,X
@adjusted:
    DEX
    BPL @adjust
    LDX bas_str_var

@allocate:
    LDA bas_str_len
    STA bas_str_lens,X
    SEC
    LDA bas_str_start
    SBC bas_str_len
    STA bas_str_start
    STA bas_str
    STA bas_str_ptr_lo,X
    LDA bas_str_start+1
    SBC #0
    STA bas_str_start+1
    STA bas_str+1
    STA bas_str_ptr_hi,X
    LDY bas_str_len
@store:
    DEY
    CPY #$FF
    BEQ @done
    LDA bas_str_buffer,Y
    STA (bas_str),Y
    BRA @store
@done:
    CLC
    RTS

; ============================================================
; Operators
; ============================================================

; Evaluate an expression that must be 0-255: A = value, Z set accordingly.
_bas_byte:
    JSR _bas_expr
    LDA bas_acc+1
    BNE _bas_expr_range
    LDA bas_acc
    RTS
_bas_expr_range:
    JMP _bas_range

; ( expression )
_bas_paren:
    JSR _bas_lparen
    JSR _bas_expr
    JMP _bas_rparen

_bas_expr:
    JSR _bas_and
@loop:
    bas_check_keyword kw_or
    BCS @done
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
    BRA @loop
@done:
    RTS

_bas_and:
    JSR _bas_compare
@loop:
    bas_check_keyword kw_and
    BCS @done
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
    BRA @loop
@done:
    RTS

; Comparison (= <> < > <= >=); the operator is kept as a mask of accepted
; results: 1 less, 2 equal, 4 greater.
_bas_compare:
    JSR _bas_addsub
    LDX #0
@operator:
    SEC                         ; A = character at bas_ip
    SBC #'<'
    CMP #3                      ; '<' '=' '>' are consecutive
    BCS @operator_end
    TAY
    TXA
    ORA @mask,Y
    TAX
    JSR _bas_next_char
    BRA @operator
@mask:
    .byte 1,2,4
@operator_end:
    TXA
    BEQ @done
    PHA
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_addsub
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    LDY #2
    CMP bas_acc
    BNE @different
    LDA bas_rhs+1
    CMP bas_acc+1
    BEQ @result
    LDA bas_rhs
@different:
    CMP bas_acc
    LDA bas_rhs+1
    SBC bas_acc+1
    BVC @signed
    EOR #$80
@signed:
    LDY #1
    ASL                         ; C = less
    BCS @result
    LDY #4
@result:
    STY bas_tmp
    PLA
    AND bas_tmp
    BEQ @set
    LDA #1
@set:
    STA bas_acc
    STZ bas_acc+1
@done:
    RTS

; _bas_addsub, _bas_muldiv and _bas_power return A = character at bas_ip.
_bas_addsub:
    JSR _bas_muldiv
@loop:
    CMP #'+'
    BEQ @operator
    CMP #'-'
    BNE @done
@operator:
    PHA
    JSR _bas_next_char
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_muldiv
    PLA
    STA bas_rhs+1
    PLA
    STA bas_rhs
    PLA
    CMP #'-'
    BEQ @subtract
    CLC
    LDA bas_rhs
    ADC bas_acc
    STA bas_acc
    LDA bas_rhs+1
    ADC bas_acc+1
    BRA @high
@subtract:
    LDA bas_rhs                 ; C=1
    SBC bas_acc
    STA bas_acc
    LDA bas_rhs+1
    SBC bas_acc+1
@high:
    STA bas_acc+1
    LDA (bas_ip)
    BRA @loop
@done:
    RTS

_bas_muldiv:
    JSR _bas_power
@loop:
    CMP #'*'
    BEQ @operator
    CMP #'/'
    BNE @done
@operator:
    PHA
    JSR _bas_next_char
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
    PLA
    CMP #'*'
    BEQ @multiply
    JSR _bas_div16
    BRA @next
@multiply:
    JSR _bas_mul16
@next:
    LDA (bas_ip)
    BRA @loop
@done:
    RTS

; Power is right-associative; a negative exponent is an error.
_bas_power:
    JSR _bas_primary
    JSR _bas_skip_spaces
    CMP #'^'
    BNE @done
    JSR _bas_next_char
    LDA bas_acc
    PHA
    LDA bas_acc+1
    PHA
    JSR _bas_power
    LDA bas_acc+1
    BMI _bas_primary_range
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
    BEQ @end
    LDA bas_pow_base
    STA bas_tmp
    LDA bas_pow_base+1
    STA bas_tmp+1
    JSR _bas_mul16
    LDA bas_pow_exp
    BNE @low
    DEC bas_pow_exp+1
@low:
    DEC bas_pow_exp
    BRA @loop
@end:
    LDA (bas_ip)
@done:
    RTS
_bas_primary_range:
    JMP _bas_range

_bas_primary:
    JSR _bas_skip_spaces
    CMP #'A'
    BCS @name
    CMP #'('
    BEQ @paren
    CMP #'-'
    BEQ @minus
    JSR _bas_parse_num
    jcc _bas_syntax
    RTS
@paren:
    JMP _bas_paren
@minus:
    JSR _bas_next_char
    JSR _bas_primary
    JMP _bas_neg_acc
@name:
    LDY #1                      ; a single letter cannot be a function
    LDA (bas_ip),Y
    CMP #'A'
    BCC @variable
    LDX #(cmd_functions-commands)
    JSR _bas_find_command
    BCS @variable
    JMP (commands+1,X)
@variable:
    JSR _bas_variable
    LDA (bas_ptr)
    STA bas_acc
    LDY #1
    LDA (bas_ptr),Y
    STA bas_acc+1
    RTS

; ============================================================
; Functions
; ============================================================
_bas_fn_peek:
    JSR _bas_paren
    LDA (bas_acc)
    BRA _bas_acc_byte

_bas_fn_len:
    JSR _bas_string_arg
    LDA bas_str_len
    BRA _bas_acc_byte

_bas_fn_asc:
    JSR _bas_string_arg
    LDA bas_str_len
    BEQ _bas_primary_range
    LDA (bas_str)
_bas_acc_byte:
    STA bas_acc
    STZ bas_acc+1
    RTS

_bas_string_arg:
    JSR _bas_lparen
    JSR _bas_need_string
    JMP _bas_rparen

_bas_fn_ticks:
    JSR _bas_lparen
    JSR _bas_rparen
    JSR _tick_read
    STA bas_acc
    STX bas_acc+1
    RTS

; RND(n) returns 0..n-1. The generator is a 16-bit Galois LFSR; eight steps
; per call replace the whole high byte, which decides small results.
_bas_fn_rnd:
    JSR _bas_paren
    LDA bas_acc+1
    jmi _bas_primary_range
    ORA bas_acc
    jeq _bas_primary_range
    JSR _bas_acc_to_tmp
    LDX #8
@step:
    LSR bas_rng+1
    ROR bas_rng
    BCC @stepped
    LDA bas_rng+1
    EOR #$B4
    STA bas_rng+1
@stepped:
    DEX
    BNE @step
    LDA bas_rng
    STA bas_acc
    LDA bas_rng+1
    STA bas_acc+1
    JSR _bas_mul16
    LDA bas_rhs                 ; high word: random * n / 65536
    STA bas_acc
    LDA bas_rhs+1
    STA bas_acc+1
    RTS

; ============================================================
; Numbers
; ============================================================

; Parse decimal, $hex or 0Bbinary digits at bas_ip into bas_acc (modulo 65536).
; C=1 when there was at least one digit. Clobbers A, X and Y.
_bas_parse_num:
    STZ bas_acc
    STZ bas_acc+1
    STZ bas_digits
    LDA (bas_ip)
    CMP #'$'
    BEQ @hex
    CMP #'0'
    BNE @decimal
    LDY #1
    LDA (bas_ip),Y
    AND #$DF
    CMP #'B'
    BEQ @binary
@decimal:
    LDA (bas_ip)
    JSR _bas_is_digit
    BCS @end
    TAY
    ASL bas_acc                 ; 10n = 2n + 8n
    ROL bas_acc+1
    LDX bas_acc+1
    LDA bas_acc
    ASL bas_acc
    ROL bas_acc+1
    ASL bas_acc
    ROL bas_acc+1
    CLC
    ADC bas_acc
    STA bas_acc
    TXA
    ADC bas_acc+1
    STA bas_acc+1
    TYA
    CLC
    ADC bas_acc
    STA bas_acc
    BCC @decimal_next
    INC bas_acc+1
@decimal_next:
    INC bas_digits
    JSR _bas_skip_ip
    BRA @decimal
@hex:
    JSR _bas_skip_ip
    LDA (bas_ip)
    JSR _hex_nib
    BCS @end
    ASL
    ASL
    ASL
    ASL
    LDY #4
@shift:
    ASL
    ROL bas_acc
    ROL bas_acc+1
    DEY
    BNE @shift
    INC bas_digits
    BRA @hex
@binary:
    JSR _bas_skip_ip
@bit:
    JSR _bas_skip_ip
    LDA (bas_ip)
    EOR #'0'
    CMP #2
    BCS @end
    LSR
    ROL bas_acc
    ROL bas_acc+1
    INC bas_digits
    BRA @bit
@end:
    LDA bas_digits
    CMP #1
    RTS

_bas_acc_to_tmp:
    LDA bas_acc
    STA bas_tmp
    LDA bas_acc+1
    STA bas_tmp+1
    RTS

; Print bas_acc as a signed or unsigned decimal number through _con_putc.
_bas_print_int:
    LDA bas_acc+1
    BPL _bas_print_uint
    LDA #'-'
    JSR _con_putc
    JSR _bas_neg_acc
_bas_print_uint:
    JSR _bas_acc_to_tmp
    LDX #0
@digit:
    JSR _bas_div10_tmp
    PHA
    INX
    LDA bas_tmp
    ORA bas_tmp+1
    BNE @digit
@print:
    PLA
    ORA #'0'
    JSR _con_putc
    DEX
    BNE @print
    RTS

; bas_tmp / 10 → bas_tmp, remainder in A. Preserves X.
_bas_div10_tmp:
    LDA #0
    LDY #16
@bit:
    ASL bas_tmp
    ROL bas_tmp+1
    ROL A
    CMP #10
    BCC @next
    SBC #10
    INC bas_tmp
@next:
    DEY
    BNE @bit
    RTS

; Negate bas_acc, or the zero-page word at X. Clobbers A and X.
_bas_neg_acc:
    LDX #bas_acc
_bas_negate:
    SEC
    LDA #0
    SBC 0,X
    STA 0,X
    LDA #0
    SBC 1,X
    STA 1,X
    RTS

; bas_acc * bas_tmp → low word in bas_acc (also right for signed values), high
; word of the unsigned product in bas_rhs. Preserves bas_tmp.
_bas_mul16:
    STZ bas_rhs
    STZ bas_rhs+1
    LDX #17
    CLC
@bit:
    ROR bas_rhs+1
    ROR bas_rhs
    ROR bas_acc+1
    ROR bas_acc
    BCC @next
    CLC
    LDA bas_rhs
    ADC bas_tmp
    STA bas_rhs
    LDA bas_rhs+1
    ADC bas_tmp+1
    STA bas_rhs+1
@next:
    DEX
    BNE @bit
    RTS

; Signed bas_acc / bas_tmp → bas_acc, rounded towards zero.
_bas_div16:
    LDA bas_tmp
    ORA bas_tmp+1
    BNE @valid
    LDX #(str_div0-bas_msgs)
    JMP _bas_error
@valid:
    LDA bas_acc+1
    EOR bas_tmp+1
    PHA                         ; sign of the result
    LDA bas_acc+1
    BPL @dividend_ok
    JSR _bas_neg_acc
@dividend_ok:
    LDA bas_tmp+1
    BPL @divisor_ok
    LDX #bas_tmp
    JSR _bas_negate
@divisor_ok:
    STZ bas_rhs
    STZ bas_rhs+1
    LDX #16
@bit:
    ASL bas_acc
    ROL bas_acc+1
    ROL bas_rhs
    ROL bas_rhs+1
    SEC
    LDA bas_rhs
    SBC bas_tmp
    TAY
    LDA bas_rhs+1
    SBC bas_tmp+1
    BCC @next
    STA bas_rhs+1
    STY bas_rhs
    INC bas_acc
@next:
    DEX
    BNE @bit
    PLA
    BPL @done
    JMP _bas_neg_acc
@done:
    RTS
