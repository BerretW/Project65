; appartus_sd.asm - SD card behind the PicoVGA A5/A6 packet interface.
;
; This is the only module that touches the SD registers, builds packets, sends
; ACKs or owns the mount. BASIC and the shell use the calls below.
;
;   _sd_open     A=34 file / 43 directory, os_ptr/X=path: mount and open
;   _sd_getc     next byte of the open file
;   _sd_create   os_ptr/X=path: mount and create; A=8 when the file exists
;   _sd_replace  after _sd_create returned 8: delete the file, create it again
;   _sd_putc     buffered write; errors are kept until _sd_finish
;   _sd_finish   flush, sync, close and unmount
;   _sd_close    unmount (also cancels after _sd_create returned 8)
;   _sd_list     os_ptr/X=path: print a directory
;   _sd_error    print the message for an error code in A
;
; C=1 means failure with a code in A: 1 no SD-capable card, 2 bad argument,
; 3 busy or owned by someone else, 4 timeout, 5 operation failed, 6 rejected.
; After a failure the card has been released whenever that was possible.
.setcpu "65C02"
.smart on
.macpack longbranch

.importzp os_ptr
.importzp MSG_SDERR, MSG_NODEV
.import _acia_putc, _acia_put_newline, _msg_puts, _msg_print
.import _con_space
.export _sd_command, _sd_list, _sd_open, _sd_io, _sd_close
.export _sd_getc, _sd_putc, _sd_create, _sd_replace, _sd_finish, _sd_cleanup
.export _sd_present, _sd_error
.include "appartus_features.inc"
.if P65_ENABLE_VFS
.export sd_mounted, sd_owner, sd_fat
.endif

PICO_DATA = $C0F0
PICO_RESPONSE = $C0FE
PICO_API = $C0FF
SD_EXISTS = 8                   ; FatFs FR_EXIST

.segment "BSS"
sd_opcode: .res 1
sd_length: .res 1
sd_timeout: .res 3
sd_path: .res 2                 ; path of the file being created
sd_path_len: .res 1
sd_param: .res 2
sd_remaining: .res 1
sd_mounted: .res 1
.if P65_ENABLE_VFS
sd_owner: .res 1                ; descriptor that holds the session, or stale
sd_fat: .res 1                  ; diagnostic of the last failed operation
.endif
sd_open_op: .res 1
sd_count: .res 1                ; valid bytes in sd_buffer
sd_index: .res 1                ; next byte for _sd_getc
sd_received: .res 1
sd_eof: .res 1
sd_failed: .res 1               ; first error of a buffered write
sd_upload: .res 2               ; upload offset, sent together with sd_buffer
sd_buffer: .res 128             ; shared by reading and writing
.assert sd_buffer = sd_upload+2, error, "Upload packet must be contiguous"

.segment "CODE"

; C=0 when an A5 or A6 card answers, else C=1 and A=1. Preserves X and Y.
_sd_present:
    LDA PICO_API
    CMP #$A5
    BEQ @yes
    CMP #$A6
    BEQ @yes
    LDA #1
    SEC
    RTS
@yes:
    CLC
    RTS

; Print the message for error code A.
_sd_error:
    PHA
    LDX #MSG_SDERR
    JSR _msg_puts
    PLA
    CMP #1
    BNE @end
    JSR _con_space
    LDX #MSG_NODEV
    JSR _msg_puts
@end:
    JMP _acia_put_newline

; A=opcode, X=payload length, os_ptr=payload. C=0 success; C=1, A=error.
; The caller owns terminal results and must ACK after reading them.
_sd_command:
    STA sd_opcode
    STX sd_length
    JSR _sd_present
    jcs @done
    CPX #131
    jcs @bad_arg
    LDA sd_opcode
    CMP #4
    BCC @control
    CMP #16
    jcc @bad_arg
    JSR sd_state
    AND #$83
    BNE @bad_state
    BRA @send
@control:
    JSR sd_state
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
@done:
    RTS

; Send a command and acknowledge its result. _sd_simple has no payload.
; On failure the result is left pending, so its metadata can still be read.
_sd_simple:
    LDX #0
_sd_do:
    JSR _sd_command
    BCC _sd_ack
    RTS
_sd_ack:
    LDA #0
_sd_empty:
    LDX #0
    JMP _sd_command

; Read the data register of response bank 6.
_sd_data:
    LDA #6
sd_register:                    ; select response bank A and read it; keeps C
    STA PICO_RESPONSE
    LDA PICO_RESPONSE
    RTS
sd_state:                       ; response bank 4: busy/terminal state
    LDA #4
    BRA sd_register

; Point os_ptr at sd_param, after storing the byte or zero-extended word A.
sd_word:
    STZ sd_param+1
sd_byte:
    STA sd_param
_sd_param_ptr:
    LDA #<sd_param
    STA os_ptr
    LDA #>sd_param
    STA os_ptr+1
    RTS

; Read metadata byte A of the pending result.
_sd_meta:
    JSR sd_byte
    LDA #3
    LDX #1
    JSR _sd_command
    BCS @done
    JSR _sd_data            ; preserves C=0
@done:
    RTS

; Move the read cursor of the pending result to byte A.
_sd_cursor:
    JSR sd_word
    LDA #1
    LDX #2
    JMP _sd_command

; Release the card after an error. Do not acknowledge an operation that is
; still busy or release a mount owned by somebody else.
_sd_cleanup:
    JSR sd_state
    AND #3
    CMP #1
    BEQ _sd_fail
    CMP #2
    BCC @idle
.if P65_ENABLE_VFS
    LDA #5                      ; FatFs result of the failed operation
    JSR _sd_meta
    STA sd_fat
.endif
    JSR _sd_ack
    BCS _sd_fail
@idle:
    LDA sd_mounted
    BEQ _sd_fail
    LDA PICO_RESPONSE
    AND #$0C
    CMP #$08
    BNE @lost
    LDA #33
    JSR _sd_empty
    BCS _sd_fail
    STZ sd_mounted
    JSR _sd_ack
    BRA _sd_fail
@lost:
    STZ sd_mounted
_sd_fail:
    STZ PICO_RESPONSE
    LDA #5
    SEC
    RTS

; Mount an idle, unowned card.
_sd_mount:
    JSR _sd_present
    BCS @done
    JSR sd_state
    ORA sd_mounted
    BNE @busy
    INC sd_mounted
.if P65_ENABLE_VFS
    STZ sd_owner
.endif
    LDA #32
    JSR _sd_simple
    BCS _sd_cleanup
@done:
    RTS
@busy:
    LDA #3
    SEC
    RTS

; A=open operation (34=file or 43=directory), os_ptr/X=path/length.
_sd_open:
    CMP #34
    BEQ @valid
    CMP #43
    BNE _sd_fail
@valid:
    STA sd_open_op
    STX sd_path_len
    STZ sd_count
    STZ sd_index
    JSR _sd_mount
    BCS @done
    LDX sd_path_len
    LDA sd_open_op
    JSR _sd_do
    jcs _sd_cleanup
@done:
    RTS

_sd_close:
    LDA sd_mounted
    BEQ _sd_fail
    LDA #33
    JSR _sd_empty
    jcs _sd_cleanup
    STZ sd_mounted
    JSR _sd_ack
    STZ PICO_RESPONSE
    RTS

_sd_io:
    CMP #0
    BEQ _sd_fill
    CMP #1
    BEQ _sd_close
    BRA _sd_fail

; Read the next byte of the file opened by _sd_open.
; C=0 and A=byte; C=1 and A=0 at the end of the file, else an error code.
; Clobbers X, Y and os_ptr.
_sd_getc:
    LDX sd_index
    CPX sd_count
    BNE @byte
    JSR _sd_fill
    BCS @done
    STZ sd_index
    TXA
    SEC
    BEQ @done
    LDX #0
@byte:
    LDA sd_buffer,X
    INC sd_index
    CLC
@done:
    RTS

; Read up to 128 bytes into sd_buffer. X=0 means EOF; C=1 means error.
_sd_fill:
    LDA sd_mounted
    jeq _sd_fail
    STZ sd_count
@request:
    LDA #128
    SEC
    SBC sd_count
    JSR sd_word
    LDA #37
    LDX #2
    JSR _sd_command
    BCS @failed
    LDA #0
    JSR _sd_meta
    BCS @failed
    STA sd_received
    STA sd_remaining
    CLC
    ADC sd_count
    BCS @failed
    CMP #129
    BCS @failed
    LDA #1
    JSR _sd_meta
    BCS @failed
    CMP #0
    BNE @failed
    LDA sd_received
    BEQ @result
    LDA #0
    JSR _sd_cursor
    BCS @failed
@byte:
    JSR _sd_data
    LDX sd_count
    STA sd_buffer,X
    INC sd_count
    DEC sd_remaining
    BEQ @result
    LDA #2
    JSR _sd_empty
    BCC @byte
@failed:
    JMP _sd_cleanup
@result:
    LDA #4
    JSR _sd_meta
    BCS @failed
    AND #1
    STA sd_eof
    ORA sd_received
    BEQ @failed
    JSR _sd_ack
    BCS @failed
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

; Create a new file; os_ptr/X=path must stay valid until the call succeeds.
; A=8 with C=1 means that the file exists. The card then stays mounted and the
; caller decides between _sd_replace and _sd_close.
_sd_create:
    LDA os_ptr
    STA sd_path
    LDA os_ptr+1
    STA sd_path+1
    STX sd_path_len
    JSR _sd_mount
    BCS sd_return
sd_new_file:
    LDA #35
    JSR sd_path_command
    BCS @failed
    STZ sd_count
    STZ sd_failed
    RTS
@failed:
    CMP #5
    BNE sd_abandon
    JSR _sd_meta            ; byte 5 = FatFs result
    BCS sd_abandon
    CMP #SD_EXISTS
    BNE sd_abandon
    JSR _sd_ack
    BCS sd_abandon
    LDA #SD_EXISTS
    SEC
sd_return:
    RTS

_sd_replace:
    LDA #46
    JSR sd_path_command
    BCC sd_new_file
sd_abandon:
    JMP _sd_cleanup

sd_path_command:
    LDX sd_path
    STX os_ptr
    LDX sd_path+1
    STX os_ptr+1
    LDX sd_path_len
    JMP _sd_do

; Append A to the file. Preserves X and Y. After an error the rest of the data
; is dropped and _sd_finish reports the failure.
_sd_putc:
    PHX
    LDX sd_failed
    BNE @done
    LDX sd_count
    STA sd_buffer,X
    INX
    STX sd_count
    CPX #128
    BNE @done
    PHY
    JSR sd_flush
    PLY
@done:
    PLX
    RTS

sd_flush:
    LDA sd_count
    BEQ @empty
    LDA #24                 ; clear the upload buffer
    JSR _sd_simple
    BCS @failed
    STZ sd_upload
    STZ sd_upload+1
    LDA #<sd_upload
    STA os_ptr
    LDA #>sd_upload
    STA os_ptr+1
    LDX sd_count
    INX
    INX
    LDA #25                 ; upload offset + data
    JSR _sd_do
    BCS @failed
    LDA sd_count
    JSR sd_word
    LDX #2
    LDA #38                 ; write the uploaded bytes
    JSR _sd_do
    BCS @failed
    STZ sd_count
@empty:
    CLC
    RTS
@failed:
    STA sd_failed
    RTS

_sd_finish:
    JSR sd_flush
    LDA sd_failed
    BNE sd_abandon
    LDA #40                 ; sync
    JSR _sd_simple
    jcs sd_abandon
    LDA #41                 ; close file
    JSR _sd_simple
    jcs sd_abandon
    JMP _sd_close

; List an absolute directory path supplied in os_ptr/X.
_sd_list:
    LDA #43
    JSR _sd_open
    jcs @return
@next:
    LDA #44
    JSR _sd_empty
    BCS @failed
    LDA #4
    JSR _sd_meta
    BCS @failed
    AND #2
    BNE @end
    LDA #0
    JSR _sd_meta
    BCS @failed
    SEC
    SBC #5                  ; the name follows a five-byte header
    BCC @failed
    BEQ @failed
    CMP #13
    BCS @failed
    STA sd_remaining
    LDA #0
    JSR _sd_cursor
    BCS @failed
    JSR _sd_data
    AND #16
    BEQ @file
    LDA #'D'
    BRA @type
@file:
    LDA #'F'
@type:
    JSR _acia_putc
    JSR _con_space
    LDA #5
    JSR _sd_cursor
    BCS @failed
@name:
    JSR _sd_data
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
    BRA @failed
@printed:
    JSR _acia_put_newline
    JSR _sd_ack
    BCC @next
    BRA @failed
@end:
    JSR _sd_ack
    BCS @failed
    LDA #45
    JSR _sd_simple
    BCS @failed
    JMP _sd_close
@failed:
    JMP _sd_cleanup
@return:
    RTS
