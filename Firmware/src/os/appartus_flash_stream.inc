; Compact native ROM metadata implementation: one record and one page,
; no 2KiB directory cache. The active slot is never erased during a commit.
; Shared CRC and NOR transport live in appartus_flash_media / spi_nor.
; X = record index, preserved. PTR returns a 32-byte fixed RAM record.
native_entry_ptr:
    phx
    txa
    .repeat 5
      asl
    .endrepeat
    sta addr
    txa
    lsr
    lsr
    lsr
    inc A
    sta addr+1
    lda slot
    .repeat 4
      asl
    .endrepeat
    ora addr+1
    sta addr+1
    stz addr+2
    jsr nor_read_begin
    ldx #0
@read:
    lda #0
    jsr transfer
    sta native_entry,x
    inx
    cpx #ENTRY_SIZE
    bne @read
    jsr deselect
    lda #<native_entry
    sta PTR
    lda #>native_entry
    sta PTR+1
    plx
    rts

; A=directory sector, page number from native_page. Page aligned.
native_address:
    asl
    asl
    asl
    asl
    ora native_page
    sta addr+1
    stz addr
    stz addr+2
    rts
native_crc_start:
    lda #$FF
    sta crc
    sta crc+1
    lda generation
    jsr crc_byte
    lda generation+1
    jmp crc_byte
native_crc_page:
    ldy #0
@byte:
    lda page,y
    jsr crc_byte
    iny
    bne @byte
    rts

load_slot:
    sta slot
    stz native_page
    jsr native_address
    jsr page_ptr
    jsr nor_read_page
    ldx #4
@magic:
    lda page,x
    cmp magic,x
    jne corrupt
    dex
    bpl @magic
    lda page+5
    sta generation
    lda page+6
    sta generation+1
    lda page+7
    sta saved_crc
    lda page+8
    sta saved_crc+1
    jsr native_crc_start
    inc native_page
@read:
    lda slot
    jsr native_address
    jsr page_ptr
    jsr nor_read_page
    jsr native_crc_page
    inc native_page
    lda native_page
    cmp #9
    bne @read
    lda crc
    cmp saved_crc
    jne corrupt
    lda crc+1
    cmp saved_crc+1
    jne corrupt
    clc
    rts

; Copy untouched directory pages from the selected slot. Update just the
; changed entry in its 256-byte page. For format create all-zero pages.
; Program verified header LAST. A failure leaves old metadata selected.
commit:
    lda slot
    eor #1
    sta native_target
    inc generation
    bne :+
    inc generation+1
:
    stz native_page
    lda native_target
    jsr native_address
    jsr nor_erase
    jcs error
    jsr native_crc_start
    inc native_page
@copy:
    lda native_format
    beq @old
    ldx #0
    lda #0
@zero:
    sta page,x
    inx
    bne @zero
    bra @publish
@old:
    lda slot
    jsr native_address
    jsr page_ptr
    jsr nor_read_page
    lda index
    lsr
    lsr
    lsr
    inc A
    cmp native_page
    bne @publish
    lda index
    and #7
    .repeat 5
      asl
    .endrepeat
    tax
    ldy #0
@entry:
    lda native_entry,y
    sta page,x
    inx
    iny
    cpy #ENTRY_SIZE
    bne @entry
@publish:
    jsr native_crc_page
    lda native_target
    jsr native_address
    jsr page_ptr
    jsr nor_program_page
    jcs error
    inc native_page
    lda native_page
    cmp #9
    bne @copy
    jsr clear_page
    ldx #4
@header:
    lda magic,x
    sta page,x
    dex
    bpl @header
    lda generation
    sta page+5
    lda generation+1
    sta page+6
    lda crc
    sta page+7
    lda crc+1
    sta page+8
    stz native_page
    lda native_target
    jsr native_address
    jsr page_ptr
    jsr nor_program_page
    jcs error
    lda native_target
    sta slot
    stz native_format
    clc
    rts
