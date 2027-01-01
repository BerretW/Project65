; FLASHTST.P65: destructive only if user selects F (quick format).
; T: tests only two new filenames and removes them on success.
; Fixed RAM scratch follows existing VFS test conventions.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"
REQ=$1800
PATH=$1810
NEWPATH=$1840
BUF=$1900
CONTROL=$63
.segment "HEADER"
.res 64,0
.segment "CODE"
start:
    stz active
    stz formatted
    OS_PRINTLN banner
    OS_PRINTLN prompt
    jsr ROM_GETC
    cmp #'F'
    jeq @format
    cmp #'T'
    jeq @start
    OS_PRINTLN cancelled
    clc
    rts
@format:
    OS_PRINTLN warning
    jsr ROM_GETC
    cmp #'Y'
    jne cancel
    OS_PRINTLN formatting
    ldx #0
    lda #$A5
    ldy #$5A
    jsr OS_IFACE_CALL
    .byte CONTROL,1
    jcs fail
    inc formatted
    jsr empty_root
    jcs fail
    OS_PRINTLN format_ok
    OS_PRINTLN tail_start
    ldx #1
    lda #$A5
    ldy #$5A
    jsr OS_IFACE_CALL
    .byte CONTROL,1
    jcs fail
    OS_PRINTLN tail_ok
@start:
    ; Do not overwrite or rename an existing user's test-name file.
    lda #0
    jsr copy_path
    jsr absent
    jcs fail
    lda #1
    jsr copy_path
    jsr absent
    jcs fail
    lda #0
    jsr copy_path
    lda #$A5
    sta seed
    lda #20
    sta chunks
    OS_PRINTLN writing
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    jsr open_file
    jcs fail
    jsr write_payload
    jcs fail
    jsr close_file
    jcs fail
    jsr verify_payload
    jcs fail
    OS_PRINTLN write_ok

    ; Verify CREATE refuses an existing file without truncation.
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    jsr open_file
    jcc mismatch
    cmp #VFS_ERR_EXISTS
    jne fail
    OS_PRINTLN exists_ok

    ; Stage replacement, abort it, and verify original survived.
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    jsr open_file
    jcs fail
    lda #$5A
    sta seed
    stz chunk
    jsr fill_pattern
    jsr write_full
    jcs fail
    jsr abort_file
    jcs fail
    lda #$A5
    sta seed
    jsr verify_payload
    jcs fail
    OS_PRINTLN abort_ok

    ; Intentional shorter replacement proving truncate and COW.
    lda #$3C
    sta seed
    lda #3
    sta chunks
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    jsr open_file
    jcs fail
    jsr write_payload
    jcs fail
    jsr close_file
    jcs fail
    jsr verify_payload
    jcs fail
    OS_PRINTLN replace_ok

    ; Rename through the kernel VFS (volume-qualified paths).
    jsr clear
    jsr path_req
    lda #<NEWPATH
    sta REQ+VFS_REQ_BUFFER
    lda #>NEWPATH
    sta REQ+VFS_REQ_BUFFER+1
    ldx #0
@name:
    lda name1,x
    sta NEWPATH,x
    inx
    cmp #0
    jne @name
    stx REQ+VFS_REQ_COUNT
    ldx #VFS_OP_RENAME
    jsr call
    jcs fail
    jsr absent
    jcs fail
    lda #1
    jsr copy_path
    jsr verify_payload
    jcs fail
    OS_PRINTLN rename_ok

    ; STAT exact final byte length, then DELETE and verify absence.
    jsr clear
    jsr path_req
    jsr output_dirent
    ldx #VFS_OP_STAT
    jsr call
    jcs fail
    lda REQ+VFS_REQ_DONE
    cmp #VFS_DIRENT_SIZE
    jne mismatch
    lda REQ+VFS_REQ_DONE+1
    jne mismatch
    lda BUF+VFS_DIRENT_BYTES
    cmp #17
    jne mismatch
    lda BUF+VFS_DIRENT_BYTES+1
    cmp chunks
    jne mismatch
    lda BUF+VFS_DIRENT_BYTES+2
    ora BUF+VFS_DIRENT_BYTES+3
    jne mismatch
    OS_PRINTLN stat_ok
    jsr clear
    jsr path_req
    ldx #VFS_OP_DELETE
    jsr call
    jcs fail
    jsr absent
    jcs fail
    OS_PRINTLN delete_ok
    lda formatted
    jeq @success
    jsr empty_root
    jcs fail
@success:
    OS_PRINTLN passed
    clc
    rts
cancel:
    OS_PRINTLN cancelled
    clc
    rts
mismatch:
    lda #VFS_ERR_IO
fail:
    sta failure
    lda active
    jeq @print
    jsr abort_file
@print:
    OS_PRINT fail_msg
    lda failure
    jsr ROM_PRINTHEX
    jsr ROM_PUTNL
    SEC
    RTS

; Full pages with a different byte per position/page, plus 17 bytes.
write_payload:
    stz chunk
@loop:
    jsr fill_pattern
    jsr write_full
    jcs @end
    inc chunk
    lda chunk
    cmp chunks
    jne @loop
    jsr fill_pattern
    lda #17
    ldy #0
    ldx #VFS_OP_WRITE
    jmp transfer
@end:
    rts
write_full:
    lda #0
    ldy #1
    ldx #VFS_OP_WRITE
    jmp transfer
fill_pattern:
    ldx #0
@loop:
    txa
    eor chunk
    eor seed
    sta BUF,x
    inx
    jne @loop
    rts
verify_payload:
    lda #VFS_OPEN_READ
    jsr open_file
    jcs @end
    stz chunk
@loop:
    lda #0
    ldy #1
    ldx #VFS_OP_READ
    jsr transfer
    jcs @end
    ldx #0
@compare:
    txa
    eor chunk
    eor seed
    cmp BUF,x
    jne @bad
    inx
    jne @compare
    inc chunk
    lda chunk
    cmp chunks
    jne @loop
    lda #17
    ldy #0
    ldx #VFS_OP_READ
    jsr transfer
    jcs @end
    ldx #0
@tail:
    txa
    eor chunk
    eor seed
    cmp BUF,x
    jne @bad
    inx
    cpx #17
    jne @tail
    jsr setup_transfer
    lda #1
    sta REQ+VFS_REQ_COUNT
    ldx #VFS_OP_READ
    jsr call
    jcs @end
    lda REQ+VFS_REQ_DONE
    ora REQ+VFS_REQ_DONE+1
    jne @bad
    ; Seek back over a page boundary and check two bytes.
    jsr clear
    lda fd
    sta REQ
    lda #$FF
    sta REQ+VFS_REQ_OFFSET
    ldx #VFS_OP_SEEK
    jsr call
    jcs @end
    lda #2
    ldy #0
    ldx #VFS_OP_READ
    jsr transfer
    jcs @end
    lda #$FF
    eor seed
    cmp BUF
    jne @bad
    lda #1
    eor seed
    cmp BUF+1
    jne @bad
    jmp close_file
@bad:
    lda #VFS_ERR_IO
    sec
@end:
    rts
; A/Y count, X operation. Check done exactly equals requested.
transfer:
    sta wanted
    sty wanted+1
    stx transfer_op
    jsr setup_transfer
    lda wanted
    sta REQ+VFS_REQ_COUNT
    lda wanted+1
    sta REQ+VFS_REQ_COUNT+1
    ldx transfer_op
    jsr call
    jcs @end
    lda REQ+VFS_REQ_DONE
    cmp wanted
    jne @bad
    lda REQ+VFS_REQ_DONE+1
    cmp wanted+1
    jne @bad
    clc
@end:
    rts
@bad:
    lda #VFS_ERR_IO
    sec
    rts
setup_transfer:
    jsr clear
    lda fd
    sta REQ
    lda #<BUF
    sta REQ+VFS_REQ_BUFFER
    lda #>BUF
    sta REQ+VFS_REQ_BUFFER+1
    rts
open_file:
    pha
    jsr clear
    pla
    sta REQ+VFS_REQ_FLAGS
    jsr path_req
    ldx #VFS_OP_OPEN
    jsr call
    jcs @end
    lda REQ
    sta fd
    inc active
@end:
    rts
absent:
    lda #VFS_OPEN_READ
    jsr open_file
    jcc @bad
    cmp #VFS_ERR_NOT_FOUND
    jne @err
    clc
    rts
@bad:
    jsr close_file
    lda #VFS_ERR_EXISTS
@err:
    sec
    rts
empty_root:
    lda #2
    jsr copy_path
    jsr clear
    jsr path_req
    ldx #VFS_OP_OPENDIR
    jsr call
    jcs @end
    lda REQ
    sta fd
    inc active
    jsr setup_transfer
    jsr output_dirent
    ldx #VFS_OP_READDIR
    jsr call
    jcs @end
    lda REQ+VFS_REQ_DONE
    ora REQ+VFS_REQ_DONE+1
    jne @bad
    jmp close_file
@bad:
    lda #VFS_ERR_IO
    sec
@end:
    rts
output_dirent:
    lda #<BUF
    sta REQ+VFS_REQ_BUFFER
    lda #>BUF
    sta REQ+VFS_REQ_BUFFER+1
    lda #VFS_DIRENT_SIZE
    sta REQ+VFS_REQ_COUNT
    rts
close_file:
    ldx #VFS_OP_CLOSE
    jmp finish
abort_file:
    ldx #VFS_OP_ABORT
finish:
    phx
    jsr clear
    lda fd
    sta REQ
    plx
    jsr call
    jcs @end
    stz active
@end:
    rts
path_req:
    lda #<PATH
    sta REQ+VFS_REQ_PATH
    lda #>PATH
    sta REQ+VFS_REQ_PATH+1
    rts
copy_path:
    tax
    lda names_lo,x
    sta OS_ZP_OSPTR
    lda names_hi,x
    sta OS_ZP_OSPTR+1
    ldy #0
@copy:
    lda (OS_ZP_OSPTR),y
    sta PATH,y
    iny
    cmp #0
    jne @copy
    rts
clear:
    ldx #VFS_REQ_SIZE-1
@clear:
    stz REQ,x
    dex
    jpl @clear
    rts
call:
    lda #<REQ
    ldy #>REQ
    jmp OS_VFS

fd:.byte 0
active:.byte 0
formatted:.byte 0
failure:.byte 0
wanted:.word 0
transfer_op:.byte 0
seed:.byte 0
chunk:.byte 0
chunks:.byte 0
names_lo:.byte <name0,<name1,<root
names_hi:.byte >name0,>name1,>root
name0:.asciiz "FLASH:/SPITEST.BIN"
name1:.asciiz "FLASH:/SPIREN.BIN"
root:.asciiz "FLASH:/"
banner:.asciiz "P65 FLASHFS ACCEPTANCE - W25Q64 / CS0"
prompt:.asciiz "F = format first, T = test existing volume, other = cancel"
warning:.asciiz "FORMAT FLASH: ALL FILES LOST. Y = confirm"
formatting:.asciiz "Formatting and verifying directory..."
cancelled:.asciiz "Cancelled"
format_ok:.asciiz "PASS: FORMAT / EMPTY ROOT"
tail_start:.asciiz "Testing final physical sector 7FF000..."
tail_ok:.asciiz "PASS: LAST SECTOR ERASE / LAST PAGE PROGRAM / ERASE"
writing:.asciiz "Writing 5137 bytes (crosses page and sector boundaries)..."
write_ok:.asciiz "PASS: CREATE / WRITE / READ / EOF / SEEK"
exists_ok:.asciiz "PASS: CREATE EXISTING REFUSED"
abort_ok:.asciiz "PASS: ABORT preserves original"
replace_ok:.asciiz "PASS: REPLACE (785 bytes) / READ / EOF"
rename_ok:.asciiz "PASS: RENAME / OLD NAME ABSENT / READ"
stat_ok:.asciiz "PASS: STAT exact length"
delete_ok:.asciiz "PASS: DELETE / ABSENT"
passed:.asciiz "FLASHTST PASS"
fail_msg:.asciiz "FLASHTST FAIL: "
