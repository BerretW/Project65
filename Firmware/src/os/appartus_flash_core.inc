; Shared P65F1 implementation. Define P65_FLASH_ROM=1 for kernel fixed RAM.
; The resident diagnostic and native kernel must never diverge on media layout.
.ifndef P65_FLASH_ROM
P65_FLASH_ROM = 0
.endif
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
PTR = OS_ZP_OSPTR
IOPTR = OS_ZP_RDSRC
IFACE = $62
CONTROL = $63
ENTRIES = 64
ENTRY_SIZE = 32
E_START = 18
E_SIZE = 20

.if P65_FLASH_ROM
.export _flash_dispatch, _flash_control, _flash_probe, _flash_reset
.segment "CODE"
_flash_probe:
    jmp nor_init
_flash_reset:
    stz active
    rts
.else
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
    cld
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

.endif

; Explicit control call X=0, A=$A5 Y=$5A: QUICK FORMAT.
; Formatter executable asks the human before issuing this call.
.if P65_FLASH_ROM
_flash_control:
.endif
control:
    cld
    cpx #2
    jcs unsupported
    stx control_op
    cmp #$A5
    jne invalid
    cpy #$5A
    jne invalid
    lda active
    jne busy
    jsr nor_init
    jcs error
    lda control_op
    jne raw_tail_test
    stz addr
    stz addr+1
    stz addr+2
    jsr nor_erase
    jcs error
    lda #$10
    sta addr+1
    jsr nor_erase
    jcs error
.if P65_FLASH_ROM
    lda #1
    sta native_format
.else
    lda #<directory
    sta PTR
    lda #>directory
    sta PTR+1
    ldx #8
    lda #0
    ldy #0
@clear:
    sta (PTR),y
    iny
    jne @clear
    inc PTR+1
    dex
    jne @clear
.endif
    stz generation
    stz generation+1
    lda #1
    sta slot
    jmp commit

; Format-suite only: exercise the last physical sector if not allocated.
; Entire sector erased/verified, last page programmed/verified, erased again.
raw_tail_test:
    jsr mount_fs
    jcs error
.if P65_FLASH_ROM
    lda used+255
    and #$80
.else
    lda used+2047
.endif
    jne busy
    jsr tail_address
    jsr nor_erase
    jcs error
    lda #$FF
    sta addr+1
    ldx #0
@pattern:
    txa
    eor #$A5
    sta page,x
    inx
    bne @pattern
    jsr page_ptr
    jsr nor_program_page
    jcs error
    jsr tail_address
    jsr nor_erase
    jcs error
    jmp mount_fs
tail_address:
    stz addr
    lda #$F0
    sta addr+1
    lda #$7F
    sta addr+2
    rts

.if P65_FLASH_ROM
_flash_dispatch:
.endif
dispatch:
    cld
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
    jmp error
busy: lda #VFS_ERR_BUSY
    jmp error
badfd: lda #VFS_ERR_BADF
    jmp error
unsupported: lda #VFS_ERR_UNSUPPORTED
    jmp error
not_found: lda #VFS_ERR_NOT_FOUND
    jmp error
exists: lda #VFS_ERR_EXISTS
    jmp error
full: lda #VFS_ERR_FULL
    jmp error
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
.if P65_FLASH_ROM
    jmp native_entry_ptr
.else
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
.endif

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
    jpl @clear
    lda (PTR)
    cmp #'/'
    jne invalid
    ldy #1
    ldx #0
    stz dotted
    stz component
@next:
    lda (PTR),y
    jeq @end
    cpx #16
    jcs invalid
    cmp #'.'
    jeq @dot
    cmp #'a'
    bcc :+
    cmp #'z'+1
    bcs :+
    and #$DF
:
    cmp #'A'
    jcc @digit
    cmp #'Z'+1
    jcc @char
@digit:
    cmp #'0'
    jcc @special
    cmp #'9'+1
    jcc @char
@special:
    cmp #'_'
    jeq @char
    cmp #'-'
    jne invalid
@char:
    inc component
    pha
    lda dotted
    jeq @base
    lda component
    cmp #4
    jmp @limit
@base:
    lda component
    cmp #13
@limit:
    pla
    jcs invalid
    jmp @store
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
    jmp @next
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
    jne @match
    lda free_index
    cmp #$FF
    jne @next
    stx free_index
    jmp @next
@match:
    ldy #0
@char:
    lda (PTR),y
    cmp filename,y
    jne @next
    iny
    cpy #17
    jne @char
    clc
    rts
@next:
    inx
    cpx #ENTRIES
    jne @loop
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
    jeq @find
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    jeq @find
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    jne invalid
@find:
    jsr lookup
    jcs @missing
    stx index
    lda flags
    cmp #VFS_OPEN_READ
    jeq @reader
    and #VFS_OPEN_TRUNCATE
    jeq exists
    jmp @writer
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
    jpl @save
    stz position
    stz position+1
    stz position+2
    stz failed
    stz page_used
    jsr clear_page
    lda #2
    jmp @opened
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
    jne @size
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
    jne @done
    lda position+1
    cmp length+1
    jne @done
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
    jeq @ok
    jsr at_end
    jcs @ok
    lda cached
    jne @copy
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
    jne @loop
    stz cached
    jmp @loop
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
    jcc @set
    jne invalid
    dey
    lda (PTR),y
    cmp length+1
    jcc @set
    jne invalid
    dey
    lda (PTR),y
    cmp length
    jcc @set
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
    jne @copy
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
    jeq @ok
    jsr at_end                  ; length is allocation capacity
    jcs @full
    jsr buf_ptr
    ldx page_used
    lda (PTR)
    sta page,x
    inc page_used
    jeq @flush
    jsr advance
    jmp @loop
@flush:
    jsr flush_page
    jcs @fail
    jsr advance
    jmp @loop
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
    jne @loop
    rts
flush_page:
    ldx #2
@addr:
    lda next_page,x
    sta addr,x
    dex
    jpl @addr
    lda addr+1
    and #$0F
    jne @program
    jsr nor_erase
    jcs @end
@program:
    jsr page_ptr
    jsr nor_program_page
    jcs @end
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
    jne abort
    lda failed
    jne error
    lda page_used
    jeq @publish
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
    jpl @zero
    ldy #16
@name:
    lda filename,y
    sta (PTR),y
    dey
    jpl @name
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
    jne @size
    jsr commit
    jcc abort
    sta failed
    jmp error
abort:
    stz active
    jmp ok

; DELETE and RENAME publish a metadata-only update, preserve actual data.
mutate:
    jsr prepare_path
    jcs error
    jsr request_ptr
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    jne invalid
    jsr lookup
    jcs not_found
    stx index
    lda operation
    cmp #VFS_OP_DELETE
    jne @rename
    ldy #31
    lda #0
@zero:
    sta (PTR),y
    dey
    jpl @zero
    jmp commit
@rename:
    jsr transfer_args
    jcs error
    lda count+1
    jne invalid
    lda count
    cmp #2
    jcc invalid
    cmp #19
    jcs invalid
    jsr buf_ptr
    ldy count
    dey
    lda (PTR),y
    jne invalid
@check:
    dey
    lda (PTR),y
    jeq invalid
    cpy #0
    bne @check
    jsr parse_name
    jcs error
    jsr lookup
    jcs @newname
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
    jpl @copy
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
    jcs @file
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
    jcs @eof
    inc dir_index
    jsr entry_ptr
    lda (PTR)
    jeq @loop
    jmp emit_dirent
@eof:
    lda #0
    jmp report
dirent_args:
    lda count+1
    jne @ok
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
    jpl @zero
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
    jne @size
    ldx #0
@name:
    txa
    tay
    lda (PTR),y
    jeq @end
    pha
    txa
    clc
    adc #VFS_DIRENT_NAME
    tay
    pla
    sta (IOPTR),y
    inx
    cpx #16
    jne @name
@end:
    txa
    ldy #VFS_DIRENT_LEN
    sta (IOPTR),y
dirent_done:
    lda #VFS_DIRENT_SIZE
    sta done
    lda #0
    jmp report

.include "os/appartus_flash_media.inc"
.include "os/appartus_spi_nor.inc"

.if P65_FLASH_ROM
.segment "BSS"
.endif
control_op:.res 1
req:.res 2
operation:.res 1
flags:.res 1
active:.res 1
index:.res 1
free_index:.res 1
filename:.res 17
component:.res 1
dotted:.res 1
buf:.res 2
count:.res 2
done:.res 2
position:.res 3
length:.res 3
extent:.res 2
next_page:.res 3
page_used:.res 1
cached:.res 1
failed:.res 1
dir_index:.res 1
page:.res 256
