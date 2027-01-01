; Kernel storage ABI (_sd_* names kept for source/binary compatibility) on the
; native SPI filesystem, device EE0. Link INSTEAD of appartus_sd.o.
.setcpu "65C02"
.smart on
.macpack longbranch
.include "kernel_api.inc"
.importzp os_ptr
.import _flash_dispatch, _flash_probe, fs_rq
.import _acia_print_nl, _acia_putc, _acia_put_newline, _con_putc_space
.export _sd_command, _sd_list, _sd_open, _sd_io, _sd_close
.export _sd_getc, _sd_putc, _sd_create, _sd_replace, _sd_finish, _sd_cleanup
.export _sd_present, _sd_error, sd_mounted, _sd_write_block
.export _flash_format, storage_unit

.segment "BSS"
storage_path: .res 18
storage_unit: .res 1            ; device of the next request, 0 = EE0
storage_count: .res 1
storage_index: .res 1
storage_failed: .res 1
storage_buffer: .res 128
sd_mounted: .res 1

.segment "CODE"
; Fresh request for device storage_unit with storage_path as its path.
request_init:
    ldx #VFS_REQ_SIZE-1
@clear:
    stz fs_rq,x
    dex
    bpl @clear
    lda storage_unit
    sta fs_rq+VFS_REQ_UNIT
    lda #<storage_path
    sta fs_rq+VFS_REQ_PATH
    lda #>storage_path
    sta fs_rq+VFS_REQ_PATH+1
    rts

; X = operation on descriptor 1.
call_flash:
    lda #1
    sta fs_rq+VFS_REQ_FD
    jmp _flash_dispatch

_sd_present:
    phx
    phy
    jsr _flash_probe
    ply
    plx
    jcs legacy_result
    rts
_sd_error:
    lda #<error_message
    ldx #>error_message
    jmp _acia_print_nl
error_message: .asciiz "?EE ERROR"

; Copy the explicit length root path (may be in ROM) and prepare a request.
; C=1: A = legacy error, the caller returns it unchanged.
path_request:
    lda sd_mounted
    jne busy
    cpx #0
    jeq invalid
    cpx #18
    jcs missing                 ; P65F1 has no subdirectories
    lda (os_ptr)
    cmp #'/'
    bne invalid
    ldy #0
@copy:
    lda (os_ptr),y
    beq invalid
    sta storage_path,y
    cpy #0
    beq @next
    cmp #'/'
    beq missing
@next:
    iny
    dex
    bne @copy
    lda #0
    sta storage_path,y
    jsr request_init
    clc
    rts

_sd_open:                       ; A = 34 file, 43 directory
    pha
    jsr path_request
    plx
    bcs done
    cpx #34
    beq @file
    cpx #43
    bne invalid
    ldx #VFS_OP_OPENDIR
    bra open_handle
@file:
    lda #VFS_OPEN_READ
    sta fs_rq+VFS_REQ_FLAGS
    ldx #VFS_OP_OPEN
open_handle:
    jsr call_flash
    bcs legacy_result
session_start:
    jsr session_clear
    inc sd_mounted
    clc
done:
    rts
session_clear:
    stz sd_mounted
    stz storage_count
    stz storage_index
    stz storage_failed
    rts

_sd_create:
    jsr path_request
    bcs done
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    bra create_file
_sd_replace:                    ; path of the preceding create
    ; The original committed data remains visible until CLOSE.
    lda sd_mounted
    bne busy
    jsr request_init
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
create_file:
    sta fs_rq+VFS_REQ_FLAGS
    ldx #VFS_OP_OPEN
    jsr call_flash
    bcc session_start
    cmp #VFS_ERR_EXISTS
    bne fail
    lda #8
    sec
    rts

busy:
    lda #VFS_ERR_BUSY
    bra fail
invalid:
    lda #VFS_ERR_INVALID
    bra fail
missing:
    lda #VFS_ERR_NOT_FOUND
fail:
    sec
; Convert a VFS result to the historic storage return codes.
legacy_result:
    bcc @ok
    tax
    lda legacy_code-1,x
    sec
@ok:
    rts
legacy_code: .byte 2,1,1,3,5,5,5,5,5,5,5,5

; CLOSE on a reader/discard of an unfinished writer. _sd_finish commits.
_sd_close:
    lda sd_mounted
    beq @closed
    ldx #VFS_OP_ABORT
    jsr call_flash
    bcs legacy_result
@closed:
    jsr session_clear
    clc
    rts
_sd_cleanup:
    pha
    jsr _sd_close
    pla
    sec
    rts

_sd_io:
    cmp #1
    beq _sd_close
    cmp #0
    bne invalid
; Next block of up to 128 bytes: X = count, os_ptr = buffer.
fill:
    lda #<storage_buffer
    sta os_ptr
    sta fs_rq+VFS_REQ_BUFFER
    lda #>storage_buffer
    sta os_ptr+1
    sta fs_rq+VFS_REQ_BUFFER+1
    lda #128
    sta fs_rq+VFS_REQ_COUNT
    stz fs_rq+VFS_REQ_COUNT+1
    ldx #VFS_OP_READ
    jsr call_flash
    bcs to_result
    ldx fs_rq+VFS_REQ_DONE
    stx storage_count
    stz storage_index
    rts
to_result:
    jmp legacy_result
_sd_getc:
    ldx storage_index
    cpx storage_count
    bne @byte
    jsr fill
    bcs @end
    cpx #0
    beq @eof
    ldx #0
@byte:
    lda storage_buffer,x
    inc storage_index
    clc
@end:
    rts
@eof:
    lda #0
    sec
    rts

; Direct writer (X/Y bytes at os_ptr).
_sd_write_block:
    lda storage_failed
    bne @fail
    lda os_ptr
    sta fs_rq+VFS_REQ_BUFFER
    lda os_ptr+1
    sta fs_rq+VFS_REQ_BUFFER+1
    stx fs_rq+VFS_REQ_COUNT
    sty fs_rq+VFS_REQ_COUNT+1
    ldx #VFS_OP_WRITE
    jsr call_flash
    bcc @done
    sta storage_failed
    jmp legacy_result
@fail:
    sec
@done:
    rts

; Buffered byte writer for BASIC. Preserves X and Y.
_sd_putc:
    phx
    ldx storage_failed
    bne @done
    ldx storage_count
    sta storage_buffer,x
    inx
    stx storage_count
    cpx #128
    bne @done
    phy
    pha
    jsr flush
    pla
    ply
@done:
    plx
    rts
flush:
    ldx storage_count
    beq @ok
    lda #<storage_buffer
    sta os_ptr
    lda #>storage_buffer
    sta os_ptr+1
    ldy #0
    jsr _sd_write_block
    bcs @done
    stz storage_count
@ok:
    clc
@done:
    rts
_sd_finish:
    lda storage_failed
    bne @failed
    jsr flush
    bcs @done
    ldx #VFS_OP_CLOSE
    jsr call_flash
    bcc @closed
    sta storage_failed
@failed:
    sec
    jmp legacy_result
@closed:
    jsr session_clear
    clc
@done:
    rts

; No PicoVGA A5/A6 packet transport in the native kernel.
_sd_command:
    jmp invalid

_sd_list:
    lda #43
    jsr _sd_open
    bcs @done
@next:
    lda #<storage_buffer
    sta fs_rq+VFS_REQ_BUFFER
    lda #>storage_buffer
    sta fs_rq+VFS_REQ_BUFFER+1
    lda #VFS_DIRENT_SIZE
    sta fs_rq+VFS_REQ_COUNT
    stz fs_rq+VFS_REQ_COUNT+1
    ldx #VFS_OP_READDIR
    jsr call_flash
    bcs @fail
    lda fs_rq+VFS_REQ_DONE
    beq @close
    lda #'F'
    jsr _con_putc_space
    ldx #0
@name:
    lda storage_buffer+VFS_DIRENT_NAME,x
    jsr _acia_putc
    inx
    cpx storage_buffer+VFS_DIRENT_LEN
    bcc @name
    jsr _acia_put_newline
    bra @next
@close:
    jmp _sd_close
@fail:
    jsr legacy_result
    jmp _sd_cleanup
@done:
    rts

; The shell asks for confirmation; mounting never formats.
_flash_format:
    lda sd_mounted
    bne @busy
    jsr request_init
    ldx #13                     ; OP_FORMAT
    jsr _flash_dispatch
    jmp legacy_result
@busy:
    jmp busy
