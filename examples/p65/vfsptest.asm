; Hardware-safe named VFS smoke test, only touches MOCKFS volatile data.
; Fixed scratch $1800-$191F. Load MOCKFS.P65 before running (no dependency
; declared: the INUSE test below must exercise descriptor pinning itself).
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
REQ = $1800
PATH = $1810
BUF = $1900
.segment "HEADER"
.res 64
.segment "CODE"
    stz active
    lda #$60
    ldy #1
    jsr OS_IFACE_FIND
    jcs fail
    stx module
    ldx #0
@path:
    lda name0,x
    sta PATH,x
    inx
    cmp #0
    bne @path
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    jsr open
    jcs fail
    ldx #11-1
@fill:
    lda payload,x
    sta BUF,x
    dex
    bpl @fill
    lda #11
    jsr transfer
    ldx #VFS_OP_WRITE
    jsr call
    jcs fail
    lda REQ+VFS_REQ_DONE
    cmp #11
    jne mismatch
    jsr close
    jcs fail
    lda #VFS_OPEN_READ
    jsr open
    jcs fail
    ldx module
    jsr OS_MOD_UNLOAD
    jcc mismatch
    cmp #MOD_ERR_INUSE
    jne mismatch
    lda #11
    jsr transfer
    ldx #VFS_OP_READ
    jsr call
    jcs fail
    lda REQ+VFS_REQ_DONE
    cmp #11
    jne mismatch
    ldx #10
@verify:
    lda BUF,x
    cmp payload,x
    jne mismatch
    dex
    bpl @verify
    jsr close
    jcs fail
    OS_PRINTLN msg0
    lda #'1'
    sta PATH+4
    lda #VFS_OPEN_READ
    jsr open
    jcs fail
    lda #12
    jsr transfer
    ldx #VFS_OP_READ
    jsr call
    jcs fail
    lda REQ+VFS_REQ_DONE
    cmp #8
    jne mismatch
    ldx #7
@verify1:
    lda BUF,x
    cmp other,x
    bne mismatch
    dex
    bpl @verify1
    jsr close
    bcs fail
    OS_PRINTLN msg1
    OS_PRINTLN pass_msg
    clc
    rts
mismatch:
    lda #VFS_ERR_IO
fail:
    sta error
    lda active
    beq @report
    jsr clear
    lda fd
    sta REQ
    ldx #VFS_OP_ABORT
    jsr call
@report:
    OS_PRINT fail_msg
    lda error
    jsr ROM_PRINTHEX
    jsr ROM_PUTNL
    sec
    rts
open:
    pha
    jsr clear
    pla
    sta REQ+VFS_REQ_FLAGS
    lda #<PATH
    sta REQ+VFS_REQ_PATH
    lda #>PATH
    sta REQ+VFS_REQ_PATH+1
    ldx #VFS_OP_OPEN
    jsr call
    bcs :+
    lda REQ
    sta fd
    inc active
:
    rts
transfer:
    pha
    jsr clear
    pla
    sta REQ+VFS_REQ_COUNT
    lda fd
    sta REQ
    lda #<BUF
    sta REQ+VFS_REQ_BUFFER
    lda #>BUF
    sta REQ+VFS_REQ_BUFFER+1
    rts
close:
    jsr clear
    lda fd
    sta REQ
    ldx #VFS_OP_CLOSE
    jsr call
    bcs :+
    stz active
:
    rts
clear:
    ldx #VFS_REQ_SIZE-1
:
    stz REQ,x
    dex
    bpl :-
    rts
call:
    lda #<REQ
    ldy #>REQ
    jmp OS_VFS
fd: .byte 0
active: .byte 0
module: .byte 0
error: .byte 0
name0: .asciiz "TEST0:/DEMO"
payload: .byte "P65 VFS OK!"
other: .byte "VOLUME 1"
msg0: .asciiz "TEST0: WRITE/READ, DRIVER PIN OK"
msg1: .asciiz "TEST1: INDEPENDENT MOUNT OK"
pass_msg: .asciiz "VFSPTEST PASS"
fail_msg: .asciiz "VFSPTEST FAIL: "
