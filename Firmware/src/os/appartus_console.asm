; appartus_console.asm - kernel console services.
;
; Sits above the device drivers: line editing and the shared
; message table. acia.asm and picovga.asm know nothing about
; it, and XMODEM/Intel HEX transfers bypass it, so binary data is never edited.

.setcpu "65C02"

.importzp os_ptr
.import _acia_getc, _acia_putc, _acia_put_newline
.import _acia_poll

.export _con_getline, _con_upper, _con_space
.export _con_putc_space, _con_at
.export _msg_puts, _msg_print
.exportzp MSG_ARGS, MSG_FULL, MSG_CORRUPT, MSG_BUSY, MSG_NOTFOUND
.exportzp MSG_RUNERR, MSG_DONE, MSG_CANCEL, MSG_LONG, MSG_HEXOK
.exportzp MSG_XOK, MSG_XERR, MSG_XNONE, MSG_UNKNOWN, MSG_PROMPT

.segment "BSS"
con_max: .res 1                 ; private to _con_getline
; Only the shell calls getline (63 characters).
; The external BASIC editor and binary transfers have their own input paths.
con_history: .res 64            ; NUL-terminated, initially empty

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
    BNE :+
    JMP @end
:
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
    LDY #0
    LDX #0
@end:
    PHA
    LDA #0
    STA (os_ptr),Y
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
    JSR _acia_put_newline
    CPX #1
    PLA
    RTS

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

; Convert A to upper case. X and Y preserved.
_con_upper:
    CMP #'a'
    BCC @done
    CMP #'z'+1
    BCS @done
    AND #$DF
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
m_full:     .byte "?RAMDisk full",0
m_corrupt:  .byte "?INVALID RAMDISK",0
m_busy:     .byte "?CLOSE FILES FIRST",0
m_notfound: .byte "Not found.",0
m_runerr:   .byte "?Run error.",0
m_done:     .byte "Done.",0
m_cancel:   .byte "Cancel.",0
m_long:     .byte "?LINE TOO LONG",0
m_hexok:    .byte "iHEX OK.",0
m_unknown:  .byte "?Cmd: ",0
m_prompt:   .byte "> ",0
m_xok:      .byte "EXRAM OK",0
m_xerr:     .byte "?EXRAM/P65 ERROR",0
m_xnone:    .byte " NO P65",0
messages_end:

MSG_ARGS     = <(m_args-messages)
MSG_FULL     = <(m_full-messages)
MSG_CORRUPT  = <(m_corrupt-messages)
MSG_BUSY     = <(m_busy-messages)
MSG_NOTFOUND = <(m_notfound-messages)
MSG_RUNERR   = <(m_runerr-messages)
MSG_DONE     = <(m_done-messages)
MSG_CANCEL   = <(m_cancel-messages)
MSG_LONG     = <(m_long-messages)
MSG_HEXOK    = <(m_hexok-messages)
MSG_UNKNOWN  = <(m_unknown-messages)
MSG_PROMPT   = <(m_prompt-messages)
MSG_XOK      = <(m_xok-messages)
MSG_XERR     = <(m_xerr-messages)
MSG_XNONE    = <(m_xnone-messages)
.assert messages_end-messages <= 256, error, "Message offsets must fit in X"
