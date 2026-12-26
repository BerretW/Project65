; FDC.P65: the floppy loader is linked for internal RAM, so copy it out of the
; EXRAM window. FDC.P65 itself stays resident; its loads never overwrite it.
.setcpu "65C02"

SRC = $80           ; application zero page
DST = $82
LOADER_ENTRY = $1800

.segment "HEADER"
    .res 64

.segment "CODE"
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
    .incbin "p65_fdc_loader.bin"
image_end:
