; FDCLOAD.P65: the block-device build of the floppy loader is linked for
; internal RAM, so copy it out of the EXRAM window. Requires FDC.P65 (floppy
; block interface $10). Its loads never overwrite resident modules.
.setcpu "65C02"

SRC = $80           ; application zero page
DST = $82
LOADER_ENTRY = $1800

.segment "HEADER"
    .res 64

.segment "CODE"
    jmp  start

    .byte 1, 0, 1       ; $8043 extension table: no exports, one requirement
    .byte $10, 1        ; floppy block device, version 1

start:
    lda  #<image
    sta  SRC
    lda  #>image
    sta  SRC+1
    stz  DST
    lda  #>LOADER_ENTRY
    sta  DST+1
    ldx  #>(image_end - image + $FF)
    ldy  #0
copy:
    lda  (SRC),y
    sta  (DST),y
    iny
    bne  copy
    inc  SRC+1
    inc  DST+1
    dex
    bne  copy
    jmp  LOADER_ENTRY   ; its RTS returns straight to XRUN

image:
    .incbin "p65_fdcload.bin"
image_end:
