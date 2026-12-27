; appartus_console.asm - kernel console services.
;
; Sits above the device drivers: line editing, output routing and the shared
; message table. acia.asm, picovga.asm and appartus_sd.asm know nothing about
; it, and XMODEM/Intel HEX transfers bypass it, so binary data is never edited.

.setcpu "65C02"
.include "appartus_features.inc"

.importzp os_ptr
.import _acia_getc, _acia_putc, _acia_put_newline
.if P65_EXTERNAL_BASIC
.import _acia_poll
.endif
.import _picovga_putc, _sd_putc

.export _con_getline, _con_upper, _con_putc, _con_newline, con_out, _con_space
.export _con_putc_space, _con_at
.export _msg_puts, _msg_print
.exportzp MSG_ARGS, MSG_SAVED, MSG_FULL, MSG_CORRUPT, MSG_BUSY, MSG_NOTFOUND
.exportzp MSG_DELETED, MSG_RUNERR, MSG_DONE, MSG_CANCEL, MSG_LONG
.exportzp MSG_SDERR, MSG_NODEV, MSG_HEXOK, MSG_DUMP
.exportzp MSG_XOK, MSG_XERR, MSG_XNONE, MSG_UNKNOWN, MSG_PROMPT
.if P65_SHELL_PACK
.exportzp MSG_PACKED
.endif

.segment "BSS"
; Output route of _con_putc: 0=serial, $40=PicoVGA, $80=open SD file.
con_out: .res 1
con_max: .res 1                 ; private to _con_getline
.if P65_EXTERNAL_BASIC
; This profile has only the shell as a caller of getline (63 characters).
; The external BASIC editor and binary transfers have their own input paths.
con_history: .res 64            ; NUL-terminated, initially empty
.endif

.segment "CODE"

; Print " @" on the serial console.
_con_at:
    JSR _con_space
    LDA #'@'
    JMP _acia_putc

; Print A and a space, or only a space, on the serial console.
_con_putc_space:
    JSR _acia_putc
_con_space:
    LDA #' '
    JMP _acia_putc

; Read and echo one line.
; In:  os_ptr = buffer of at least A+1 bytes, A = maximum length (1-255)
; Out: Y = length, buffer NUL-terminated, os_ptr unchanged
;      C=1 the line did not fit; the stored part must not be executed
;      A = $1B when ESC discarded the line (then Y=0, C=0), otherwise $0D
; Clobbers X. Letters are stored and echoed in upper case.
; CR ends the line, BS and DEL erase, other control codes are ignored. That
; covers LF and the second CAN sent when an XMODEM transfer is cancelled.
_con_getline:
    STA con_max
    LDY #0
    LDX #0                      ; becomes 1 after the first dropped character
@key:
    JSR _acia_getc
    CMP #$0D
.if P65_EXTERNAL_BASIC
    BNE :+
    JMP @end
:
.else
    BEQ @end
.endif
    CMP #$1B
    BEQ @escape
    CMP #$7F
    BEQ @erase
    CMP #$08
    BEQ @erase
    CMP #' '
    BCC @key
    CPY con_max
    BEQ @full
    JSR _con_upper
    STA (os_ptr),Y
    JSR _acia_putc
    INY
    BRA @key
@full:
    LDX #1
    BRA @key
@erase:
    TYA
    BEQ @key
    DEY
    LDA #$08
    JSR _con_putc_space
    LDA #$08
    JSR _acia_putc
    BRA @key
@escape:
.if P65_EXTERNAL_BASIC
    ; A standalone ESC still cancels; accept ANSI CSI/SS3 Up only.
    JSR con_escape_byte
    BCS @cancel
    CMP #'['
    BEQ @arrow
    CMP #'O'
    BNE @cancel
@arrow:
    JSR con_escape_byte
    BCS @cancel
    CMP #'A'
    BNE @other_escape
    LDA con_history
    BEQ @resume
    ; Do not recall into a shorter buffer. The shell's capacity is 63.
    LDA con_max
    CMP #63
    BNE @resume
    ; Replace (not append to) the current line, including an overflowed one.
@clear_line:
    CPY #0
    BEQ @recall
    DEY
    LDA #$08
    JSR _con_putc_space
    LDA #$08
    JSR _acia_putc
    BRA @clear_line
@recall:
    LDX #0
@copy_history:
    LDA con_history,Y
    BEQ @resume
    STA (os_ptr),Y
    JSR _acia_putc
    INY
    BRA @copy_history
@other_escape:
    ; Discard the remainder of unsupported CSI sequences (e.g. Delete).
    CMP #$40
    BCS @resume
    JSR con_escape_byte
    BCC @other_escape
    BRA @cancel
@resume:
    JMP @key
@cancel:
.endif
    LDY #0
    LDX #0
@end:
    PHA
    LDA #0
    STA (os_ptr),Y
.if P65_EXTERNAL_BASIC
    CPX #0
    BNE @no_history
    CPY #0
    BEQ @no_history
    LDA con_max
    CMP #63
    BNE @no_history
    PHY
@save_history:
    LDA (os_ptr),Y
    STA con_history,Y
    DEY
    BPL @save_history
    PLY
@no_history:
.endif
    JSR _acia_put_newline
    CPX #1
    PLA
    RTS

.if P65_EXTERNAL_BASIC
; Bounded inter-byte wait. A standalone ESC must not block waiting forever.
; About 20 ms at 4 MHz; preserve the line index and overflow flag.
con_escape_byte:
    PHX
    PHY
    LDY #16
    LDX #0
@poll:
    JSR _acia_poll
    BCC @got
    DEX
    BNE @poll
    DEY
    BNE @poll
    SEC
@got:
    PLY
    PLX
    RTS
.endif

; Convert A to upper case. X and Y preserved.
_con_upper:
    CMP #'a'
    BCC @done
    CMP #'z'+1
    BCS @done
    AND #$DF
@done:
    RTS

; Write A to the device selected by con_out. X and Y preserved.
_con_putc:
    BIT con_out
    BMI @sd
    BVS @vga
    JMP _acia_putc
@vga:
    JMP _picovga_putc
@sd:
    JMP _sd_putc

; PicoVGA moves to the next line on CR alone.
_con_newline:
    LDA #$0D
    JSR _con_putc
    BIT con_out
    BVS @done
    LDA #$0A
    JMP _con_putc
@done:
    RTS

; Print kernel message X (an MSG_* offset) on the serial console.
; _msg_print also ends the line. Clobbers A and X.
_msg_print:
    JSR _msg_puts
    JMP _acia_put_newline
_msg_puts:
    LDA messages,X
    BEQ @done
    JSR _acia_putc
    INX
    BRA _msg_puts
@done:
    RTS

.segment "RODATA"
messages:
m_args:     .byte "?Args.",0
m_saved:    .byte "Saved.",0
m_full:     .byte "?RAMDisk full",0
m_corrupt:  .byte "?INVALID RAMDISK",0
m_busy:     .byte "?CLOSE FILES FIRST",0
m_notfound: .byte "Not found.",0
m_deleted:  .byte "Deleted.",0
m_runerr:   .byte "?Run error.",0
m_done:     .byte "Done.",0
m_cancel:   .byte "Cancel.",0
m_long:     .byte "?LINE TOO LONG",0
m_sderr:    .byte "?SD ERROR",0
m_nodev:    .byte "?NO DEVICE",0
m_hexok:    .byte "iHEX OK.",0
m_dump:     .byte "?DUMP RANGE",0
.if P65_SHELL_PACK
m_packed:   .byte "RAMDisk packed.",0
.endif
m_unknown:  .byte "?Cmd: ",0
m_prompt:   .byte "> ",0
m_xok:      .byte "EXRAM OK",0
m_xerr:     .byte "?EXRAM/P65 ERROR",0
m_xnone:    .byte " NO P65",0
messages_end:

MSG_ARGS     = <(m_args-messages)
MSG_SAVED    = <(m_saved-messages)
MSG_FULL     = <(m_full-messages)
MSG_CORRUPT  = <(m_corrupt-messages)
MSG_BUSY     = <(m_busy-messages)
MSG_NOTFOUND = <(m_notfound-messages)
MSG_DELETED  = <(m_deleted-messages)
MSG_RUNERR   = <(m_runerr-messages)
MSG_DONE     = <(m_done-messages)
MSG_CANCEL   = <(m_cancel-messages)
MSG_LONG     = <(m_long-messages)
MSG_SDERR    = <(m_sderr-messages)
MSG_NODEV    = <(m_nodev-messages)
MSG_HEXOK    = <(m_hexok-messages)
MSG_DUMP     = <(m_dump-messages)
.if P65_SHELL_PACK
MSG_PACKED   = <(m_packed-messages)
.endif
MSG_UNKNOWN  = <(m_unknown-messages)
MSG_PROMPT   = <(m_prompt-messages)
MSG_XOK      = <(m_xok-messages)
MSG_XERR     = <(m_xerr-messages)
MSG_XNONE    = <(m_xnone-messages)
.assert messages_end-messages <= 256, error, "Message offsets must fit in X"
