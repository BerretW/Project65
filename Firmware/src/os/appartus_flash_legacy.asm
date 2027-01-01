; Transitional legacy storage ABI for native SPI NOR.
; Link INSTEAD of appartus_sd.o, together with appartus_flash.o.
; _sd_* symbol names retained only for source/binary ABI compatibility.
.setcpu "65C02"
.smart on
.macpack longbranch
.include "kernel_api.inc"
.importzp os_ptr, rd_dst
.import _flash_dispatch, _flash_control, _flash_probe, _flash_reset
.import _acia_print_nl, _acia_putc, _acia_put_newline, _con_putc_space
.export _sd_command, _sd_list, _sd_open, _sd_io, _sd_close
.export _sd_getc, _sd_putc, _sd_create, _sd_replace, _sd_finish, _sd_cleanup
.export _sd_present, _sd_error, sd_mounted, sd_owner, sd_fat
.export _sd_write_block, sd_written, _sd_delete, _sd_dir_change
.export _sd_readdir, _sd_dir_close, _sd_stat, _sd_rename, _sd_seek
.export _flash_format

.segment "BSS"
storage_req: .res VFS_REQ_SIZE
storage_path: .res 18
storage_dest: .res 18
storage_op: .res 1
storage_count: .res 1
storage_index: .res 1
storage_failed: .res 1
storage_buffer: .res 128
sd_mounted: .res 1
sd_owner: .res 1
sd_fat: .res 1
sd_written: .res 1

.segment "CODE"
; Prepare a private fixed-RAM VFS request; no bank dependency.
request_init:
    ldx #VFS_REQ_SIZE-1
@clear:
    stz storage_req,x
    dex
    bpl @clear
    lda #<storage_path
    sta storage_req+VFS_REQ_PATH
    lda #>storage_path
    sta storage_req+VFS_REQ_PATH+1
    lda #1
    sta storage_req+VFS_REQ_FD
    rts
call_flash:
    lda #<storage_req
    ldy #>storage_req
    jmp _flash_dispatch

; Convert VFS diagnostics to the historic native storage return codes.
; Never report a failed write as success.
legacy_result:
    bcc @ok
    cmp #VFS_ERR_BUSY
    jeq busy
    cmp #VFS_ERR_INVALID
    jeq invalid
    cmp #VFS_ERR_MEDIA
    jeq media
    cmp #VFS_ERR_VOLUME
    jeq media
    cmp #VFS_ERR_NOT_FOUND
    jeq missing
    cmp #VFS_ERR_CORRUPT
    jeq corrupt
    cmp #VFS_ERR_READ_ONLY
    jeq denied
    cmp #VFS_ERR_EXISTS
    jeq exists
    lda #1
    bra fat_error
@ok:
    rts
busy:
    lda #3
    sec
    rts
invalid:
    lda #2
    sec
    rts
media:
    lda #1
    sec
    rts
missing:
    lda #4
    bra fat_error
corrupt:
    lda #13
    bra fat_error
denied:
    lda #7
    bra fat_error
exists:
    lda #8
fat_error:
    sta sd_fat
    lda #5
    sec
    rts

_sd_present:
    phx
    phy
    jsr _flash_probe
    ply
    plx
    jcs media
    clc
    rts
_sd_error:
    lda #<flash_error_message
    ldx #>flash_error_message
    jmp _acia_print_nl
flash_error_message: .asciiz "?FLASH ERROR"

; Translate the legacy explicit-length root path (may be in ROM).
; A subdirectory is not present on P65F1, not a malformed volume.
copy_path:
    cpx #0
    jeq invalid
    cpx #18
    jcs missing
    ldy #0
    lda (os_ptr),y
    cmp #'/'
    jne invalid
@loop:
    lda (os_ptr),y
    jeq invalid
    sta storage_path,y
    iny
    cpy #1
    beq @next
    cmp #'/'
    jeq missing
@next:
    dex
    bne @loop
    lda #0
    sta storage_path,y
    clc
    rts

; Call only when no native session is active.
path_request:
    lda sd_mounted
    jne busy
    jsr copy_path
    bcs @done
    jsr request_init
    clc
@done:
    rts

_sd_open:
    sta storage_op
    jsr path_request
    bcs @done
    lda storage_op
    cmp #34
    beq @read
    cmp #43
    beq @dir
    jmp invalid
@read:
    lda #VFS_OPEN_READ
    sta storage_req+VFS_REQ_FLAGS
    ldx #VFS_OP_OPEN
    bra @open
@dir:
    ldx #VFS_OP_OPENDIR
@open:
    jsr call_flash
    jcs legacy_result
    lda #1
    sta sd_mounted
    stz sd_owner
    stz storage_count
    stz storage_index
    stz storage_failed
    clc
@done:
    rts

_sd_create:
    jsr path_request
    bcs @done
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    bra create_file
@done:
    rts
_sd_replace:
    ; The original committed data remains visible until CLOSE.
    lda sd_mounted
    jne busy
    jsr request_init
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
create_file:
    sta storage_req+VFS_REQ_FLAGS
    ldx #VFS_OP_OPEN
    jsr call_flash
    bcc @ok
    cmp #VFS_ERR_EXISTS
    bne @other
    lda #8
    sec
    rts
@other:
    jmp legacy_result
@ok:
    lda #1
    sta sd_mounted
    stz sd_owner
    stz storage_count
    stz storage_index
    stz storage_failed
    clc
    rts

; CLOSE on a reader/discard on an unfinished writer. _sd_finish commits.
_sd_dir_close:
_sd_close:
    lda sd_mounted
    beq @ok
    ldx #VFS_OP_ABORT
    jsr call_flash
    bcs @fail
@ok:
    stz sd_mounted
    stz sd_owner
    stz storage_count
    stz storage_index
    stz storage_failed
    clc
    rts
@fail:
    jmp legacy_result
_sd_cleanup:
    pha
    jsr _sd_close
    pla
    sec
    rts

_sd_io:
    cmp #1
    jeq _sd_close
    cmp #0
    jne invalid
    jmp fill
buffer_request:
    lda #<storage_buffer
    sta storage_req+VFS_REQ_BUFFER
    lda #>storage_buffer
    sta storage_req+VFS_REQ_BUFFER+1
    stz storage_req+VFS_REQ_COUNT+1
    rts
fill:
    jsr buffer_request
    lda #128
    sta storage_req+VFS_REQ_COUNT
    ldx #VFS_OP_READ
    jsr call_flash
    jcs legacy_result
    ldx storage_req+VFS_REQ_DONE
    stx storage_count
    stz storage_index
    lda #<storage_buffer
    sta os_ptr
    lda #>storage_buffer
    sta os_ptr+1
    clc
    rts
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

; Direct writer (VFS chunks), and a buffered legacy BASIC writer.
_sd_write_block:
    stz sd_written
    stz storage_req+VFS_REQ_DONE
    stz storage_req+VFS_REQ_DONE+1
    lda storage_failed
    bne @fail
    lda os_ptr
    sta storage_req+VFS_REQ_BUFFER
    lda os_ptr+1
    sta storage_req+VFS_REQ_BUFFER+1
    stx storage_req+VFS_REQ_COUNT
    stz storage_req+VFS_REQ_COUNT+1
    ldx #VFS_OP_WRITE
    jsr call_flash
    php
    ldx storage_req+VFS_REQ_DONE
    stx sd_written
    plp
    bcc @done
    sta storage_failed
    jmp legacy_result
@fail:
    sec
@done:
    rts

_sd_putc:
    phx
    phy
    pha
    lda storage_failed
    bne @drop
    pla
    ldx storage_count
    sta storage_buffer,x
    inc storage_count
    lda storage_count
    cmp #128
    bne @restore
    jsr flush
    bra @restore
@drop:
    pla
@restore:
    ply
    plx
    rts
flush:
    ldx storage_count
    beq @ok
    lda #<storage_buffer
    sta os_ptr
    lda #>storage_buffer
    sta os_ptr+1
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
    bcs @failed
    stz sd_mounted
    stz sd_owner
    stz storage_count
    stz storage_index
    stz storage_failed
    clc
    rts
@failed:
    sta storage_failed
    jmp legacy_result
@done:
    rts

_sd_seek:
    ldy #3
@copy:
    lda (os_ptr),y
    sta storage_req+VFS_REQ_OFFSET,y
    dey
    bpl @copy
    stz storage_req+VFS_REQ_FLAGS
    ldx #VFS_OP_SEEK
    jsr call_flash
    bcs @done
    stz storage_count
    stz storage_index
@done:
    rts

_sd_delete:
    jsr path_request
    jcs @done
    ldx #VFS_OP_DELETE
    jsr call_flash
    jmp legacy_result
@done:
    rts
_sd_dir_change:
    jmp invalid
_sd_stat:
    jsr path_request
    bcs @done
    ldx #VFS_OP_STAT
    bra dirent
@done:
    rts
_sd_readdir:
    ldx #VFS_OP_READDIR
dirent:
    lda rd_dst
    sta storage_req+VFS_REQ_BUFFER
    lda rd_dst+1
    sta storage_req+VFS_REQ_BUFFER+1
    lda #VFS_DIRENT_SIZE
    sta storage_req+VFS_REQ_COUNT
    stz storage_req+VFS_REQ_COUNT+1
    jsr call_flash
    jcs legacy_result
    lda storage_req+VFS_REQ_DONE
    clc
    rts

_sd_rename:
    ; X holds source length from the VFS classifier, and rd_dst is target.
    jsr path_request
    bcs @done
    ldy #0
@dest:
    lda (rd_dst),y
    sta storage_dest,y
    iny
    cmp #0
    beq @request
    cpy #18
    bcc @dest
    jmp invalid
@request:
    sty storage_req+VFS_REQ_COUNT
    lda #<storage_dest
    sta storage_req+VFS_REQ_BUFFER
    lda #>storage_dest
    sta storage_req+VFS_REQ_BUFFER+1
    ldx #VFS_OP_RENAME
    jsr call_flash
    jmp legacy_result
@done:
    rts

_sd_list:
    lda #43
    jsr _sd_open
    bcs @done
@next:
    lda #<storage_buffer
    sta rd_dst
    lda #>storage_buffer
    sta rd_dst+1
    jsr _sd_readdir
    bcs @fail
    cmp #0
    beq @close
    lda #'F'
    jsr _con_putc_space
    ldx #0
@name:
    lda storage_buffer+6,x
    jsr _acia_putc
    inx
    cpx storage_buffer+1
    bcc @name
    jsr _acia_put_newline
    bra @next
@close:
    jmp _sd_close
@fail:
    jmp _sd_cleanup
@done:
    rts

; No PicoVGA A5/A6 packet transport in the new kernel.
_sd_command:
    jmp invalid

; Explicit confirmation occurs in ROM shell, never auto-format on mount.
_flash_format:
    lda sd_mounted
    jne busy
    ldx #0
    lda #$A5
    ldy #$5A
    jsr _flash_control
    jmp legacy_result
