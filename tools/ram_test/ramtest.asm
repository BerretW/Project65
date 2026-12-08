.setcpu "65C02"

ACIA_DATA    = $C800
ACIA_STATUS  = $C801
ACIA_COMMAND = $C802
ACIA_CONTROL = $C803
VIA1_BASE    = $CC00
VIA1_T1C_L   = VIA1_BASE + 4
VIA1_T1C_H   = VIA1_BASE + 5
VIA1_T1L_L   = VIA1_BASE + 6
VIA1_T1L_H   = VIA1_BASE + 7
VIA1_ACR     = VIA1_BASE + 11
VIA1_IFR     = VIA1_BASE + 13
VIA1_IER     = VIA1_BASE + 14

RESUME_PTR   = $D0
TEST_PTR     = $D2
XOR_MASK     = $D4
FAILED_BIT   = $D5
TEST_ID      = $D6
DIRECTION    = $D7
PHASE        = $D8
MODE         = $D9
ERROR_POLICY = $DA
PASS_LO      = $DB
PASS_HI      = $DC
ERROR_LO     = $DD
ERROR_HI     = $DE
FAILPASS_LO  = $DF
FAILPASS_HI  = $E0
PASS_FAILED  = $E1
SEED         = $E2
TEST_VALUE   = $E3
PTR          = $FE
PTR_HI       = $FF
START_LO     = $E6
START_HI     = $E7
END_LO       = $E8
END_HI       = $E9
EXPECTED     = $EA
ACTUAL       = $EB
FIRST_LO     = $EC
FIRST_HI     = $ED
LAST_LO      = $EE
LAST_HI      = $EF
ERROR_MASK   = $F0
CLOCK_MHZ    = $F1
TICKS_LO     = $F2
TICKS_HI     = $F3
STRESS_LEFT  = $F4
INPUT_VALID  = $F5

.macro putc_a
    .local wait_tx
    tax
wait_tx:
    lda ACIA_STATUS
    and #$10
    beq wait_tx
    txa
    sta ACIA_DATA
.endmacro

.macro print_string string
    .local next_char, done
    ldy #$00
next_char:
    lda string,y
    beq done
    putc_a
    iny
    bne next_char
done:
.endmacro

.macro print_hex_byte
    tay
    tya
    lsr a
    lsr a
    lsr a
    lsr a
    and #$0F
    tax
    lda hex_digits,x
    putc_a
    tya
    and #$0F
    tax
    lda hex_digits,x
    putc_a
.endmacro

.macro print_hex_word high_byte, low_byte
    lda high_byte
    print_hex_byte
    lda low_byte
    print_hex_byte
.endmacro

.macro read_char
    .local wait_rx
wait_rx:
    lda ACIA_STATUS
    and #$08
    beq wait_rx
    lda ACIA_DATA
.endmacro

.macro read_hex16 low_byte, high_byte
    .local digit_loop, read_digit, parse_digit, numeric_digit, append_digit
    .local invalid, finished
    lda #$01
    sta INPUT_VALID
    stz low_byte
    stz high_byte
    ldy #$04
digit_loop:
read_digit:
    read_char
    cmp #$0D
    beq read_digit
    cmp #$0A
    beq read_digit
    putc_a
    cmp #'0'
    bcc invalid
    cmp #'9'+1
    bcc numeric_digit
    ora #$20
    cmp #'a'
    bcc invalid
    cmp #'f'+1
    bcs invalid
    sec
    sbc #'a'-10
    bra append_digit
numeric_digit:
    sec
    sbc #'0'
append_digit:
    tax
    asl low_byte
    rol high_byte
    asl low_byte
    rol high_byte
    asl low_byte
    rol high_byte
    asl low_byte
    rol high_byte
    txa
    ora low_byte
    sta low_byte
    dey
    bne digit_loop
    bra finished
invalid:
    stz INPUT_VALID
finished:
.endmacro

.macro set_test test_number, entry_label
    lda #test_number
    sta TEST_ID
    lda #<entry_label
    sta TEST_PTR
    lda #>entry_label
    sta TEST_PTR+1
.endmacro

.macro fail_at resume_label
    lda #<resume_label
    sta RESUME_PTR
    lda #>resume_label
    sta RESUME_PTR+1
    jmp report_failure
.endmacro

.macro set_ptr_start
    lda START_LO
    sta PTR
    lda START_HI
    sta PTR_HI
.endmacro

.macro set_ptr_end
    lda END_LO
    sta PTR
    lda END_HI
    sta PTR_HI
.endmacro

.macro ptr_next_up loop_label, done_label
    .local increment
    lda PTR_HI
    cmp END_HI
    bne increment
    lda PTR
    cmp END_LO
    beq done_label
increment:
    inc PTR
    bne loop_label
    inc PTR_HI
    jmp loop_label
.endmacro

.macro ptr_next_down loop_label, done_label
    .local decrement
    lda PTR_HI
    cmp START_HI
    bne decrement
    lda PTR
    cmp START_LO
    beq done_label
decrement:
    lda PTR
    bne :+
    dec PTR_HI
:
    dec PTR
    jmp loop_label
.endmacro

.macro ramless_pattern page, value
    .local write_byte, read_byte, write_error
    ldx #$00
    lda #value
write_byte:
    sta page,x
    inx
    bne write_byte
    ldx #$00
read_byte:
    lda page,x
    cmp #value
    beq :+
    jmp ramless_failure
:
    inx
    bne read_byte
.endmacro

.macro ramless_byte address, value
    lda #value
    sta address
    lda address
    cmp #value
    beq :+
    jmp ramless_failure
:
.endmacro

.macro walking_site first_value, complement, loop_label, next_label
    lda #first_value
    sta TEST_VALUE
loop_label:
    lda TEST_VALUE
    .if complement
        eor #$FF
    .endif
    sta EXPECTED
    sta (PTR)
    lda (PTR)
    sta ACTUAL
    cmp EXPECTED
    beq next_label
    fail_at next_label
next_label:
    asl TEST_VALUE
    bne loop_label
.endmacro

.macro fill_value value, loop_label, done_label
    set_ptr_start
loop_label:
    lda #value
    sta (PTR)
    ptr_next_up loop_label, done_label
.endmacro

.macro verify_value value, loop_label, next_label, done_label
    set_ptr_start
loop_label:
    lda (PTR)
    sta ACTUAL
    cmp #value
    beq :+
    lda #value
    sta EXPECTED
    fail_at next_label
:
next_label:
    ptr_next_up loop_label, done_label
.endmacro

.macro checker_value
    .local even_byte, value_ready
    lda PTR
    and #$01
    beq even_byte
    lda #$AA
    bra value_ready
even_byte:
    lda #$55
value_ready:
    ldy TEST_VALUE
    beq :+
    eor #$FF
:
.endmacro

.macro checker_fill loop_label, done_label
    set_ptr_start
loop_label:
    checker_value
    sta (PTR)
    ptr_next_up loop_label, done_label
.endmacro

.macro checker_verify loop_label, next_label, done_label
    set_ptr_start
loop_label:
    checker_value
    sta EXPECTED
    lda (PTR)
    sta ACTUAL
    cmp EXPECTED
    beq :+
    fail_at next_label
:
next_label:
    ptr_next_up loop_label, done_label
.endmacro

.macro march_up expected, replacement, loop_label, next_label, done_label
    set_ptr_start
loop_label:
    lda (PTR)
    sta ACTUAL
    cmp #expected
    beq :+
    lda #expected
    sta EXPECTED
    fail_at next_label
:
    lda #replacement
    sta (PTR)
next_label:
    ptr_next_up loop_label, done_label
.endmacro

.macro march_down expected, replacement, loop_label, next_label, done_label
    set_ptr_end
loop_label:
    lda (PTR)
    sta ACTUAL
    cmp #expected
    beq :+
    lda #expected
    sta EXPECTED
    fail_at next_label
:
    lda #replacement
    sta (PTR)
next_label:
    ptr_next_down loop_label, done_label
.endmacro

.macro march_down_read expected, loop_label, next_label, done_label
    set_ptr_end
loop_label:
    lda (PTR)
    sta ACTUAL
    cmp #expected
    beq :+
    lda #expected
    sta EXPECTED
    fail_at next_label
:
next_label:
    ptr_next_down loop_label, done_label
.endmacro

.macro advance_lfsr
    .local no_feedback
    asl TEST_VALUE
    bcc no_feedback
    lda TEST_VALUE
    eor #$1D
    sta TEST_VALUE
no_feedback:
.endmacro

.macro print_counters
    print_string pass_count_text
    print_hex_word PASS_HI, PASS_LO
    print_string failed_pass_text
    print_hex_word FAILPASS_HI, FAILPASS_LO
    print_string total_error_text
    print_hex_word ERROR_HI, ERROR_LO
    print_string first_error_text
    print_hex_word FIRST_HI, FIRST_LO
    print_string last_error_text
    print_hex_word LAST_HI, LAST_LO
    print_string error_mask_text
    lda ERROR_MASK
    print_hex_byte
    print_string crlf
.endmacro

.segment "CODE"

reset:
    sei
    cld
    lda #$7F
    sta VIA1_IER
    lda #$09
    sta ACIA_COMMAND
    lda #$1F
    sta ACIA_CONTROL

    print_string banner
    print_string startup_text

    ; Verify the zero page and stack page without using RAM or the stack.
    ramless_pattern $0000, $00
    ramless_pattern $0000, $FF
    ramless_pattern $0100, $00
    ramless_pattern $0100, $FF

    stz ERROR_LO
    stz ERROR_HI
    stz FAILPASS_LO
    stz FAILPASS_HI
    stz PASS_LO
    stz PASS_HI
    stz ERROR_MASK
    stz FIRST_LO
    stz FIRST_HI
    stz LAST_LO
    stz LAST_HI
    stz PASS_FAILED
    lda #$A5
    sta SEED
    lda #$04
    sta CLOCK_MHZ
    stz ERROR_POLICY
    stz START_LO
    lda #$02
    sta START_HI
    lda #$FF
    sta END_LO
    lda #$7F
    sta END_HI
    jmp main_menu

main_menu:
    print_string menu_title
    print_counters
    print_string menu_range
    print_hex_word START_HI, START_LO
    print_string range_separator
    print_hex_word END_HI, END_LO
    print_string menu_clock
    lda CLOCK_MHZ
    cmp #$10
    beq menu_clock_sixteen
    clc
    adc #'0'
    putc_a
    bra menu_clock_done
menu_clock_sixteen:
    print_string clock_sixteen_text
menu_clock_done:
    print_string menu_policy
    lda ERROR_POLICY
    beq policy_stop_text
    print_string policy_continue
    bra menu_options
policy_stop_text:
    print_string policy_stop
menu_options:
    print_string menu_items
menu_read:
    read_char
    cmp #'1'
    bne :+
    jmp choose_quick
:
    cmp #'2'
    bne :+
    jmp choose_full
:
    cmp #'3'
    bne :+
    jmp choose_burn
:
    cmp #'4'
    bne :+
    jmp choose_stress
:
    cmp #'5'
    bne :+
    jmp choose_retention
:
    cmp #'6'
    bne :+
    jmp choose_custom
:
    cmp #'e'
    bne :+
    jmp toggle_policy
:
    cmp #'E'
    bne :+
    jmp toggle_policy
:
    cmp #'k'
    bne :+
    jmp choose_clock
:
    cmp #'K'
    bne :+
    jmp choose_clock
:
    bra menu_read

choose_quick:
    lda #$01
    sta MODE
    jmp run_selected
choose_full:
    lda #$02
    sta MODE
    jmp run_selected
choose_burn:
    lda #$03
    sta MODE
    jmp run_selected
choose_stress:
    lda #$04
    sta MODE
    jmp run_selected
choose_retention:
    lda #$05
    sta MODE
    stz PASS_FAILED
    inc PASS_LO
    bne :+
    inc PASS_HI
:
    jmp run_selected

toggle_policy:
    lda ERROR_POLICY
    eor #$01
    sta ERROR_POLICY
    jmp main_menu

choose_clock:
    print_string clock_prompt
    read_char
    cmp #'1'
    beq clock_one
    cmp #'2'
    beq clock_two
    cmp #'4'
    beq clock_four
    cmp #'8'
    beq clock_eight
    cmp #'A'
    beq clock_sixteen
    cmp #'a'
    beq clock_sixteen
    jmp main_menu
clock_one:
    lda #$01
    bra clock_set
clock_two:
    lda #$02
    bra clock_set
clock_four:
    lda #$04
    bra clock_set
clock_eight:
    lda #$08
    bra clock_set
clock_sixteen:
    lda #$10
clock_set:
    sta CLOCK_MHZ
    jmp main_menu

choose_custom:
    print_string custom_start_prompt
    read_hex16 START_LO, START_HI
    lda INPUT_VALID
    bne :+
    jmp custom_invalid
:
    print_string custom_end_prompt
    read_hex16 END_LO, END_HI
    lda INPUT_VALID
    bne :+
    jmp custom_invalid
:
    lda START_HI
    cmp #$02
    bcc custom_invalid
    cmp #$80
    bcs custom_invalid
    lda END_HI
    cmp #$80
    bcs custom_invalid
    cmp START_HI
    bcc custom_invalid
    bne custom_valid
    lda END_LO
    cmp START_LO
    bcc custom_invalid
custom_valid:
    lda #$06
    sta MODE
    jmp run_selected
custom_invalid:
    print_string invalid_range
    jmp main_menu

run_selected:
    lda MODE
    cmp #$04
    bne :+
    jmp stress_only
:
    cmp #$05
    bne :+
    jmp retention_only
:
    lda MODE
    cmp #$03
    bne :+
    jmp burn_in_loop
:
    jmp run_suite

burn_in_loop:
    print_string burn_banner
    jmp run_suite

run_suite:
    inc PASS_LO
    bne :+
    inc PASS_HI
:
    stz PASS_FAILED
    print_string pass_start
    print_hex_word PASS_HI, PASS_LO
    print_string crlf

 t01_start:
    set_test $01, t01_start
    print_string test_t01
    stz DIRECTION
    lda #'R'
    sta PHASE
    set_ptr_start
    walking_site $01, 0, t01_ones_start, t01_ones_start_next
    set_ptr_end
    walking_site $01, 0, t01_ones_end, t01_ones_end_next
    print_string test_pass

 t02_start:
    set_test $02, t02_start
    print_string test_t02
    stz DIRECTION
    lda #'R'
    sta PHASE
    set_ptr_start
    walking_site $01, 1, t02_zeros_start, t02_zeros_start_next
    set_ptr_end
    walking_site $01, 1, t02_zeros_end, t02_zeros_end_next
    print_string test_pass

t03_start:
    set_test $03, t03_start
    print_string test_t03
    stz DIRECTION
    lda #'W'
    sta PHASE
    set_ptr_start
t03_address_write:
    lda PTR
    sta (PTR)
    ptr_next_up t03_address_write, t03_address_write_done
t03_address_write_done:
    lda #'V'
    sta PHASE
    set_ptr_start
t03_address_verify:
    lda PTR
    sta EXPECTED
    lda (PTR)
    sta ACTUAL
    cmp EXPECTED
    beq :+
    fail_at t03_address_verify_next
:
t03_address_verify_next:
    ptr_next_up t03_address_verify, t03_address_verify_done
t03_address_verify_done:
    lda #'W'
    sta PHASE
    set_ptr_start
t03_high_write:
    lda PTR_HI
    sta (PTR)
    ptr_next_up t03_high_write, t03_high_write_done
t03_high_write_done:
    lda #'V'
    sta PHASE
    set_ptr_start
t03_high_verify:
    lda PTR_HI
    sta EXPECTED
    lda (PTR)
    sta ACTUAL
    cmp EXPECTED
    beq :+
    fail_at t03_high_verify_next
:
t03_high_verify_next:
    ptr_next_up t03_high_verify, t03_high_verify_done
t03_high_verify_done:
    print_string test_pass

t04_start:
    set_test $04, t04_start
    print_string test_t04
    stz DIRECTION
    lda #'W'
    sta PHASE
    fill_value $00, t04_zero_write, t04_zero_write_done
t04_zero_write_done:
    lda #'V'
    sta PHASE
    verify_value $00, t04_zero_read, t04_zero_read_next, t04_zero_read_done
t04_zero_read_done:
    lda #'W'
    sta PHASE
    fill_value $FF, t04_ff_write, t04_ff_write_done
t04_ff_write_done:
    lda #'V'
    sta PHASE
    verify_value $FF, t04_ff_read, t04_ff_read_next, t04_ff_read_done
t04_ff_read_done:
    print_string test_pass

t05_start:
    set_test $05, t05_start
    print_string test_t05
    stz DIRECTION
    lda #'W'
    sta PHASE
    lda #$00
    sta TEST_VALUE
    checker_fill checker_write_a, checker_write_a_done
checker_write_a_done:
    lda #'V'
    sta PHASE
    checker_verify checker_read_a, checker_read_a_next, checker_read_a_done
checker_read_a_done:
    lda #$01
    sta TEST_VALUE
    lda #'W'
    sta PHASE
    checker_fill checker_write_b, checker_write_b_done
checker_write_b_done:
    lda #'V'
    sta PHASE
    checker_verify checker_read_b, checker_read_b_next, checker_read_b_done
checker_read_b_done:
    print_string test_pass

    lda MODE
    cmp #$01
    beq suite_complete
    jmp t06_entry

suite_complete:
    jmp pass_complete

t06_entry:
    set_test $06, t06_entry
    print_string test_t06
    stz DIRECTION
    lda #'W'
    sta PHASE
    fill_value $00, t06_clear, t06_clear_done
t06_clear_done:
    lda #'R'
    sta PHASE
    march_up $00, $FF, t06_up_zero, t06_up_zero_next, t06_up_zero_done
t06_up_zero_done:
    lda #'R'
    sta PHASE
    march_up $FF, $00, t06_up_one, t06_up_one_next, t06_up_one_done
t06_up_one_done:
    lda #$01
    sta DIRECTION
    lda #'R'
    sta PHASE
    march_down $00, $FF, t06_down_zero, t06_down_zero_next, t06_down_zero_done
t06_down_zero_done:
    lda #'R'
    sta PHASE
    march_down $FF, $00, t06_down_one, t06_down_one_next, t06_down_one_done
t06_down_one_done:
    lda #'R'
    sta PHASE
    march_down_read $00, t06_down_verify, t06_down_verify_next, t06_down_verify_done
t06_down_verify_done:
    stz DIRECTION
    print_string test_pass

t07_entry:
    set_test $07, t07_entry
    print_string test_t07
    stz DIRECTION
    lda #'W'
    sta PHASE
    lda SEED
    sta TEST_VALUE
    set_ptr_start
t07_write:
    lda TEST_VALUE
    sta (PTR)
    advance_lfsr
    ptr_next_up t07_write, t07_write_done
t07_write_done:
    lda SEED
    sta TEST_VALUE
    lda #'V'
    sta PHASE
    set_ptr_start
t07_verify:
    lda TEST_VALUE
    sta EXPECTED
    lda (PTR)
    sta ACTUAL
    cmp EXPECTED
    beq :+
    fail_at t07_verify_next
:
t07_verify_next:
    advance_lfsr
    ptr_next_up t07_verify, t07_verify_done
t07_verify_done:
    inc SEED
    bne :+
    inc SEED
:
    print_string test_pass

t08_entry:
    set_test $08, t08_entry
    print_string test_t08
    jmp retention_test

retention_only:
    jmp t08_entry
retention_test:
    stz DIRECTION
    lda #'W'
    sta PHASE
    lda #$00
    sta TEST_VALUE
    checker_fill retention_fill, retention_fill_done
retention_fill_done:
    lda #$01
    sta TICKS_LO
    sta INPUT_VALID
    jmp retention_delay
retention_after_one:
    lda #'V'
    sta PHASE
    lda #$00
    sta TEST_VALUE
    checker_verify retention_read_one, retention_read_one_next, retention_read_one_done
retention_read_one_done:
    lda #$0A
    sta TICKS_LO
    lda #$02
    sta INPUT_VALID
    jmp retention_delay
retention_after_ten:
    lda #'V'
    sta PHASE
    lda #$00
    sta TEST_VALUE
    checker_verify retention_read_ten, retention_read_ten_next, retention_read_ten_done
retention_read_ten_done:
    lda #$3C
    sta TICKS_LO
    lda #$03
    sta INPUT_VALID
    jmp retention_delay
retention_after_sixty:
    lda #'V'
    sta PHASE
    lda #$00
    sta TEST_VALUE
    checker_verify retention_read_sixty, retention_read_sixty_next, retention_read_sixty_done
retention_read_sixty_done:
    print_string test_pass
    lda MODE
    cmp #$05
    beq :+
    jmp t09_entry
:
    jmp pass_complete

retention_delay:
    lda TICKS_LO
    sta STRESS_LEFT
    stz TICKS_LO
    stz TICKS_HI
    ldx STRESS_LEFT
retention_seconds:
    lda CLOCK_MHZ
    cmp #$01
    beq retention_rate_1
    cmp #$02
    beq retention_rate_2
    cmp #$04
    beq retention_rate_4
    cmp #$08
    beq retention_rate_8
    lda #$F4
    bra retention_add_rate
retention_rate_1:
    lda #$0F
    bra retention_add_rate
retention_rate_2:
    lda #$1F
    bra retention_add_rate
retention_rate_4:
    lda #$3D
    bra retention_add_rate
retention_rate_8:
    lda #$7A
retention_add_rate:
    clc
    adc TICKS_LO
    sta TICKS_LO
    lda TICKS_HI
    adc #$00
    sta TICKS_HI
    dex
    bne retention_seconds
    lda #$40
    sta VIA1_ACR
    lda #$FF
    sta VIA1_T1L_L
    sta VIA1_T1L_H
    sta VIA1_T1C_L
    sta VIA1_T1C_H
retention_wait:
    lda VIA1_IFR
    and #$40
    beq retention_wait
    lda VIA1_T1C_L
    lda TICKS_LO
    bne retention_dec_low
    lda TICKS_HI
    beq retention_delay_done
    dec TICKS_HI
retention_dec_low:
    dec TICKS_LO
    bra retention_wait
retention_delay_done:
    lda INPUT_VALID
    cmp #$01
    bne :+
    jmp retention_after_one
:
    cmp #$02
    bne :+
    jmp retention_after_ten
:
    jmp retention_after_sixty

stress_only:
    set_test $09, stress_only_entry
    print_string test_t09
    lda #$00
    sta STRESS_LEFT
stress_only_entry:
    inc PASS_LO
    bne :+
    inc PASS_HI
:
    stz PASS_FAILED
    stz DIRECTION
    lda #'W'
    sta PHASE
    set_ptr_start
stress_write:
    lda PTR
    eor PTR_HI
    eor PASS_LO
    sta EXPECTED
    sta (PTR)
    lda (PTR)
    sta ACTUAL
    cmp EXPECTED
    beq :+
    fail_at stress_write_next
:
stress_write_next:
    ptr_next_up stress_write, stress_write_done
stress_write_done:
    jmp stress_only_entry

t09_entry:
    set_test $09, t09_entry
    print_string test_t09
    lda #$0A
    sta STRESS_LEFT
    stz TEST_VALUE
stress_sweep:
    lda #$00
    sta DIRECTION
    lda #'W'
    sta PHASE
    set_ptr_start
t09_sweep:
    lda PTR
    eor PTR_HI
    eor TEST_VALUE
    sta EXPECTED
    sta (PTR)
    lda (PTR)
    sta ACTUAL
    cmp EXPECTED
    beq :+
    fail_at t09_sweep_next
:
t09_sweep_next:
    ptr_next_up t09_sweep, t09_sweep_done
t09_sweep_done:
    inc TEST_VALUE
    dec STRESS_LEFT
    bne stress_sweep
    print_string test_pass
    jmp pass_complete

pass_complete:
    print_string final_ramless
    ramless_pattern $0100, $00
    ramless_pattern $0100, $FF
    ramless_byte $00FE, $00
    ramless_byte $00FF, $00
    ramless_byte $00FE, $FF
    ramless_byte $00FF, $FF
    lda MODE
    cmp #$03
    beq burn_status
    print_string summary_title
    jmp main_menu
burn_status:
    print_string burn_status_text
    print_counters
    jmp run_suite

report_failure:
    lda ERROR_LO
    ora ERROR_HI
    bne :+
    lda PTR
    sta FIRST_LO
    lda PTR_HI
    sta FIRST_HI
:
    inc ERROR_LO
    bne :+
    inc ERROR_HI
:
    lda PASS_FAILED
    bne :+
    lda #$01
    sta PASS_FAILED
    inc FAILPASS_LO
    bne :+
    inc FAILPASS_HI
:
    lda PTR
    sta LAST_LO
    lda PTR_HI
    sta LAST_HI
    lda EXPECTED
    eor ACTUAL
    sta XOR_MASK
    ora ERROR_MASK
    sta ERROR_MASK
    ldx #$00
    lda XOR_MASK
find_failed_bit:
    lsr a
    bcs failed_bit_found
    inx
    cpx #$08
    bne find_failed_bit
    ldx #$00
failed_bit_found:
    stx FAILED_BIT
    print_string error_header
    lda TEST_ID
    print_hex_byte
    print_string error_pass
    print_hex_word PASS_HI, PASS_LO
    print_string error_address
    print_hex_word PTR_HI, PTR
    print_string error_expected
    lda EXPECTED
    print_hex_byte
    print_string error_actual
    lda ACTUAL
    print_hex_byte
    print_string error_xor
    lda XOR_MASK
    print_hex_byte
    print_string error_bit
    lda FAILED_BIT
    clc
    adc #'0'
    putc_a
    print_string error_direction
    lda DIRECTION
    beq error_ascending
    print_string direction_desc
    bra error_phase
error_ascending:
    print_string direction_asc
error_phase:
    print_string error_phase_text
    lda PHASE
    putc_a
    print_string crlf
    lda ERROR_POLICY
    bne continue_after_error
    print_string error_prompt
error_prompt_read:
    read_char
    ora #$20
    cmp #'s'
    bne :+
    jmp error_stop
:
    cmp #'c'
    beq continue_after_error
    cmp #'r'
    beq retry_test
    bra error_prompt_read
continue_after_error:
    jmp (RESUME_PTR)
retry_test:
    jmp (TEST_PTR)

error_stop:
    print_counters
    jmp stop

stop:
    print_string stopped_text
    jmp stop

ramless_failure:
    print_string ramless_failed
    jmp stop

; This path is only reached when a serial input line contains non-hex data.
invalid_input:
    print_string invalid_range
    jmp main_menu

.segment "RODATA"

hex_digits:          .byte "0123456789ABCDEF"
banner:              .byte $0D,$0A,"PROJECT65 RAMTEST 1.0",$0D,$0A,0
startup_text:        .byte "RAMLESS ZP/STACK CHECK; ACIA 19200 8N1",$0D,$0A,0
menu_title:          .byte $0D,$0A,"PROJECT65 SRAM DIAGNOSTIC",$0D,$0A,0
menu_range:          .byte "RAM RANGE $",0
range_separator:     .byte "-$",0
menu_clock:          .byte "  CLOCK MHz: ",0
menu_policy:         .byte "  ERRORS: ",0
policy_stop:         .byte "STOP (E TO TOGGLE)",$0D,$0A,0
policy_continue:     .byte "CONTINUE (E TO TOGGLE)",$0D,$0A,0
menu_items:          .byte "[1] QUICK [2] FULL [3] BURN-IN [4] STRESS [5] RETENTION [6] CUSTOM",$0D,$0A
                     .byte "[K] CLOCK [E] ERROR POLICY",$0D,$0A,"SELECT > ",0
clock_prompt:        .byte $0D,$0A,"CLOCK MHz [1/2/4/8/A=16] > ",0
clock_sixteen_text:  .byte "16",0
custom_start_prompt: .byte $0D,$0A,"START (0200-7FFF, 4 HEX) > ",0
custom_end_prompt:   .byte $0D,$0A,"END   (START-7FFF, 4 HEX) > ",0
invalid_range:       .byte "INVALID RANGE/HEX; USE $0200-$7FFF",$0D,$0A,0
pass_start:          .byte $0D,$0A,"TEST PASS ",0
burn_banner:         .byte $0D,$0A,"BURN-IN MODE",$0D,$0A,0
test_t01:            .byte "T01 WALKING ONES ... ",0
test_t02:            .byte "T02 WALKING ZEROS ... ",0
test_t03:            .byte "T03 ADDRESS BUS ... ",0
test_t04:            .byte "T04 SOLID BITS ... ",0
test_t05:            .byte "T05 CHECKERBOARD ... ",0
test_t06:            .byte "T06 MARCH C- ... ",0
test_t07:            .byte "T07 PSEUDORANDOM ... ",0
test_t08:            .byte "T08 RETENTION ... ",0
test_t09:            .byte "T09 STRESS ... ",0
test_pass:           .byte "PASS",$0D,$0A,0
final_ramless:       .byte "RAMLESS ZP/STACK VERIFY ... ",0
summary_title:       .byte "RUN COMPLETE",$0D,$0A,0
burn_status_text:    .byte "BURN-IN STATUS",$0D,$0A,0
pass_count_text:     .byte "PASSES: $",0
failed_pass_text:    .byte " FAILED PASSES: $",0
total_error_text:    .byte " ERRORS: $",0
first_error_text:    .byte " FIRST: $",0
last_error_text:     .byte " LAST: $",0
error_mask_text:     .byte " MASK: $",0
error_header:        .byte $0D,$0A,"MEMORY ERROR T",0
error_pass:          .byte " PASS $",0
error_address:       .byte " ADDRESS $",0
error_expected:      .byte " EXPECTED $",0
error_actual:        .byte " ACTUAL $",0
error_xor:           .byte " XOR $",0
error_bit:           .byte " FAILED D",0
error_direction:     .byte " DIR ",0
direction_asc:       .byte "ASC",0
direction_desc:      .byte "DESC",0
error_phase_text:    .byte " PHASE ",0
error_prompt:        .byte "[S]TOP [C]ONTINUE [R]ETRY > ",0
stopped_text:        .byte "RAMTEST STOPPED",$0D,$0A,0
ramless_failed:      .byte $0D,$0A,"RAMLESS ZP/STACK FAIL",$0D,$0A,0
crlf:                .byte $0D,$0A,0

.segment "VECTORS"
    .addr stop
    .addr reset
    .addr stop
