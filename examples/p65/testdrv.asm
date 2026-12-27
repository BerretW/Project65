; TESTDRV.P65: reference DRIVER without hardware, block interface $1F version 1.
; Unit 0 is a read-only disk of 16 sectors, byte i of sector n = n EOR (i AND $FF).
; Unit 1 has no media, higher units do not exist.
.setcpu "65C02"
.include "kernel_api.inc"

IFACE_TESTDRV = $1F
SECTORS       = 16

.segment "HEADER"
    .res 64

.segment "CODE"
    jmp  no_entry               ; $8040
    jmp  init                   ; $8043
    jmp  shutdown               ; $8046
    .byte 1, 1, 0               ; $8049: one export, no requirements
    .byte IFACE_TESTDRV, 1, 0
    .addr block_call

no_entry:
    sec
    rts

init:
    clc
    rts

shutdown:
    clc
    rts

; X = function, A/Y = request. C=0, A=0; C=1, A = BLK_ERR_*.
block_call:
    php
    cld
    jsr  dispatch
    bcs  @failed
    plp
    clc
    lda  #0
    rts
@failed:
    plp
    sec
    rts

dispatch:
    cpy  #$02
    bcc  bad_request
    cpy  #$7F
    bcc  :+
    bne  bad_request
    cmp  #<($8000-BLK_REQ_SIZE+1)
    bcs  bad_request
:
    sta  OS_ZP_OSPTR
    sty  OS_ZP_OSPTR+1
    ldy  #BLK_REQ_SIZE-1
:
    lda  (OS_ZP_OSPTR),y
    sta  request,y
    dey
    bpl  :-
    cpx  #BLK_RESET+1
    bcs  bad_request
    lda  request+BLK_REQ_UNIT
    cmp  #2
    bcs  absent
    txa
    asl  a
    tax
    jmp  (functions,x)

functions:
    .addr do_info, do_read, do_write, do_status, do_reset

bad_request:
    lda  #BLK_ERR_REQUEST
    sec
    rts
absent:
    lda  #BLK_ERR_ABSENT
    sec
    rts
do_write:
    lda  #BLK_ERR_UNSUPPORTED
    sec
    rts
do_reset:
    clc
    rts

do_status:
    lda  #BLK_ST_READY
    ldx  request+BLK_REQ_UNIT
    bne  :+
    lda  #BLK_ST_READY | BLK_ST_MEDIA | BLK_ST_WP
:
    ldy  #BLK_REQ_STATUS
    sta  (OS_ZP_OSPTR),y
    clc
    rts

do_info:
    lda  #8
    jsr  buffer_fits
    bcs  bad_request
    ldy  #7
:
    lda  info,y
    sta  (OS_ZP_OSPTR),y
    dey
    bpl  :-
    clc
    rts

do_read:
    lda  request+BLK_REQ_UNIT
    beq  :+
    lda  #BLK_ERR_NO_MEDIA
    sec
    rts
:
    lda  request+BLK_REQ_COUNT
    beq  bad_request
    cmp  #SECTORS+1
    bcs  @range
    lda  request+BLK_REQ_LBA+1
    ora  request+BLK_REQ_LBA+2
    ora  request+BLK_REQ_LBA+3
    bne  @range
    lda  request+BLK_REQ_LBA
    cmp  #SECTORS
    bcs  @range
    adc  request+BLK_REQ_COUNT  ; C=0
    cmp  #SECTORS+1
    bcs  @range
    lda  request+BLK_REQ_COUNT
    asl  a                      ; pages
    jsr  buffer_fits_pages
    bcs  bad_request
    lda  request+BLK_REQ_LBA
    sta  sector
@sector:
    jsr  fill_page
    jsr  fill_page
    inc  sector
    dec  request+BLK_REQ_COUNT
    bne  @sector
    clc
    rts
@range:
    lda  #BLK_ERR_RANGE
    sec
    rts

fill_page:
    ldy  #0
:
    tya
    eor  sector
    sta  (OS_ZP_OSPTR),y
    iny
    bne  :-
    inc  OS_ZP_OSPTR+1
    rts

; A = bytes (buffer_fits) or pages (buffer_fits_pages). C=0: the buffer lies in
; $0200-$7FFF and OS_ZP_OSPTR points to it.
buffer_fits:
    sta  length
    stz  length+1
    bra  check
buffer_fits_pages:
    stz  length
    sta  length+1
check:
    lda  request+BLK_REQ_BUFFER
    sta  OS_ZP_OSPTR
    lda  request+BLK_REQ_BUFFER+1
    sta  OS_ZP_OSPTR+1
    cmp  #$02
    bcc  @bad
    clc
    lda  OS_ZP_OSPTR
    adc  length
    tax
    lda  OS_ZP_OSPTR+1
    adc  length+1
    bcs  @bad
    cmp  #$80
    bcc  @ok
    bne  @bad
    cpx  #0
    bne  @bad
@ok:
    clc
    rts
@bad:
    sec
    rts

info:
    .word 512
    .dword SECTORS
    .byte BLK_INFO_RO, 0

request: .res BLK_REQ_SIZE
length:  .res 2
sector:  .res 1
