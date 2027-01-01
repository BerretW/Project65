; SPI NOR backend on VIA PORTB (PB0 MOSI, PB1 SCK, PB2..PB6 /CS0../CS4,
; PB7 MISO). Included by appartus_flash_core.inc only. IOPTR points at the
; RAM buffer, addr is a little-endian 24-bit address. Errors do not return:
; they jump to fail, which deselects the chip and unwinds to fs_call.
; 3-byte address parts up to 16 MiB are accepted, P65F1 uses the first 8 MiB.
; PORTA, T1 and interrupts are never touched.
.segment "CODE"
SPI_PORT = VIA_BASE
SPI_DDR = VIA_BASE+2
SPI_ACR = VIA_BASE+$0B
IDLE = $7C

; Select the device given by the request unit (0..4 = /CS0../CS4), identify it
; and derive the number of 4 KiB sectors from the JEDEC capacity byte.
nor_init:
    lda #$04
    ldx fs_rq+VFS_REQ_UNIT
    beq @selected
@shift:
    asl
    dex
    bne @shift
@selected:
    eor #IDLE
    sta selected
    lda SPI_ACR
    bmi @bad                    ; T1 drives PB7, MISO is unusable
    and #$FD                    ; PORTB must not be latched
    sta SPI_ACR
    jsr deselect
    lda #$7F
    sta SPI_DDR
    lda #$AB                    ; release from deep power-down
    jsr select_command
    jsr deselect
    jsr read_id
    ldx #2
@save:
    lda id,x
    sta jedec,x
    dex
    bpl @save
    jsr read_id                 ; a floating MISO rarely repeats itself
    ldx #2
@compare:
    lda id,x
    cmp jedec,x
    bne @bad
    dex
    bpl @compare
    lda id
    ldx #3
@vendor:
    cmp vendors,x
    beq @known
    dex
    bpl @vendor
@bad:
    jmp e_media
@known:
    lda id+2                    ; $11 = 128 KiB .. $18 = 16 MiB
    sec
    sbc #$11
    cmp #8
    bcs @bad
    tax
    lda #32
    sta limit
    stz limit+1
    inx
@size:
    dex
    beq @clamp
    asl limit
    rol limit+1
    bra @size
@clamp:
    lda limit+1
    cmp #8
    bcc nor_wait
    lda #8
    sta limit+1
    stz limit
; Bounded busy wait: more than 400 ms even at 8 MHz.
nor_wait:
    stz poll
    lda #32
    sta poll+1
@loop:
    jsr nor_status
    and #1
    beq @ready
    dec poll
    bne @loop
    dec poll+1
    bne @loop
    jmp e_io
@ready:
    rts
vendors: .byte $EF, $C8, $C2, $20   ; Winbond, GigaDevice, Macronix, XMC

read_id:
    lda #$9F
    jsr select_command
    ldx #0
@byte:
    jsr transfer
    sta id,x
    inx
    cpx #3
    bne @byte
    jmp deselect

nor_status:
    lda #5
    jsr select_command
    jsr transfer
    tax
    jsr deselect
    txa
    rts

nor_enable:
    jsr nor_wait
    jsr nor_status
    and #$1C                    ; block protection bits
    beq :+
    jmp e_readonly
:
    lda #6
    jsr select_command
    jsr deselect
    jsr nor_status
    and #3
    cmp #2
    beq :+
    jmp e_io
:
    rts

; A = command; leaves the chip selected.
select_command:
    pha
    lda selected
    jsr port_write
    pla
    jmp transfer

nor_command:
    jsr select_command
    lda addr+2
    jsr transfer
    lda addr+1
    jsr transfer
    lda addr
    jmp transfer

; A = length (0 = 256) to (IOPTR).
nor_read:
    sta length_left
    lda #3
    jsr nor_command
    ldx #0
@byte:
    jsr transfer
    pha
    txa
    tay
    pla
    sta (IOPTR),y
    inx
    cpx length_left
    bne @byte
    jmp deselect

; Program one page from (IOPTR) and read it back.
nor_program:
    jsr nor_enable
    lda #2
    jsr nor_command
    ldx #0
@byte:
    txa
    tay
    lda (IOPTR),y
    jsr transfer
    inx
    bne @byte
    jsr deselect
    stz blank
    lda #1
    bra nor_check

; Erase one 4 KiB sector and verify all of it reads back erased.
nor_erase:
    jsr nor_enable
    lda #$20
    jsr nor_command
    jsr deselect
    lda #$80
    sta blank
    lda #16
; A = pages to compare with (IOPTR), or with $FF when blank is set.
nor_check:
    sta pages
    jsr nor_wait
    lda #3
    jsr nor_command
    ldx #0
@byte:
    jsr transfer
    bit blank
    bmi @erased
    pha
    txa
    tay
    pla
    cmp (IOPTR),y
    bne check_bad
    beq @next
@erased:
    cmp #$FF
    bne check_bad
@next:
    inx
    bne @byte
    dec pages
    bne @byte
deselect:
    lda #IDLE
port_write:
    sta shadow
    sta SPI_PORT
    rts
check_bad:
    jmp e_io

; Full duplex, MSB first, CPOL=0/CPHA=0.
; Input A, output A, preserves X. Y and flags clobbered.
; Never read-modify-write ORB: MISO is a live input.
transfer:
    sta tx
    stz rx
    ldy #8
@bit:
    lda shadow
    and #$FC
    asl tx
    bcc @zero
    ora #1
@zero:
    sta shadow
    sta SPI_PORT                ; MOSI stable, SCK low
    nop
    nop
    ora #2
    sta SPI_PORT                ; rising edge
    nop                         ; extra settling for MOSFET translators
    nop
    nop
    nop
    clc
    bit SPI_PORT                ; sample MISO via N
    bpl @sampled
    sec
@sampled:
    rol rx
    lda shadow
    sta SPI_PORT                ; falling edge
    nop
    nop
    dey
    bne @bit
    lda rx
    rts

.segment FS_BSS
shadow: .res 1
selected: .res 1
tx: .res 1
rx: .res 1
poll: .res 2
pages: .res 1
blank: .res 1
length_left: .res 1
addr: .res 3
id: .res 3
jedec: .res 3
limit: .res 2
.segment "CODE"
