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
.if P65_NATIVE_FLASH
.import _flash_vfs
.export _vfs_legacy
.segment "CODE"
_vfs:
    JMP _flash_vfs
.endif
.if P65_ENABLE_VFS .or P65_ENABLE_EXRAM
.export _vfs_path
.endif

.if P65_ENABLE_VFS
.importzp os_ptr, rd_dst, rd_size_lo, rd_size_hi, fd_tmp, fio_ptr
.import _fd_alloc, _fd_file, _fd_setptr, _fd_user, _fd_close, _fd_live, _fgetc
.if .not P65_NATIVE_FLASH
.import _sd_open, sd_owner, sd_fat
.endif
.if P65_EXTERNAL_BASIC
.import _rdw_open, _rdw_write, _rd_dir_next, _rd_check, _rd_name_valid
.import _rd_find, _rd_del
.importzp MSG_BUSY, MSG_NOTFOUND
.if P65_EXTERNAL_SHELL
.import _rd_rename
.importzp rd_idx
.endif
.import _fd_abort
.if .not P65_NATIVE_FLASH
.import _sd_readdir
.if P65_EXTERNAL_SHELL
.import _sd_stat, _sd_dir_close, _sd_rename, _sd_seek, _sd_dir_change
.endif
.import _sd_create, _sd_replace, _sd_delete, _sd_close, _sd_write_block, sd_written
.endif
.endif
.endif
.if (.not P65_ENABLE_VFS) .and P65_ENABLE_EXRAM
.importzp os_ptr
.endif

FDT_FILE = 2                    ; as in appartus_fileio.asm
FDT_SD   = 3
FDT_SD_WRITE = 4
FDT_PROVIDER = 5
FDT_RAM_WRITE = 6
FDT_RAM_DIR = 7
FDT_SD_DIR = 8
VOL_RAM  = 0
VOL_SD   = 1

.if P65_ENABLE_VFS .or P65_ENABLE_EXRAM
KERNEL_SCRATCH
vfs_colon: .res 1
vfs_len:   .res 1               ; path length, then backend name length
.endif

.if P65_ENABLE_VFS
vfs_op:    .res 1
vfs_req:   .res 2               ; caller's request
vfs_hdr:   .res 8               ; copy of fd, flags, path, buffer, count
.if P65_EXTERNAL_SHELL
rename_vol: .res 1
.endif

; Point AX/Y-indirect accesses at the caller's request.
.macro REQUEST_STA_Y
.if P65_EXTERNAL_BASIC
    STA (vfs_req),Y
.else
    STA (os_ptr),Y
.endif
.endmacro
.macro REQUEST_PTR
.if .not P65_EXTERNAL_BASIC
    JSR request
.endif
.endmacro

.segment "CODE"

; X = operation, A/Y = request.
.if P65_NATIVE_FLASH
_vfs_legacy:
.else
_vfs:
.endif
.if P65_EXTERNAL_BASIC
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
.endif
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
.if P65_EXTERNAL_BASIC
    LDA vfs_op
    CMP #VFS_OP_ABORT+1
    BCC :+
.if P65_EXTERNAL_SHELL
    CMP #VFS_OP_MKDIR
    BEQ @directory
    CMP #VFS_OP_RMDIR
    BNE eunsupported_op
@directory:
    JMP vfs_directory_change
.else
    BRA eunsupported_op
.endif
:

    ASL A
    TAX
    JMP (vfs_table,X)
eunsupported_op:
    LDA #VFS_ERR_UNSUPPORTED
    BRA fail
.else
    LDX vfs_op
    BEQ vfs_open
    DEX                         ; VFS_OP_CLOSE
    BEQ vfs_close
    DEX                         ; VFS_OP_READ
    jeq vfs_read
    CPX #VFS_OP_ABORT - VFS_OP_READ
    BEQ vfs_close               ; read-only: nothing to discard
    LDA #VFS_ERR_UNSUPPORTED
    BRA fail
.endif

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

.if .not P65_NATIVE_FLASH
; A = _sd_open error. Code 5 is refined by the diagnostic byte of the card.
sd_error:
    CMP #5
    BNE @code
    LDA sd_fat
    BRA @look
@code:
    ORA #$40
@look:
    LDX #sd_errors_end - sd_errors - 2
@next:
    CMP sd_errors,X
    BEQ @found
    DEX
    DEX
    BPL @next
    LDA #VFS_ERR_IO
    BRA fail
@found:
    LDA sd_errors+1,X
    BRA fail
.endif

vfs_close:
    LDX vfs_hdr
    JSR _fd_user
    BCS ebadf
    CMP #FDT_FILE
    BCC ebadf                   ; free or a device
.if P65_EXTERNAL_BASIC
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
.else
    JSR _fd_close
.endif
    BCS @io
@ok:
    LDA #0
    RTS                         ; C=0
@io:
    LDA #VFS_ERR_IO
    RTS                         ; C=1: the descriptor is kept

; to_* labels are branch trampolines, shared to save long-branch bytes. Keep
; them between routines: any non-@ symbol ends the cheap-label scope.
.if P65_EXTERNAL_BASIC
to_popen_a:
    JMP provider_open
.endif

vfs_open:
    LDA vfs_hdr+VFS_REQ_FLAGS
    CMP #VFS_OPEN_READ
    BEQ vfs_open_path
.if P65_EXTERNAL_BASIC
    AND #<~VFS_OPEN_TRUNCATE
    CMP #(VFS_OPEN_WRITE | VFS_OPEN_CREATE)
    BEQ vfs_open_path
.endif
    AND #$F2                    ; WRITE without unknown bits?
    CMP #$02
.if P65_EXTERNAL_BASIC
    jne einval
    BRA eunsupported_op
.else
    BNE einval
    LDA #VFS_ERR_UNSUPPORTED
    BRA fail
.endif
 .if P65_EXTERNAL_BASIC
vfs_delete:
    LDA vfs_hdr+VFS_REQ_FLAGS
    jne einval
    JSR vfs_source_path
    BCC @native
    CMP #VFS_ERR_VOLUME
    BEQ to_popen_a
    JMP fail
@native:
.if .not P65_NATIVE_FLASH
    CMP #VOL_SD
    BEQ @sd
.endif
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
.if .not P65_NATIVE_FLASH
@sd:
    JSR sd_begin
    JSR _sd_delete
    BCS to_sderr_a
.endif
@ok:
    JMP pv_ok
.if .not P65_NATIVE_FLASH
to_sderr_a:
    JMP sd_error
.endif
.endif
vfs_source_path:
.if P65_EXTERNAL_BASIC
    JSR load_path
.else
    LDA vfs_hdr+VFS_REQ_PATH
    STA os_ptr
    LDA vfs_hdr+VFS_REQ_PATH+1
    STA os_ptr+1
.endif
    JMP _vfs_path

vfs_open_path:
    JSR vfs_source_path
.if P65_EXTERNAL_BASIC
    BCC :+
    CMP #VFS_ERR_VOLUME
    BEQ to_popen_a
    JMP fail
:
.else
    BCS fail
.endif
    PHA                         ; volume
    JSR _fd_alloc               ; fd_tmp = free descriptor; keeps os_ptr
    PLA                         ; keeps C
    .if P65_EXTERNAL_BASIC
    jcs ebusy
    LDY vfs_op
    CPY #VFS_OP_OPENDIR
    jeq dir_open                ; A = volume
    .else
    BCS ebusy
    .endif
.if .not P65_NATIVE_FLASH
    TAX
    BNE @sd                     ; native flash: only RAM:/ reaches here
.endif
.if P65_EXTERNAL_BASIC
    LDA vfs_hdr+VFS_REQ_FLAGS
    CMP #VFS_OPEN_READ
    BEQ :+
    JSR _rdw_open
    jcs fail
    LDY #FDT_RAM_WRITE
    JSR fd_claim
    jmp @opened
:
.endif
    JSR _fd_file
.if P65_EXTERNAL_BASIC
    jcs fail
.else
    BCS fail
.endif
.if .not P65_NATIVE_FLASH
    BRA @opened
@sd:
.if P65_EXTERNAL_BASIC
    LDA vfs_hdr+VFS_REQ_FLAGS
    CMP #VFS_OPEN_READ
    BNE @sd_write
    JSR sd_begin
.else
    LDA #$FF
    STA sd_fat
    LDX vfs_len
.endif
    LDA #34
    JSR _sd_open
.if P65_EXTERNAL_BASIC
    BCS to_sderr_a
    LDY #FDT_SD
    JSR fd_claim_sd
    BRA @opened
@sd_write:
    JSR sd_begin
    JSR _sd_create
    BCC @write_opened
    CMP #8                  ; existing file: backend holds the session
    BNE to_sderr_a
    LDA vfs_hdr+VFS_REQ_FLAGS
    AND #VFS_OPEN_TRUNCATE
    BEQ @exists
    JSR _sd_replace
    BCS to_sderr_a
@write_opened:
    LDY #FDT_SD_WRITE
    JSR fd_claim_sd
    BRA @opened
@exists:
    JSR _sd_close
    jcs sd_error
    LDA #VFS_ERR_EXISTS
    JMP fail
.else
    BCS sd_error
    LDX fd_tmp
    STX sd_owner
    JSR _fd_setptr
    LDA #FDT_SD
    STA (fio_ptr)
.endif
.endif
@opened:
vfs_opened:
.if P65_EXTERNAL_BASIC
    LDA fd_tmp
vfs_return_fd:                  ; A = descriptor stored in request byte 0
    STA (vfs_req)
.else
    JSR request                 ; clobbers A
    LDA fd_tmp
    STA (os_ptr)
.endif
    LDA #0
    CLC
    RTS

 .if P65_EXTERNAL_SHELL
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
.if .not P65_NATIVE_FLASH
    CMP #VOL_SD
    BEQ @sd
.endif
    JMP _rd_rename
.if .not P65_NATIVE_FLASH
@sd:
    JSR sd_begin
    JSR _sd_rename
    jcs sd_error
    JMP pv_ok
.endif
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
.if .not P65_NATIVE_FLASH
@sderr:
    JMP sd_error
.endif
@native:
    PHA
    JSR clear_dirent
    PLA
.if .not P65_NATIVE_FLASH
    CMP #VOL_SD
    BEQ @sd
.endif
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
.if .not P65_NATIVE_FLASH
@sd:
    JSR sd_begin
    CPX #1
    BNE @file
    LDA #43
    JSR _sd_open
    BCS @sderr
    JSR _sd_dir_close
    BCS @sderr
.endif
@root:
    LDA #VFS_ATTR_DIR
    STA (rd_dst)
.if .not P65_NATIVE_FLASH
    BRA stat_ok
@file:
    JSR _sd_stat
    BCS @sderr
.endif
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
.endif
.if .not P65_NATIVE_FLASH
.segment "RODATA"
; FatFs result of the failed operation, or $40 + _sd_open error.
sd_errors:
    .byte 3, VFS_ERR_MEDIA          ; FR_NOT_READY
    .byte 4, VFS_ERR_NOT_FOUND      ; FR_NO_FILE
    .byte 5, VFS_ERR_NOT_FOUND      ; FR_NO_PATH
    .byte 6, VFS_ERR_INVALID        ; FR_INVALID_NAME
    .if P65_EXTERNAL_BASIC
    .byte 7, VFS_ERR_READ_ONLY
    .byte 10, VFS_ERR_READ_ONLY
    .endif
    .if P65_EXTERNAL_SHELL
    .byte 8, VFS_ERR_EXISTS
    .byte $42, VFS_ERR_INVALID
    .endif
    .byte 13, VFS_ERR_CORRUPT       ; FR_NO_FILESYSTEM
    .byte $41, VFS_ERR_VOLUME       ; no SD card interface
    .byte $43, VFS_ERR_BUSY
sd_errors_end:
.endif

.segment "CODE"

.if P65_EXTERNAL_SHELL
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
.if P65_NATIVE_FLASH
    BNE @badf
.else
    BEQ @ram
    CMP #FDT_SD
    BNE @badf
    JSR _fd_live
    BNE @badf
    CLC
    LDA os_ptr
    ADC #VFS_REQ_OFFSET
    STA os_ptr
    BCC :+
    INC os_ptr+1
:
    JMP _sd_seek
@ram:
.endif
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
.endif

.if P65_EXTERNAL_BASIC
to_transfer:
    JMP provider_transfer
.endif

vfs_read:
.if P65_EXTERNAL_BASIC
vfs_write:
vfs_transfer:
.endif
.if P65_EXTERNAL_BASIC
    JSR reset_remaining         ; done = count - rd_size on every exit
.else
    LDA vfs_hdr+VFS_REQ_COUNT   ; done = count - rd_size on every exit
    STA rd_size_lo
    LDA vfs_hdr+VFS_REQ_COUNT+1
    STA rd_size_hi
.endif
    LDX vfs_hdr
    JSR _fd_user
    BCS @badf
.if P65_EXTERNAL_BASIC
    CMP #FDT_PROVIDER
    BEQ to_transfer
    LDY vfs_op
    CPY #VFS_OP_READDIR
    BNE :+
    CMP #FDT_RAM_DIR
    BEQ @buffer
.if .not P65_NATIVE_FLASH
    CMP #FDT_SD_DIR
    BNE @badf
    BRA @live
.else
    BRA @badf
.endif
:
    CPY #VFS_OP_WRITE
    BNE @reading
    CMP #FDT_RAM_WRITE
    BEQ @buffer
.if .not P65_NATIVE_FLASH
    CMP #FDT_SD_WRITE
    BNE @badf
    BRA @live
.else
    BRA @badf
.endif
@reading:
.endif
    CMP #FDT_FILE
    BEQ @buffer
.if .not P65_NATIVE_FLASH
    CMP #FDT_SD
    BNE @badf
.if P65_EXTERNAL_BASIC
@live:
.endif
    JSR _fd_live                ; the session may have been lost
    BEQ @buffer
.endif
@badf:
    LDA #VFS_ERR_BADF
.if P65_EXTERNAL_BASIC
    BRA @refused
.else
    BRA @end
.endif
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
.if P65_EXTERNAL_BASIC
    LDA #VFS_ERR_INVALID
@refused:
    JMP @end
.else
    LDA #VFS_ERR_INVALID
    BRA @end
.endif
@valid:
.if P65_EXTERNAL_BASIC
    LDA vfs_op
    CMP #VFS_OP_READDIR
    BNE :+
    JSR dir_read
    JMP @end
:
    CMP #VFS_OP_WRITE
    BNE :+
.if .not P65_NATIVE_FLASH
    LDA (fio_ptr)
    CMP #FDT_RAM_WRITE
    BEQ @ram_write
    BRA @write
.else
    BRA @ram_write              ; only RAM:/ writers exist
.endif
:

.endif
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
    LDA #VFS_ERR_IO             ; the SD session has been released
.if P65_EXTERNAL_BASIC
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
.if .not P65_NATIVE_FLASH
@write:
    LDA rd_size_hi
    BNE @full_block
    LDA rd_size_lo
    BEQ @end
    CMP #128
    BCC @block
@full_block:
    LDA #128
@block:
    TAX
    LDA rd_dst
    STA os_ptr
    LDA rd_dst+1
    STA os_ptr+1
    JSR _sd_write_block
    PHP
    ; SD supplies the confirmed transfer count, even for short transfers.
    LDA rd_size_lo
    SEC
    SBC sd_written
    STA rd_size_lo
    BCS :+
    DEC rd_size_hi
:
    LDA rd_dst
    CLC
    ADC sd_written
    STA rd_dst
    BCC :+
    INC rd_dst+1
:
    PLP
    BCC @write
    LDA #VFS_ERR_IO
.endif
.endif
@end:
    TAX
    REQUEST_PTR
    SEC
    LDA vfs_hdr+VFS_REQ_COUNT
    SBC rd_size_lo
    LDY #VFS_REQ_DONE
    REQUEST_STA_Y
    LDA vfs_hdr+VFS_REQ_COUNT+1
    SBC rd_size_hi
    INY
    REQUEST_STA_Y
    TXA
    CMP #1                      ; C=1 for an error
    RTS

.if P65_EXTERNAL_BASIC
eunsupported:
    LDA #VFS_ERR_UNSUPPORTED
    JMP fail
.else
request:
    LDA vfs_req
    STA os_ptr
    LDA vfs_req+1
    STA os_ptr+1
    RTS
.endif

.if P65_EXTERNAL_BASIC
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

.if .not P65_NATIVE_FLASH
; Start an SD operation: clear the diagnostic, X = path length.
sd_begin:
    LDA #$FF
    STA sd_fat
    LDX vfs_len
    RTS
.endif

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

; Descriptor fd_tmp becomes type Y; the SD variant also owns the session.
.if .not P65_NATIVE_FLASH
fd_claim_sd:
    LDX fd_tmp
    STX sd_owner
.endif
fd_claim:
    LDX fd_tmp
    JSR _fd_setptr
    TYA
    STA (fio_ptr)
    RTS

.if P65_EXTERNAL_SHELL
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
.if P65_NATIVE_FLASH
    JMP eunsupported_op
.else
    CMP #VOL_SD
    jne eunsupported_op
    JSR sd_begin
    LDA vfs_op
    CLC
    ADC #48-VFS_OP_MKDIR
    JSR _sd_dir_change
    jcs sd_error
    JMP pv_ok
.endif
.endif

.segment "RODATA"
; Indexed by operation * 2; VFS_OP_REGISTER and above are handled earlier.
vfs_table:
    .word vfs_open, vfs_close, vfs_read, vfs_write
.if P65_EXTERNAL_SHELL
    .word vfs_seek
.else
    .word eunsupported
.endif
    .word vfs_opendir, vfs_read
.if P65_EXTERNAL_SHELL
    .word vfs_stat
.else
    .word eunsupported
.endif
    .word vfs_delete
.if P65_EXTERNAL_SHELL
    .word vfs_rename
.else
    .word eunsupported
.endif
    .word eunsupported, eunsupported, vfs_close
.assert VFS_OP_CLOSE = 1 && VFS_OP_READ = 2 && VFS_OP_WRITE = 3 && VFS_OP_SEEK = 4, error, "VFS table order"
.assert VFS_OP_OPENDIR = 5 && VFS_OP_READDIR = 6 && VFS_OP_STAT = 7, error, "VFS table order"
.assert VFS_OP_DELETE = 8 && VFS_OP_RENAME = 9 && VFS_OP_ABORT = 12, error, "VFS table order"
.endif

.else

.segment "CODE"
.if P65_NATIVE_FLASH
_vfs_legacy:
.else
_vfs:
.endif
    LDA #VFS_ERR_UNSUPPORTED
    SEC
    RTS

.endif

.if P65_ENABLE_VFS .or P65_ENABLE_EXRAM
.segment "CODE"

; C=1 unless os_ptr is in $0200-$7EFF, so that a request or a path of up to
; VFS_PATH_MAX+1 bytes starting there stays in fixed RAM.
page_ok:
    LDA os_ptr+1
    SEC
    SBC #2
    CMP #$7D
    RTS

; os_ptr = NUL-terminated path. C=0: A = VOL_*, os_ptr and X/vfs_len = backend
; path: "/..." for the SD card, a bare name for the RAMDisk. C=1: A = VFS_ERR_*.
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
    JSR prefix                  ; "SD:/", native flash: "EE0:/" (XLOAD only)
    BCC @ram
    DEY                         ; keep the slash
    JSR strip
    LDA #VOL_SD
    BRA @done
@ram:
    LDX #ram_prefix-prefixes
    JSR prefix                  ; "RAM:/"
    BCC @legacy
    JSR strip
    TAY
.if P65_EXTERNAL_BASIC
    BNE @ram_nonempty
    LDA vfs_op
    CMP #VFS_OP_OPENDIR
    .if P65_EXTERNAL_SHELL
    BEQ @ram_root
    CMP #VFS_OP_STAT
    .endif
    BNE @invalid
@ram_root:
    LDA #VOL_RAM
    BRA @done
@ram_nonempty:
.else
    BEQ @invalid
.endif
.if P65_EXTERNAL_BASIC
    BRA @legacy_length
.else
@char:                          ; flat directory, names without extension
    DEY
    BMI @legacy_length
    LDA (os_ptr),Y
    CMP #'/'
    BEQ @invalid
    CMP #'.'
    BEQ @invalid
    BRA @char
.endif
@legacy:
    LDA vfs_colon
    BEQ @legacy_length
    LDA #VFS_ERR_VOLUME         ; FD0:, IDE0: and others are reserved
    SEC
    RTS
@legacy_length:
.if P65_EXTERNAL_BASIC
    JSR _rd_name_valid
    BCS @invalid
.else
    LDA vfs_len
    BEQ @invalid
    CMP #9                      ; never truncate to the eight stored bytes
    BCS @invalid
.endif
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
.if P65_NATIVE_FLASH
    .byte "EE0:/"
.else
    .byte "SD:/"
.endif
ram_prefix: .byte "RAM:/"
.endif
