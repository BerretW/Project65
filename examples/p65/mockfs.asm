; MOCKFS.P65: two volatile 32-byte files, no hardware or real media.
; Provider test only. TEST0:/DEMO and TEST1:/DEMO are independent mounts of
; the same interface, selected through the kernel-supplied request unit.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
.ifndef MOCK_IFACE
MOCK_IFACE = $60
.endif
.ifndef MOCK_FAIL_INIT
MOCK_FAIL_INIT = 0
.endif
REQ = OS_ZP_OSPTR
BUF = OS_ZP_RDSRC
.ifdef MOCK_XLOAD
CAPACITY = 128
.else
CAPACITY = 32
.endif
.segment "HEADER"
.res 64
.segment "CODE"
    jmp no_entry
    jmp init
    jmp shutdown
    .byte 1,1,0,MOCK_IFACE,1,0
    .addr dispatch
no_entry:
    sec
    rts
init:
    lda #<mount0
    ldy #>mount0
    ldx #VFS_OP_REGISTER
    jsr OS_VFS
    bcs @end
.if MOCK_FAIL_INIT
    sec
    rts
.endif
    lda #<mount1
    ldy #>mount1
    ldx #VFS_OP_REGISTER
    jsr OS_VFS
@end:
    rts
shutdown:
    ; Exercise explicit unregister; remaining mount disappears automatically.
    lda #<mount1
    ldy #>mount1
    ldx #VFS_OP_UNREGISTER
    jmp OS_VFS

dispatch:
    cpy #2
    jcc invalid
    cpy #$80
    jcs invalid
    cpy #$7F
    bne :+
    cmp #$F1
    jcs invalid
:
    sta REQ
    sty REQ+1
    stx op
    ldy #VFS_REQ_UNIT
    lda (REQ),y
    cmp #2
    jcs invalid
    sta unit
    tax
    lda op
    jeq open
    lda modes,x
    jeq badfd
    txa
    ora #$A0
    cmp (REQ)                   ; local handle != kernel fd
    jne badfd
    lda op
    cmp #VFS_OP_CLOSE
.ifdef MOCK_REFUSE_CLOSE
    jeq busy
.else
    jeq close
.endif
    cmp #VFS_OP_ABORT
.ifdef MOCK_REFUSE_ABORT
    jeq busy
.else
    jeq close
.endif
    cmp #VFS_OP_READ
    beq transfer
    cmp #VFS_OP_WRITE
    jne unsupported
transfer:
    ldy #VFS_REQ_DONE
    lda #0
    sta (REQ),y
    iny
    sta (REQ),y
    lda op
    cmp #VFS_OP_READ
    beq @read
    lda #VFS_OPEN_WRITE
    bra @mode
@read:
    lda #VFS_OPEN_READ
@mode:
    and modes,x
    jeq badfd
    ldy #VFS_REQ_BUFFER
    lda (REQ),y
    sta BUF
    iny
    lda (REQ),y
    sta BUF+1
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    ldy #VFS_REQ_COUNT
    lda (REQ),y
    clc
    adc BUF
    pha
    iny
    lda (REQ),y
    adc BUF+1
    bcs @bad_range
    cmp #$80
    bcc @range_ok
    bne @bad_range
    pla
    jne invalid
    bra @range_end
@bad_range:
    pla
    jmp invalid
@range_ok:
    pla
@range_end:
    ldy #VFS_REQ_COUNT
    lda (REQ),y
    sta remain
    iny
    lda (REQ),y
    beq :+
    lda #$FF                    ; max actual transfer 32 bytes
    sta remain
:
 .ifdef MOCK_XLOAD
    ; A legal short READ even before the header is complete.
    lda op
    cmp #VFS_OP_READ
    bne :+
    lda remain
    cmp #18
    bcc :+
    lda #17
    sta remain
:
 .endif
    stz done
    txa
 .ifdef MOCK_XLOAD
    .repeat 7
    asl
    .endrepeat
 .else
    .repeat 5
    asl
    .endrepeat
 .endif
    clc
    adc positions,x
    sta offset
    ldy #0
@loop:
    lda remain
    beq @report
    lda op
    cmp #VFS_OP_WRITE
    beq @write
    lda positions,x
    cmp lengths,x
    beq @report
    phx
    ldx offset
    lda data,x
    sta (BUF),y
    plx
    bra @next
@write:
    lda positions,x
    cmp #CAPACITY
    beq @full
    phx
    ldx offset
    lda (BUF),y
    sta data,x
    plx
@next:
    inc positions,x
    lda op
    cmp #VFS_OP_WRITE
    bne :+
    lda positions,x
    sta lengths,x
:
    inc offset
    inc done
    iny
    dec remain
    bra @loop
@report:
    ldy #VFS_REQ_DONE
    lda done
.ifdef MOCK_BAD_COUNT
    iny
    lda #$FF
    sta (REQ),y
    dey
    lda #$FF
.endif
    sta (REQ),y
    jmp ok
@full:
    ldy #VFS_REQ_DONE
    lda done
    sta (REQ),y
    lda #8                      ; full, exact prefix reported
    sec
    rts

open:
    ldy #VFS_REQ_PATH
    lda (REQ),y
    sta BUF
    iny
    lda (REQ),y
    sta BUF+1
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    cmp #$7F
    bne :+
    lda BUF
    cmp #$FB
    jcs invalid
:
    ldy #5
@path:
    lda (BUF),y
    cmp filename,y
    bne not_found
    dey
    bpl @path
    lda modes,x
    bne busy
    ldy #VFS_REQ_FLAGS
    lda (REQ),y
    cmp #VFS_OPEN_READ
.ifdef MOCK_COPY_NEW
    bne :+
    lda present,x
    beq not_found
    lda #VFS_OPEN_READ
    bra @open
:
.else
    beq @open
.endif
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
.ifdef MOCK_COPY_NEW
    bne :+
    lda present,x
    bne exists
    inc present,x
    stz lengths,x
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    bra @open
:
.else
    beq exists
.endif
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    bne unsupported
    stz lengths,x
.ifdef MOCK_COPY_NEW
    pha
    lda #1
    sta present,x
    pla
.endif
@open:
    sta modes,x
    stz positions,x
    txa
    ora #$A0
    sta (REQ)
    jmp ok
close:
    stz modes,x
ok:
    lda #0
    clc
    rts
invalid:
    lda #VFS_ERR_INVALID
    bra err
not_found:
    lda #VFS_ERR_NOT_FOUND
    bra err
exists:
    lda #VFS_ERR_EXISTS
    bra err
busy:
    lda #VFS_ERR_BUSY
    bra err
badfd:
    lda #VFS_ERR_BADF
    bra err
unsupported:
    lda #VFS_ERR_UNSUPPORTED
err:
    sec
    rts

mount0: .byte MOCK_IFACE,0,"TEST0",0,0,0
mount1:
.ifdef MOCK_NATIVE
    .byte MOCK_IFACE,1,"RAM",0,0,0,0,0
.else
    .byte MOCK_IFACE,1,"TEST1",0,0,0
.endif
filename: .asciiz "/DEMO"
unit: .byte 0
op: .byte 0
remain: .byte 0
done: .byte 0
offset: .byte 0
modes: .byte 0,0
positions: .byte 0,0
.ifdef MOCK_COPY_NEW
present: .byte 1,0
.endif
 .ifdef MOCK_XLOAD
lengths: .byte image_end-data,8
data:
    .incbin "HELLO.P65"
image_end:
    .assert image_end-data <= CAPACITY, error, "mock image too large"
    .res CAPACITY-(image_end-data),0
 .else
lengths: .byte 8,8
data:
    .byte "VOLUME 0"
    .res CAPACITY-8,0
 .endif
    .byte "VOLUME 1"
    .res CAPACITY-8,0
