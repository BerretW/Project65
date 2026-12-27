; basic_graphics.inc - REFERENCE ONLY, not assembled by any build.
;
; The PicoVGA statements removed from the ROM and BASIC in Phase 5C, kept as the
; source for the Phase 5D BASICEXT.P65 package. Console output, the PICO device
; and the PICO_* jump table entries do not depend on this file.
;
;   VPRINT items            VCLS                    VCOLOR fg[,bg]
;   VLOCATE column,row      VPUT column,row,char
;
; They used interpreter internals of appartus_basic.asm (_bas_print, _bas_byte,
; _bas_comma, con_out); an extension has to use OS_BASIC_EXT and the PICO_*
; jump table instead.
;
; Former entries of appartus_basic_tables.inc:
;     command kw_vprint, _bas_vprint     (kw_vprint: "V" prefix of "PRINT")
;     command kw_vcls, _bas_vcls
;     command kw_vcolor, _bas_vcolor
;     command kw_vlocate, _bas_vlocate
;     command kw_vput, _bas_vput

_bas_vprint:
    JSR _bas_need_vga
    LDA #$40
    STA con_out
    JSR _bas_print
    STZ con_out
    RTS

; Stop with an error unless a PicoVGA card answers. Preserves X and Y.
_bas_need_vga:
    JSR _picovga_check
    jcs _bas_nodev
    RTS

_bas_vcls:
    JSR _bas_need_vga
    JMP _picovga_clear          ; C=0

; VCOLOR foreground[,background]
_bas_vcolor:
    JSR _bas_need_vga
    JSR @color
    PHA
    JSR _bas_skip_spaces
    CMP #','
    BNE @foreground
    JSR _bas_next_char
    JSR @color
    ASL
    ASL
    ASL
    ASL
    STA bas_tmp
    PLA
    ORA bas_tmp
    JMP _picovga_color
@foreground:
    PLA
    JMP _picovga_foreground
@color:
    JSR _bas_byte
    CMP #8
    BCS _bas_vga_range
    RTS

_bas_vlocate:
    JSR _bas_column_row
    JMP _picovga_cursor

; VPUT column,row,character
_bas_vput:
    JSR _bas_column_row
    PHX
    PHY
    JSR _bas_comma
    JSR _bas_byte
    PLY
    PLX
    JSR _picovga_cursor         ; preserves A
    JMP _picovga_putc

; Evaluate column,row → X,Y
_bas_column_row:
    JSR _bas_need_vga
    JSR _bas_byte
    CMP #40
    BCS _bas_vga_range
    PHA
    JSR _bas_comma
    JSR _bas_byte
    CMP #25
    BCS _bas_vga_range
    TAY
    PLX
    RTS
_bas_vga_range:
    JMP _bas_range

; ---------------------------------------------------------------------------
; Driver routine removed from picovga.asm.
; ---------------------------------------------------------------------------

; A=foreground 0-7; the background stays as it is.
_picovga_foreground:
    EOR PICOVGA_COLOR
    AND #$8F
    EOR PICOVGA_COLOR
    JMP _picovga_color
