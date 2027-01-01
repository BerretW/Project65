; appartus_vfs.asm - OS_VFS native read access (docs/p65/VFS_ABI.md)
;
; OPEN/READ/CLOSE/ABORT for the SD card and the RAMDisk. Descriptors are the
; ones of appartus_fileio.asm, the backends are the existing SD and RAMDisk
; routines. The path classifier is shared with XLOAD.

.setcpu "65C02"
.smart on
.macpack longbranch
.include "appartus_features.inc"
.include "../kernel_api.inc"

.export _vfs
.import _flash_vfs
.export _vfs_legacy
.segment "CODE"
_vfs:
    JMP _flash_vfs
.export _vfs_path

.importzp os_ptr, rd_dst, rd_size_lo, rd_size_hi, fd_tmp, fio_ptr
.import _fd_alloc, _fd_file, _fd_setptr, _fd_user, _fd_close, _fgetc
.import _rdw_open, _rdw_write, _rd_dir_next, _rd_check, _rd_name_valid
.import _rd_find, _rd_del
.importzp MSG_BUSY, MSG_NOTFOUND
.import _rd_rename
.importzp rd_idx
.import _fd_abort

FDT_FILE = 2                    ; as in appartus_fileio.asm
FDT_SD   = 3
FDT_SD_WRITE = 4
FDT_PROVIDER = 5
FDT_RAM_WRITE = 6
FDT_RAM_DIR = 7
FDT_SD_DIR = 8
VOL_RAM  = 0
VOL_SD   = 1

KERNEL_SCRATCH
vfs_colon: .res 1
vfs_len:   .res 1               ; path length, then backend name length
vfs_op:    .res 1
vfs_req:   .res 2               ; caller's request
vfs_hdr:   .res 8               ; copy of fd, flags, path, buffer, count
rename_vol: .res 1

.segment "CODE"

; X = operation, A/Y = request.
_vfs_legacy:
    CPX #VFS_OP_WORKSPACE
    jeq provider_workspace
    ; Registration record is in the caller's own mapped module bank.
    INC prov_busy               ; Z=1 if no provider is active; keeps A/X/Y
    DEC prov_busy
    BEQ :+
    JMP ebusy
:
    CPX #VFS_OP_REGISTER
    BCC :+
    CPX #VFS_OP_UNREGISTER+1
    jcc provider_register       ; also provider_unregister
:
    STA os_ptr
    STY os_ptr+1
    STA vfs_req
    STY vfs_req+1
    STX vfs_op
    JSR page_ok
    BCS einval
    LDY #VFS_REQ_RESERVED
    LDA (os_ptr),Y
    BNE einval
    LDY #7
@copy:
    LDA (os_ptr),Y
    STA vfs_hdr,Y
    DEY
    BPL @copy
    LDA vfs_op
    CMP #VFS_OP_ABORT+1
    BCC :+
    CMP #VFS_OP_MKDIR
    BEQ @directory
    CMP #VFS_OP_RMDIR
    BNE eunsupported_op
@directory:
    JMP vfs_directory_change
:

    ASL A
    TAX
    JMP (vfs_table,X)
eunsupported_op:
    LDA #VFS_ERR_UNSUPPORTED
    BRA fail

einval:
    LDA #VFS_ERR_INVALID
    BRA fail
ebadf:
    LDA #VFS_ERR_BADF
    BRA fail
ebusy:
    LDA #VFS_ERR_BUSY
fail:
    SEC
    RTS

vfs_close:
    LDX vfs_hdr
    JSR _fd_user
    BCS ebadf
    CMP #FDT_FILE
    BCC ebadf                   ; free or a device
    CMP #FDT_PROVIDER
    jeq provider_close
    LDY vfs_op
    CPY #VFS_OP_ABORT
    BEQ @abort
    CMP #FDT_RAM_WRITE
    BEQ @ram_finish
    JSR _fd_close
    BRA @result
@ram_finish:                    ; returns the writer's own error code
    JSR _fd_close
    BCC @ok
    RTS
@abort:
    JSR _fd_abort
@result:
    BCS @io
@ok:
    LDA #0
    RTS                         ; C=0
@io:
    LDA #VFS_ERR_IO
    RTS                         ; C=1: the descriptor is kept

; to_* labels are branch trampolines, shared to save long-branch bytes. Keep
; them between routines: any non-@ symbol ends the cheap-label scope.
to_popen_a:
    JMP provider_open

vfs_open:
    LDA vfs_hdr+VFS_REQ_FLAGS
    CMP #VFS_OPEN_READ
    BEQ vfs_open_path
    AND #<~VFS_OPEN_TRUNCATE
    CMP #(VFS_OPEN_WRITE | VFS_OPEN_CREATE)
    BEQ vfs_open_path
    AND #$F2                    ; WRITE without unknown bits?
    CMP #$02
    jne einval
    BRA eunsupported_op
vfs_delete:
    LDA vfs_hdr+VFS_REQ_FLAGS
    jne einval
    JSR vfs_source_path
    BCC @native
    CMP #VFS_ERR_VOLUME
    BEQ to_popen_a
    JMP fail
@native:
    JSR _rd_find
    BCS @ram_error
    JSR _rd_del
    BCC @ok
@ram_error:
    LDA #VFS_ERR_NOT_FOUND
    CPX #MSG_NOTFOUND
    BEQ @error
    LDA #VFS_ERR_BUSY
    CPX #MSG_BUSY
    BEQ @error
    LDA #VFS_ERR_CORRUPT
@error:
    JMP fail
@ok:
    JMP pv_ok
vfs_source_path:
    JSR load_path
    JMP _vfs_path

vfs_open_path:
    JSR vfs_source_path
    BCC :+
    CMP #VFS_ERR_VOLUME
    BEQ to_popen_a
    JMP fail
:
    PHA                         ; volume
    JSR _fd_alloc               ; fd_tmp = free descriptor; keeps os_ptr
    PLA                         ; keeps C
    jcs ebusy
    LDY vfs_op
    CPY #VFS_OP_OPENDIR
    jeq dir_open                ; A = volume
    LDA vfs_hdr+VFS_REQ_FLAGS
    CMP #VFS_OPEN_READ
    BEQ :+
    JSR _rdw_open
    jcs fail
    LDY #FDT_RAM_WRITE
    JSR fd_claim
    jmp @opened
:
    JSR _fd_file
    jcs fail
@opened:
vfs_opened:
    LDA fd_tmp
vfs_return_fd:                  ; A = descriptor stored in request byte 0
    STA (vfs_req)
    LDA #0
    CLC
    RTS

; flags=0, destination is a separate NUL-terminated full path.
vfs_rename:
    LDA vfs_hdr+VFS_REQ_FLAGS
    ORA vfs_hdr+VFS_REQ_COUNT+1
    BNE to_inv_ren
    LDY vfs_hdr+VFS_REQ_COUNT
    BEQ @bad
    CPY #VFS_PATH_MAX+2
    BCS @bad
    JSR load_buffer
    JSR page_ok
    BCS @bad
    DEY
    LDA (os_ptr),Y
    BNE @bad
@check:
    DEY
    BMI @bad
    LDA (os_ptr),Y
    BEQ @bad
    CPY #0
    BNE @check
    JSR _vfs_path
    BCC @target
    CMP #VFS_ERR_VOLUME
    BNE @error
    LDA #2                     ; external filesystem provider
@target:
    STA rename_vol
    LDA os_ptr
    STA rd_dst
    LDA os_ptr+1
    STA rd_dst+1
    JSR vfs_source_path
    BCC @native
    CMP #VFS_ERR_VOLUME
    BNE @error
    LDA rename_vol
    CMP #2
    BEQ to_popen_b
    BRA @bad
@native:
    CMP rename_vol
    BNE @bad
    JMP _rd_rename
@bad:
    LDA #VFS_ERR_INVALID
@error:
    JMP fail

to_inv_ren:
    JMP einval
to_popen_b:
    JMP provider_open

; Zero the request's done field; os_ptr = request.
clear_done:
    LDY #VFS_REQ_DONE
    LDA #0
    STA (os_ptr),Y
    INY
    STA (os_ptr),Y
    RTS

vfs_stat:
    ; The request is already validated. Clear done before any failure.
    JSR clear_done
    LDA vfs_hdr+VFS_REQ_FLAGS
    BNE to_inv_ren
    LDA vfs_hdr+VFS_REQ_COUNT+1
    BNE :+
    LDA vfs_hdr+VFS_REQ_COUNT
    CMP #VFS_DIRENT_SIZE
    BCC to_inv_ren
:
    LDA vfs_hdr+VFS_REQ_BUFFER
    STA rd_dst
    CLC
    ADC vfs_hdr+VFS_REQ_COUNT
    TAY
    LDA vfs_hdr+VFS_REQ_BUFFER+1
    STA rd_dst+1
    ADC vfs_hdr+VFS_REQ_COUNT+1
    BCS to_inv_ren
    CMP #$80
    BCC :+
    BNE to_inv_ren
    CPY #0
    BNE to_inv_ren
:
    LDA rd_dst+1
    CMP #2
    BCC to_inv_ren
    JSR vfs_source_path
    BCC @native
    CMP #VFS_ERR_VOLUME
    BEQ to_popen_b
    JMP fail
@native:
    PHA
    JSR clear_dirent
    PLA
    LDA vfs_len
    BEQ @ram_root
    JSR _rd_find
    BCS @ram_error
    LDA rd_idx
    JSR _rd_dir_next
    jcs fail
    BRA stat_ok
@ram_root:
    JSR _rd_check
    BCS @ram_error
    BRA @root
@ram_error:
    LDA #VFS_ERR_NOT_FOUND
    CPX #MSG_NOTFOUND
    BEQ :+
    LDA #VFS_ERR_CORRUPT
:
    JMP fail
@root:
    LDA #VFS_ATTR_DIR
    STA (rd_dst)
stat_ok:
    JSR load_buffer
    LDY #VFS_DIRENT_LEN
    LDA (os_ptr),Y
    CMP #VFS_PATH_MAX+1
    BCS @bad
    BNE @name
    LDA (os_ptr)
    AND #VFS_ATTR_DIR
    BEQ @bad
    LDA #0
@name:
    CLC
    ADC #VFS_DIRENT_NAME
    TAY
    LDA (os_ptr),Y
    BNE @bad
    LDY #VFS_REQ_DONE
    LDA #VFS_DIRENT_SIZE
    STA (vfs_req),Y
    JMP pv_ok
@bad:
    LDA #VFS_ERR_IO
    JMP fail

.segment "CODE"

vfs_seek:
    JSR clear_done
    LDA vfs_hdr+VFS_REQ_FLAGS
    BNE @invalid
    LDX vfs_hdr
    JSR _fd_user
    BCS @badf
    CMP #FDT_PROVIDER
    BEQ to_transfer
    CMP #FDT_FILE
    BNE @badf
    LDY #VFS_REQ_OFFSET+2
    LDA (os_ptr),Y
    INY
    ORA (os_ptr),Y
    BNE @invalid
    LDY #VFS_REQ_OFFSET
    LDA (os_ptr),Y
    TAX
    INY
    LDA (os_ptr),Y
    STA fd_tmp
    LDY #5
    LDA (fio_ptr),Y
    STX rd_size_lo
    CMP rd_size_lo
    INY
    LDA (fio_ptr),Y
    SBC fd_tmp
    BCC @invalid
@valid:
    LDA fd_tmp
    LDY #4
    STA (fio_ptr),Y
    DEY
    TXA
    STA (fio_ptr),Y
    JMP pv_ok
@invalid:
    JMP einval
@badf:
    JMP ebadf

to_transfer:
    JMP provider_transfer

vfs_read:
vfs_write:
vfs_transfer:
    JSR reset_remaining         ; done = count - rd_size on every exit
    LDX vfs_hdr
    JSR _fd_user
    BCS @badf
    CMP #FDT_PROVIDER
    BEQ to_transfer
    LDY vfs_op
    CPY #VFS_OP_READDIR
    BNE :+
    CMP #FDT_RAM_DIR
    BEQ @buffer
    BRA @badf
:
    CPY #VFS_OP_WRITE
    BNE @reading
    CMP #FDT_RAM_WRITE
    BEQ @buffer
    BRA @badf
@reading:
    CMP #FDT_FILE
    BEQ @buffer
@badf:
    LDA #VFS_ERR_BADF
    BRA @refused
@buffer:                        ; [buffer, buffer+count) in fixed RAM?
    CLC
    LDA vfs_hdr+VFS_REQ_BUFFER
    STA rd_dst
    ADC rd_size_lo
    TAY
    LDA vfs_hdr+VFS_REQ_BUFFER+1
    STA rd_dst+1
    ADC rd_size_hi
    BCS @range
    CPY #1                      ; C=1 if the end is past $8000
    SBC #$80
    BCS @range
    LDA #1
    CMP rd_dst+1
    BCC @valid
@range:
    LDA #VFS_ERR_INVALID
@refused:
    JMP @end
@valid:
    LDA vfs_op
    CMP #VFS_OP_READDIR
    BNE :+
    JSR dir_read
    JMP @end
:
    CMP #VFS_OP_WRITE
    BNE :+
    BRA @ram_write              ; only RAM:/ writers exist
:

@byte:
    LDA rd_size_lo
    ORA rd_size_hi
    BEQ @end                    ; A=0
    LDX vfs_hdr
    JSR _fgetc
    BCS @stop
    STA (rd_dst)
    INC rd_dst
    BNE :+
    INC rd_dst+1
:
    LDA rd_size_lo
    BNE :+
    DEC rd_size_hi
:
    DEC rd_size_lo
    BRA @byte
@stop:
    TAX                         ; 0 at the end of the file
    BEQ @end
    LDA #VFS_ERR_IO             ; the session has been released
    BRA @end
@ram_write:
    JSR _rdw_write
    BCS @ram_failed
    STZ rd_size_lo
    STZ rd_size_hi
    BRA @end
@ram_failed:
    JSR reset_remaining
    BRA @end
@end:
    TAX
    SEC
    LDA vfs_hdr+VFS_REQ_COUNT
    SBC rd_size_lo
    LDY #VFS_REQ_DONE
    STA (vfs_req),Y
    LDA vfs_hdr+VFS_REQ_COUNT+1
    SBC rd_size_hi
    INY
    STA (vfs_req),Y
    TXA
    CMP #1                      ; C=1 for an error
    RTS

eunsupported:
    LDA #VFS_ERR_UNSUPPORTED
    JMP fail

.include "appartus_vfs_dir.inc"
.include "appartus_vfs_provider.inc65"

.segment "CODE"
; os_ptr = the request's path or buffer word.
load_path:
    LDX #VFS_REQ_PATH
    BRA load_ptr
load_buffer:
    LDX #VFS_REQ_BUFFER
load_ptr:
    LDA vfs_hdr,X
    STA os_ptr
    LDA vfs_hdr+1,X
    STA os_ptr+1
    RTS

; rd_size = the requested count. Keeps A.
reset_remaining:
    LDX vfs_hdr+VFS_REQ_COUNT
    STX rd_size_lo
    LDX vfs_hdr+VFS_REQ_COUNT+1
    STX rd_size_hi
    RTS

; A record of zeros at rd_dst.
clear_dirent:
    LDA #0
    LDY #VFS_DIRENT_SIZE-1
:
    STA (rd_dst),Y
    DEY
    BPL :-
    RTS

; Descriptor fd_tmp becomes type Y.
fd_claim:
    LDX fd_tmp
    JSR _fd_setptr
    TYA
    STA (fio_ptr)
    RTS

; Directory mutation is a handle-free path operation. RAM is flat; providers
; may implement the operation or return UNSUPPORTED.
vfs_directory_change:
    LDA vfs_hdr+VFS_REQ_FLAGS
    jne einval
    JSR vfs_source_path
    BCC @native
    CMP #VFS_ERR_VOLUME
    jeq provider_open
    JMP fail
@native:
    JMP eunsupported_op

.segment "RODATA"
; Indexed by operation * 2; VFS_OP_REGISTER and above are handled earlier.
vfs_table:
    .word vfs_open, vfs_close, vfs_read, vfs_write
    .word vfs_seek
    .word vfs_opendir, vfs_read
    .word vfs_stat
    .word vfs_delete
    .word vfs_rename
    .word eunsupported, eunsupported, vfs_close
.assert VFS_OP_CLOSE = 1 && VFS_OP_READ = 2 && VFS_OP_WRITE = 3 && VFS_OP_SEEK = 4, error, "VFS table order"
.assert VFS_OP_OPENDIR = 5 && VFS_OP_READDIR = 6 && VFS_OP_STAT = 7, error, "VFS table order"
.assert VFS_OP_DELETE = 8 && VFS_OP_RENAME = 9 && VFS_OP_ABORT = 12, error, "VFS table order"

.segment "CODE"

; C=1 unless os_ptr is in $0200-$7EFF, so that a request or a path of up to
; VFS_PATH_MAX+1 bytes starting there stays in fixed RAM.
page_ok:
    LDA os_ptr+1
    SEC
    SBC #2
    CMP #$7D
    RTS

; os_ptr = NUL-terminated path. C=0: A = VOL_RAM, os_ptr and X/vfs_len = bare
; RAMDisk name. C=1: A = VFS_ERR_*. EEn: paths never reach this routine.
_vfs_path:
    JSR page_ok                 ; never read the I/O page or the ROM
    BCS @invalid
    STZ vfs_colon
    LDY #0
@scan:
    LDA (os_ptr),Y
    BEQ @end
    CMP #':'
    BNE :+
    STA vfs_colon
:
    INY
    CPY #VFS_PATH_MAX+1
    BNE @scan
@invalid:
    LDA #VFS_ERR_INVALID
    SEC
    RTS
@end:
    STY vfs_len
    LDX #0
    JSR prefix                  ; "RAM:/"
    BCC @legacy
    JSR strip
    TAY
    BNE @ram_nonempty
    LDA vfs_op
    CMP #VFS_OP_OPENDIR
    BEQ @ram_root
    CMP #VFS_OP_STAT
    BNE @invalid
@ram_root:
    LDA #VOL_RAM
    BRA @done
@ram_nonempty:
    BRA @legacy_length
@legacy:
    LDA vfs_colon
    BEQ @legacy_length
    LDA #VFS_ERR_VOLUME         ; FD0:, IDE0: and others are reserved
    SEC
    RTS
@legacy_length:
    JSR _rd_name_valid
    BCS @invalid
    LDA #VOL_RAM
@done:
    LDX vfs_len
    CLC
    RTS

; C=1 if the path starts with the prefix at prefixes+X (ignoring case);
; Y = its length.
prefix:
    LDY #0
@next:
    LDA prefixes,X
    EOR (os_ptr),Y
    AND #$DF
    BNE @no
    LDA prefixes,X
    INX
    INY
    CMP #'/'
    BNE @next
    RTS                         ; C=1
@no:
    CLC
    RTS

; Drop Y bytes from the start of the path. A = remaining length.
strip:
    TYA
    CLC
    ADC os_ptr
    STA os_ptr
    BCC :+
    INC os_ptr+1
:
    TYA
    EOR #$FF
    SEC
    ADC vfs_len
    STA vfs_len
    RTS

.segment "RODATA"
prefixes:
    .byte "RAM:/"
