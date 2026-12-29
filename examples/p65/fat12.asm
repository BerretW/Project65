; FAT12.P65: root filesystem for standard 1.44 MB floppy, read/write.
; No private fixed-RAM address: transient block I/O uses VFS workspace.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
PTR = OS_ZP_OSPTR
DST = OS_ZP_RDSRC
IFACE = $61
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
    jeq open
    cmp #VFS_OP_MKDIR
    bcs unsupported
    cmp #VFS_OP_OPENDIR
    jeq opendir
    cmp #VFS_OP_DELETE
    jeq delete_path
    cmp #VFS_OP_STAT
    jeq stat_path
    cmp #VFS_OP_RENAME
    jeq delete_path
    lda active
    beq badfd
    lda (PTR)
    cmp #1
    bne badfd
    lda operation
    cmp #VFS_OP_CLOSE
    beq finish
    cmp #VFS_OP_ABORT
    beq close
    cmp #VFS_OP_WRITE
    bne :+
    lda active
    cmp #3
    bne badfd
    jmp write_file
:
    cmp #VFS_OP_READDIR
    jeq readdir
    cmp #VFS_OP_SEEK
    jeq seek
    cmp #VFS_OP_READ
    bne unsupported
    lda active
    cmp #1
    bne badfd
    jmp read
finish:
    lda active
    cmp #3
    jeq finish_write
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
    sta open_flags
    cmp #VFS_OPEN_READ
    beq open_path
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    beq open_path
    cmp #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    beq open_path
    jmp invalid
delete_path:
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    jne invalid
    lda #VFS_OPEN_TRUNCATE
    sta open_flags
    bra open_path
stat_path:
    lda active
    jne busy
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    jne invalid
    jsr dir_args
    jcs error
    jsr request_ptr
    bra open_path
opendir:
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    jne invalid
open_path:
    lda active
    bne busy
    stz stat_root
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
    ; A 12.3 path occupies at most 18 bytes including NUL.
    cmp #$7F
    bne :+
    cpx #$EF
    jcs invalid
:
    lda operation
    cmp #VFS_OP_OPENDIR
    beq @dir
    cmp #VFS_OP_STAT
    bne @file
    ldy #1
    lda (PTR),y
    bne @file
@dir:
    lda (PTR)
    cmp #'/'
    jne invalid
    ldy #1
    lda (PTR),y
    jne not_found
    inc stat_root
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
    jsr geometry
    jcs error
    lda cache+$1FE
    cmp #$55
    jne corrupt
    lda cache+$1FF
    cmp #$AA
    jne corrupt
    lda operation
    cmp #VFS_OP_STAT
    bne :+
    ; A root path was distinguished before parsing a filename.
    lda stat_root
    jne stat_root_record
    bra @scan_root
:
    cmp #VFS_OP_OPENDIR
    bne :+
    jsr root_begin
    jsr request_ptr
    lda #1
    sta (PTR)
    lda #2
    sta active
    jmp ok
:
@scan_root:
    jsr find_name
    bcc @found
    cmp #VFS_ERR_NOT_FOUND
    jeq path_missing
    jmp error
@found:
    lda operation
    cmp #VFS_OP_STAT
    jeq dir_record
    ldy #11
    lda (PTR),y
    and #16
    jne not_found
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
    ; Refuse sizes larger than the geometry data region.
    lda left+2
    cmp max_size+1
    bcc @size_ok
    jne corrupt
    lda left+1
    cmp max_size
    bcc @size_ok
    jne corrupt
    lda left
    jne corrupt
@size_ok:
    lda open_flags
    cmp #VFS_OPEN_READ
    jne writer_existing
    lda left
    ora left+1
    ora left+2
    bne @nonempty
    lda cluster
    ora cluster+1
    jne corrupt
    bra @opened
@nonempty:
    jsr clear_seen
    jsr mark_cluster
    jcs error
@opened:
    ldx #4
@remember:
    lda cluster,x               ; cluster followed by 3 byte left
    sta origin,x
    dex
    bpl @remember
    stz loaded
    stz cluster_sector
    stz offset
    stz offset+1
    stz failed
    jsr request_ptr
    lda #1
    sta (PTR)
    sta active
    jmp ok

find_name:
    jsr root_begin
@root:
    lda dir_index
    cmp root_limit
    bcs @missing
    jsr root_get
    bcs @done
    lda (PTR)
    beq @missing
    cmp #$E5
    beq @skip
    ldy #11
    lda (PTR),y
    cmp #$0F
    beq @lfn
    and #8
    bne @skip
    jsr match_name
    bcc @done
@skip:
    jsr lfn_reset
    bra @next
@lfn:
    jsr lfn_slot
@next:
    inc dir_index
    bra @root
@missing:
    lda #VFS_ERR_NOT_FOUND
    sec
@done:
    rts

path_missing:
    lda operation
    cmp #VFS_OP_STAT
    jeq not_found
    cmp #VFS_OP_RENAME
    jeq not_found
    jmp writer_new
stat_root: .byte 0

.include "fat12_names.inc65"

; Geometry is limited to 2880 sectors, hence <3072 data clusters.
clear_seen:
    ldx #0
    lda #0
@clear:
    sta seen,x
    sta seen+128,x
    inx
    bne @clear
    rts

; Track every traversed cluster to refuse loops before returning its data.
mark_cluster:
    lda cluster+1
    cmp cluster_limit+1
    bcc @lo
    bne @bad
    lda cluster
    cmp cluster_limit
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

seek:
    lda active
    cmp #1
    jne badfd
    lda failed
    beq :+
    sec
    rts
:
    ldy #VFS_REQ_FLAGS
    lda (PTR),y
    jne invalid
    ldy #VFS_REQ_OFFSET+3
    lda (PTR),y
    jne invalid
    ; Three-byte subtraction with borrow preserved.
    ldy #VFS_REQ_OFFSET
    sec
    lda origin+2
    sbc (PTR),y
    sta seek_left
    iny
    lda origin+3
    sbc (PTR),y
    sta seek_left+1
    iny
    lda origin+4
    sbc (PTR),y
    sta seek_left+2
    jcc invalid
    ; Reset cursor only after range check; seek to EOF needs no traversal.
    ldx #2
@left:
    lda seek_left,x
    sta left,x
    dex
    bpl @left
    stz loaded
    stz cluster_sector
    lda left
    ora left+1
    ora left+2
    jeq ok
    ldy #VFS_REQ_OFFSET
    lda (PTR),y
    sta offset
    iny
    lda (PTR),y
    and #1
    sta offset+1
    lda (PTR),y
    sta count
    iny
    lda (PTR),y
    lsr
    sta count+1
    ror count
    lda origin
    sta cluster
    lda origin+1
    sta cluster+1
    jsr clear_seen
    jsr mark_cluster
    bcs @failed
@walk:
    lda count
    sec
    sbc cluster_spc
    tax
    lda count+1
    sbc #0
    bcc @at
    sta count+1
    stx count
    jsr next_cluster
    bcc @walk
@failed:
    sta failed
    jmp error
@at:
    lda count
    sta cluster_sector
    jmp ok

read:
    lda failed
    jne transfer_old_error
    jsr transfer_args
    jcs error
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
    inc cluster_sector
    lda cluster_sector
    cmp cluster_spc
    bcc :+
    stz cluster_sector
    jsr next_cluster
    jcs @failure
:
    stz offset
    stz offset+1
@data:
    jsr cluster_lba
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
transfer_report:
    pha
    jsr request_ptr
    ldy #VFS_REQ_DONE
    lda done
    sta (PTR),y
    iny
    lda done+1
    sta (PTR),y
    pla
transfer_old_error:
    cmp #1
    rts
transfer_args:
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
    clc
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

 ; Whitelist standard PC BPBs; dynamic state fits in the same one-bank
; provider. Cluster sizes and allocation bounds come only from a matched
; layout, not untrusted arbitrary BPB arithmetic. Verify block capacity too.
geometry:
    lda #<profiles
    sta DST
    lda #>profiles
    sta DST+1
    ldx #4
@profile:
    ldy #0
@match:
    lda cache+11,y
    cmp (DST),y
    jne @next
    iny
    cpy #25
    bne @match
    lda (DST),y               ; data LBA
    sta data_lba
    iny
    lda (DST),y               ; exclusive cluster limit
    sta cluster_limit
    iny
    lda (DST),y
    sta cluster_limit+1
    iny
    lda (DST),y               ; maximum size divided by 256
    sta max_size
    iny
    lda (DST),y
    sta max_size+1
    lda cache+13
    sta cluster_spc
    asl
    sta cluster_pages
    lda cache+17
    sta root_limit
    lda cache+22
    sta fat_count
    inc
    sta fat_mirror
    lda fat_count
    asl
    inc
    sta root_lba
    lda cache+21
    sta media_byte
    ; Driver geometry must agree before any filesystem writes.
    ldx #BLK_INFO
    jsr block
    jcs block_error
    lda bounce
    sta PTR
    lda bounce+1
    sta PTR+1
    ldy #0
    lda (PTR),y
    jne corrupt
    iny
    lda (PTR),y
    cmp #2
    jne corrupt
    iny
    lda (PTR),y
    cmp cache+19
    jne corrupt
    iny
    lda (PTR),y
    cmp cache+20
    jne corrupt
    iny
    lda (PTR),y
    iny
    ora (PTR),y
    jne corrupt
    clc
    rts
@next:
    clc
    lda DST
    adc #30
    sta DST
    bcc :+
    inc DST+1
:
    dex
    jne @profile
    jmp corrupt

; LBA = data + (cluster-2)*sectors/cluster + sector within cluster.
cluster_lba:
    sec
    lda cluster
    sbc #2
    sta lba
    lda cluster+1
    sbc #0
    sta lba+1
    lda cluster_spc
    cmp #2
    bne :+
    asl lba
    rol lba+1
:
    clc
    lda lba
    adc data_lba
    sta lba
    bcc :+
    inc lba+1
:
    clc
    lda lba
    adc cluster_sector
    sta lba
    bcc :+
    inc lba+1
:
    rts
; bytes 11..35 of BPB followed by data LBA, cluster limit, max size / 256
profiles:
    ; 1.44 MB: 2847 clusters
    .byte 0,2,1,1,0,2,224,0,$40,$0B,$F0,9,0,18,0,2,0,0,0,0,0,0,0,0,0
    .byte 33
    .word 2849,2847*2
    ; 360 KB: 354 clusters, 2 sectors/cluster
    .byte 0,2,2,1,0,2,112,0,$D0,2,$FD,2,0,9,0,2,0,0,0,0,0,0,0,0,0
    .byte 12
    .word 356,354*4
    ; 720 KB: 713 clusters
    .byte 0,2,2,1,0,2,112,0,$A0,5,$F9,3,0,9,0,2,0,0,0,0,0,0,0,0,0
    .byte 14
    .word 715,713*4
    ; 1.2 MB: 2371 clusters
    .byte 0,2,1,1,0,2,224,0,$60,9,$F9,7,0,15,0,2,0,0,0,0,0,0,0,0,0
    .byte 29
    .word 2373,2371*2
root_limit: .byte 0
root_lba: .byte 0
data_lba: .byte 0
fat_count: .byte 0
fat_mirror: .byte 0
media_byte: .byte 0
cluster_limit: .word 0
max_size: .word 0
cluster_spc: .byte 0
cluster_pages: .byte 0
cluster_sector: .byte 0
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
seen: .res 384,0
origin: .res 5,0
seek_left = dest              ; scratch until count is computed
cache: .res 512,0
dir_index: .byte 0
dir_name_len: .byte 0

; Root directory only, validated VFAT names with SFN fallback.
readdir:
    lda active
    cmp #2
    jne badfd
    jsr dir_args
    jcs error
    bra dir_iterate
dir_args:
    jsr transfer_args
    bcs :+
    lda count+1
    bne @valid
    lda count
    cmp #VFS_DIRENT_SIZE
    jcc invalid
@valid:
    stz done
    stz done+1
    clc
:
    rts
dir_iterate:
    lda #$FF
    sta root_cached
    jsr lfn_reset
dir_next:
    lda dir_index
    cmp root_limit
    jcs dir_eof
    jsr root_get
    jcs dir_report
    lda (PTR)
    jeq dir_eof
    cmp #$E5
    jeq dir_skip
    ldy #11
    lda (PTR),y
    cmp #$0F
    jeq dir_lfn
    and #8
    jne dir_skip
dir_record:
    ; Clear the full dirent before output; preserve sector entry pointer.
    jsr dir_clear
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
dir_size:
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
    bne dir_size
    stz dir_name_len
    jsr lfn_valid
    bcs dir_alias
    ldx #0
dir_lfn_char:
    lda lfn_text,x
    beq dir_name_end
    jsr dir_char
    inx
    bra dir_lfn_char
dir_alias:
    ldx #0
dir_base:
    txa
    tay
    lda (PTR),y
    cmp #' '
    beq dir_extension
    cpx #8
    beq dir_extension
    jsr dir_char
    inx
    bra dir_base
dir_extension:
    ldx #8
    txa
    tay
    lda (PTR),y
    cmp #' '
    beq dir_name_end
    lda #'.'
    jsr dir_char
dir_ext:
    txa
    tay
    lda (PTR),y
    cmp #' '
    beq dir_name_end
    jsr dir_char
    inx
    cpx #11
    bne dir_ext
dir_name_end:
    lda dir_name_len
    jeq corrupt
    ldy #VFS_DIRENT_LEN
    sta (DST),y
    inc dir_index
    lda #VFS_DIRENT_SIZE
    sta done
    bra dir_success
dir_skip:
    jsr lfn_reset
    bra dir_advance
dir_lfn:
    jsr lfn_slot
dir_advance:
    inc dir_index
    jmp dir_next
dir_eof:
    lda root_limit
    sta dir_index
dir_success:
    lda #0
dir_report:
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
stat_root_record:
    jsr dir_clear
    lda #VFS_ATTR_DIR
    sta (DST)
    lda #VFS_DIRENT_SIZE
    sta done
    jmp dir_success
dir_clear:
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

.include "fat12_write.inc65"
