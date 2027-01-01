; Native directory descriptor operations. Same public FD pool and request ABI.
vfs_opendir:
    LDA vfs_hdr+VFS_REQ_FLAGS
    BNE to_inv_dir
    JMP vfs_open_path

to_inv_dir:
    JMP einval

; X = native volume; fd_tmp allocated, os_ptr stripped by _vfs_path.
dir_open:
    TAX
.if P65_NATIVE_FLASH
    BNE to_inv_dir
.else
    BNE @sd
.endif
    LDA vfs_len
    BNE to_inv_dir              ; RAM has a flat root
    JSR _rd_check
    BCS @corrupt
    LDY #FDT_RAM_DIR
    JSR fd_claim
    LDY #3                     ; directory cursor
    LDA #0
    STA (fio_ptr),Y
.if .not P65_NATIVE_FLASH
    BRA @opened
@sd:
    JSR sd_begin
    LDA #43
    JSR _sd_open
    jcs sd_error
    LDY #FDT_SD_DIR
    JSR fd_claim_sd
.endif
@opened:
    JMP vfs_opened
@corrupt:
    LDA #VFS_ERR_CORRUPT
    JMP fail

; rd_dst/count validated by vfs_transfer; return A=error or zero,
; rd_size=remaining count (done=0 or one 102-byte record).
dir_read:
    LDA rd_size_hi
    BNE @clear
    LDA rd_size_lo
    CMP #VFS_DIRENT_SIZE
    BCC @invalid
@clear:
    JSR clear_dirent
.if .not P65_NATIVE_FLASH
    LDA (fio_ptr)
    CMP #FDT_SD_DIR
    BEQ @sd
.endif
    LDY #3
    LDA (fio_ptr),Y
    JSR _rd_dir_next
    BCS @ram_error
    LDY #3
    TXA
    STA (fio_ptr),Y
    LDA #VFS_DIRENT_SIZE
    CPX #$FF                   ; end-of-directory sentinel
    BNE @result
    LDA #0
.if .not P65_NATIVE_FLASH
    BRA @result
@sd:
    JSR _sd_readdir
    BCS @io
.endif
@result:
    STA rd_size_lo
    SEC
    LDA vfs_hdr+VFS_REQ_COUNT
    SBC rd_size_lo
    STA rd_size_lo
    LDA vfs_hdr+VFS_REQ_COUNT+1
    SBC #0
    STA rd_size_hi
    LDA #0
@done:
    RTS
@ram_error:
    JMP reset_remaining
@invalid:
    LDA #VFS_ERR_INVALID
    RTS
.if .not P65_NATIVE_FLASH
@io:
    LDA #VFS_ERR_IO
    RTS
.endif
