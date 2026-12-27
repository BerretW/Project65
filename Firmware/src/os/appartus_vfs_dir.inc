; Native directory descriptor operations. Same public FD pool and request ABI.
vfs_opendir:
    LDA vfs_hdr+VFS_REQ_FLAGS
    jne einval
    JMP vfs_open_path

; X = native volume; fd_tmp allocated, os_ptr stripped by _vfs_path.
dir_open:
    TXA
    BNE @sd
    LDA vfs_len
    jne einval                  ; RAM has a flat root
    JSR _rd_check
    BCS @corrupt
    LDX fd_tmp
    JSR _fd_setptr
    LDA #FDT_RAM_DIR
    STA (fio_ptr)
    LDY #3                     ; directory cursor
    LDA #0
    STA (fio_ptr),Y
    BRA @opened
@sd:
    LDA #$FF
    STA sd_fat
    LDX vfs_len
    LDA #43
    JSR _sd_open
    jcs sd_error
    LDX fd_tmp
    STX sd_owner
    JSR _fd_setptr
    LDA #FDT_SD_DIR
    STA (fio_ptr)
@opened:
    JSR request
    LDA fd_tmp
    STA (os_ptr)
    LDA #0
    CLC
    RTS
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
    LDA #0
    LDY #VFS_DIRENT_SIZE-1
:
    STA (rd_dst),Y
    DEY
    BPL :-
    LDA (fio_ptr)
    CMP #FDT_SD_DIR
    BEQ @sd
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
    BRA @result
@sd:
    JSR _sd_readdir
    BCS @io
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
    PHA
    LDA vfs_hdr+VFS_REQ_COUNT
    STA rd_size_lo
    LDA vfs_hdr+VFS_REQ_COUNT+1
    STA rd_size_hi
    PLA
    RTS
@invalid:
    LDA #VFS_ERR_INVALID
    RTS
@io:
    LDA #VFS_ERR_IO
    RTS
