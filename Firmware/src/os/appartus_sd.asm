; PicoVGA A5/A6 SD packet interface.
.setcpu "65C02"
.smart on
.macpack longbranch

.importzp os_ptr
.import _acia_putc
.export _sd_command, _sd_list, _sd_open, _sd_mount, _sd_ack, _sd_io, _sd_fill, _sd_close, _sd_cleanup, _sd_meta, sd_buffer

PICO_DATA = $C0F0
PICO_RESPONSE = $C0FE
PICO_API = $C0FF

.segment "BSS"
sd_opcode: .res 1
sd_length: .res 1
sd_timeout: .res 3
sd_path_len: .res 1
sd_param: .res 2
sd_remaining: .res 1
sd_mounted: .res 1
sd_open_op: .res 1
sd_count: .res 1
sd_received: .res 1
sd_eof: .res 1
sd_buffer: .res 128

.segment "CODE"

; A=opcode, X=payload length, os_ptr=payload. C=0 success; C=1, A=error.
; The caller owns terminal results and must ACK after reading them.
_sd_command:
    STA sd_opcode
    STX sd_length
    LDA PICO_API
    CMP #$A5
    BEQ :+
    CMP #$A6
    jne @no_device
:
    CPX #131
    jcs @bad_arg
    LDA sd_opcode
    CMP #4
    BCC @control
    CMP #16
    jcc @bad_arg
    LDA #4
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    AND #$83
    BNE @bad_state
    BRA @send
@control:
    LDA #4
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    AND #3
    CMP #2
    BCC @bad_state
@send:
    LDA #27
    STA PICO_DATA
    LDA #10
    STA PICO_DATA
    LDA sd_opcode
    STA PICO_DATA
    LDA sd_length
    STA PICO_DATA
    LDY #0
@payload:
    CPY sd_length
    BEQ @sent
    LDA (os_ptr),Y
    STA PICO_DATA
    INY
    BRA @payload
@sent:
    LDA sd_opcode
    CMP #4
    BCC @check_control
    STZ sd_timeout
    STZ sd_timeout+1
    STZ sd_timeout+2
@wait:
    LDA PICO_RESPONSE
    BMI @rejected
    AND #3
    CMP #2
    BCS @terminal
    DEC sd_timeout
    BNE @wait
    DEC sd_timeout+1
    BNE @wait
    DEC sd_timeout+2
    BNE @wait
    LDA #4
    SEC
    RTS
@terminal:
    BEQ @ok
    LDA #5
    SEC
    RTS
@check_control:
    LDA PICO_RESPONSE
    BMI @rejected
@ok:
    LDA #0
    CLC
    RTS
@no_device:
    LDA #1
    BRA @error
@bad_arg:
    LDA #2
    BRA @error
@bad_state:
    LDA #3
    BRA @error
@rejected:
    LDA #6
@error:
    SEC
    RTS

; List an absolute directory path supplied in os_ptr/X. Owns the mount only
; when the card was initially idle and unowned.
_sd_list:
    LDA #43
    JSR _sd_open
    jcs _sd_failed
@next:
    LDA #44
    JSR _sd_empty
    jcs _sd_cleanup
    LDA #4
    JSR _sd_meta
    jcs _sd_cleanup
    AND #2
    jne @end
    LDA #0
    JSR _sd_meta
    jcs _sd_cleanup
    CMP #6
    jcc _sd_cleanup
    CMP #18
    jcs _sd_cleanup
    SEC
    SBC #5
    STA sd_remaining
    LDA #0
    JSR _sd_cursor
    jcs _sd_cleanup
    LDA #6
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    AND #16
    BEQ @file
    LDA #'D'
    BRA @type
@file:
    LDA #'F'
@type:
    JSR _acia_putc
    LDA #' '
    JSR _acia_putc
    LDA #5
    JSR _sd_cursor
    jcs _sd_cleanup
@name:
    LDA #6
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    CMP #32
    BCC @unknown
    CMP #127
    BCC @print
@unknown:
    LDA #'?'
@print:
    JSR _acia_putc
    DEC sd_remaining
    BEQ @printed
    LDA #2
    JSR _sd_empty
    BCC @name
    JMP _sd_cleanup
@printed:
    LDA #13
    JSR _acia_putc
    LDA #10
    JSR _acia_putc
    JSR _sd_ack
    jcc @next
    BRA @cleanup
@end:
    JSR _sd_ack
    BCS @cleanup
    LDA #45
    JSR _sd_empty
    BCS @cleanup
    JSR _sd_ack
    BCS @cleanup
    JMP _sd_close
@cleanup:
    JMP _sd_cleanup

; A=open operation (34=file or 43=directory), os_ptr/X=path/length.
_sd_open:
    CMP #34
    BEQ :+
    CMP #43
    jne _sd_failed
:
    STA sd_open_op
    STX sd_path_len
    JSR _sd_mount
    jcs _sd_failed
    LDX sd_path_len
    LDA sd_open_op
    JSR _sd_command
    BCS _sd_cleanup
    JSR _sd_ack
    BCS _sd_cleanup
    CLC
    RTS

_sd_mount:
    LDA sd_mounted
    jne _sd_failed
    LDA PICO_API
    CMP #$A5
    BEQ :+
    CMP #$A6
    jne _sd_failed
:
    LDA #4
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    jne _sd_failed
    INC sd_mounted
    LDA #32
    JSR _sd_empty
    jcs _sd_cleanup
    JSR _sd_ack
    jcs _sd_cleanup
    CLC
    RTS

_sd_close:
    LDA sd_mounted
    BEQ _sd_failed
    LDA #33
    JSR _sd_empty
    BCS _sd_cleanup
    STZ sd_mounted
    JSR _sd_ack
    STZ PICO_RESPONSE
    RTS

_sd_cleanup:
    ; Do not acknowledge an operation that is still busy or release a mount
    ; owned by somebody else.
    LDA #4
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    AND #3
    CMP #1
    BEQ _sd_failed
    CMP #2
    BCC @idle
    JSR _sd_ack
    BCS _sd_failed
@idle:
    LDA sd_mounted
    BEQ _sd_failed
    LDA PICO_RESPONSE
    AND #$0C
    CMP #$08
    BEQ :+
    STZ sd_mounted
    BRA _sd_failed
:
    LDA #33
    JSR _sd_empty
    BCS _sd_failed
    STZ sd_mounted
    JSR _sd_ack
_sd_failed:
    SEC
    RTS

_sd_io:
    CMP #0
    BEQ _sd_fill
    CMP #1
    BNE _sd_failed
    JMP _sd_close

; Read up to 128 bytes into sd_buffer. X=0 means EOF; C=1 means error.
_sd_fill:
    LDA sd_mounted
    BEQ _sd_failed
    STZ sd_count
@request:
    LDA #128
    SEC
    SBC sd_count
    STA sd_param
    STZ sd_param+1
    JSR _sd_param_ptr
    LDA #37
    LDX #2
    JSR _sd_command
    BCS _sd_cleanup
    LDA #0
    JSR _sd_meta
    BCS _sd_cleanup
    STA sd_received
    STA sd_remaining
    CLC
    ADC sd_count
    jcs _sd_cleanup
    CMP #129
    BCS _sd_cleanup
    LDA #1
    JSR _sd_meta
    jcs _sd_cleanup
    CMP #0
    jne _sd_cleanup
    LDA sd_received
    BEQ @result
    LDA #0
    JSR _sd_cursor
    jcs _sd_cleanup
@byte:
    LDA #6
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    LDX sd_count
    STA sd_buffer,X
    INC sd_count
    DEC sd_remaining
    BEQ @result
    LDA #2
    JSR _sd_empty
    BCC @byte
    JMP _sd_cleanup
@result:
    LDA #4
    JSR _sd_meta
    jcs _sd_cleanup
    AND #1
    STA sd_eof
    ORA sd_received
    jeq _sd_cleanup
    JSR _sd_ack
    jcs _sd_cleanup
    LDX sd_count
    LDA sd_eof
    BNE @done
    CPX #128
    jne @request
@done:
    LDA #<sd_buffer
    STA os_ptr
    LDA #>sd_buffer
    STA os_ptr+1
    CLC
    RTS

_sd_empty:
    LDX #0
    JMP _sd_command
_sd_ack:
    LDA #0
    BRA _sd_empty
_sd_param_ptr:
    LDA #<sd_param
    STA os_ptr
    LDA #>sd_param
    STA os_ptr+1
    RTS
_sd_meta:
    STA sd_param
    JSR _sd_param_ptr
    LDA #3
    LDX #1
    JSR _sd_command
    BCS @error
    LDA #6
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    CLC
@error:
    RTS
_sd_cursor:
    STA sd_param
    STZ sd_param+1
    JSR _sd_param_ptr
    LDA #1
    LDX #2
    JMP _sd_command
