; Native FLASH:/ VFS route independent of optional RAM/provider VFS.
; Every ROM profile exposes the same Flash operations under OS_VFS.
; The backend has one handle, represented as $FE outside the core.
.setcpu "65C02"
.smart on
.macpack longbranch
.include "kernel_api.inc"
.importzp os_ptr
.import _vfs_legacy, _flash_dispatch, _flash_reset, sd_mounted, sd_owner
.export _flash_vfs, _flash_vfs_reset
FLASH_FD = $FE

.segment "BSS"
fv_user: .res 2
fv_op: .res 1
fv_active: .res 1
fv_req: .res VFS_REQ_SIZE
fv_result: .res 1

.segment "CODE"
_flash_vfs_reset:
    stz fv_active
    stz sd_mounted
    stz sd_owner
    jmp _flash_reset

_flash_vfs:
    sta fv_user
    sty fv_user+1
    stx fv_op
    ; OS_VFS registration and workspace arguments are not file requests.
    cpx #VFS_OP_REGISTER
    bcc @request
    cpx #VFS_OP_MKDIR
    beq @request
    cpx #VFS_OP_RMDIR
    jne legacy
@request:
    sta os_ptr
    sty os_ptr+1
    cpy #2
    jcc legacy
    cpy #$7F
    jcs legacy
    ldy #VFS_REQ_SIZE-1
@copy:
    lda (os_ptr),y
    sta fv_req,y
    dey
    bpl @copy
    lda fv_op
    cmp #VFS_OP_OPEN
    beq @path
    cmp #VFS_OP_OPENDIR
    beq @path
    cmp #VFS_OP_STAT
    beq @path
    cmp #VFS_OP_DELETE
    beq @path
    cmp #VFS_OP_RENAME
    beq @path
    cmp #VFS_OP_MKDIR
    beq @path
    cmp #VFS_OP_RMDIR
    beq @path
    lda fv_req+VFS_REQ_FD
    cmp #FLASH_FD
    jne legacy
    lda fv_active
    jeq badfd
    lda #1
    sta fv_req+VFS_REQ_FD
    bra @dispatch
@path:
    lda fv_req+VFS_REQ_PATH
    sta os_ptr
    lda fv_req+VFS_REQ_PATH+1
    sta os_ptr+1
    jsr strip_flash
    jcs legacy
    lda os_ptr
    sta fv_req+VFS_REQ_PATH
    lda os_ptr+1
    sta fv_req+VFS_REQ_PATH+1
    lda fv_op
    cmp #VFS_OP_RENAME
    bne @dispatch
    lda fv_req+VFS_REQ_COUNT+1
    jne badarg
    lda fv_req+VFS_REQ_COUNT
    cmp #8
    jcc badarg
    cmp #25
    jcs badarg
    lda fv_req+VFS_REQ_BUFFER
    sta os_ptr
    lda fv_req+VFS_REQ_BUFFER+1
    sta os_ptr+1
    jsr strip_flash
    jcs badarg
    lda os_ptr
    sta fv_req+VFS_REQ_BUFFER
    lda os_ptr+1
    sta fv_req+VFS_REQ_BUFFER+1
    sec
    lda fv_req+VFS_REQ_COUNT
    sbc #6
    sta fv_req+VFS_REQ_COUNT
@dispatch:
    lda fv_req+VFS_REQ_RESERVED
    jne badarg
    stz fv_req+VFS_REQ_UNIT
    stz fv_req+VFS_REQ_DONE
    stz fv_req+VFS_REQ_DONE+1
    ldx fv_op
    lda #<fv_req
    ldy #>fv_req
    jsr _flash_dispatch
    sta fv_result
    php
    lda fv_user
    sta os_ptr
    lda fv_user+1
    sta os_ptr+1
    ldy #VFS_REQ_DONE
    lda fv_req+VFS_REQ_DONE
    sta (os_ptr),y
    iny
    lda fv_req+VFS_REQ_DONE+1
    sta (os_ptr),y
    plp
    bcs @return
    lda fv_op
    cmp #VFS_OP_OPEN
    beq @open
    cmp #VFS_OP_OPENDIR
    beq @open
    cmp #VFS_OP_CLOSE
    beq @close
    cmp #VFS_OP_ABORT
    bne @ok
@close:
    stz fv_active
    bra @ok
@open:
    lda #1
    sta fv_active
    lda #FLASH_FD
    sta (os_ptr)
@ok:
    clc
@return:
    lda fv_result
    rts
badfd:
    lda #VFS_ERR_BADF
    sec
    rts
badarg:
    lda #VFS_ERR_INVALID
    sec
    rts
legacy:
    lda fv_user
    ldy fv_user+1
    ldx fv_op
    jmp _vfs_legacy

; Match FLASH:/ case-insensitively and retain the root slash in os_ptr.
; Do not dereference an I/O/ROM or crossing fixed-RAM path.
strip_flash:
    lda os_ptr+1
    cmp #2
    bcc @no
    cmp #$7F
    bcs @no
    ldy #0
@next:
    lda (os_ptr),y
    cmp #'a'
    bcc :+
    cmp #'z'+1
    bcs :+
    and #$DF
:
    cmp prefix,y
    bne @no
    iny
    cpy #7
    bne @next
    clc
    lda os_ptr
    adc #6
    sta os_ptr
    bcc :+
    inc os_ptr+1
:
    clc
    rts
@no:
    sec
    rts
prefix: .byte "FLASH:/"
