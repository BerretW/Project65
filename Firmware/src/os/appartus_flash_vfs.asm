; Native EE0:/..EE4:/ VFS route (EEn = SPI storage on /CSn), independent of the
; optional RAM/provider VFS. The backend has one handle, shown as FD $FE.
; EE0 is always on; EE1..EE4 only when EE0:/SYSTEM.CFG has "CSn=STORAGE".
.setcpu "65C02"
.smart on
.macpack longbranch
.include "kernel_api.inc"
.importzp os_ptr
.import _vfs_legacy, _flash_dispatch, _flash_reset, fs_rq, sd_mounted
.export _flash_vfs, _flash_vfs_reset, fv_enabled
FLASH_FD = $FE

.segment "BSS"
fv_user: .res 2
fv_op: .res 1
fv_active: .res 1
fv_unit: .res 1
fv_path: .res 2
fv_result: .res 1
fv_enabled: .res 1              ; bit n = EEn is a storage device
cfg_col: .res 1
cfg_cs: .res 1
cfg_buf: .res 12

.segment "CODE"
_flash_vfs:
    sta fv_user
    sty fv_user+1
    stx fv_op
    ; Registration and workspace calls are not file requests.
    cpx #VFS_OP_REGISTER
    bcc @request
    cpx #VFS_OP_MKDIR
    jcc legacy
@request:
    cpy #2
    jcc legacy
    cpy #$7F
    jcs legacy
    sta os_ptr
    sty os_ptr+1
    cpx #VFS_OP_OPEN
    beq @path
    cpx #VFS_OP_MKDIR
    bcs @path
    cpx #VFS_OP_OPENDIR
    bcc @handle
    beq @path
    cpx #VFS_OP_STAT
    bcc @handle
    cpx #VFS_OP_RENAME+1
    bcc @path
@handle:
    lda (os_ptr)
    cmp #FLASH_FD
    jne legacy
    lda fv_active
    jeq badfd
    jsr copy_request
    lda #1
    sta fs_rq+VFS_REQ_FD
    bra @dispatch
@path:
    ldy #VFS_REQ_PATH
    jsr strip_request
    jcs legacy
    sta fv_unit
    lda os_ptr
    sta fv_path
    lda os_ptr+1
    sta fv_path+1
    jsr copy_request
    lda fv_path
    sta fs_rq+VFS_REQ_PATH
    lda fv_path+1
    sta fs_rq+VFS_REQ_PATH+1
    ldx fv_unit
    stx fs_rq+VFS_REQ_UNIT
    lda bits,x
    and fv_enabled
    jeq badvol
    lda fv_op
    cmp #VFS_OP_RENAME
    bne @dispatch
    sec                         ; drop "EEn:" from the second path
    lda fs_rq+VFS_REQ_COUNT
    sbc #4
    sta fs_rq+VFS_REQ_COUNT
    lda fs_rq+VFS_REQ_COUNT+1
    sbc #0
    sta fs_rq+VFS_REQ_COUNT+1
    ldy #VFS_REQ_BUFFER
    lda fv_user
    sta os_ptr
    lda fv_user+1
    sta os_ptr+1
    jsr strip_request
    bcs badarg
    cmp fv_unit                 ; no rename across devices
    bne badarg
    lda os_ptr
    sta fs_rq+VFS_REQ_BUFFER
    lda os_ptr+1
    sta fs_rq+VFS_REQ_BUFFER+1
@dispatch:
    lda fs_rq+VFS_REQ_RESERVED
    bne badarg
    stz fs_rq+VFS_REQ_DONE
    stz fs_rq+VFS_REQ_DONE+1
    ldx fv_op
    jsr _flash_dispatch
    sta fv_result
    php
    lda fv_user
    sta os_ptr
    lda fv_user+1
    sta os_ptr+1
    ldy #VFS_REQ_DONE
    lda fs_rq+VFS_REQ_DONE
    sta (os_ptr),y
    iny
    lda fs_rq+VFS_REQ_DONE+1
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
badvol:
    lda #VFS_ERR_VOLUME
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

copy_request:
    lda fv_user
    sta os_ptr
    lda fv_user+1
    sta os_ptr+1
    ldy #VFS_REQ_SIZE-1
@copy:
    lda (os_ptr),y
    sta fs_rq,y
    dey
    bpl @copy
    rts

; os_ptr = request, Y = offset of a path pointer. Match "EEn:/" ignoring case.
; C=0: A = n, os_ptr -> the "/" of the path. Never reads I/O or ROM.
strip_request:
    lda (os_ptr),y
    tax
    iny
    lda (os_ptr),y
    sta os_ptr+1
    stx os_ptr
    cmp #2
    bcc @no
    cmp #$7F
    bcs @no
    ldy #4
@next:
    lda (os_ptr),y
    cpy #2
    bcs @literal
    and #$DF
@literal:
    cpy #2
    bne @match
    sec
    sbc #'0'
    cmp #5
    bcs @no
    tax
    bra @step
@match:
    cmp prefix,y
    bne @no
@step:
    dey
    bpl @next
    clc
    lda os_ptr
    adc #4
    sta os_ptr
    bcc :+
    inc os_ptr+1
:
    txa
    clc
    rts
@no:
    sec
    rts
prefix: .byte "EE0:/"
bits: .byte 1,2,4,8,16

; Called at every kernel start: close nothing, enable EE0, then read the
; configuration. A missing or broken file keeps the safe default.
_flash_vfs_reset:
    stz fv_active
    stz sd_mounted
    jsr _flash_reset
    lda #1
    sta fv_enabled
    ldx #cfg_name_end-cfg_name-1
@name:
    lda cfg_name,x
    sta cfg_buf,x
    dex
    bpl @name
    ldx #VFS_REQ_SIZE-1
@clear:
    stz fs_rq,x
    dex
    bpl @clear
    lda #<cfg_buf
    sta fs_rq+VFS_REQ_PATH
    sta fs_rq+VFS_REQ_BUFFER
    lda #>cfg_buf
    sta fs_rq+VFS_REQ_PATH+1
    sta fs_rq+VFS_REQ_BUFFER+1
    lda #VFS_OPEN_READ
    sta fs_rq+VFS_REQ_FLAGS
    ldx #VFS_OP_OPEN
    jsr _flash_dispatch
    bcs @done
    lda #1
    sta fs_rq+VFS_REQ_COUNT
    stz cfg_col
@read:
    lda #<cfg_buf               ; the path is not needed after OPEN
    sta fs_rq+VFS_REQ_BUFFER
    lda #>cfg_buf
    sta fs_rq+VFS_REQ_BUFFER+1
    lda #1
    sta fs_rq+VFS_REQ_COUNT
    ldx #VFS_OP_READ
    jsr _flash_dispatch
    bcs @close
    lda fs_rq+VFS_REQ_DONE
    beq @close
    lda cfg_buf
    jsr config_char
    bra @read
@close:
    ldx #VFS_OP_ABORT
    jmp _flash_dispatch
@done:
    rts
cfg_name: .byte "/SYSTEM.CFG",0
cfg_name_end:

; One character of lines "CSn=S..." (n=1..4); every other line is ignored.
config_char:
    cmp #10
    beq @newline
    cmp #13
    beq @newline
    cmp #'a'
    bcc :+
    and #$DF
:
    ldx cfg_col
    cpx #4
    beq @value
    bcs @done
    cpx #2
    bne @literal
    sec
    sbc #'1'
    cmp #4
    bcs @skip
    inc a
    sta cfg_cs
    bra @advance
@literal:
    cmp cfg_key,x
    bne @skip
@advance:
    inc cfg_col
@done:
    rts
@skip:
    lda #$FF
    sta cfg_col
    rts
@newline:
    stz cfg_col
    rts
@value:
    ldx cfg_cs
    cmp #'S'
    beq @enable
    lda bits,x
    eor #$FF
    and fv_enabled
    bra @store
@enable:
    lda bits,x
    ora fv_enabled
@store:
    sta fv_enabled
    bra @advance
cfg_key: .byte "CS",0,"="
