; P65F1 on-media layout: sectors 0 and 1 redundant directories.
; Header (page 0): "P65F", version 1, generation LE16, CRC16/CCITT LE16.
; Pages 1..8 = 64 fixed-size records; empty record all zero.
; Record: name[17] (NUL), reserved byte, start sector LE16, size LE24,
; reserved bytes. File data is contiguous from start sector * 4096.
; All writes are COW, header published last after page verification.

 .if P65_FLASH_ROM
.segment "CODE"
.endif
mount_fs:
.if P65_FLASH_ROM
    jsr nor_init
    jcs error
    stz native_format
.endif
    stz valid_a
    lda #0
    jsr load_slot
    jcs @b
    inc valid_a
    lda generation
    sta gen_a
    lda generation+1
    sta gen_a+1
@b:
    lda #1
    jsr load_slot
    jcs @only_a
    lda valid_a
    jeq @valid
    sec
    lda generation
    sbc gen_a
    lda generation+1
    sbc gen_a+1
    jpl @valid
@only_a:
    lda valid_a
    jeq corrupt
    lda #0
    jsr load_slot
    jcs error
@valid:
    jmp build_map

.if P65_FLASH_ROM
.include "os/appartus_flash_stream.inc"
.else
; A=directory sector, returns validated directory and its generation.
load_slot:
    sta slot
    jsr dir_address
    jsr page_ptr
    jsr nor_read_page
    ldx #4
@magic:
    lda page,x
    cmp magic,x
    jne corrupt
    dex
    jpl @magic
    lda page+5
    sta generation
    lda page+6
    sta generation+1
    lda page+7
    sta saved_crc
    lda page+8
    sta saved_crc+1
    jsr dir_first_page
@read:
    jsr nor_read_page
    inc IOPTR+1
    inc addr+1
    dec dir_pages
    jne @read
    jsr dir_crc
    lda crc
    cmp saved_crc
    jne corrupt
    lda crc+1
    cmp saved_crc+1
    jne corrupt
    clc
    rts

commit:
    lda slot
    eor #1
    sta slot
    inc generation
    bne :+
    inc generation+1
:
    jsr dir_address
    jsr nor_erase
    jcs error
    jsr dir_first_page
@program:
    jsr nor_program_page
    jcs error
    inc IOPTR+1
    inc addr+1
    dec dir_pages
    jne @program
    jsr dir_crc
    jsr clear_page
    ldx #4
@magic:
    lda magic,x
    sta page,x
    dex
    jpl @magic
    lda generation
    sta page+5
    lda generation+1
    sta page+6
    lda crc
    sta page+7
    lda crc+1
    sta page+8
    jsr dir_address
    jsr page_ptr
    jmp nor_program_page

dir_address:
    stz addr
    stz addr+2
    lda slot
    asl
    asl
    asl
    asl
    sta addr+1
    rts
dir_first_page:
    jsr dir_address
    inc addr+1
    lda #<directory
    sta IOPTR
    lda #>directory
    sta IOPTR+1
    lda #8
    sta dir_pages
    rts
; CRC16-CCITT, polynomial $1021, initial $FFFF, no final XOR.
; Feed generation LE16 first, then all directory bytes.
dir_crc:
    lda #$FF
    sta crc
    sta crc+1
    lda generation
    jsr crc_byte
    lda generation+1
    jsr crc_byte
    lda #<directory
    sta PTR
    lda #>directory
    sta PTR+1
    lda #8
    sta dir_pages
    ldy #0
@byte:
    lda (PTR),y
    jsr crc_byte
    iny
    jne @byte
    inc PTR+1
    dec dir_pages
    jne @byte
    rts
.endif
crc_byte:
    eor crc+1
    sta crc+1
    ldx #8
@bit:
    asl crc
    rol crc+1
    bcc :+
    lda crc
    eor #$21
    sta crc
    lda crc+1
    eor #$10
    sta crc+1
:
    dex
    jne @bit
    rts

; One byte per physical sector in this resident bank. Rebuilt from directory
; and validated for overlaps / bounds before allowing any mutation.
build_map:
.if P65_FLASH_ROM
    ldx #0
    lda #0
@clear_bits:
    sta used,x
    inx
    bne @clear_bits
    lda #3
    sta used
.else
    lda #<used
    sta PTR
    lda #>used
    sta PTR+1
    ldx #8
    ldy #0
    lda #0
@clear:
    sta (PTR),y
    iny
    jne @clear
    inc PTR+1
    dex
    jne @clear
    lda #1
    sta used
    sta used+1
.endif
    stz scan_index
@entry:
    ldx scan_index
    jsr entry_ptr
    lda (PTR)
    jeq @next
    ldy #16
    lda (PTR),y
    jne corrupt
    ldy #E_START
    lda (PTR),y
    sta scan_sector
    iny
    lda (PTR),y
    sta scan_sector+1
    cmp #8
    jcs corrupt
    bne :+
    lda scan_sector
    cmp #2
    jcc corrupt
:
    ldy #E_SIZE
    lda (PTR),y
    sta extent_size
    iny
    lda (PTR),y
    sta extent_size+1
    iny
    lda (PTR),y
    sta extent_size+2
    cmp #$80
    jcs corrupt
    ; ceil(length/4096) as 16-bit sector count
    lda extent_size+2
    sta blocks
    stz blocks+1
    .repeat 4
        asl blocks
        rol blocks+1
    .endrepeat
    lda extent_size+1
    lsr
    lsr
    lsr
    lsr
    ora blocks
    sta blocks
    lda extent_size+1
    and #$0F
    ora extent_size
    jeq @mark
    inc blocks
    jne @mark
    inc blocks+1
@mark:
    lda blocks
    ora blocks+1
    jeq @next
    lda scan_sector+1
    cmp #8
    jcs corrupt
    jsr map_test
    jne corrupt
    jsr map_mark
    jsr next_sector
    lda blocks
    bne :+
    dec blocks+1
:
    dec blocks
    jmp @mark
@next:
    inc scan_index
    lda scan_index
    cmp #ENTRIES
    jne @entry
    clc
    rts
.if P65_FLASH_ROM
; Sector number / 8 gives byte index, sector number mod 8 gives mask.
map_test:
    lda scan_sector
    and #7
    tay
    lda scan_sector+1
    lsr
    lda scan_sector
    ror
    lsr
    lsr
    ; high sector bits 1..2 become high byte-index bits 6..7
    tax
    lda scan_sector+1
    and #6
    .repeat 5
      asl
    .endrepeat
    sta native_mask_hi
    txa
    ora native_mask_hi
    tax
    lda native_masks,y
    and used,x
    rts
map_mark:
    lda native_masks,y
    ora used,x
    sta used,x
    rts
native_masks: .byte 1,2,4,8,16,32,64,128
.else
map_test:
    jsr map_ptr
    lda (PTR)
    rts
map_mark:
    lda #1
    sta (PTR)
    rts
map_ptr:
    clc
    lda #<used
    adc scan_sector
    sta PTR
    lda #>used
    adc scan_sector+1
    sta PTR+1
    rts
.endif
next_sector:
    inc scan_sector
    bne :+
    inc scan_sector+1
:
    rts

; Choose largest contiguous free run, no committed file is overwritten.
; No physical sectors are erased until actually written.
alloc_run:
    lda #2
    sta scan_sector
    stz scan_sector+1
    stz run_len
    stz run_len+1
    stz best_len
    stz best_len+1
@loop:
    jsr map_test
    jeq @free
    stz run_len
    stz run_len+1
    jmp @next
@free:
    lda run_len
    ora run_len+1
    jne @extend
    lda scan_sector
    sta run_start
    lda scan_sector+1
    sta run_start+1
@extend:
    inc run_len
    bne :+
    inc run_len+1
:
    lda run_len+1
    cmp best_len+1
    jcc @next
    jne @best
    lda run_len
    cmp best_len
    jcc @next
@best:
    lda run_len
    sta best_len
    lda run_len+1
    sta best_len+1
    lda run_start
    sta extent
    lda run_start+1
    sta extent+1
@next:
    jsr next_sector
    lda scan_sector+1
    cmp #8
    jne @loop
    lda best_len
    ora best_len+1
    jeq full
    ; byte capacity = sector count << 12
    stz length
    lda best_len
    asl
    asl
    asl
    asl
    sta length+1
    lda best_len
    lsr
    lsr
    lsr
    lsr
    sta length+2
    lda best_len+1
    asl
    asl
    asl
    asl
    ora length+2
    sta length+2
    clc
    rts
set_base:
    stz addr
    lda extent
    asl
    asl
    asl
    asl
    sta addr+1
    lda extent
    lsr
    lsr
    lsr
    lsr
    sta addr+2
    lda extent+1
    asl
    asl
    asl
    asl
    ora addr+2
    sta addr+2
    rts

magic:.byte "P65F",1
.if P65_FLASH_ROM
.segment "BSS"
.endif
slot:.res 1
generation:.res 2
gen_a:.res 2
valid_a:.res 1
saved_crc:.res 2
crc:.res 2
dir_pages:.res 1
scan_index:.res 1
scan_sector:.res 2
extent_size:.res 3
blocks:.res 2
run_len:.res 2
run_start:.res 2
best_len:.res 2
.if P65_FLASH_ROM
native_page: .res 1
native_target: .res 1
native_format: .res 1
native_mask_hi: .res 1
native_entry: .res ENTRY_SIZE
used: .res 256
.else
directory: .res ENTRIES*ENTRY_SIZE
used: .res 2048
.endif
