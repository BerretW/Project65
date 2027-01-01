; W25Q64 NOR transport, dedicated VIA /CS0. Shared by FLASHFS.
; IOPTR points at a 256-byte in-bank page. addr is little-endian 24-bit,
; page/erase calls require alignment. All calls preserve PORTA, T1 and IRQs.
.ifndef P65_FLASH_ROM
P65_FLASH_ROM = 0
.endif
.if P65_FLASH_ROM
.segment "CODE"
.endif
SPI_PORT = VIA_BASE
SPI_DDR = VIA_BASE+2
SPI_ACR = VIA_BASE+$0B
IDLE = $7C
SELECTED = $78

nor_init:
    lda SPI_ACR
    bmi @bad
    and #$FD
    sta SPI_ACR
    lda #IDLE
    sta SPI_PORT
    sta shadow
    lda #$7F
    sta SPI_DDR
    lda #$AB
    jsr command
    ldx #2
@again:
    phx
    jsr select
    lda #$9F
    jsr transfer
    lda #0
    jsr transfer
    cmp #$EF
    bne @pop
    lda #0
    jsr transfer
    cmp #$40
    bne @pop
    lda #0
    jsr transfer
    cmp #$17
    bne @pop
    jsr deselect
    plx
    dex
    bne @again
    jmp nor_wait
@pop:
    plx
    jsr deselect
@bad:
    lda #VFS_ERR_MEDIA
    sec
    rts

command:
    pha
    jsr select
    pla
    jsr transfer
    jmp deselect
nor_status:
    jsr select
    lda #5
    jsr transfer
    lda #0
    jsr transfer
    pha
    jsr deselect
    pla
    rts
nor_wait:
    ; bounded > 400 ms even at 8 MHz with the slow SPI transfer.
    stz poll
    lda #32
    sta poll+1
@loop:
    jsr nor_status
    and #1
    beq @ok
    dec poll
    bne @loop
    dec poll+1
    bne @loop
    jmp nor_error
@ok:
    clc
    rts
nor_enable:
    jsr nor_wait
    bcs @end
    jsr nor_status
    and #$1C
    bne @protected
    lda #6
    jsr command
    jsr nor_status
    and #3
    cmp #2
    jne nor_error
    clc
@end:
    rts
@protected:
    lda #VFS_ERR_READ_ONLY
    sec
    rts
nor_error:
    lda #VFS_ERR_IO
    sec
    rts
nor_address:
    lda addr+2
    jsr transfer
    lda addr+1
    jsr transfer
    lda addr
    jmp transfer
nor_read_begin:
    jsr select
    lda #3
    jsr transfer
    jmp nor_address
nor_read_page:
    jsr nor_read_begin
    ldx #0
@loop:
    lda #0
    jsr transfer
    pha
    txa
    tay
    pla
    sta (IOPTR),y
    inx
    bne @loop
    jsr deselect
    clc
    rts
nor_verify_page:
    jsr nor_read_begin
    ldx #0
@loop:
    lda #0
    jsr transfer
    pha
    txa
    tay
    pla
    cmp (IOPTR),y
    bne @bad
    inx
    bne @loop
    jsr deselect
    clc
    rts
@bad:
    jsr deselect
    jmp nor_error
nor_program_page:
    lda addr
    jne nor_error
    jsr nor_enable
    bcs @end
    jsr select
    lda #2
    jsr transfer
    jsr nor_address
    ldx #0
@loop:
    txa
    tay
    lda (IOPTR),y
    jsr transfer
    inx
    bne @loop
    jsr deselect
    jsr nor_wait
    bcs @end
    jsr nor_status
    and #2
    jne nor_error
    jmp nor_verify_page
@end:
    rts
nor_erase:
    lda addr
    jne nor_error
    lda addr+1
    and #$0F
    jne nor_error
    jsr nor_enable
    bcs @end
    jsr select
    lda #$20
    jsr transfer
    jsr nor_address
    jsr deselect
    jsr nor_wait
    bcs @end
    ; verify all 4096 erased bytes, not just status bits
    jsr nor_read_begin
    lda #16
    sta pages
@page:
    ldx #0
@byte:
    lda #0
    jsr transfer
    cmp #$FF
    bne @bad
    inx
    bne @byte
    dec pages
    bne @page
    jsr deselect
    clc
@end:
    rts
@bad:
    jsr deselect
    jmp nor_error

select:
    LDA #SELECTED
    BRA port_write
deselect:
    LDA #IDLE
port_write:
    STA shadow
    STA SPI_PORT
    RTS

; Full duplex, MSB first, CPOL=0/CPHA=0.
; Input A, output A, preserves X. Y and flags clobbered.
; Never read-modify-write ORB: MISO is a live input.
transfer:
    STA tx
    STZ rx
    LDY #8
@bit:
    LDA shadow
    AND #$FC
    ASL tx
    BCC @zero
    ORA #1
@zero:
    STA shadow
    STA SPI_PORT           ; MOSI stable, SCK low
    NOP
    NOP
    ORA #2
    STA SPI_PORT           ; rising edge
    NOP                    ; extra settling for MOSFET translators
    NOP
    NOP
    NOP
    CLC
    BIT SPI_PORT           ; sample MISO via N
    BPL @sampled
    SEC
@sampled:
    ROL rx
    LDA shadow
    STA SPI_PORT           ; falling edge
    NOP
    NOP
    DEY
    BNE @bit
    LDA rx
    RTS


.if P65_FLASH_ROM
.segment "BSS"
.endif
shadow: .res 1
tx: .res 1
rx: .res 1
poll: .res 2
pages: .res 1
addr: .res 3
