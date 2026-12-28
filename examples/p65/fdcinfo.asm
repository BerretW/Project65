; Standalone read-only 82077AA diagnostic, drive 0. No filesystem/driver required.
; All values are hexadecimal except the data-rate labels.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

FDC_DOR = $C0E2
FDC_MSR = $C0E4
FDC_FIFO = $C0E5
FDC_CCR = $C0E7
DOR_IDLE = $04                 ; diagnostic is polled, keep IRQ pin masked
DOR_MOTOR = $14

.segment "HEADER"
    .res 64
.segment "CODE"
    jmp start

start:
    lda #IFACE_FDC_CONTROL
    ldy #1
    jsr OS_IFACE_FIND
    bcs @standalone
    ldx #FDC_CTL_DIAG
    jsr OS_IFACE_CALL
    .byte IFACE_FDC_CONTROL,1
    rts
@standalone:
    lda #IFACE_FLOPPY
    ldy #1
    jsr OS_IFACE_FIND
    bcs :+
    OS_PRINTLN busy
    clc
    rts
:
    jmp raw_diag::start
busy: .asciiz "UNLOAD FDC/FAT12 FIRST"
.scope raw_diag
.include "fdcinfo_core.inc65"
.endscope
