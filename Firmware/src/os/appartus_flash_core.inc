; P65F1 filesystem on SPI NOR. One implementation for the native kernel
; (P65_FLASH_ROM=1) and for the resident FLASHFS.P65 driver.
;
; On media: sectors 0 and 1 hold two copies of the directory, data starts at
; sector 2 and every file is one contiguous run of 4 KiB sectors.
;   page 0:    "P65F", version 1, generation LE16, CRC16-CCITT LE16
;   pages 1-8: 64 records of 32 bytes; an empty record is all zero
;   record:    name[17] (NUL padded), reserved, start sector LE16, size LE24
; The CRC ($1021, init $FFFF) covers the generation and all records. Updates
; are copy-on-write into the other slot and the header is programmed last.
;
; Callers fill fs_rq (a VFS request; VFS_REQ_UNIT selects /CSn) and call
; fs_call with X = operation: C=0/A=0, or C=1/A=VFS_ERR_*.
.ifndef P65_FLASH_ROM
P65_FLASH_ROM = 0
.endif
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
; The resident driver runs from one writable RAM bank and has no BSS.
.if P65_FLASH_ROM
.define FS_BSS "BSS"
.else
.define FS_BSS "CODE"
.endif
PTR = OS_ZP_OSPTR
IOPTR = OS_ZP_RDSRC
IFACE = $62
CONTROL = $63
ENTRIES = 64
E_START = 18
E_SIZE = 20
OP_FORMAT = 13
OP_PROBE = 14
OP_TAIL = 15                    ; resident driver only

.if P65_FLASH_ROM
.export _flash_dispatch = fs_call, _flash_probe, _flash_reset, fs_rq
.segment "CODE"
_flash_probe:
    ldx #OP_PROBE
    bra fs_call
_flash_reset:
    stz active
    rts
.else
.segment "HEADER"
.res 64,0
.segment "CODE"
    jmp no_entry
    jmp init
    jmp shutdown
    .byte 1,2,0,IFACE,1,0
    .addr dispatch
    .byte CONTROL,1,0
    .addr control
no_entry:
    lda #VFS_ERR_UNSUPPORTED
    sec
    rts
init:
    cld
    stz active
    stz fs_rq+VFS_REQ_UNIT
    ldx #OP_PROBE
    jsr fs_call
    bcs @done
    lda #<mount_name
    ldy #>mount_name
    ldx #VFS_OP_REGISTER
    jmp OS_VFS
@done:
    rts
shutdown:
    lda active
    bne control_busy
    clc
    rts
mount_name: .byte IFACE,0,"FLASH",0,0,0

; Provider entry: A/Y = request in provider scratch, X = operation.
dispatch:
    sta PTR
    sty PTR+1
    ldy #VFS_REQ_SIZE-1
@copy:
    lda (PTR),y
    sta fs_rq,y
    dey
    bpl @copy
    stz fs_rq+VFS_REQ_UNIT
    lda PTR
    sta client
    lda PTR+1
    sta client+1
    jsr fs_call
    php
    pha
    lda client
    sta PTR
    lda client+1
    sta PTR+1
    lda fs_rq
    sta (PTR)
    ldy #VFS_REQ_DONE
    lda fs_rq+VFS_REQ_DONE
    sta (PTR),y
    iny
    lda fs_rq+VFS_REQ_DONE+1
    sta (PTR),y
    pla
    plp
    rts

; X=0 quick format, X=1 last sector test; A=$A5 Y=$5A required.
; The P65 utilities ask the user before issuing these calls.
control:
    cld
    cpx #2
    bcs no_entry
    cmp #$A5
    bne control_invalid
    cpy #$5A
    bne control_invalid
    lda active
    bne control_busy
    stz fs_rq+VFS_REQ_UNIT
    txa
    beq :+
    ldx #OP_TAIL
    bra fs_call
:
    ldx #OP_FORMAT
    bra fs_call
control_invalid:
    lda #VFS_ERR_INVALID
    sec
    rts
control_busy:
    lda #VFS_ERR_BUSY
    sec
    rts
.endif

; ---------------------------------------------------------------- dispatcher
fs_call:
    cld
    stx operation
    tsx
    stx fs_sp                   ; fail returns from here
    lda operation
.if P65_FLASH_ROM
    cmp #OP_TAIL
.else
    cmp #OP_TAIL+1
.endif
    bcs e_unsupported
    asl
    tax
    jmp (operations,x)
operations:
    .addr op_open, op_close, op_read, op_write, op_seek, op_opendir
    .addr op_readdir, op_stat, op_mutate, op_mutate, e_unsupported
    .addr e_unsupported, op_abort, op_format, op_probe
.if !P65_FLASH_ROM
    .addr op_tail
.endif

; Each "lda #code" is skipped by the preceding BIT absolute opcode.
e_invalid:     lda #VFS_ERR_INVALID
    .byte $2C
e_media:       lda #VFS_ERR_MEDIA
    .byte $2C
e_busy:        lda #VFS_ERR_BUSY
    .byte $2C
e_notfound:    lda #VFS_ERR_NOT_FOUND
    .byte $2C
e_exists:      lda #VFS_ERR_EXISTS
    .byte $2C
e_readonly:    lda #VFS_ERR_READ_ONLY
    .byte $2C
e_full:        lda #VFS_ERR_FULL
    .byte $2C
e_io:          lda #VFS_ERR_IO
    .byte $2C
e_unsupported: lda #VFS_ERR_UNSUPPORTED
    .byte $2C
e_badf:        lda #VFS_ERR_BADF
    .byte $2C
e_corrupt:     lda #VFS_ERR_CORRUPT
; A = error. A failed write or close stays failed until aborted.
fail:
    ldx operation
    cpx #VFS_OP_WRITE
    beq @latch
    cpx #VFS_OP_CLOSE
    bne @out
@latch:
    sta failed
@out:
    pha
    jsr deselect
    pla
    ldx fs_sp
    txs
    sec
    rts

op_probe:
    lda active                  ; never switch devices under an open handle
    bne ok
    jsr nor_init
ok:
    lda #0
    clc
    rts

; Handle operations require an open handle and descriptor 1.
need_type:                      ; X = required state of the handle
    jsr need_handle
    cpx active
    bne e_badf
    rts
need_handle:                    ; returns the state in A
    lda fs_rq+VFS_REQ_FD
    cmp #1
    bne e_badf
    lda active
    beq e_badf
    rts

; Path operations require no open handle and a mounted volume.
; Returns with PTR = request path.
prepare:
    lda active
    bne e_busy
    jsr mount_fs
path_ptr:
    lda fs_rq+VFS_REQ_PATH
    sta PTR
    lda fs_rq+VFS_REQ_PATH+1
    sta PTR+1
    rts
; Z=1 if PTR is the root "/", C undefined.
is_root:
    lda (PTR)
    cmp #'/'
    bne e_invalid
    ldy #1
    lda (PTR),y
    rts

; PTR = "/NAME.EXT" (12.3, A-Z 0-9 _ -) into zero padded filename.
; Leaves Y = offset of the terminating NUL.
parse_name:
    lda PTR+1
    sec
    sbc #2
    cmp #$7D
    bcs @bad
    ldx #16
@clear:
    stz filename,x
    dex
    bpl @clear
    lda (PTR)
    cmp #'/'
    jne e_invalid
    inx                         ; X = 0
    stz dotted
    ldy #1
    lda #12
    sta room
@next:
    lda (PTR),y
    beq @end
    cmp #'.'
    beq @dot
    cmp #'_'
    beq @char
    cmp #'-'
    beq @char
    cmp #'a'
    bcc :+
    cmp #'z'+1
    bcs @bad
    and #$DF
:
    cmp #'0'
    bcc @bad
    cmp #'9'+1
    bcc @char
    cmp #'A'
    bcc @bad
    cmp #'Z'+1
    bcs @bad
@char:
    dec room
    bmi @bad
@store:
    sta filename,x
    inx
    iny
    bra @next
@dot:
    cpx #0
    beq @bad
    lda dotted
    bne @bad
    inc dotted
    lda #3
    sta room
    lda #'.'
    bra @store
@end:
    cpx #0
    beq @bad
    lda filename-1,x
    cmp #'.'
    beq @bad
    rts
@bad:
    jmp e_invalid

; -------------------------------------------------------------------- media
dir_addr:                       ; A = directory page 0..8 of slot
    sta addr+1
    lda slot
    asl
    asl
    asl
    asl
    ora addr+1
    sta addr+1
    stz addr
    stz addr+2
    rts

page_io:
    lda #<page
    sta IOPTR
    lda #>page
    sta IOPTR+1
    rts
read_dir_page:
    jsr dir_addr
    jsr page_io
    lda #0
    jmp nor_read

entry_page:                     ; directory page 1..8 holding record index
    lda index
    lsr
    lsr
    lsr
    inc a
    rts
entry_offset:
    lda index
    asl
    asl
    asl
    asl
    asl
    rts

load_entry:                     ; record index into entry[32]
    jsr entry_page
    jsr dir_addr
    jsr entry_offset
    sta addr
    lda #<entry
    sta IOPTR
    lda #>entry
    sta IOPTR+1
    lda #32
    jmp nor_read

crc_start:
    lda #$FF
    sta crc
    sta crc+1
    lda generation
    jsr crc_byte
    lda generation+1
    bra crc_byte
crc_page:
    ldy #0
@byte:
    lda page,y
    jsr crc_byte
    iny
    bne @byte
    rts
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
    bne @bit
    rts

; A = slot. C=0 and generation set if the slot is valid.
check_slot:
    sta slot
    lda #0
    jsr read_dir_page
    ldx #4
@magic:
    lda page,x
    cmp magic,x
    bne @bad
    dex
    bpl @magic
    ldx #3
@header:
    lda page+5,x
    sta generation,x            ; generation, then saved_crc
    dex
    bpl @header
    jsr crc_start
    lda #1
    sta page_number
@read:
    lda page_number
    jsr read_dir_page
    jsr crc_page
    inc page_number
    lda page_number
    cmp #9
    bne @read
    lda crc
    cmp saved_crc
    bne @bad
    lda crc+1
    cmp saved_crc+1
    bne @bad
    clc
    rts
@bad:
    sec
    rts
magic: .byte "P65F",1
no_directory:
    jmp e_corrupt

; Pick the newest valid directory and rebuild the sector bitmap.
mount_fs:
    jsr nor_init
    stz formatting
    stz valid
    lda #0
    jsr check_slot
    bcs @second
    inc valid
    lda generation
    sta first_generation
    lda generation+1
    sta first_generation+1
@second:
    lda #1
    jsr check_slot
    bcs @use_first
    lda valid
    beq build_map
    sec
    lda generation
    sbc first_generation
    lda generation+1
    sbc first_generation+1
    bpl build_map
@use_first:
    lda valid
    beq no_directory
    stz slot
    lda first_generation
    sta generation
    lda first_generation+1
    sta generation+1

; One bit per sector, validating bounds and overlaps of every record.
build_map:
    ldx #0
@clear:
    stz used,x
    inx
    bne @clear
    lda #3
    sta used
    stz index
@entry:
    jsr load_entry
    lda entry
    beq @next
    lda entry+16
    bne @corrupt
    lda entry+E_START
    sta scan
    lda entry+E_START+1
    sta scan+1
    cmp #0
    bne :+
    lda scan
    cmp #2
    bcc @corrupt
:
    jsr in_volume
    bcs @corrupt
    lda entry+E_SIZE+2
    bmi @corrupt
    lda entry+E_SIZE            ; sectors = (size + $FFF) >> 12
    cmp #1
    lda entry+E_SIZE+1
    adc #$0F
    sta work
    lda entry+E_SIZE+2
    adc #0
    sta work+1
    ldx #4
@shift:
    lsr work+1
    ror work
    dex
    bne @shift
@mark:
    lda work
    ora work+1
    beq @next
    jsr in_volume
    bcs @corrupt
    jsr map_bit
    bit used,x
    beq @free
@corrupt:
    jmp e_corrupt
@free:
    ora used,x
    sta used,x
    jsr next_sector
    lda work
    bne :+
    dec work+1
:
    dec work
    bra @mark
@next:
    inc index
    lda index
    cmp #ENTRIES
    jne @entry
    rts

in_volume:                      ; C=1 if scan >= number of sectors
    lda scan
    cmp limit
    lda scan+1
    sbc limit+1
    rts
map_bit:                        ; X = bitmap byte, A = mask for sector scan
    lda scan+1
    sta map_high
    lda scan
    ldx #3
@shift:
    lsr map_high
    ror
    dex
    bne @shift
    pha
    lda scan
    and #7
    tax
    lda bits,x
    plx
    rts
bits: .byte 1,2,4,8,16,32,64,128
next_sector:
    inc scan
    bne :+
    inc scan+1
:
    rts

; Publish entry[] as record index (or an empty directory when formatting).
commit:
    inc generation
    bne :+
    inc generation+1
:
    lda slot
    eor #1
    sta slot
    lda #0
    jsr dir_addr
    jsr nor_erase
    jsr crc_start
    lda #1
    sta page_number
@page:
    lda formatting
    beq @copy
    lda #0
    jsr fill_page
    bra @write
@copy:
    lda slot
    eor #1
    sta slot
    lda page_number
    jsr read_dir_page
    lda slot
    eor #1
    sta slot
    jsr entry_page
    cmp page_number
    bne @write
    jsr entry_offset
    tay
    ldx #0
@patch:
    lda entry,x
    sta page,y
    iny
    inx
    cpx #32
    bne @patch
@write:
    lda page_number
    jsr dir_addr
    jsr page_io
    jsr nor_program
    jsr crc_page
    inc page_number
    lda page_number
    cmp #9
    bne @page
    jsr clear_page
    ldx #4
@magic:
    lda magic,x
    sta page,x
    dex
    bpl @magic
    ldx #1
@header:
    lda generation,x
    sta page+5,x
    lda crc,x
    sta page+7,x
    dex
    bpl @header
    lda #0
    jsr dir_addr
    jsr page_io
    jmp nor_program

clear_page:
    lda #$FF
fill_page:
    ldx #0
@loop:
    sta page,x
    inx
    bne @loop
    rts

op_format:
    lda active
    beq :+
    jmp e_busy
:
    jsr nor_init
    lda #1
    sta slot
    jsr dir_addr_zero
    jsr nor_erase
    stz generation
    stz generation+1
    lda #1
    sta formatting
    jsr commit
    stz formatting
    jmp ok
dir_addr_zero:
    lda #0
    jmp dir_addr

; Largest contiguous free run; committed data is never overwritten and
; sectors are erased only when they are written.
alloc_run:
    stz run
    stz run+1
    stz best
    stz best+1
    lda #2
    sta scan
    stz scan+1
@loop:
    jsr map_bit
    and used,x
    beq @free
    stz run
    stz run+1
    bra @next
@free:
    lda run
    ora run+1
    bne @extend
    lda scan
    sta run_start
    lda scan+1
    sta run_start+1
@extend:
    inc run
    bne :+
    inc run+1
:
    lda best
    cmp run
    lda best+1
    sbc run+1
    bcs @next
    ldx #1
@keep:
    lda run,x
    sta best,x
    lda run_start,x
    sta extent,x
    dex
    bpl @keep
@next:
    jsr next_sector
    jsr in_volume
    bcc @loop
    lda best
    ora best+1
    bne :+
    jmp e_full
:
    lda best
    sta work
    lda best+1
    sta work+1
    jsr work_times16
    stz length                  ; capacity in bytes = sectors << 12
    lda work
    sta length+1
    lda work+1
    sta length+2
    rts
work_times16:
    ldx #4
@shift:
    asl work
    rol work+1
    dex
    bne @shift
    rts

file_addr:                      ; extent * 4096 + position, page aligned
    lda extent
    sta work
    lda extent+1
    sta work+1
    jsr work_times16
    stz addr
    clc
    lda work
    adc position+1
    sta addr+1
    lda work+1
    adc position+2
    sta addr+2
    rts

; ------------------------------------------------------------------ records
; C=0: entry[]/index = record named filename. C=1: free = vacant index or $FF.
lookup:
    lda #$FF
    sta free
    stz index
@loop:
    jsr load_entry
    lda entry
    bne @match
    lda free
    bpl @next
    lda index
    sta free
    bra @next
@match:
    ldy #16
@compare:
    lda entry,y
    cmp filename,y
    bne @next
    dey
    bpl @compare
    clc
    rts
@next:
    inc index
    lda index
    cmp #ENTRIES
    bne @loop
    sec
    rts

op_open:
    jsr prepare
    jsr parse_name
    lda fs_rq+VFS_REQ_FLAGS
    cmp #VFS_OPEN_READ
    beq @find
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    beq @find
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    beq @find
    jmp e_invalid
@find:
    jsr lookup
    bcs @missing
    lda fs_rq+VFS_REQ_FLAGS
    cmp #VFS_OPEN_READ
    beq @reader
    and #VFS_OPEN_TRUNCATE
    bne @writer
    jmp e_exists
@missing:
    lda fs_rq+VFS_REQ_FLAGS
    cmp #VFS_OPEN_READ
    bne :+
    jmp e_notfound
:
    lda free
    bpl :+
    jmp e_full
:
    sta index
@writer:
    jsr alloc_run
    jsr clear_page
    lda #2
    bra @start
@reader:
    lda entry+E_START
    sta extent
    lda entry+E_START+1
    sta extent+1
    ldx #2
@size:
    lda entry+E_SIZE,x
    sta length,x
    dex
    bpl @size
    stz cached
    lda #1
@start:
    stz failed
    stz position
    stz position+1
    stz position+2
opened:
    sta active
    lda #1
    sta fs_rq+VFS_REQ_FD
    jmp ok

; Validate the caller's fixed-RAM buffer and clear DONE.
transfer_args:
    stz fs_rq+VFS_REQ_DONE
    stz fs_rq+VFS_REQ_DONE+1
    lda fs_rq+VFS_REQ_BUFFER+1
    cmp #2
    bcc @bad
    clc
    lda fs_rq+VFS_REQ_BUFFER
    adc fs_rq+VFS_REQ_COUNT
    tax
    lda fs_rq+VFS_REQ_BUFFER+1
    adc fs_rq+VFS_REQ_COUNT+1
    bcs @bad
    cmp #$80
    bcc @ok
    bne @bad
    cpx #0
    bne @bad
@ok:
    rts
@bad:
    jmp e_invalid
has_count:
    lda fs_rq+VFS_REQ_COUNT
    ora fs_rq+VFS_REQ_COUNT+1
    rts
buf_ptr:
    lda fs_rq+VFS_REQ_BUFFER
    sta PTR
    lda fs_rq+VFS_REQ_BUFFER+1
    sta PTR+1
    rts
advance:
    inc position
    bne :+
    inc position+1
    bne :+
    inc position+2
:
    inc fs_rq+VFS_REQ_BUFFER
    bne :+
    inc fs_rq+VFS_REQ_BUFFER+1
:
    inc fs_rq+VFS_REQ_DONE
    bne :+
    inc fs_rq+VFS_REQ_DONE+1
:
    lda fs_rq+VFS_REQ_COUNT
    bne :+
    dec fs_rq+VFS_REQ_COUNT+1
:
    dec fs_rq+VFS_REQ_COUNT
    rts
at_end:                         ; C=1 if position >= length
    lda position
    cmp length
    lda position+1
    sbc length+1
    lda position+2
    sbc length+2
    rts

; One page read cache, invalidated by seek.
op_read:
    ldx #1
    jsr need_type
    jsr transfer_args
@loop:
    jsr has_count
    beq @done
    jsr at_end
    bcs @done
    lda cached
    bne @copy
    jsr file_addr
    jsr page_io
    lda #0
    jsr nor_read
    inc cached
@copy:
    jsr buf_ptr
    ldx position
    lda page,x
    sta (PTR)
    jsr advance
    lda position
    bne @loop
    stz cached
    bra @loop
@done:
    jmp ok

op_seek:
    ldx #1
    jsr need_type
    lda fs_rq+VFS_REQ_FLAGS
    ora fs_rq+VFS_REQ_OFFSET+3
    bne @bad
    lda length
    cmp fs_rq+VFS_REQ_OFFSET
    lda length+1
    sbc fs_rq+VFS_REQ_OFFSET+1
    lda length+2
    sbc fs_rq+VFS_REQ_OFFSET+2
    bcc @bad
    ldx #2
@copy:
    lda fs_rq+VFS_REQ_OFFSET,x
    sta position,x
    dex
    bpl @copy
    stz cached
    jmp ok
@bad:
    jmp e_invalid

op_write:
    ldx #2
    jsr need_type
    jsr transfer_args
    lda failed
    bne write_failed
@loop:
    jsr has_count
    beq @done
    jsr at_end                  ; length is the allocation capacity
    bcc :+
    jmp e_full
:
    jsr buf_ptr
    lda (PTR)
    ldx position
    sta page,x
    cpx #$FF
    bne :+
    jsr flush_page
:
    jsr advance
    bra @loop
@done:
    jmp ok
write_failed:
    jmp fail
flush_page:
    jsr file_addr
    lda addr+1
    and #$0F
    bne :+
    jsr nor_erase
:
    jsr page_io
    jsr nor_program
    jmp clear_page

op_close:
    jsr need_handle
    cmp #2
    bne close_ok
    lda failed
    bne write_failed
    lda position
    beq :+
    jsr flush_page
:
    jsr clear_entry
    ldx #16
@name:
    lda filename,x
    sta entry,x
    dex
    bpl @name
    lda extent
    sta entry+E_START
    lda extent+1
    sta entry+E_START+1
    ldx #2
@size:
    lda position,x
    sta entry+E_SIZE,x
    dex
    bpl @size
    jsr commit
    bra close_ok
op_abort:
    jsr need_handle
close_ok:
    stz active
    jmp ok

; DELETE and RENAME are directory-only copy-on-write updates.
clear_entry:
    ldx #31
@zero:
    stz entry,x
    dex
    bpl @zero
    rts
op_mutate:
    jsr prepare
    lda fs_rq+VFS_REQ_FLAGS
    jne e_invalid
    jsr parse_name
    jsr lookup
    bcc :+
    jmp e_notfound
:
    lda operation
    cmp #VFS_OP_DELETE
    bne @rename
    jsr clear_entry
    bra @publish
@rename:
    lda index
    sta source
    jsr transfer_args
    jsr buf_ptr
    jsr parse_name
    iny                         ; name length including the NUL
    cpy fs_rq+VFS_REQ_COUNT
    bne @bad
    lda fs_rq+VFS_REQ_COUNT+1
    bne @bad
    jsr lookup
    bcs @newname
    lda index
    cmp source
    beq @same
    jmp e_exists
@bad:
    jmp e_invalid
@newname:
    lda source
    sta index
    jsr load_entry
    ldx #16
@copy:
    lda filename,x
    sta entry,x
    dex
    bpl @copy
@publish:
    jsr commit
@same:
    jmp ok

; Root directory listing and stat; a dirent is 102 bytes.
op_opendir:
    jsr prepare
    jsr is_root
    bne not_found
    stz index
    stz dir_index
    lda #3
    jmp opened

op_stat:
    jsr prepare
    jsr dirent_args
    jsr path_ptr
    jsr is_root
    bne @file
    jsr zero_dirent
    lda #VFS_ATTR_DIR
    sta (PTR)
    bra dirent_done
@file:
    jsr path_ptr
    jsr parse_name
    jsr lookup
    bcc emit_dirent
not_found:
    jmp e_notfound
op_readdir:
    ldx #3
    jsr need_type
    jsr dirent_args
@loop:
    lda dir_index
    cmp #ENTRIES
    bcs @eof
    sta index
    inc dir_index
    jsr load_entry
    lda entry
    beq @loop
    bra emit_dirent
@eof:
    jmp ok
dirent_args:
    jsr transfer_args
    lda fs_rq+VFS_REQ_COUNT+1
    bne @ok
    lda fs_rq+VFS_REQ_COUNT
    cmp #VFS_DIRENT_SIZE
    bcs @ok
    jmp e_invalid
@ok:
    rts
zero_dirent:
    jsr buf_ptr
    ldy #VFS_DIRENT_SIZE-1
    lda #0
@zero:
    sta (PTR),y
    dey
    bpl @zero
    rts
emit_dirent:
    jsr zero_dirent
    ldy #VFS_DIRENT_BYTES
    ldx #0
@size:
    lda entry+E_SIZE,x
    sta (PTR),y
    iny
    inx
    cpx #3
    bne @size
    ldy #VFS_DIRENT_NAME
    ldx #0
@name:
    lda entry,x                 ; byte 16 is always NUL
    beq @end
    sta (PTR),y
    iny
    inx
    bra @name
@end:
    txa
    ldy #VFS_DIRENT_LEN
    sta (PTR),y
dirent_done:
    lda #VFS_DIRENT_SIZE
    sta fs_rq+VFS_REQ_DONE
    jmp ok

.if !P65_FLASH_ROM
; Format-suite check of the last physical sector, if it is not allocated:
; erase, program and verify its last page, erase again.
op_tail:
    jsr mount_fs
    lda limit
    sec
    sbc #1
    sta scan
    sta extent
    lda limit+1
    sbc #0
    sta scan+1
    sta extent+1
    jsr map_bit
    and used,x
    beq :+
    jmp e_busy
:
    stz position+1
    stz position+2
    jsr file_addr
    jsr nor_erase
    lda #$0F
    ora addr+1
    sta addr+1
    ldx #0
@pattern:
    txa
    eor #$A5
    sta page,x
    inx
    bne @pattern
    jsr page_io
    jsr nor_program
    jsr file_addr
    jsr nor_erase
    jmp ok
.endif

.include "os/appartus_spi_nor.inc"

.segment FS_BSS
fs_rq: .res VFS_REQ_SIZE
fs_sp: .res 1
operation: .res 1
active: .res 1                  ; 0 idle, 1 reader, 2 writer, 3 directory
failed: .res 1
slot: .res 1
generation: .res 2              ; check_slot reads generation and saved_crc
saved_crc: .res 2
first_generation: .res 2
valid: .res 1
crc: .res 2
page_number: .res 1
formatting: .res 1
index: .res 1
free: .res 1
source: .res 1
dir_index: .res 1
scan: .res 2
work: .res 2
map_high: .res 1
run: .res 2
run_start: .res 2
best: .res 2
extent: .res 2
length: .res 3
position: .res 3
cached: .res 1
filename: .res 17
room: .res 1
dotted: .res 1
.if !P65_FLASH_ROM
client: .res 2
.endif
entry: .res 32
used: .res 256
page: .res 256
