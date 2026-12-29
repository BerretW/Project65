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
;
; Writes to the card are queued and reads of $C0FE come from a cache, so every
; packet and response bank switch is ordered by the $C0FF fence (sd_sync).
; Firmware without the fence times out. A packet is never sent twice.
.setcpu "65C02"
.smart on
.macpack longbranch

.importzp os_ptr
.importzp MSG_SDERR, MSG_NODEV
.import _acia_putc, _acia_put_newline, _msg_puts, _msg_print
.import _con_space, _con_putc_space
.export _sd_command, _sd_list, _sd_open, _sd_io, _sd_close
.export _sd_getc, _sd_putc, _sd_create, _sd_replace, _sd_finish, _sd_cleanup
.export _sd_present, _sd_error
.include "appartus_features.inc"
.if P65_ENABLE_VFS
.export sd_mounted, sd_owner, sd_fat
.if P65_EXTERNAL_BASIC
.export _sd_write_block, sd_written, _sd_delete
.importzp rd_dst
.endif
.endif

PICO_DATA = $C0F0
PICO_RESPONSE = $C0FE
PICO_API = $C0FF
SD_EXISTS = 8                   ; FatFs FR_EXIST

.segment "BSS"
sd_opcode: .res 1
sd_length: .res 1
sd_timeout: .res 2
sd_path: .res 2                 ; path of the file being created
sd_path_len: .res 1
sd_param: .res 2
sd_remaining: .res 1
sd_mounted: .res 1
sd_token: .res 1                ; low bit selects the next fence token
.if P65_ENABLE_VFS
sd_owner: .res 1                ; descriptor that holds the session, or stale
sd_fat: .res 1                  ; diagnostic of the last failed operation
.endif
sd_count: .res 1                ; valid bytes in sd_buffer
sd_index: .res 1                ; next byte for _sd_getc
sd_received: .res 1
sd_eof: .res 1
.if P65_EXTERNAL_BASIC
sd_written: .res 1              ; confirmed bytes of last write block
.endif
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
sd_bad_arg:
    LDA #2
    BRA sd_fail_a
sd_bad_state:
    LDA #3
sd_fail_a:
    SEC
sd_failed_return:
    RTS

_sd_command:
    STA sd_opcode
    STX sd_length
    JSR _sd_present
    BCS sd_failed_return
    CPX #131
    BCS sd_bad_arg
    LDA sd_opcode
    CMP #4
    BCC @control
    CMP #16
    BCC sd_bad_arg
    JSR sd_state
    BCS sd_failed_return
    AND #$83
    BNE sd_bad_state
    BRA @send
@control:
    JSR sd_state
    BCS sd_failed_return
    AND #3
    CMP #2
    BCC sd_bad_state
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
    JSR sd_sync             ; the card has the whole packet
    BCS sd_failed_return
    LDA sd_opcode
    CMP #4
    BCC @check_control
    STZ sd_timeout
    STZ sd_timeout+1
@wait:
    LDA PICO_RESPONSE
    BMI @rejected
    AND #3
    BEQ @lost               ; idle again: the card was reset
    CMP #2
    BCS @terminal
    DEY
    BNE @wait
    DEC sd_timeout
    BNE @wait
    DEC sd_timeout+1
    BNE @wait
@lost:
    LDA #4
@fail:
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
@rejected:
    LDA #6
    BRA @fail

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
sd_register:                    ; select response bank A and read it
    STA PICO_RESPONSE
    JSR sd_sync
    BCS @done
    LDA PICO_RESPONSE
@done:
    RTS
sd_state:                       ; response bank 4: busy/terminal state
    LDA #4
    BRA sd_register

; C=0: the card has processed every earlier write and its response cache is
; current. C=1, A=4: no answer. The card is left in normal mode, where $C0FF
; reads the API ID again. Preserves X; clobbers Y.
sd_sync:
    LDA sd_token            ; alternate $F0 and $F1
    AND #1
    ORA #$F0
    INC sd_token
    STA PICO_API
    JSR sd_await
    LDY #$F2                ; leave fence mode, also after a timeout
    STY PICO_API
    BCS sd_synced
    LDA #$A6
sd_await:                   ; wait until PICO_API reads A
    STZ sd_timeout
@poll:
    CMP PICO_API
    BEQ @echoed
    DEY
    BNE @poll
    DEC sd_timeout
    BNE @poll
    LDA #4
    SEC
    RTS
@echoed:
    CLC
sd_synced:
    RTS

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
    BCC _sd_data
    RTS

; Move the read cursor of the pending result to byte A.
_sd_cursor:
    JSR sd_word
    LDA #1
    LDX #2
    JMP _sd_command

; C=0 when the pending result reports exactly A transferred bytes.
; Leaves A's value in sd_remaining.
sd_transferred:
    STA sd_remaining
    LDA #3                  ; count, high byte
    JSR _sd_meta
    BCS @done
    BNE @bad
    LDA #2
    JSR _sd_meta
    BCS @done
    EOR sd_remaining
    BEQ @done               ; C=0 here
@bad:
    LDA #5
    SEC
@done:
    RTS

; C=0 when the card confirmed that it released the mount.
sd_release:
    LDA #33
    JSR _sd_empty
    BCS @done
    STZ sd_mounted
    JSR _sd_ack
@done:
    RTS

; Release the card after an error. Do not acknowledge an operation that is
; still busy or release a mount owned by somebody else.
_sd_cleanup:
    JSR sd_state
    BCS _sd_fail
    AND #3
    CMP #1
    BEQ _sd_fail
    BCC @idle
.if P65_ENABLE_VFS
    LDA #5                      ; FatFs result of the failed operation
    JSR _sd_meta
    BCS _sd_fail
    STA sd_fat
.endif
    JSR _sd_ack
    BCS _sd_fail
@idle:
    LDA sd_mounted          ; still set: the last command left bank 4 current
    BEQ _sd_fail
    LDA PICO_RESPONSE
    AND #$0C
    CMP #$08
    BNE @lost
    JSR sd_release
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
    BCS @done
    BNE @busy               ; an idle card has lost any mount of ours
    LDA #1
    STA sd_mounted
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
.if P65_EXTERNAL_BASIC
    BEQ @valid
    CMP #46
.if P65_EXTERNAL_SHELL
    BEQ @valid
    CMP #48
    BEQ @valid
    CMP #49
.endif
.endif
    BNE _sd_fail
@valid:
    PHA
    PHX
    JSR _sd_mount
    PLX
    PLY
    BCS @done
    TYA
    JSR _sd_do
    BCS sd_to_cleanup
    STZ sd_count            ; only now is the buffer ours
    STZ sd_index
@done:
    RTS

_sd_close:
    LDA sd_mounted
    BEQ _sd_fail
    JSR sd_release
    BCS sd_to_cleanup
    STZ PICO_RESPONSE
    RTS
sd_to_cleanup:
    JMP _sd_cleanup

_sd_io:
    CMP #1
    BCC _sd_fill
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
    LDA sd_mounted          ; 2 after a failed read: close only
    DEC A
    jne _sd_fail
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
    JSR sd_transferred
    BCS @failed
    LDA sd_received
    CLC
    ADC sd_count
    BCS @failed
    CMP #129
    BCS @failed
    LDA #1
    JSR _sd_meta
    BCS @failed
    BNE @failed
    LDA sd_received
    BEQ @result
    LDA #0
    JSR _sd_cursor
    BCS @failed
@byte:
    JSR _sd_data
    BCS @failed
    LDX sd_count
    STA sd_buffer,X
    INC sd_count
    DEC sd_remaining
    BEQ @result
    LDA #2
    JSR _sd_empty
    BCC @byte
@failed:
    ASL sd_mounted
    STZ sd_count
    STZ sd_index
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

; ST_REMOVE (46) checks that the target is a regular file in PicoVGA.
.if P65_EXTERNAL_BASIC
_sd_delete:
    LDA #46
.if P65_EXTERNAL_SHELL
.export _sd_dir_change
_sd_dir_change:
.endif
    JSR _sd_open
    BCS sd_return
    JMP _sd_close
.endif

_sd_replace:
    LDA #46
    JSR sd_path_command
    BCC sd_new_file
sd_abandon:
    JMP _sd_cleanup

_sd_finish:
    LDA sd_failed           ; never send a failed block again
    BNE sd_abandon
    JSR sd_flush
    BCS sd_abandon
    LDA #40                 ; sync
    JSR _sd_simple
    BCS sd_abandon
    LDA #41                 ; close file
    JSR _sd_simple
    BCS sd_abandon
    JMP _sd_close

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

.if P65_EXTERNAL_BASIC
; VFS write block: os_ptr = fixed-RAM source, X = 1..128 bytes.
; C=0 complete, C=1 failed; sd_written is confirmed bytes of this block.
; Never retry a failed block automatically.
_sd_write_block:
    STZ sd_written
    LDA sd_failed
    BNE @failed
    STX sd_count
    LDY #0
@copy:
    LDA (os_ptr),Y
    STA sd_buffer,Y
    INY
    CPY sd_count
    BNE @copy
    BRA sd_flush
@failed:
    SEC
    RTS
.endif

sd_flush:
.if P65_EXTERNAL_BASIC
    STZ sd_written
.endif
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
    JSR _sd_command
    BCS @failed
    LDA sd_count            ; a short write is not a success
.if P65_EXTERNAL_BASIC
    JSR sd_write_count
.else
    JSR sd_transferred
.endif
    BCS @failed
    JSR _sd_ack
    BCS @failed
    STZ sd_count
@empty:
    CLC
    RTS
@failed:
    STA sd_failed
    RTS

.if P65_EXTERNAL_BASIC
; Read the confirmed transfer count (including a short write).
sd_write_count:
    LDA #3
    JSR _sd_meta
    BCS @done
    BNE @bad
    LDA #2
    JSR _sd_meta
    BCS @done
    CMP sd_count
    BCC @short
    BNE @bad
    STA sd_written
    CLC
    RTS
@short:
    STA sd_written
@bad:
    LDA #5
    SEC
@done:
    RTS
.endif

; List an absolute directory path supplied in os_ptr/X.
sd_list_return:
    RTS
_sd_list:
    LDA #43
    JSR _sd_open
    BCS sd_list_return
.if P65_EXTERNAL_BASIC
    LDA #<sd_buffer
    STA rd_dst
    LDA #>sd_buffer
    STA rd_dst+1
@next:
    JSR _sd_readdir
    BCS sd_list_return
    CMP #0
    BEQ @end
    LDA sd_buffer
    AND #1
    BEQ @file
    LDA #'D'
    BRA @type
@file:
    LDA #'F'
@type:
    JSR _con_putc_space
    LDX #0
@name:
    LDA sd_buffer+6,X
    CMP #32
    BCC @unknown
    CMP #127
    BCC @print
@unknown:
    LDA #'?'
@print:
    JSR _acia_putc
    INX
    CPX sd_buffer+1
    BNE @name
    JSR _acia_put_newline
    BRA @next
@end:
    BRA _sd_dir_close
.else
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
    CMP #17
    BCS @failed
    STA sd_remaining
    LDA #0
    JSR _sd_cursor
    BCS @failed
    JSR _sd_data
    BCS @failed
    AND #16
    BEQ @file
    LDA #'D'
    BRA @type
@file:
    LDA #'F'
@type:
    JSR _con_putc_space
    LDA #5
    JSR _sd_cursor
    BCS @failed
@name:
    JSR _sd_data
    BCS @failed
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
.endif

.if P65_EXTERNAL_BASIC
.export _sd_readdir, _sd_dir_close
_sd_dir_close:
    LDA #45
    JSR _sd_simple
    BCS :+
    JMP _sd_close
:
    JMP _sd_cleanup
 .if P65_EXTERNAL_SHELL
.export _sd_stat, _sd_rename, _sd_seek
; Absolute byte position; device rejects positions past EOF without moving.
_sd_seek:
    LDA #39
    LDX #4
    JSR _sd_do
    BCC @ack
    CMP #5
    BNE @failed
    JSR sd_register
    BCS @failed
    CMP #3                      ; ST_RANGE
    BNE @failed
    JSR _sd_ack
    BCS @failed
    LDA #1                      ; VFS_ERR_INVALID
    SEC
    RTS
@ack:
    STZ sd_count
    STZ sd_index
    RTS
@failed:
    JSR _sd_cleanup
    LDA #9                      ; VFS_ERR_IO
    SEC
    RTS
; os_ptr=source, rd_dst=destination, both stripped absolute paths.
_sd_rename:
    JSR _sd_mount
    BCS @done
    LDX #0
    LDY #0
@source:
    LDA (os_ptr),Y
    STA sd_buffer,X
    INX
    INY
    CMP #0
    BNE @source             ; source <= 95 bytes
    LDY #0
@dest:
    LDA (rd_dst),Y
    BEQ @send
    CPX #128
    BEQ @long
    STA sd_buffer,X
    INX
    INY
    BRA @dest
@send:
    LDA #<sd_buffer
    STA os_ptr
    LDA #>sd_buffer
    STA os_ptr+1
    LDA #47
    JSR _sd_do
    BCS @error
    JMP _sd_close
@long:
    JSR _sd_close
    BCS @done
    LDA #2
    SEC
@done:
    RTS
@error:
    JMP _sd_cleanup
; STAT returns the same result payload as DIR_NEXT. Mount, read, ACK, release.
_sd_stat:
    PHX
    JSR _sd_mount
    PLX
    BCS @done
    LDA #42
    JSR _sd_command
    BCS @error
    JSR sd_dirent
    BCS @done
    JMP _sd_close
@error:
    JMP _sd_cleanup
@done:
    RTS
.endif
; rd_dst = cleared VFS dirent. A=0 EOF or 102 bytes, C=1 error.
_sd_readdir:
    LDA #44
    JSR _sd_empty
    BCS sd_dirfail
    LDA #4
    JSR _sd_meta
    BCS sd_dirfail
    AND #2
    BNE sd_dirend
sd_dirent:
    LDA #1
    JSR _sd_meta
    BCS sd_dirfail
    BNE sd_dirfail
    LDA #0
    JSR _sd_meta
    BCS sd_dirfail
    SEC
    SBC #5
    BCC sd_dirfail
    BEQ sd_dirfail
    CMP #96
    BCS sd_dirfail
    LDY #1
    STA (rd_dst),Y
    CLC
    ADC #5
    STA sd_remaining
    LDA #0
    JSR _sd_cursor
    BCS sd_dirfail
    JSR _sd_data
    BCS sd_dirfail
    ; FatFs attributes: read-only=bit0, directory=bit4.
    TAX
    AND #1
    ASL
    STA (rd_dst)
    TXA
    AND #16
    BEQ :+
    LDA (rd_dst)
    ORA #1
    STA (rd_dst)
:
    LDA #2
    STA sd_index
@next:
    DEC sd_remaining
    BEQ @record
    LDA #2
    JSR _sd_empty
    BCS sd_dirfail
    JSR _sd_data
    BCS sd_dirfail
    LDY sd_index
    STA (rd_dst),Y
    INC sd_index
    BRA @next
@record:
    JSR _sd_ack
    BCS sd_dirfail
    LDA #102
    CLC
    RTS
sd_dirend:
    JSR _sd_ack
    BCS sd_dirfail
    LDA #0
    CLC
    RTS
sd_dirfail:
    JMP _sd_cleanup
.endif
