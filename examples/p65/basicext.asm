; BASICEXT.P65: the official AppartusBASIC extension package (BASIC_EXT).
;
;   AUTO [start[,step]]          automatic line numbers, ESC ends
;   RENUM [start[,step[,old]]]   renumber lines from old, update references
;
; Load with XLOAD; see docs/p65/BASIC_EXTENSION_ABI.md. Module state lives in
; the module bank; the zero page below is only scratch inside one event.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

BAS_LINE_MAX = 80
AUTO_MAX     = BAS_LINE_MAX - 6 ; leave room for "NNNNN "
TEXT_MAX     = 251              ; longest text BX_STORE takes
HANDLER      = $8080

ptr   = $80                     ; program line or input buffer
src   = $82                     ; source character
out   = $84                     ; output buffer position
value = $86
kwp   = $88
len   = $8A                     ; length of the rewritten text

.segment "HEADER"
    .res 64

.segment "CODE"
start:
    .byte BASIC_EXT_ABI
    .byte "AUTO", 0, "RENUM", 0
    .byte "VCLS", 0, "VCOLOR", 0, "VLOCATE", 0, "VPUT", 0, "VPRINT", 0, 0
    .res HANDLER - $8040 - (* - start)

handler:
    .assert handler = HANDLER, lderror, "BASICEXT entry moved"
    cmp #BASIC_EXT_PROMPT
    jeq auto_prompt
    cmp #BASIC_EXT_LINE
    jeq auto_line
    cpx #2
    jcs video
    cpy #1                      ; AUTO and RENUM work only in a direct line
    jne syntax
    txa
    jeq auto
    jmp renum

syntax:
    lda #BASIC_EXT_ERR_SYNTAX
    sec
    rts
range:
    lda #BASIC_EXT_ERR_RANGE
    sec
    rts
full:
    lda #BASIC_EXT_ERR_FULL
    sec
    rts

; ---------------------------------------------------------------------------
; Text graphics: optional PICOVGA.P65 provider, resolved on every call.
; No declared dependency: AUTO/RENUM remain usable without video hardware.
; Validate the whole statement before producing any hardware side effect.
; ---------------------------------------------------------------------------
video:
    phx
    tsx
    inx
    stx video_sp
    plx
    cpx #2
    beq vcls
    cpx #3
    beq vcolor
    cpx #4
    beq vlocate
    cpx #5
    jeq vput
    cpx #6
    jeq vprint
    jmp syntax

vcls:
    jsr video_end
    ldx #VGA_CLEAR
    jmp video_invoke

vcolor:
    jsr video_expr
    cmp #8
    jcs range
    sta video_fg
    ldx #BX_PEEK
    jsr OS_BASIC_EXT
    cmp #','
    beq @background
    jsr video_end
    lda video_fg
    ldx #VGA_FOREGROUND
    jmp video_invoke
@background:
    jsr video_comma
    jsr video_expr
    cmp #8
    jcs range
    asl a
    asl a
    asl a
    asl a
    ora video_fg
    sta video_fg
    jsr video_end
    lda video_fg
    ldx #VGA_COLOR
    jmp video_invoke

vlocate:
    jsr video_coords
    jsr video_end
    jmp video_cursor

vput:
    jsr video_coords
    jsr video_comma
    jsr video_expr
    sta video_char
    jsr video_end
    jsr video_cursor
    lda video_char
    ldx #VGA_PUTC
    jmp video_invoke

vprint:
    ldx #VGA_PRESENT
    jsr video_invoke
    ldx #BX_PRINT
    jsr OS_BASIC_EXT
    jcs syntax
    clc
    rts

video_coords:
    jsr video_expr
    cmp #40
    jcs range_abort
    sta video_col
    jsr video_comma
    jsr video_expr
    cmp #25
    jcs range_abort
    sta video_row
    rts

video_cursor:
    lda video_col
    ldy video_row
    ldx #VGA_LOCATE
    ; A failed cursor call must stop VPUT as well as VLOCATE.
    jmp video_invoke

video_expr:
    ldx #BX_EXPR
    jsr OS_BASIC_EXT
    bcs syntax_abort
    cpy #0
    bne range_abort
    rts
video_comma:
    ldx #BX_PEEK
    jsr OS_BASIC_EXT
    cmp #','
    bne syntax_abort
    ldx #BX_SKIP
    jmp OS_BASIC_EXT
video_end:
    ldx #BX_PEEK
    jsr OS_BASIC_EXT
    cmp #0
    beq @ok
    cmp #':'
    bne syntax_abort
@ok:
    rts

; All helpers that may report errors run at varying call depths. Restore only
; the module's stack level; the kernel gate and interpreter retain ownership.
video_invoke:
    jsr OS_IFACE_CALL
    .byte IFACE_PICOVGA, 1
    bcs syntax_abort
    clc
    rts
syntax_abort:
    ldx video_sp
    txs
    jmp syntax
range_abort:
    ldx video_sp
    txs
    jmp range

video_sp:   .byte 0
video_fg:   .byte 0
video_col:  .byte 0
video_row:  .byte 0
video_char: .byte 0

; ---------------------------------------------------------------------------
; AUTO
; ---------------------------------------------------------------------------
auto:
    lda #10
    sta args
    sta args+2
    stz args+1
    stz args+3
    ldx #2
    jsr parse_args
    jcs syntax
    lda args
    sta auto_next
    lda args+1
    sta auto_next+1
    lda args+2
    sta auto_step
    lda args+3
    sta auto_step+1
    lda #1
    ldx #BX_HOOK
    jsr OS_BASIC_EXT
    clc
    rts

; X = 1: the previous line was stored, so step on.
auto_prompt:
    cpx #0
    beq @show
    clc
    lda auto_next
    adc auto_step
    tax
    lda auto_next+1
    adc auto_step+1
    jcs range
    sta auto_next+1
    stx auto_next
@show:
    jsr auto_number
    ldx #0
@digit:
    lda digits,x
    jsr ROM_PUTC
    inx
    cpx count
    bne @digit
    lda #' '
    jsr ROM_PUTC
    lda #AUTO_MAX
    clc
    rts

; X/Y = input buffer: put the line number in front of the typed text.
auto_line:
    stx ptr
    sty ptr+1
    jsr auto_number
    ldy #0
@length:
    lda (ptr),y
    beq @move
    iny
    bne @length
@move:
    sec                         ; out = ptr + digits + 1
    lda ptr
    adc count
    sta out
    lda ptr+1
    adc #0
    sta out+1
    tya
    sec
    adc count
    sta new_len
@copy:                          ; including the NUL; the line is shorter than 128
    lda (ptr),y
    sta (out),y
    dey
    bpl @copy
    ldy #0
@prefix:
    lda digits,y
    sta (ptr),y
    iny
    cpy count
    bne @prefix
    lda #' '
    sta (ptr),y
    ldy new_len
    clc
    rts

auto_number:
    lda auto_next
    sta value
    lda auto_next+1
    sta value+1
    jmp format

; ---------------------------------------------------------------------------
; RENUM
; ---------------------------------------------------------------------------
renum:
    lda #10
    sta args
    sta args+2
    lda #1
    sta args+4
    stz args+1
    stz args+3
    stz args+5
    ldx #3
    jsr parse_args
    jcs range

    ; The new numbers must stay above the unchanged lines and fit in 16 bits.
    stz value
    stz value+1                 ; last unchanged number
    jsr first_line
@unchanged:
    jsr line_end
    beq @order
    jsr in_range
    bcs @order
    lda (ptr)
    sta value
    ldy #1
    lda (ptr),y
    sta value+1
    jsr next_line
    bra @unchanged
@order:
    lda value
    cmp args
    lda value+1
    sbc args+1
    jcs range
    jsr line_end
    beq @edit
    jsr first_number
@fits:
    jsr next_line
    jsr line_end
    beq @edit
    jsr next_number
    bcc @fits
    jmp range

@edit:
    ldx #BX_EDIT
    jsr OS_BASIC_EXT
    jcs syntax
    sta free
    sty free+1

    ; Dry run: no line may get too long and the program must fit at every step.
    stz writing
    stz growth
    stz growth+1
    jsr first_line
@preflight:
    jsr line_end
    beq @apply
    jsr transform
    lda len+1
    jne full
    lda len
    cmp #TEXT_MAX+1
    jcs full
    sec                         ; growth += new length - old length
    sbc old_len
    php
    clc
    adc growth
    sta growth
    lda growth+1
    adc #0
    plp
    bcs :+
    dec a
:
    sta growth+1
    cmp #0
    bmi @fits_line
    lda free
    cmp growth
    lda free+1
    sbc growth+1
    jcc full
@fits_line:
    jsr next_line
    bra @preflight

@apply:
    lda #1
    sta writing
    jsr first_line
@rewrite:
    jsr line_end
    beq @headers
    jsr transform
    lda changed
    beq @next
    lda #<buffer
    ldy #>buffer
    ldx #BX_STORE
    jsr OS_BASIC_EXT
    jcs full                    ; not after the preflight
@next:
    jsr next_line
    bra @rewrite

@headers:
    jsr first_line
@skip:
    jsr line_end
    beq @done
    jsr in_range
    bcs @number
    jsr next_line
    bra @skip
@number:
    jsr first_number
@write:
    lda new_num
    sta (ptr)
    ldy #1
    lda new_num+1
    sta (ptr),y
    jsr next_line
    jsr line_end
    beq @done
    jsr next_number
    bra @write
@done:
    lda #<ready
    ldx #>ready
    jsr ROM_PUTS
    clc
    rts

; ---------------------------------------------------------------------------
; Program walking
; ---------------------------------------------------------------------------
first_line:
    lda #<BASIC_PROGRAM
    sta ptr
    lda #>BASIC_PROGRAM
    sta ptr+1
    rts

; Z=1 at the end of the program.
line_end:
    lda (ptr)
    ldy #1
    ora (ptr),y
    rts

next_line:
    ldy #2
@scan:
    lda (ptr),y
    beq @found
    iny
    bne @scan
@found:
    tya
    sec
    adc ptr
    sta ptr
    bcc :+
    inc ptr+1
:
    rts

; C=1 when the line at ptr is renumbered (number >= old).
in_range:
    lda (ptr)
    cmp args+4
    ldy #1
    lda (ptr),y
    sbc args+5
    rts

first_number:
    lda args
    sta new_num
    lda args+1
    sta new_num+1
    rts

; C=1 on overflow.
next_number:
    clc
    lda new_num
    adc args+2
    sta new_num
    lda new_num+1
    adc args+3
    sta new_num+1
    rts

; New number of line `target`. C=1: it is not a renumbered line.
map:
    lda ptr
    pha
    lda ptr+1
    pha
    jsr first_line
    jsr first_number
@line:
    jsr line_end
    beq @missing
    jsr in_range
    bcc @next
    lda (ptr)
    cmp target
    bne @count
    ldy #1
    lda (ptr),y
    cmp target+1
    beq @found
@count:
    jsr next_line
    jsr next_number
    bra @line
@next:
    jsr next_line
    bra @line
@missing:
    sec
    bra @done
@found:
    clc
@done:
    pla
    sta ptr+1
    pla
    sta ptr
    rts

; ---------------------------------------------------------------------------
; Rewrite the line at ptr with the new reference numbers. len = new text
; length, old_len = old text length; with `writing` the result is "number
; text" in buffer, and `changed` is set when a reference was mapped.
; ---------------------------------------------------------------------------
transform:
    stz changed
    lda #<buffer
    sta out
    lda #>buffer
    sta out+1
    lda (ptr)
    sta value
    ldy #1
    lda (ptr),y
    sta value+1
    jsr format
    ldx #0
@number:
    lda digits,x
    jsr emit
    inx
    cpx count
    bne @number
    lda #' '
    jsr emit
    stz len
    stz len+1
    clc
    lda ptr
    adc #2
    sta src
    lda ptr+1
    adc #0
    sta src+1

statement:
    jsr copy_spaces
    lda (src)
    jeq finish
    lda #<kw_rem
    ldx #>kw_rem
    jsr keyword
    bcc copy_rest
    lda #<kw_data
    ldx #>kw_data
    jsr keyword
    bcc copy_rest
    jsr jump_keyword
    bcc jump
    lda #<kw_if
    ldx #>kw_if
    jsr keyword
    bcs skip_statement
condition:
    lda (src)
    beq finish
    cmp #':'
    beq skip_statement
    cmp #'"'
    bne :+
    jsr copy_string
    bra condition
:
    lda #<kw_then
    ldx #>kw_then
    jsr keyword
    bcs :+
    jsr reference               ; THEN 100, else a statement follows
    jcs statement
    bra skip_statement
:
    jsr jump_keyword
    bcc jump
    jsr copy
    bra condition
jump:
    jsr reference
skip_statement:
    lda (src)
    beq finish
    cmp #'"'
    bne :+
    jsr copy_string
    bra skip_statement
:
    jsr copy
    cmp #':'
    bne skip_statement
    bra statement
copy_rest:
    lda (src)
    beq finish
    jsr copy
    bra copy_rest

finish:
    sec                         ; old_len = src - (ptr + 2)
    lda src
    sbc ptr
    sec
    sbc #2
    sta old_len
    lda #0
    ; fall through
emit:
    ldy writing
    beq :+
    sta (out)
    inc out
    bne :+
    inc out+1
:
    inc len
    bne :+
    inc len+1
:
    cmp #0                      ; the final NUL is not text
    bne :+
    lda len
    bne @dec
    dec len+1
@dec:
    dec len
    lda #0
:
    rts

; Copy the source character; A = it.
copy:
    lda (src)
    jsr emit
    inc src
    bne :+
    inc src+1
:
    rts

copy_spaces:
    lda (src)
    cmp #' '
    bne :+
    jsr copy
    bra copy_spaces
:
    rts

copy_string:
    jsr copy
@char:
    lda (src)
    beq @done
    jsr copy
    cmp #'"'
    bne @char
@done:
    rts

jump_keyword:
    lda #<kw_goto
    ldx #>kw_goto
    jsr keyword
    bcc :+
    lda #<kw_gosub
    ldx #>kw_gosub
    jsr keyword
:
    rts

; Copy keyword A/X when it is the whole word at src. C=1: not there.
keyword:
    sta kwp
    stx kwp+1
    ldy #0
@compare:
    lda (kwp),y
    beq @end
    cmp (src),y
    bne @no
    iny
    bne @compare
@end:
    lda (src),y
    jsr alnum
    bcc @no
    sty count
@copy:
    jsr copy
    dec count
    bne @copy
    clc
    rts
@no:
    sec
    rts

; C=0 when A is a digit or a letter.
alnum:
    cmp #'0'
    bcc @no
    cmp #'9'+1
    bcc @yes
    cmp #'A'
    bcc @no
    cmp #'Z'+1
    rts
@no:
    sec
@yes:
    rts

; Copy a line number reference, mapped to its new number. C=1: none here.
reference:
    jsr copy_spaces
    lda src
    sta ref_start
    lda src+1
    sta ref_start+1
    jsr number
    bcs @restore
    lda overflow
    bne @verbatim
    jsr map
    bcs @verbatim
    lda #1
    sta changed
    lda new_num
    sta value
    lda new_num+1
    sta value+1
    jsr format
    ldx #0
@digit:
    lda digits,x
    jsr emit
    inx
    cpx count
    bne @digit
    clc
    rts
@verbatim:
    lda src
    sta ref_end
    lda src+1
    sta ref_end+1
    jsr @restore
@next:
    jsr copy
    lda src
    cmp ref_end
    bne @next
    lda src+1
    cmp ref_end+1
    bne @next
    clc
    rts
@restore:
    lda ref_start
    sta src
    lda ref_start+1
    sta src+1
    sec
    rts

; Parse decimal, $hex or 0B binary at src into target, like the interpreter.
; C=1: no number (src is then unspecified). overflow is set above 65535.
number:
    stz target
    stz target+1
    stz overflow
    stz count
    ldx #10
    lda (src)
    cmp #'$'
    bne :+
    ldx #16
    bra @skip_one
:
    cmp #'0'
    bne @digit
    ldy #1
    lda (src),y
    and #$DF
    cmp #'B'
    bne @digit
    ldx #2
    inc src
    bne @skip_one
    inc src+1
@skip_one:
    inc src
    bne @digit
    inc src+1
@digit:
    stx base
    lda (src)
    cmp #'a'
    bcc :+
    and #$DF
:
    sec
    sbc #'0'
    cmp #10
    bcc @value
    sbc #'A'-'0'
    cmp #6
    bcs @end
    adc #10
@value:
    cmp base
    bcs @end
    sta digit
    lda target                  ; target = target * base + digit
    sta value
    lda target+1
    sta value+1
    ldx base
    dex
@times:
    clc
    lda target
    adc value
    sta target
    lda target+1
    adc value+1
    sta target+1
    bcc :+
    inc overflow
:
    dex
    bne @times
    clc
    lda target
    adc digit
    sta target
    bcc :+
    inc target+1
    bne :+
    inc overflow
:
    inc count
    inc src
    bne :+
    inc src+1
:
    ldx base
    bra @digit
@end:
    lda count
    cmp #1
    bcc :+
    clc
    rts
:
    sec
    rts

; value -> count decimal digits, most significant first.
format:
    ldx #0
    ldy #0
@power:
    lda #'0'
    sta digit
@subtract:
    sec
    lda value
    sbc powers_lo,y
    pha
    lda value+1
    sbc powers_hi,y
    bcc @out
    sta value+1
    pla
    sta value
    inc digit
    bra @subtract
@out:
    pla
    lda digit
    cpx #0
    bne @put
    cmp #'0'
    bne @put
    cpy #4
    bne @skip
@put:
    sta digits,x
    inx
@skip:
    iny
    cpy #5
    bne @power
    stx count
    rts

; ---------------------------------------------------------------------------
; Command arguments: up to X numbers separated by commas, none of them 0.
; C=1: bad arguments.
; ---------------------------------------------------------------------------
parse_args:
    stx arg_max
    stz arg_index
    ldx #BX_PEEK
    jsr OS_BASIC_EXT
    cmp #0
    beq @done
@argument:
    cmp #'$'
    beq :+
    sec
    sbc #'0'
    cmp #10
    bcs @bad
:
    ldx #BX_NUMBER
    jsr OS_BASIC_EXT
    bcs @bad
    sta value
    sty value+1
    ora value+1
    beq @bad
    lda arg_index
    asl a
    tax
    lda value
    sta args,x
    lda value+1
    sta args+1,x
    inc arg_index
    ldx #BX_PEEK
    jsr OS_BASIC_EXT
    cmp #0
    beq @done
    cmp #','
    bne @bad
    lda arg_index
    cmp arg_max
    bcs @bad
    ldx #BX_SKIP
    jsr OS_BASIC_EXT
    bra @argument
@done:
    clc
    rts
@bad:
    sec
    rts

.segment "RODATA"
kw_rem:    .byte "REM", 0
kw_data:   .byte "DATA", 0
kw_if:     .byte "IF", 0
kw_then:   .byte "THEN", 0
kw_goto:   .byte "GOTO", 0
kw_gosub:  .byte "GOSUB", 0
ready:     .byte "Ready.", 13, 10, 0
powers_lo: .byte <10000, <1000, <100, <10, <1
powers_hi: .byte >10000, >1000, >100, >10, >1

.segment "CODE"
auto_next: .res 2
auto_step: .res 2
args:      .res 6               ; start, step, old
arg_max:   .res 1
arg_index: .res 1
count:     .res 1
digit:     .res 1
digits:    .res 5
new_len:   .res 1
new_num:   .res 2
target:    .res 2
base:      .res 1
overflow:  .res 1
ref_start: .res 2
ref_end:   .res 2
free:      .res 2
growth:    .res 2
old_len:   .res 1
writing:   .res 1
changed:   .res 1
buffer:    .res 6 + TEXT_MAX + 1
