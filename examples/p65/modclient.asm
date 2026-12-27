; MODCLIENT.P65: APP requiring TESTLIB ($40). Calls it through OS_IFACE_CALL
; and, when TESTDRV.P65 is loaded, reads one sector from interface $1F.
.setcpu "65C02"
.include "kernel_api.inc"

IFACE_TESTLIB = $40
IFACE_TESTDRV = $1F
REQUEST       = $1800           ; fixed RAM visible to the drivers
BUFFER        = $1A00

.segment "HEADER"
    .res 64

.segment "CODE"
    jmp  start
    .byte 1, 0, 1               ; $8043: no exports, one requirement
    .byte IFACE_TESTLIB, 1

start:
    lda  #IFACE_TESTLIB
    ldy  #1
    jsr  OS_IFACE_FIND
    bcs  failed
    sta  version
    stx  provider
    OS_PRINT msg_library
    lda  provider
    jsr  ROM_PRTBYTE
    OS_PRINT msg_version
    lda  version
    jsr  ROM_PRTBYTE
    OS_PRINT msg_bank
    ldx  provider
    lda  #0                     ; logical bank 0
    jsr  OS_MOD_BANK
    bcs  failed
    jsr  ROM_PRTBYTE
    jsr  ROM_PUTNL

    lda  #2
    ldy  #3
    jsr  call_add
    lda  #$10
    ldy  #$20
    jsr  call_add
    jmp  read_testdrv

failed:
    jsr  ROM_PRTBYTE
    OS_PRINTLN msg_failed
    rts

; Prints "xx+yy=ss CALL nn".
call_add:
    sta  left
    sty  right
    jsr  OS_IFACE_CALL
    .byte IFACE_TESTLIB, 1
    bcs  failed
    sta  sum
    stx  count
    lda  left
    jsr  ROM_PRTBYTE
    lda  #'+'
    jsr  ROM_PUTC
    lda  right
    jsr  ROM_PRTBYTE
    lda  #'='
    jsr  ROM_PUTC
    lda  sum
    jsr  ROM_PRTBYTE
    OS_PRINT msg_call
    lda  count
    jsr  ROM_PRTBYTE
    jmp  ROM_PUTNL

read_testdrv:
    lda  #IFACE_TESTDRV
    ldy  #1
    jsr  OS_IFACE_FIND
    bcc  :+
    OS_PRINTLN msg_no_driver
    rts
:
    ldx  #BLK_REQ_SIZE-1
:
    lda  request,x
    sta  REQUEST,x
    dex
    bpl  :-
    lda  #<REQUEST
    ldy  #>REQUEST
    ldx  #BLK_READ
    jsr  OS_IFACE_CALL
    .byte IFACE_TESTDRV, 1
    bcs  failed
    OS_PRINT msg_sector
    ldx  #0
:
    lda  #' '
    jsr  ROM_PUTC
    lda  BUFFER,x
    phx
    jsr  ROM_PRTBYTE
    plx
    inx
    cpx  #4
    bne  :-
    jmp  ROM_PUTNL

request:
    .byte 0, 0                  ; unit 0
    .dword 3                    ; sector
    .byte 1
    .word BUFFER
    .byte 0

version:  .res 1
provider: .res 1
left:     .res 1
right:    .res 1
sum:      .res 1
count:    .res 1

.segment "RODATA"
msg_library:   .byte "TESTLIB MODULE ", 0
msg_version:   .byte " VERSION ", 0
msg_bank:      .byte " BANK ", 0
msg_call:      .byte " CALL ", 0
msg_sector:    .byte "TESTDRV SECTOR 03:", 0
msg_no_driver: .byte "TESTDRV NOT LOADED", 0
msg_failed:    .byte " = MODCLIENT ERROR", 0
