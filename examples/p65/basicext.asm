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

TOOLS_API = OS_BASIC_EXT
TOOLS_PROGRAM = BASIC_PROGRAM
.include "../../Firmware/src/os/basic_edit_tools.inc"
