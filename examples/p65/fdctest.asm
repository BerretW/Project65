; FDCTEST.P65: read-only acceptance test of the floppy driver. APP requiring
; block interface $10; never touches the controller itself and never writes.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

REQUEST     = $1800             ; fixed RAM below BASIC
RETURN_BANK = $18FF             ; fixed RAM, valid across EXRAM switches
SUM_CODE    = $1900
BUF_A       = $1A00
BUF_B       = $1C00
PTR         = $80               ; application zero page
SUM         = $82

.segment "HEADER"
    .res 64

.segment "CODE"
    jmp  start
    .byte 1, 0, 1               ; $8043: no exports, one requirement
    .byte IFACE_FLOPPY, 1

start:
    stz  failures
    stz  geometry_known
    OS_PRINTLN msg_title
    lda  #IFACE_FLOPPY
    ldy  #1
    jsr  OS_IFACE_FIND
    jcs  no_driver
    sta  version
    stx  provider
    OS_PRINT msg_driver
    lda  provider
    jsr  ROM_PRTBYTE
    OS_PRINT msg_version
    lda  version
    jsr  ROM_PRTBYTE
    jsr  ROM_PUTNL

    jsr  OS_EXRAM_BANK
    sta  own_bank
    ldx  #sum_end-sum_bank-1
:
    lda  sum_bank,x
    sta  SUM_CODE,x
    dex
    bpl  :-
    ldx  #0
    jsr  sum_modules

    ldx  #BLK_REQ_SIZE-1
:
    lda  template,x
    sta  REQUEST,x
    dex
    bpl  :-

    ldx  #BLK_STATUS
    lda  #BLK_F_KEEP
    jsr  call
    jcs  status_failed
    OS_PRINT msg_status
    lda  REQUEST+BLK_REQ_STATUS
    sta  media
    jsr  ROM_PRTBYTE
    lda  media
    and  #BLK_ST_MEDIA
    bne  :+
    OS_PRINTLN msg_no_media
    bra  info
:
    lda  media
    and  #BLK_ST_WP
    bne  :+
    OS_PRINTLN msg_media
    bra  info
:
    OS_PRINTLN msg_protected

info:
    ldx  #BLK_INFO
    lda  #BLK_F_KEEP
    jsr  call
    bcc :+
    cmp #BLK_ERR_NO_MEDIA
    jne info_failed
    lda media
    and #BLK_ST_MEDIA
    jne info_failed
    OS_PRINTLN msg_unknown_geometry
    jmp no_media
:
    inc geometry_known
    lda BUF_A+2
    sta total
    lda BUF_A+3
    sta total+1
    OS_PRINT msg_size
    lda  BUF_A+1
    jsr  ROM_PRTBYTE
    lda  BUF_A
    jsr  ROM_PRTBYTE
    OS_PRINT msg_count
    ldx  #3
:
    lda  BUF_A+2,x
    phx
    jsr  ROM_PRTBYTE
    plx
    dex
    bpl  :-
    jsr  ROM_PUTNL

    ldx  #BLK_RESET
    lda  #BLK_F_KEEP
    jsr  call
    jcs  reset_failed
    OS_PRINTLN msg_recal

    lda  media
    and  #BLK_ST_MEDIA
    jeq  no_media

    lda  #<0
    ldy  #>0
    ldx  #>BUF_A
    jsr  read
    jsr  report_read
    bcs  :+
    OS_PRINT msg_signature
    lda  BUF_A+$1FE
    jsr  ROM_PRTBYTE
    lda  BUF_A+$1FF
    jsr  ROM_PRTBYTE
    jsr  ROM_PUTNL
:
    lda  #18                    ; cylinder 0, head 1
    ldy  #0
    ldx  #>BUF_B
    jsr  read
    jsr  report_read
    bcs  :+
    jsr  ROM_PUTNL
:
    sec                         ; last sector from BLK_INFO
    lda total
    sbc #1
    pha
    lda total+1
    sbc #0
    tay
    pla
    ldx  #>BUF_B
    jsr  read
    jsr  report_read
    bcs  :+
    jsr  ROM_PUTNL
:
    lda  #0
    ldy  #0
    ldx  #>BUF_B
    jsr  read
    bcs  @differs
    ldx  #0
@compare:
    lda  BUF_A,x
    cmp  BUF_B,x
    bne  @differs
    lda  BUF_A+$100,x
    cmp  BUF_B+$100,x
    bne  @differs
    inx
    bne  @compare
    OS_PRINTLN msg_identical
    jmp  errors
@differs:
    OS_PRINTLN msg_differs
    inc  failures
    jmp  errors

no_media:
    lda  #0
    ldy  #0
    ldx  #>BUF_A
    jsr  read
    php
    pha
    OS_PRINT msg_no_media_read
    pla
    plp
    ldx  #BLK_ERR_NO_MEDIA
    jsr  expect
    jsr  ROM_PUTNL

errors:                         ; each must be refused without any transfer
    OS_PRINT msg_errors
    lda geometry_known
    beq @absent
    lda  total                 ; first out-of-range sector
    ldy  total+1
    ldx  #>BUF_B
    stz  REQUEST+BLK_REQ_FLAGS
    jsr  read_stop
    ldx  #BLK_ERR_RANGE
    jsr  expect
@absent:
    lda  #1                     ; absent unit
    sta  REQUEST+BLK_REQ_UNIT
    ldx  #BLK_STATUS
    lda  #0
    jsr  call
    ldx  #BLK_ERR_ABSENT
    jsr  expect
    stz  REQUEST+BLK_REQ_UNIT
    stz  REQUEST+BLK_REQ_COUNT  ; bad request
    ldx  #BLK_READ
    lda  #0
    jsr  call
    ldx  #BLK_ERR_REQUEST
    jsr  expect
    jsr  ROM_PUTNL

    jsr  OS_EXRAM_BANK
    cmp  own_bank
    beq  :+
    inc  failures
    OS_PRINTLN msg_bank_bad
    bra  modules
:
    OS_PRINTLN msg_bank_ok
modules:
    ldx  #16
    jsr  sum_modules
    ldx  #15
:
    lda  sums,x
    cmp  sums+16,x
    bne  @changed
    dex
    bpl  :-
    OS_PRINTLN msg_modules_ok
    bra  summary
@changed:
    inc  failures
    OS_PRINTLN msg_modules_bad

summary:
    lda  failures
    bne  :+
    OS_PRINTLN msg_passed
    rts
:
    OS_PRINTLN msg_failed
    rts

no_driver:
    OS_PRINTLN msg_no_driver
    rts
status_failed:
info_failed:
reset_failed:                   ; A = BLK_ERR_* or MOD_ERR_*
    pha
    OS_PRINT msg_driver_error
    pla
    jsr  ROM_PRTBYTE
    jsr  ROM_PUTNL
    inc  failures
    jmp  errors

; X = function, A = flags. C/A from the driver.
call:
    sta  REQUEST+BLK_REQ_FLAGS
    lda  #<REQUEST
    ldy  #>REQUEST
    jsr  OS_IFACE_CALL
    .byte IFACE_FLOPPY, 1
    rts

; Read sector Y:A into page X, motor kept on.
read:
    pha
    lda  #BLK_F_KEEP
    sta  REQUEST+BLK_REQ_FLAGS
    pla
read_stop:
    sta  REQUEST+BLK_REQ_LBA
    sty  REQUEST+BLK_REQ_LBA+1
    stx  REQUEST+BLK_REQ_BUFFER+1
    sta  lba
    sty  lba+1
    lda  #1
    sta  REQUEST+BLK_REQ_COUNT
    ldx  #BLK_READ
    lda  REQUEST+BLK_REQ_FLAGS
    jmp  call

; "READ nnnn OK" (C=0) or "READ nnnn ERROR ee" + newline (C=1).
report_read:
    php
    pha
    OS_PRINT msg_read
    lda  lba+1
    jsr  ROM_PRTBYTE
    lda  lba
    jsr  ROM_PRTBYTE
    pla
    plp
    bcs  :+
    OS_PRINT msg_ok
    clc
    rts
:
    pha
    OS_PRINT msg_error
    pla
    jsr  ROM_PRTBYTE
    jsr  ROM_PUTNL
    inc  failures
    sec
    rts

; C/A from a call, X = expected error. Prints " ee".
expect:
    bcs  :+
    lda  #0
:
    stx  expected
    pha
    lda  #' '
    jsr  ROM_PUTC
    pla
    pha
    jsr  ROM_PRTBYTE
    pla
    cmp  expected
    beq  :+
    inc  failures
:
    rts

; X = offset in sums: checksum logical bank 0 of every other module.
sum_modules:
    stx  sum_offset
    ldx  #1
@next:
    stz  SUM
    stz  SUM+1
    cpx  provider               ; its state changes with every request
    beq  @store
    jsr  OS_MOD_CURRENT
    sta  current
    cpx  current
    beq  @store
    phx
    lda  #0
    jsr  OS_MOD_BANK
    plx
    bcs  @store                 ; free slot
    phx
    jsr  SUM_CODE
    plx
@store:
    phx
    txa
    dec  a
    asl  a
    clc
    adc  sum_offset
    tay
    lda  SUM
    sta  sums,y
    lda  SUM+1
    sta  sums+1,y
    plx
    inx
    cpx  #9
    bne  @next
    rts

; Copied to SUM_CODE: A = bank, adds its 16 KiB to SUM. Position independent.
sum_bank:
    pha
    lda  own_bank              ; still mapped to FDCTEST here
    sta  RETURN_BANK
    pla
    jsr  OS_EXRAM_SELECT
    stz  PTR
    lda  #$80
    sta  PTR+1
    ldy  #0
@byte:
    clc
    lda  (PTR),y
    adc  SUM
    sta  SUM
    bcc  :+
    inc  SUM+1
:
    iny
    bne  @byte
    inc  PTR+1
    lda  PTR+1
    cmp  #$C0
    bne  @byte
    lda  RETURN_BANK
    jmp  OS_EXRAM_SELECT        ; returns into the module's bank
sum_end:

template:
    .byte 0, 0                  ; unit 0
    .dword 0
    .byte 1
    .word BUF_A
    .byte 0

failures:   .res 1
version:    .res 1
provider:   .res 1
own_bank:   .res 1
media:      .res 1
expected:   .res 1
current:    .res 1
lba:        .res 2
total:      .word 2880
sum_offset: .res 1
sums:       .res 32

.segment "RODATA"
msg_title:          .byte "FDCTEST READ ONLY", 0
msg_driver:         .byte "DRIVER MODULE ", 0
msg_version:        .byte " VERSION ", 0
msg_status:         .byte "STATUS ", 0
msg_media:          .byte " MEDIA", 0
msg_no_media:       .byte " NO MEDIA", 0
msg_protected:      .byte " MEDIA WRITE PROTECTED", 0
msg_size:           .byte "SECTOR ", 0
msg_count:          .byte " COUNT ", 0
msg_recal:          .byte "RECALIBRATE OK", 0
msg_read:           .byte "READ ", 0
msg_ok:             .byte " OK", 0
msg_error:          .byte " ERROR ", 0
msg_signature:      .byte " SIGNATURE ", 0
msg_identical:      .byte "REPEAT 0000 IDENTICAL", 0
msg_differs:        .byte "REPEAT 0000 DIFFERS", 0
msg_no_media_read:  .byte "NO MEDIA READ", 0
msg_errors:         .byte "ERRORS", 0
msg_bank_ok:        .byte "BANK RESTORED", 0
msg_bank_bad:       .byte "BANK NOT RESTORED", 0
msg_modules_ok:     .byte "OTHER MODULES UNCHANGED", 0
msg_modules_bad:    .byte "OTHER MODULES CHANGED", 0
msg_passed:         .byte "FDCTEST PASSED", 0
msg_failed:         .byte "FDCTEST FAILED", 0
msg_no_driver:      .byte "NO FLOPPY DRIVER", 0
msg_driver_error:   .byte "DRIVER ERROR ", 0

geometry_known: .byte 0
msg_unknown_geometry: .asciiz "GEOMETRY UNKNOWN"
