; FAT12.P65: read-only root filesystem for standard 1.44 MB floppy.
; No private fixed-RAM address: transient block I/O uses VFS workspace.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
PTR = OS_ZP_OSPTR
DST = OS_ZP_RDSRC
IFACE = $61
ROOT_LBA = 19
DATA_LBA = 33
LAST_CLUSTER = 2848
.segment "HEADER"
.res 64
.segment "CODE"
    jmp unsupported
    jmp init
    jmp shutdown
    .byte 1,1,1,IFACE,1,0
    .addr dispatch
    .byte IFACE_FLOPPY,1
init:
    ; Fail on older kernels without the workspace extension.
    ldx #VFS_OP_WORKSPACE
    jsr OS_VFS
    bcs @end
    lda #<mount
    ldy #>mount
    ldx #VFS_OP_REGISTER
    jsr OS_VFS
@end:
    rts
shutdown:
    clc                         ; registry cleanup is automatic
    rts
mount: .byte IFACE,0,"FD0",0,0,0,0,0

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
    stz motor
    ldx #VFS_OP_WORKSPACE
    jsr OS_VFS
    jcs unsupported
    sta work
    sty work+1
    clc
    adc #BLK_REQ_SIZE
    sta bounce
    tya
    adc #0
    sta bounce+1
    lda req
    sta PTR
    lda req+1
    sta PTR+1
    ldy #VFS_REQ_UNIT
    lda (PTR),y
    jne invalid
    jsr perform
    php
    pha
    lda motor
    beq :+
    ; BLK_INFO with no KEEP stops motor without accessing disk.
    ldx #BLK_INFO
    stz keep
    jsr block
:
    pla
    plp
    rts

perform:
    lda operation
    beq open
    cmp #VFS_OP_OPENDIR
    jeq opendir
    lda active
    jeq badfd
    lda (PTR)
    cmp #1
    jne badfd
    lda operation
    cmp #VFS_OP_CLOSE
    beq close
    cmp #VFS_OP_ABORT
    beq close
    cmp #VFS_OP_READDIR
    jeq readdir
    cmp #VFS_OP_READ
    bne unsupported
    lda active
    cmp #1
    jne badfd
    jmp read
close:
    stz active
    bra ok
invalid:
    lda #VFS_ERR_INVALID
    bra error
badfd:
    lda #VFS_ERR_BADF
    bra error
unsupported:
    lda #VFS_ERR_UNSUPPORTED
    bra error
busy:
    lda #VFS_ERR_BUSY
    bra error
corrupt:
    lda #VFS_ERR_CORRUPT
    bra error
not_found:
    lda #VFS_ERR_NOT_FOUND
    bra error
readonly:
    lda #VFS_ERR_READ_ONLY
error:
    sec
    rts
ok:
    lda #0
    clc
    rts

open:
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    cmp #VFS_OPEN_READ
    bne readonly
    bra open_path
opendir:
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    jne invalid
open_path:
    lda active
    bne busy
    ; The kernel has checked the whole bounded NUL-terminated path.
    ldy #VFS_REQ_PATH
    lda (PTR),y
    tax
    iny
    lda (PTR),y
    sta PTR+1
    stx PTR
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    ; A short-name path occupies at most 14 bytes including NUL.
    cmp #$7F
    bne :+
    cpx #$F3
    jcs invalid
:
    lda operation
    cmp #VFS_OP_OPENDIR
    bne @file
    lda (PTR)
    cmp #'/'
    jne invalid
    ldy #1
    lda (PTR),y
    jne not_found
    bra @boot
@file:
    jsr parse_name
    jcs invalid
@boot:
    ; Standard BPB: reject all other geometries rather than guessing.
    stz lba
    stz lba+1
    jsr sector
    jcs error
    ldx #0
@bpb:
    ldy bpb_offsets,x
    lda cache,y
    cmp bpb_values,x
    jne corrupt
    inx
    cpx #bpb_count
    bne @bpb
    lda cache+$1FE
    cmp #$55
    jne corrupt
    lda cache+$1FF
    cmp #$AA
    jne corrupt
    lda operation
    cmp #VFS_OP_OPENDIR
    bne :+
    stz dir_index
    jsr request_ptr
    lda #1
    sta (PTR)
    lda #2
    sta active
    jmp ok
:
    lda #ROOT_LBA
    sta lba
@root:
    jsr sector
    jcs error
    lda #<cache
    sta PTR
    lda #>cache
    sta PTR+1
    ldx #16
@entry:
    lda (PTR)
    jeq not_found
    cmp #$E5
    beq @next
    ldy #11
    lda (PTR),y
    and #$18
    bne @next
    ldy #10
@match:
    lda (PTR),y
    cmp name,y
    bne @next
    dey
    bpl @match
    bra @found
@next:
    clc
    lda PTR
    adc #32
    sta PTR
    bcc :+
    inc PTR+1
:
    dex
    bne @entry
    inc lba
    lda lba
    cmp #DATA_LBA
    bne @root
    jmp not_found
@found:
    ldy #26
    lda (PTR),y
    sta cluster
    iny
    lda (PTR),y
    sta cluster+1
    iny
    lda (PTR),y
    sta left
    iny
    lda (PTR),y
    sta left+1
    iny
    lda (PTR),y
    sta left+2
    iny
    lda (PTR),y
    jne corrupt
    ; Max file size = 2847 * 512 = $163E00.
    lda left+2
    cmp #$16
    bcc @size_ok
    jne corrupt
    lda left+1
    cmp #$3E
    bcc @size_ok
    jne corrupt
    lda left
    jne corrupt
@size_ok:
    lda left
    ora left+1
    ora left+2
    bne @nonempty
    lda cluster
    ora cluster+1
    jne corrupt
    bra @opened
@nonempty:
    ldx #0
    lda #0
@clear:
    sta seen,x
    sta seen+256,x
    inx
    bne @clear
    jsr mark_cluster
    jcs error
@opened:
    stz loaded
    stz offset
    stz offset+1
    stz failed
    jsr request_ptr
    lda #1
    sta (PTR)
    sta active
    jmp ok

; Parse /8.3, case-insensitive, conservative ASCII subset. No subdirectories.
parse_name:
    ldx #10
    lda #' '
:
    sta name,x
    dex
    bpl :-
    lda (PTR)
    cmp #'/'
    bne @bad
    ldy #1
    ldx #0
@base:
    lda (PTR),y
    beq @end
    cmp #'.'
    beq @dot
    cpx #8
    bcs @bad
    jsr name_char
    bcs @bad
    sta name,x
    inx
    iny
    bra @base
@dot:
    cpx #0
    beq @bad
    ldx #8
    iny
@ext:
    lda (PTR),y
    beq @ext_end
    cpx #11
    bcs @bad
    jsr name_char
    bcs @bad
    sta name,x
    inx
    iny
    bra @ext
@ext_end:
    cpx #8
    beq @bad
@end:
    cpx #0
    beq @bad
    clc
    rts
@bad:
    sec
    rts
name_char:
    cmp #'a'
    bcc :+
    cmp #'z'+1
    bcs @bad
    and #$DF
:
    cmp #'A'
    bcc @other
    cmp #'Z'+1
    bcc @ok
@other:
    cmp #'0'
    bcc @punct
    cmp #'9'+1
    bcc @ok
@punct:
    cmp #'_'
    beq @ok
    cmp #'-'
    beq @ok
@bad:
    sec
    rts
@ok:
    clc
    rts

; Track every traversed cluster to refuse loops before returning its data.
mark_cluster:
    lda cluster+1
    cmp #>LAST_CLUSTER
    bcc @lo
    bne @bad
    lda cluster
    cmp #<LAST_CLUSTER+1
    bcs @bad
@lo:
    lda cluster+1
    bne @bit
    lda cluster
    cmp #2
    bcc @bad
@bit:
    lda cluster
    and #7
    tax
    lda bits,x
    sta mask
    lda cluster+1
    lsr
    sta temp+1
    lda cluster
    ror
    lsr temp+1
    ror
    lsr temp+1
    ror
    tay
    lda temp+1
    beq @first
    lda seen+256,y
    bit mask
    bne @bad
    ora mask
    sta seen+256,y
    clc
    rts
@first:
    lda seen,y
    bit mask
    bne @bad
    ora mask
    sta seen,y
    clc
    rts
@bad:
    jmp corrupt
bits: .byte 1,2,4,8,16,32,64,128

; Next cluster from first FAT. Handles a packed FAT12 entry across sectors.
next_cluster:
    lda cluster+1
    lsr
    sta temp+1
    lda cluster
    ror
    clc
    adc cluster
    sta temp
    lda temp+1
    adc cluster+1
    sta temp+1
    lsr
    clc
    adc #1
    sta lba
    stz lba+1
    jsr sector
    bcs @end
    ldx temp
    lda temp+1
    and #1
    beq @low_page
    lda cache+256,x
    sta fat_low
    cpx #255
    beq @cross
    lda cache+257,x
    bra @decode
@low_page:
    lda cache,x
    sta fat_low
    lda cache+1,x
    bra @decode
@cross:
    inc lba
    jsr sector
    bcs @end
    lda cache
@decode:
    ldx cluster
    pha
    txa
    and #1
    bne @odd
    pla
    and #$0F
    sta cluster+1
    lda fat_low
    sta cluster
    bra @mark
@odd:
    pla
    lsr
    ror fat_low
    lsr
    ror fat_low
    lsr
    ror fat_low
    lsr
    ror fat_low
    sta cluster+1
    lda fat_low
    sta cluster
@mark:
    jmp mark_cluster
@end:
    rts

read:
    lda failed
    jne @old_error
    ldy #VFS_REQ_BUFFER
    lda (PTR),y
    sta dest
    iny
    lda (PTR),y
    sta dest+1
    iny
    lda (PTR),y
    sta count
    iny
    lda (PTR),y
    sta count+1
    ; Independently validate the span even for a direct interface call.
    lda dest+1
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    clc
    lda dest
    adc count
    tax
    lda dest+1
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
@loop:
    lda count
    ora count+1
    jeq @success
    lda left
    ora left+1
    ora left+2
    jeq @success
    lda loaded
    bne @copy
    lda offset+1
    cmp #2
    bne @data
    jsr next_cluster
    jcs @failure
    stz offset
    stz offset+1
@data:
    clc
    lda cluster
    adc #DATA_LBA-2
    sta lba
    lda cluster+1
    adc #0
    sta lba+1
    jsr sector
    jcs @failure
    inc loaded
@copy:
    ldx offset
    lda offset+1
    beq @page0
    lda cache+256,x
    bra @store
@page0:
    lda cache,x
@store:
    pha
    lda dest
    sta DST
    lda dest+1
    sta DST+1
    pla
    sta (DST)
    inc dest
    bne :+
    inc dest+1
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
    lda left
    bne :+
    lda left+1
    bne @middle
    dec left+2
@middle:
    dec left+1
:
    dec left
    inc offset
    jne @loop
    inc offset+1
    lda offset+1
    cmp #2
    jne @loop
    stz loaded
    jmp @loop
@success:
    lda #0
    bra @report
@failure:
    sta failed                  ; no retries on a partly consumed descriptor
@report:
    pha
    jsr request_ptr
    ldy #VFS_REQ_DONE
    lda done
    sta (PTR),y
    iny
    lda done+1
    sta (PTR),y
    pla
@old_error:
    cmp #1
    rts
request_ptr:
    lda req
    sta PTR
    lda req+1
    sta PTR+1
    rts

; Read a complete sector into the provider bank, not the application RAM.
sector:
    lda #1
    sta keep
    sta motor
    ldx #BLK_READ
    jsr block
    bcs @bad
    lda bounce
    sta PTR
    lda bounce+1
    sta PTR+1
    ldy #0
@copy:
    lda (PTR),y
    sta cache,y
    iny
    bne @copy
    inc PTR+1
@copy2:
    lda (PTR),y
    sta cache+256,y
    iny
    bne @copy2
    clc
    rts
@bad:
    cmp #BLK_ERR_NO_MEDIA
    beq @media
    lda #VFS_ERR_IO
    sec
    rts
@media:
    lda #VFS_ERR_MEDIA
    sec
    rts
block:
    lda work
    sta PTR
    lda work+1
    sta PTR+1
    ldy #BLK_REQ_SIZE-1
    lda #0
:
    sta (PTR),y
    dey
    bpl :-
    ldy #BLK_REQ_LBA
    lda lba
    sta (PTR),y
    iny
    lda lba+1
    sta (PTR),y
    ldy #BLK_REQ_COUNT
    lda #1
    sta (PTR),y
    iny
    lda bounce
    sta (PTR),y
    iny
    lda bounce+1
    sta (PTR),y
    iny
    lda keep
    sta (PTR),y
    lda work
    ldy work+1
    jsr OS_IFACE_CALL
    .byte IFACE_FLOPPY,1
    rts

; BPB fields: 512 B/sector, 1 sector/cluster, 1 reserved, 2 FATs,
; 224 root entries, 2880 sectors, media F0, 9 sectors/FAT, 18 SPT,
; 2 heads, no hidden sectors or large total-sector field.
bpb_offsets: .byte 11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35
bpb_count = *-bpb_offsets
bpb_values:  .byte 0,2,1,1,0,2,224,0,$40,$0B,$F0,9,0,18,0,2,0,0,0,0,0,0,0,0,0
req: .word 0
work: .word 0
bounce: .word 0
dest: .word 0
count: .word 0
done: .word 0
lba: .word 0
temp: .word 0
cluster: .word 0
left: .res 3,0
offset: .word 0
operation: .byte 0
active: .byte 0
loaded: .byte 0
failed: .byte 0
motor: .byte 0
keep: .byte 0
mask: .byte 0
fat_low: .byte 0
name: .res 11,0
seen: .res 512,0
cache: .res 512,0
dir_index: .byte 0
dir_name_len: .byte 0

; Root directory only, SFN records. Skip deleted, volume labels and LFN
; slots; list directory names with the directory attribute.
readdir:
    lda active
    cmp #2
    jne badfd
    ldy #VFS_REQ_BUFFER
    lda (PTR),y
    sta dest
    iny
    lda (PTR),y
    sta dest+1
    iny
    lda (PTR),y
    sta count
    iny
    lda (PTR),y
    sta count+1
    lda count+1
    bne :+
    lda count
    cmp #VFS_DIRENT_SIZE
    jcc invalid
:
    lda dest+1
    cmp #2
    jcc invalid
    cmp #$80
    jcs invalid
    clc
    lda dest
    adc count
    tax
    lda dest+1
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
@next:
    lda dir_index
    cmp #224
    jcs @eof
    lsr
    lsr
    lsr
    lsr
    clc
    adc #ROOT_LBA
    sta lba
    stz lba+1
    jsr sector
    jcs @report
@entry:
    lda dir_index
    and #15
    asl
    asl
    asl
    asl
    asl
    sta PTR
    lda #0
    rol
    clc
    adc #>cache
    pha
    lda PTR
    clc
    adc #<cache
    sta PTR
    pla
    adc #0
    sta PTR+1
    lda (PTR)
    jeq @eof
    cmp #$E5
    jeq @skip
    ldy #11
    lda (PTR),y
    and #8
    jne @skip
    ; Clear the full dirent before output; preserve sector entry pointer.
    lda dest
    sta DST
    lda dest+1
    sta DST+1
    lda #0
    ldy #VFS_DIRENT_SIZE-1
:
    sta (DST),y
    dey
    bpl :-
    ldy #11
    lda (PTR),y
    tax
    and #1
    asl
    sta (DST)
    txa
    and #16
    beq :+
    lda (DST)
    ora #VFS_ATTR_DIR
    sta (DST)
:
    ldx #0
@size:
    txa
    clc
    adc #28
    tay
    lda (PTR),y
    pha
    txa
    clc
    adc #VFS_DIRENT_BYTES
    tay
    pla
    sta (DST),y
    inx
    cpx #4
    bne @size
    ldx #0
    stz dir_name_len
@base:
    txa
    tay
    lda (PTR),y
    cmp #' '
    beq @extension
    cpx #8
    beq @extension
    jsr dir_char
    inx
    bra @base
@extension:
    ldx #8
    txa
    tay
    lda (PTR),y
    cmp #' '
    beq @name_end
    lda #'.'
    jsr dir_char
@ext:
    txa
    tay
    lda (PTR),y
    cmp #' '
    beq @name_end
    jsr dir_char
    inx
    cpx #11
    bne @ext
@name_end:
    lda dir_name_len
    jeq corrupt
    ldy #VFS_DIRENT_LEN
    sta (DST),y
    inc dir_index
    lda #VFS_DIRENT_SIZE
    sta done
    bra @success
@skip:
    inc dir_index
    lda dir_index
    and #15
    jne @entry
    jmp @next
@eof:
    lda #224
    sta dir_index
@success:
    lda #0
@report:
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
dir_char:
    pha
    lda dir_name_len
    clc
    adc #VFS_DIRENT_NAME
    tay
    pla
    sta (DST),y
    inc dir_name_len
    rts
