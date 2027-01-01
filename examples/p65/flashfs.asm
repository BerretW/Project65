; FLASHFS.P65 - W25Q64 / CS0, P65F1 volume FLASH:
; One open descriptor. Two CRC-checked metadata copies; contiguous COW files.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
PTR = OS_ZP_OSPTR
IOPTR = OS_ZP_RDSRC
IFACE = $62
CONTROL = $63
ENTRIES = 32
ENTRY_SIZE = 32
E_START = 18
E_SIZE = 20

.segment "HEADER"
.res 64,0
.segment "CODE"
    jmp unsupported
    jmp init
    jmp shutdown
    .byte 1,2,0,IFACE,1,0
    .addr dispatch
    .byte CONTROL,1,0
    .addr control
init:
    jsr nor_init
    jcs error
    stz active
    lda #<mount
    ldy #>mount
    ldx #VFS_OP_REGISTER
    jmp OS_VFS
shutdown:
    lda active
    jne busy
    clc
    rts
mount: .byte IFACE,0,"FLASH",0,0,0

; Explicit control call X=0, A=$A5 Y=$5A: QUICK FORMAT.
; Formatter executable asks the human before issuing this call.
control:
    cpx #0
    jne unsupported
    cmp #$A5
    jne invalid
    cpy #$5A
    jne invalid
    lda active
    jne busy
    jsr nor_init
    jcs error
    stz addr
    stz addr+1
    stz addr+2
    jsr nor_erase
    jcs error
    lda #$10
    sta addr+1
    jsr nor_erase
    jcs error
    lda #<directory
    sta PTR
    lda #>directory
    sta PTR+1
    ldx #4
    lda #0
    ldy #0
@clear:
    sta (PTR),y
    iny
    bne @clear
    inc PTR+1
    dex
    bne @clear
    stz generation
    stz generation+1
    lda #1
    sta slot
    jmp commit

dispatch:
    cpy #2
    jcc invalid
    cpy #$80
    jcs invalid
    cpy #$7F
    bne :+
    cmp #$F1
    jcs invalid
:
    sta req
    sty req+1
    stx operation
    jsr request_ptr
    ldy #VFS_REQ_UNIT
    lda (PTR),y
    jne invalid
    lda operation
    jeq open
    cmp #VFS_OP_OPENDIR
    jeq opendir
    cmp #VFS_OP_STAT
    jeq stat_path
    cmp #VFS_OP_RENAME
    jeq mutate
    cmp #VFS_OP_DELETE
    jeq mutate
    lda active
    jeq badfd
    lda (PTR)
    cmp #1
    jne badfd
    lda operation
    cmp #VFS_OP_ABORT
    jeq abort
    cmp #VFS_OP_CLOSE
    jeq close
    cmp #VFS_OP_READ
    jeq read_file
    cmp #VFS_OP_WRITE
    jeq write_file
    cmp #VFS_OP_READDIR
    jeq readdir
    cmp #VFS_OP_SEEK
    jeq seek
    jmp unsupported

invalid: lda #VFS_ERR_INVALID
    bra error
busy: lda #VFS_ERR_BUSY
    bra error
badfd: lda #VFS_ERR_BADF
    bra error
unsupported: lda #VFS_ERR_UNSUPPORTED
    bra error
not_found: lda #VFS_ERR_NOT_FOUND
    bra error
exists: lda #VFS_ERR_EXISTS
    bra error
full: lda #VFS_ERR_FULL
    bra error
corrupt: lda #VFS_ERR_CORRUPT
error: sec
    rts
ok: lda #0
    clc
    rts

request_ptr:
    lda req
    sta PTR
    lda req+1
    sta PTR+1
    rts
; Select directory entry X (0..31).
entry_ptr:
    txa
    asl
    asl
    asl
    asl
    asl
    clc
    adc #<directory
    sta PTR
    txa
    php
    lsr
    lsr
    lsr
    plp
    adc #>directory
    sta PTR+1
    rts

; Path PTR is fixed RAM beginning with /. Store zero-padded 16-char name.
parse_name:
    lda PTR+1
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    cmp #$7F
    bne :+
    lda PTR
    cmp #$EF
    jcs invalid
:
    ldx #16
    lda #0
@clear:
    sta filename,x
    dex
    bpl @clear
    lda (PTR)
    cmp #'/'
    jne invalid
    ldy #1
    ldx #0
    stz dotted
    stz component
@next:
    lda (PTR),y
    beq @end
    cpx #16
    jcs invalid
    cmp #'.'
    beq @dot
    cmp #'a'
    bcc :+
    cmp #'z'+1
    bcs :+
    and #$DF
:
    cmp #'A'
    bcc @digit
    cmp #'Z'+1
    bcc @char
@digit:
    cmp #'0'
    bcc @special
    cmp #'9'+1
    bcc @char
@special:
    cmp #'_'
    beq @char
    cmp #'-'
    jne invalid
@char:
    inc component
    pha
    lda dotted
    beq @base
    lda component
    cmp #4
    bra @limit
@base:
    lda component
    cmp #13
@limit:
    pla
    jcs invalid
    bra @store
@dot:
    lda dotted
    jne invalid
    lda component
    jeq invalid
    inc dotted
    stz component
    lda #'.'
@store:
    sta filename,x
    inx
    iny
    bra @next
@end:
    lda component
    jeq invalid
    clc
    rts
get_name:
    jsr request_ptr
    ldy #VFS_REQ_PATH
    lda (PTR),y
    tax
    iny
    lda (PTR),y
    sta PTR+1
    stx PTR
    jmp parse_name
; X=match, or C=1 and free_index=first vacant entry/$FF.
lookup:
    lda #$FF
    sta free_index
    ldx #0
@loop:
    jsr entry_ptr
    lda (PTR)
    bne @match
    lda free_index
    cmp #$FF
    bne @next
    stx free_index
    bra @next
@match:
    ldy #0
@char:
    lda (PTR),y
    cmp filename,y
    bne @next
    iny
    cpy #17
    bne @char
    clc
    rts
@next:
    inx
    cpx #ENTRIES
    bne @loop
    lda #VFS_ERR_NOT_FOUND
    sec
    rts

; All path operations require no active handle and a valid mounted volume.
prepare_path:
    lda active
    jne busy
    jsr mount_fs
    jcs error
    jmp get_name
open:
    jsr prepare_path
    jcs error
    jsr request_ptr
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    sta flags
    cmp #VFS_OPEN_READ
    beq @find
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    beq @find
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    jne invalid
@find:
    jsr lookup
    bcs @missing
    stx index
    lda flags
    cmp #VFS_OPEN_READ
    beq @reader
    and #VFS_OPEN_TRUNCATE
    jeq exists
    bra @writer
@missing:
    lda flags
    cmp #VFS_OPEN_READ
    jeq not_found
    ldx free_index
    cpx #$FF
    jeq full
    stx index
@writer:
    jsr alloc_run
    jcs error
    jsr set_base
    ldx #2
@save:
    lda addr,x
    sta next_page,x
    dex
    bpl @save
    stz position
    stz position+1
    stz position+2
    stz failed
    stz page_used
    jsr clear_page
    lda #2
    bra @opened
@reader:
    jsr load_entry
    stz position
    stz position+1
    stz position+2
    stz cached
    lda #1
@opened:
    sta active
    jsr request_ptr
    lda #1
    sta (PTR)
    jmp ok
load_entry:
    ldx index
    jsr entry_ptr
    ldy #E_START
    lda (PTR),y
    sta extent
    iny
    lda (PTR),y
    sta extent+1
    ldy #E_SIZE
    ldx #0
@size:
    lda (PTR),y
    sta length,x
    iny
    inx
    cpx #3
    bne @size
    rts

; Validate caller fixed-RAM span. count and buffer are mutable private copies.
transfer_args:
    jsr request_ptr
    ldy #VFS_REQ_BUFFER
    lda (PTR),y
    sta buf
    iny
    lda (PTR),y
    sta buf+1
    iny
    lda (PTR),y
    sta count
    iny
    lda (PTR),y
    sta count+1
    lda buf+1
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    clc
    lda buf
    adc count
    tax
    lda buf+1
    adc count+1
    jcs invalid
    cmp #$80
    bcc :+
    jne invalid
    cpx #0
    jne invalid
:
    stz done
    stz done+1
    ldy #VFS_REQ_DONE
    lda #0
    sta (PTR),y
    iny
    sta (PTR),y
    clc
    rts
advance:
    inc position
    bne :+
    inc position+1
    bne :+
    inc position+2
:
    inc buf
    bne :+
    inc buf+1
:
    inc done
    bne :+
    inc done+1
:
    lda count
    bne :+
    dec count+1
:
    dec count
    rts
report:
    pha
    jsr request_ptr
    ldy #VFS_REQ_DONE
    lda done
    sta (PTR),y
    iny
    lda done+1
    sta (PTR),y
    pla
    cmp #1
    rts
buf_ptr:
    lda buf
    sta PTR
    lda buf+1
    sta PTR+1
    rts
; C if position >= length (unsigned 24-bit).
at_end:
    lda position+2
    cmp length+2
    bne @done
    lda position+1
    cmp length+1
    bne @done
    lda position
    cmp length
@done:
    rts

; Read with one-page cache; seek invalidates cache.
read_file:
    lda active
    cmp #1
    jne badfd
    jsr transfer_args
    jcs error
@loop:
    lda count
    ora count+1
    beq @ok
    jsr at_end
    bcs @ok
    lda cached
    bne @copy
    jsr set_base
    clc
    lda addr+1
    adc position+1
    sta addr+1
    lda addr+2
    adc position+2
    sta addr+2
    jsr page_ptr
    jsr nor_read_page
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
@ok:
    lda #0
    jmp report
seek:
    lda active
    cmp #1
    jne badfd
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    jne invalid
    ldy #VFS_REQ_OFFSET+3
    lda (PTR),y
    jne invalid
    ldy #VFS_REQ_OFFSET+2
    lda (PTR),y
    cmp length+2
    bcc @set
    jne invalid
    dey
    lda (PTR),y
    cmp length+1
    bcc @set
    jne invalid
    dey
    lda (PTR),y
    cmp length
    bcc @set
    jne invalid
@set:
    ldy #VFS_REQ_OFFSET
    ldx #0
@copy:
    lda (PTR),y
    sta position,x
    iny
    inx
    cpx #3
    bne @copy
    stz cached
    jmp ok

write_file:
    lda active
    cmp #2
    jne badfd
    jsr transfer_args
    jcs error
    lda failed
    jne report
@loop:
    lda count
    ora count+1
    beq @ok
    jsr at_end                  ; length is allocation capacity
    bcs @full
    jsr buf_ptr
    ldx page_used
    lda (PTR)
    sta page,x
    inc page_used
    beq @flush
    jsr advance
    bra @loop
@flush:
    jsr flush_page
    bcs @fail
    jsr advance
    bra @loop
@full:
    lda #VFS_ERR_FULL
@fail:
    sta failed
    jmp report
@ok:
    lda #0
    jmp report
page_ptr:
    lda #<page
    sta IOPTR
    lda #>page
    sta IOPTR+1
    rts
clear_page:
    ldx #0
    lda #$FF
@loop:
    sta page,x
    inx
    bne @loop
    rts
flush_page:
    ldx #2
@addr:
    lda next_page,x
    sta addr,x
    dex
    bpl @addr
    lda addr+1
    and #$0F
    bne @program
    jsr nor_erase
    bcs @end
@program:
    jsr page_ptr
    jsr nor_program_page
    bcs @end
    inc next_page+1
    bne :+
    inc next_page+2
:
    jsr clear_page
    stz page_used
    clc
@end:
    rts
close:
    lda active
    cmp #2
    bne abort
    lda failed
    jne error
    lda page_used
    beq @publish
    jsr flush_page
    jcs error
@publish:
    ldx index
    jsr entry_ptr
    ldy #31
    lda #0
@zero:
    sta (PTR),y
    dey
    bpl @zero
    ldy #16
@name:
    lda filename,y
    sta (PTR),y
    dey
    bpl @name
    ldy #E_START
    lda extent
    sta (PTR),y
    iny
    lda extent+1
    sta (PTR),y
    ldy #E_SIZE
    ldx #0
@size:
    lda position,x
    sta (PTR),y
    iny
    inx
    cpx #3
    bne @size
    jsr commit
    bcc abort
    sta failed
    jmp error
abort:
    stz active
    jmp ok

; DELETE and RENAME publish a metadata-only update, preserve actual data.
mutate:
    jsr prepare_path
    jcs error
    jsr lookup
    jcs not_found
    stx index
    lda operation
    cmp #VFS_OP_DELETE
    bne @rename
    ldy #31
    lda #0
@zero:
    sta (PTR),y
    dey
    bpl @zero
    jmp commit
@rename:
    jsr request_ptr
    ldy #VFS_REQ_COUNT+1
    lda (PTR),y
    jne invalid
    dey
    lda (PTR),y
    cmp #2
    jcc invalid
    cmp #19
    jcs invalid
    ldy #VFS_REQ_BUFFER
    lda (PTR),y
    tax
    iny
    lda (PTR),y
    sta PTR+1
    stx PTR
    jsr parse_name
    jcs error
    jsr lookup
    bcs @newname
    cpx index
    jeq ok
    jmp exists
@newname:
    ldx index
    jsr entry_ptr
    ldy #16
@copy:
    lda filename,y
    sta (PTR),y
    dey
    bpl @copy
    jmp commit

; Root listing and stat. dirent is exactly 102 bytes.
opendir:
    lda active
    jne busy
    jsr mount_fs
    jcs error
    jsr root_path
    jcs error
    stz dir_index
    lda #3
    sta active
    jsr request_ptr
    lda #1
    sta (PTR)
    jmp ok
root_path:
    jsr request_ptr
    ldy #VFS_REQ_PATH
    lda (PTR),y
    tax
    iny
    lda (PTR),y
    sta PTR+1
    stx PTR
    lda PTR+1
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    lda (PTR)
    cmp #'/'
    jne invalid
    ldy #1
    lda (PTR),y
    jne not_found
    clc
    rts
stat_path:
    lda active
    jne busy
    jsr mount_fs
    jcs error
    jsr transfer_args
    jcs error
    jsr dirent_args
    jcs error
    jsr root_path
    bcs @file
    jsr zero_dirent
    lda #VFS_ATTR_DIR
    sta (IOPTR)
    jmp dirent_done
@file:
    jsr get_name
    jcs error
    jsr lookup
    jcs not_found
    jmp emit_dirent
readdir:
    lda active
    cmp #3
    jne badfd
    jsr transfer_args
    jcs error
    jsr dirent_args
    jcs error
@loop:
    ldx dir_index
    cpx #ENTRIES
    bcs @eof
    inc dir_index
    jsr entry_ptr
    lda (PTR)
    beq @loop
    jmp emit_dirent
@eof:
    lda #0
    jmp report
dirent_args:
    lda count+1
    bne @ok
    lda count
    cmp #VFS_DIRENT_SIZE
    jcc invalid
@ok:
    clc
    rts
zero_dirent:
    lda buf
    sta IOPTR
    lda buf+1
    sta IOPTR+1
    lda #0
    ldy #VFS_DIRENT_SIZE-1
@zero:
    sta (IOPTR),y
    dey
    bpl @zero
    rts
emit_dirent:
    jsr zero_dirent
    ldx #0
@size:
    txa
    clc
    adc #E_SIZE
    tay
    lda (PTR),y
    pha
    txa
    clc
    adc #VFS_DIRENT_BYTES
    tay
    pla
    sta (IOPTR),y
    inx
    cpx #3
    bne @size
    ldx #0
@name:
    txa
    tay
    lda (PTR),y
    beq @end
    pha
    txa
    clc
    adc #VFS_DIRENT_NAME
    tay
    pla
    sta (IOPTR),y
    inx
    cpx #16
    bne @name
@end:
    txa
    ldy #VFS_DIRENT_LEN
    sta (IOPTR),y
dirent_done:
    lda #VFS_DIRENT_SIZE
    sta done
    lda #0
    jmp report

.include "flashfs_media.inc65"
.include "spi_nor.inc65"

req:.word 0
operation:.byte 0
flags:.byte 0
active:.byte 0
index:.byte 0
free_index:.byte 0
filename:.res 17,0
component:.byte 0
dotted:.byte 0
buf:.word 0
count:.word 0
done:.word 0
position:.res 3,0
length:.res 3,0
extent:.word 0
next_page:.res 3,0
page_used:.byte 0
cached:.byte 0
failed:.byte 0
dir_index:.byte 0
page:.res 256,0
