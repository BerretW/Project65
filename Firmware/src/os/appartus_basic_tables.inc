; appartus_basic_tables.inc - command tables, keywords and messages of P65 BASIC.
; Included by appartus_basic.asm.

.segment "RODATA"

.macro command word, handler
    .byte word-keywords
    .word handler
.endmacro

; A direct line is searched from cmd_direct and a program line from
; cmd_statements; both end at the first zero offset.
commands:
cmd_direct:
.if P65_BASIC_APP
    command kw_auto, _bas_cmd_auto
    command kw_renum, _bas_cmd_renum
.endif
    command kw_new, _bas_cmd_new
    command kw_list, _bas_cmd_list
    command kw_load, _bas_cmd_load
    .if !P65_BASIC_APP
    command kw_save, _bas_cmd_save
    .endif
    command kw_sdload, _bas_cmd_sdload
    command kw_sdsave, _bas_cmd_sdsave
    command kw_clear, _bas_cmd_clear
    command kw_cont, _bas_cont
    command kw_bye, _bas_bye
cmd_statements:
.if P65_BASIC_APP
    command kw_save, _bas_cmd_save
    command kw_open, _bas_file_open
    command kw_close, _bas_file_close
    command kw_seek, _bas_file_seek
.endif
    command kw_print, _bas_print
    command kw_if, _bas_if
    command kw_goto, _bas_goto
    command kw_gosub, _bas_gosub
    command kw_return, _bas_return
    command kw_for, _bas_for
    command kw_next, _bas_next
    command kw_poke, _bas_poke
    command kw_rem, _bas_rem
    command kw_let, _bas_let
    command kw_while, _bas_while
    command kw_wend, _bas_wend
    command kw_read, _bas_read
    command kw_data, _bas_rem
    command kw_input, _bas_input
    command kw_get, _bas_get
    command kw_wait, _bas_wait
    command kw_dim, _bas_dim
    command kw_stop, _bas_stop
    command kw_end, _bas_end
    command kw_run, _bas_run
    command kw_clr, _bas_clr
    command kw_clear, _bas_clr
    .byte 0
cmd_functions:
.if P65_BASIC_APP
    command kw_get, _bas_fn_file_get
.endif
    command kw_peek, _bas_fn_peek
    command kw_rnd, _bas_fn_rnd
    command kw_int, _bas_paren          ; every value is an integer already
    command kw_asc, _bas_fn_asc
    command kw_len, _bas_fn_len
    command kw_ticks, _bas_fn_ticks
    .byte 0
.assert *-commands <= 256, error, "Command table exceeds X index"

; Keywords share endings where possible. Offset 0 is reserved as the end marker
; of a command table section.
keywords:   .byte 0
.if P65_BASIC_APP
kw_auto:    .byte "AUTO",0
kw_renum:   .byte "RENUM",0
kw_open:    .byte "OPEN",0
kw_close:   .byte "CLOSE",0
kw_seek:    .byte "SEEK",0
.endif
kw_bye:     .byte "BYE",0
kw_new:     .byte "NEW",0
kw_list:    .byte "LIST",0
kw_run:     .byte "RUN",0
kw_sdload:  .byte "SD"
kw_load:    .byte "LOAD",0
kw_sdsave:  .byte "SD"
kw_save:    .byte "SAVE",0
kw_clear:   .byte "CLEAR",0
kw_clr:     .byte "CLR",0
kw_cont:    .byte "CONT",0
kw_rem:     .byte "REM",0
kw_input:   .byte "INPUT",0
kw_get:     .byte "GET",0
kw_wait:    .byte "WAIT",0
kw_ticks:   .byte "TICKS",0
kw_let:     .byte "LET",0
kw_dim:     .byte "DIM",0
kw_if:      .byte "IF",0
kw_then:    .byte "THEN",0
kw_step:    .byte "STEP",0
kw_next:    .byte "NEXT",0
kw_wend:    .byte "W"
kw_end:     .byte "END",0
kw_goto:    .byte "GO"
kw_to:      .byte "TO",0
kw_stop:    .byte "STOP",0
kw_poke:    .byte "POKE",0
kw_peek:    .byte "PEEK",0
kw_len:     .byte "LEN",0
kw_return:  .byte "RETURN",0
kw_asc:     .byte "ASC",0
kw_rnd:     .byte "RND",0
kw_and:     .byte "AND",0
kw_print:   .byte "PR"
kw_int:     .byte "INT",0
kw_read:    .byte "READ",0
kw_data:    .byte "DATA",0
kw_for:     .byte "F"
kw_or:      .byte "OR",0
kw_while:   .byte "WHILE",0
kw_gosub:   .byte "GOSUB",0
kw_chr:     .byte "CHR$",0
kw_mid:     .byte "MID$",0
.assert *-keywords <= 256, error, "Keyword offsets must fit in a byte"

; Messages for _bas_msg, addressed by offset. The BIT-abs skip in _bas_range
; reads address offset*256+$A2; a low offset keeps that read in RAM.
bas_msgs:
str_range:      .byte "?RANGE ERROR",0
str_syntax:     .byte "?SYNTAX ERROR",0
.assert str_syntax-bas_msgs < $80, error, "BIT-abs skip must read RAM"
str_prompt:     .byte "BASIC> ",0
str_ok:         .byte "OK",0
str_ready:      .byte "Ready.",0
str_loaded:     .byte "Loaded.",0
str_sd_loaded:  .byte "Loaded from SD.",0
str_sd_saved:   .byte "Saved to SD.",0
str_sd_cancelled: .byte "Cancelled.",0
str_sd_path:    .byte "?SD PATH",0
str_file_name:  .byte "?FILE NAME",0
str_bad_file:   .byte "?BAD FILE",0
str_break:      .byte "Break in ",0
str_no_cont:    .byte "?CAN'T CONTINUE",0
str_out_data:   .byte "?OUT OF DATA",0
str_undef:      .byte "?UNDEFINED LINE",0
str_nesting:    .byte "?NESTING",0
str_next_wo:    .byte "?NEXT WO FOR",0
str_wend_wo:    .byte "?WEND WO WHILE",0
str_ret_wo:     .byte "?RET WO GOSUB",0
str_div0:       .byte "?DIV/0",0
str_full:       .byte "?PROG FULL",0
.assert *-bas_msgs <= 256, error, "Message offsets must fit in X"

.if P65_BASIC_APP
str_banner:     .byte "P65 BASIC v1.5 (P65)",0
.else
str_banner:     .byte "P65 BASIC v1.5",0
.endif
str_sd_overwrite: .byte "File exists. Replace? (Y/N): ",0

.segment "CODE"
