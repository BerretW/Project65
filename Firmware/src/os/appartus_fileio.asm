; appartus_fileio.asm  —  AppartusOS VFS layer
;
; Devices and RAMDisk files accessible through a unified file-descriptor API.
;
; Pre-opened FDs (set up by _fio_init, called at boot):
;   FD 0  STDIN   CON  read
;   FD 1  STDOUT  CON  write
;   FD 2  STDERR  CON  write
;
; Device names recognised by _fopen:
;   CON   ACIA serial console  (read blocks until char; write sends char)
;   NULL  /dev/null            (writes discarded; reads return EOF)
;   VIA   VIA port A   $C011   (raw byte I/O on the parallel port)
;   PICO  PicoVGA text output  $C0F0 (write-only, ISA CS15)
;
; Calling convention:
;   _fio_init              — clear table, open FD 0/1/2 as CON
;   _fopen  A=name_lo,
;           X=name_hi      — null-terminated name (max 8 chars)
;                            Out: A=fd (3-5), C=0 OK; A=$FF C=1 error
;   _fclose X=fd           — FDs 0-2 (stdio) are protected and cannot be closed
;   _fgetc  X=fd           — Out: A=byte, C=0 OK; C=1 EOF/error
;   _fputc  A=byte, X=fd   — Out: C=0 OK; C=1 error (file fds are read-only)
;
; ZP variables (defined in appartus_zp.asm):
;   fd_tmp  $4F   scratch fd / chosen slot during _fopen
;   fio_ptr $50   2-byte pointer to current FD table entry or dev-name scan
;   io_buf  $52   2-byte computed read address (file fgetc path)

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on

.include "appartus_features.inc"

.if P65_ENABLE_VFS
.include    "../io.inc65"

.importzp   os_ptr, rd_ptr, rd_idx, rd_tmp
.importzp   fd_tmp, fio_ptr, io_buf

.import     _rd_find
.if P65_EXTERNAL_BASIC
.importzp MSG_ARGS, MSG_CORRUPT
.endif
.import     _acia_getc, _acia_putc
.if P65_ENABLE_EXRAM
.import     _rd_peek, _rd_verify
.endif

.export     _fio_init
.export     _fopen
.export     _fclose
.export     _fgetc
.export     _fputc
.if P65_ENABLE_PACK
.export     _fio_files_open
.endif
.export     _fio_rd_open
.export     _fd_alloc, _fd_file, _fd_setptr, _fd_user, _fd_close
.if .not P65_NATIVE_FLASH
.export     _fd_live
.endif
; Native flash has no SD descriptors, EEn:/ handles live in the flash VFS.
.if .not P65_NATIVE_FLASH
.import     _sd_close, _sd_getc, sd_mounted, sd_owner
.endif
.if P65_EXTERNAL_BASIC
.if .not P65_NATIVE_FLASH
.import _sd_finish, _sd_dir_close
.endif
.import _rdw_finish, _rdw_abort, ramw_active
.import _provider_legacy_close, _provider_legacy_getc, _provider_reset_files
.export _fd_abort
.endif

; ---------------------------------------------------------------------------
; Constants
; ---------------------------------------------------------------------------

FD_MAX        = 6           ; total file descriptors (0-5)
FD_ENTRY_SZ   = 10          ; bytes per FD table entry
FD_TABLE_SZ   = FD_MAX * FD_ENTRY_SZ   ; 60 bytes

; FD entry field offsets
FD_TYPE       = 0           ; entry type (FDT_*)
FD_DEV        = 1           ; device id or rd_idx for files
FD_FLAGS      = 2           ; open flags (FD_R, FD_W, FD_EOF_F)
FD_POS_LO     = 3           ; current read position lo (file fds)
FD_POS_HI     = 4           ; current read position hi
FD_SIZE_LO    = 5           ; file size lo             (file fds)
FD_SIZE_HI    = 6           ; file size hi
                            ; byte 7 = padding
FD_BASE_LO    = 8           ; storage base address lo  (file fds)
FD_BASE_HI    = 9           ; storage base address hi

; FD type values
FDT_FREE      = 0
FDT_DEV       = 1
FDT_FILE      = 2
.if P65_EXTERNAL_BASIC
FDT_SD_WRITE  = 4           ; exclusive VFS SD write descriptor
FDT_RAM_WRITE = 6
FDT_RAM_DIR   = 7
FDT_SD_DIR    = 8
FDT_PROVIDER  = 5           ; FD_DEV = registry index, FD_POS_LO = backend handle
 .endif
FDT_SD        = 3           ; the SD session, owned through OS_VFS

; FD flag bits
FD_R          = $01         ; open for reading
FD_W          = $02         ; open for writing

; Device IDs (index into dispatch tables)
DEV_CON       = 0
DEV_NULL      = 1
DEV_VIA       = 2
DEV_PICO      = 3
DEV_COUNT     = 4

; RAMDisk dir-entry field offsets (from appartus_ramdisk.asm)
RDE_SIZE_LO   = 10
RDE_SIZE_HI   = 11
RDE_STOR_LO   = 13
RDE_STOR_HI   = 14

; ---------------------------------------------------------------------------
; BSS — FD table (zeroed at startup by crt0, re-initialised by _fio_init)
; ---------------------------------------------------------------------------

.segment "BSS"

fd_table:     .res FD_TABLE_SZ   ; 60 bytes

; ---------------------------------------------------------------------------
; RODATA — device name table and dispatch vectors
; ---------------------------------------------------------------------------

.segment "RODATA"

; Device name table: null-terminated entries, ends with an extra null sentinel.
dev_names:
    .byte "CON",0
    .byte "NULL",0
    .byte "VIA",0
    .byte "PICO",0
    .byte 0             ; sentinel: empty string = end of table

; Dispatch tables: 2-byte (word) address per device, indexed by dev_id*2.
dev_tbl:
dev_getc_tbl:
    .word _dev_con_getc
    .word _dev_null_getc
    .word _dev_via_getc
    .word _dev_null_getc

dev_putc_tbl:
    .word _dev_con_putc
    .word _dev_null_putc
    .word _dev_via_putc
    .word _picovga_putc

; ---------------------------------------------------------------------------
; CODE
; ---------------------------------------------------------------------------

.segment "CODE"

; ---------------------------------------------------------------------------
; _fio_init — Initialise FD table and pre-open FD 0/1/2 as CON
; Modifies: A, X
; ---------------------------------------------------------------------------
_fio_init:
.if P65_EXTERNAL_BASIC
    JSR _provider_reset_files
    JSR _rdw_abort
.endif
.if .not P65_NATIVE_FLASH
    LDA sd_owner            ; soft RESET or FORMAT: close a VFS SD session
    BEQ :+
    JSR _sd_close
:
.endif
.if P65_EXTERNAL_BASIC
    ; Retain external descriptors whose ABORT refused, so no handle is lost.
    LDX #FD_MAX-1
@clear_entry:
    JSR _fd_setptr
    LDA (fio_ptr)
    CMP #FDT_PROVIDER
    BEQ @retain
    LDA #0
    LDY #FD_ENTRY_SZ-1
@clr:
    STA (fio_ptr),Y
    DEY
    BPL @clr
@retain:
    DEX
    BPL @clear_entry
.else
    LDA #0
    LDX #FD_TABLE_SZ - 1
@clr:
    STA fd_table,X
    DEX
    BPL @clr
.endif
    ; FD 0/1/2 = CON (DEV_CON = 0 is already there)
    LDA #FDT_DEV
    STA fd_table + 0 * FD_ENTRY_SZ + FD_TYPE
    STA fd_table + 1 * FD_ENTRY_SZ + FD_TYPE
    STA fd_table + 2 * FD_ENTRY_SZ + FD_TYPE
    LDA #FD_R
    STA fd_table + 0 * FD_ENTRY_SZ + FD_FLAGS
    LDA #FD_W
    STA fd_table + 1 * FD_ENTRY_SZ + FD_FLAGS
    STA fd_table + 2 * FD_ENTRY_SZ + FD_FLAGS
    RTS

.if P65_ENABLE_PACK
; C=1 if a RAMDisk file descriptor is open. Keeps Y.
_fio_files_open:
.if P65_EXTERNAL_BASIC
    LDA ramw_active
    BNE @open
.endif
    LDX #3
@scan:
    JSR _fd_setptr
    LDA (fio_ptr)
    CMP #FDT_FILE
    BEQ @open
    INX
    CPX #FD_MAX
    BNE @scan
    CLC
    RTS
@open:
    SEC
    RTS
.endif

; C=1 if RAMDisk entry rd_idx is open. Descriptors cache the storage address and
; length, so such a file must be neither replaced nor deleted.
; Clobbers A, X, Y and fio_ptr.
_fio_rd_open:
    LDX #3
@scan:
    JSR _fd_setptr
    LDA (fio_ptr)
    CMP #FDT_FILE
    BNE @next
    LDY #FD_DEV
    LDA (fio_ptr),Y
    CMP rd_idx
    BEQ @open               ; C=1
@next:
    INX
    CPX #FD_MAX
    BNE @scan
    CLC
@open:
    RTS

; ---------------------------------------------------------------------------
; _fd_setptr — Point fio_ptr at fd_table[X]  (X = fd, 0..FD_MAX-1)
; Computes fio_ptr = &fd_table + X*10 (FD_ENTRY_SZ = 10).
; Preserves X.  Modifies A, fio_ptr.
; ---------------------------------------------------------------------------
_fd_setptr:
    TXA
    ASL A               ; A = fd*2
    STA fio_ptr         ; temp: store fd*2 in fio_ptr lo (scratch)
    ASL A               ; A = fd*4
    ASL A               ; A = fd*8
    ADC fio_ptr         ; A = fd*8 + fd*2 = fd*10 (C=0: fd < 6)
    ADC #<fd_table
    STA fio_ptr
    LDA #>fd_table
    ADC #0
    STA fio_ptr+1
    RTS

; ---------------------------------------------------------------------------
; _fopen — Open a device or RAMDisk file by name
; In:  A = name ptr lo, X = name ptr hi  (null-terminated, max 8 chars)
; Out: A = fd (3..5), C=0 OK;   A=$FF, C=1 error (not found or table full)
; Modifies: A, X, Y, os_ptr, fio_ptr, fd_tmp, rd_tmp, rd_idx, rd_ptr, io_buf
; ---------------------------------------------------------------------------
_fopen:
    STA os_ptr
    STX os_ptr+1

    JSR _fd_alloc
    BCS @not_found

    ; --- Scan device name table ---
    LDA #<dev_names
    STA fio_ptr
    LDA #>dev_names
    STA fio_ptr+1
    STZ rd_tmp          ; dev_id counter

@dev_loop:
    LDA (fio_ptr)       ; first byte of current device name
    BEQ @try_ramdisk    ; sentinel (extra null) = end of table
    JSR _str_match      ; compare os_ptr string vs fio_ptr string;
                        ; advances fio_ptr past current name; C=0 match
    BCS @dev_no_match
    ; Match — fill FD entry as device
    LDX fd_tmp
    JSR _fd_setptr
    LDA #FDT_DEV
    STA (fio_ptr)
    LDA rd_tmp          ; dev_id
    LDY #FD_DEV
    STA (fio_ptr),Y
    LDA #(FD_R | FD_W)
    LDY #FD_FLAGS
    STA (fio_ptr),Y
    LDA fd_tmp
    CLC
    RTS
@dev_no_match:
    INC rd_tmp
    LDA rd_tmp
    CMP #DEV_COUNT
    BNE @dev_loop

@try_ramdisk:
    ; os_ptr still holds the requested filename
    JSR _fd_file
    BCS @not_found
    RTS
@not_found:
    LDA #$FF
    SEC
    RTS

; C=0: fd_tmp = free user descriptor. C=1: none. Keeps os_ptr.
_fd_alloc:
    LDX #FD_MAX - 1     ; scan 5 down to 3; 0-2 are stdio
@find_slot:
    JSR _fd_setptr
    LDA (fio_ptr)
    BEQ @slot_found     ; FDT_FREE = 0
    DEX
    CPX #2
    BNE @find_slot
    SEC
    RTS
@slot_found:
    STX fd_tmp
    CLC
    RTS

; Open the RAMDisk file named at os_ptr in descriptor fd_tmp. C=0: A = fd.
; C=1: A = VFS_ERR_NOT_FOUND or VFS_ERR_CORRUPT.
_fd_file:
    JSR _rd_find        ; C=0 found: rd_idx = slot, rd_ptr → dir entry
    LDA #5
.if P65_EXTERNAL_BASIC
    BCC @found
    CPX #MSG_ARGS
    BNE :+
    LDA #1
    BRA @error
:
    CPX #MSG_CORRUPT
    BNE @error
    LDA #12
@error:
    SEC
    RTS
@found:
.else
    BCS @done
.endif
.if P65_ENABLE_EXRAM
    JSR _rd_verify      ; refuse damaged banked metadata
    LDA #12
    BCS @done
.endif
    ; Fill FD entry as ramdisk file (read-only)
    LDX fd_tmp
    JSR _fd_setptr
    LDA #FDT_FILE
    STA (fio_ptr)
    LDA rd_idx
    LDY #FD_DEV
    STA (fio_ptr),Y
    LDA #FD_R
    LDY #FD_FLAGS
    STA (fio_ptr),Y
    ; Position = 0 (the bytes after FD_FLAGS)
    INY
    LDA #0
    STA (fio_ptr),Y
    INY
    STA (fio_ptr),Y
    ; Size and storage address: dir entry bytes 10-14 -> fd bytes 5-9
    LDA fio_ptr
    CLC
    ADC #<(RDE_STOR_HI - RDE_SIZE_LO + FD_SIZE_LO - fd_table)
    TAX                 ; offset of fd byte 9 in fd_table
    LDY #RDE_STOR_HI
@field:
    LDA (rd_ptr),Y
    STA fd_table,X
    DEX
    DEY
    CPY #RDE_SIZE_LO - 1
    BNE @field
    LDA fd_tmp
    CLC
@done:
    RTS

; ---------------------------------------------------------------------------
; _fclose — Close a file descriptor
; In:  X = fd.  FDs 0-2 (stdio) are protected and silently skipped.
; Modifies: A, X, Y, fio_ptr (and os_ptr for an SD descriptor)
; ---------------------------------------------------------------------------
_fclose:
    JSR _fd_user
    BCC _fd_close
    RTS

; C=0: X is a user descriptor (3-5), fio_ptr points at it and A = its type.
; Keeps X.
_fd_user:
    CPX #3
    BCC fd_bad
; The same for any descriptor, stdio included.
fd_type:
    CPX #FD_MAX
    BCS @no
    JSR _fd_setptr
    LDA (fio_ptr)
    CLC
@no:
    RTS
fd_bad:
    SEC
    RTS

; Release the descriptor of type A in X, closing the SD session it owns.
; C=1: the card could not be released and the descriptor is kept.
_fd_close:
.if P65_EXTERNAL_BASIC
    CMP #FDT_RAM_WRITE
    BNE :+
    PHX
    JSR _rdw_finish
    PLX
    BCS @ram_error
    JSR _fd_setptr
    BRA fd_close_free
@ram_error:
    RTS
:
    CMP #FDT_PROVIDER
    BNE :+
    JMP _provider_legacy_close
:
.if P65_NATIVE_FLASH
    BRA fd_close_free
.else
    CMP #FDT_SD_DIR
    BNE :+
    JSR _fd_live
    BNE @lost_write
    JSR _sd_dir_close
    BRA @sd_result
:
    CMP #FDT_SD_WRITE
    BNE fd_close_read
    JSR _fd_live
    BNE @lost_write
    JSR _sd_finish
@sd_result:
    BCS @write_error
    BRA fd_close_free
@lost_write:
    LDA #FDT_FREE
    STA (fio_ptr)
    SEC
    RTS
@write_error:
    ; Preserve a still-mounted descriptor so ABORT can release it.
    LDA sd_mounted
    BNE @keep
    LDA #FDT_FREE
    STA (fio_ptr)
@keep:
    SEC
    RTS
.endif
_fd_abort:
    CMP #FDT_RAM_WRITE
    BNE :+
    PHX
    JSR _rdw_abort
    PLX
    JSR _fd_setptr
    BRA fd_close_free
:
.if .not P65_NATIVE_FLASH
    CMP #FDT_SD_WRITE
    BNE fd_close_read
    LDA #FDT_SD
fd_close_read:
    CMP #FDT_SD_DIR
    BNE :+
    LDA #FDT_SD
:
.endif
.endif
.if .not P65_NATIVE_FLASH
    CMP #FDT_SD
    BNE fd_close_free
    CPX sd_owner
    BNE fd_close_free
    JSR _sd_close       ; keeps fio_ptr
    LDA sd_mounted
    BEQ fd_close_free
    SEC
    RTS
.endif
fd_close_free:
    LDA #FDT_FREE
    STA (fio_ptr)
    CLC
    RTS

.if .not P65_NATIVE_FLASH
; Z=1 if descriptor X still owns the mounted SD session.
_fd_live:
    LDA sd_mounted
    BEQ @lost
    CPX sd_owner
    RTS
@lost:
    INC A               ; Z=0
    RTS
.endif

; ---------------------------------------------------------------------------
; _fgetc — Read one byte from fd
; In:  X = fd
; Out: A = byte, C=0 OK;   C=1 EOF (A=0) or error
; Modifies: A, X, Y, fio_ptr, io_buf (and os_ptr for an SD descriptor)
; ---------------------------------------------------------------------------
_fgetc:
    JSR fd_type
    BCS @err
.if P65_EXTERNAL_BASIC
    CMP #FDT_PROVIDER
    BNE :+
    JMP _provider_legacy_getc
:
.endif
    CMP #FDT_DEV
    BEQ @device
    CMP #FDT_FILE
    BEQ @file
.if .not P65_NATIVE_FLASH
    CMP #FDT_SD
    BNE @err
    JSR _fd_live
    BNE @err
    JMP _sd_getc
.endif
@err:
    SEC
    RTS

@device:
    LDX #dev_getc_tbl - dev_tbl
    JSR dev_vector
    JMP (io_buf)        ; tail-call device handler; handler RTS → _fgetc caller

@file:
    ; 16-bit EOF check: C=1 when pos >= size
    LDY #FD_POS_LO
    LDA (fio_ptr),Y
    LDY #FD_SIZE_LO
    CMP (fio_ptr),Y
    LDY #FD_POS_HI
    LDA (fio_ptr),Y
    LDY #FD_SIZE_HI
    SBC (fio_ptr),Y
    BCS @eof
.if P65_ENABLE_EXRAM
    LDY #FD_BASE_LO         ; address, or first page in EXRAM
    LDA (fio_ptr),Y
    STA io_buf
    INY
    LDA (fio_ptr),Y
    STA io_buf+1
    LDY #FD_POS_LO
    LDA (fio_ptr),Y
    TAX
    INY
    LDA (fio_ptr),Y
    TAY
    JSR _rd_peek
.else
    ; Compute effective address = base_addr + pos (16-bit)
    LDY #FD_BASE_LO
    LDA (fio_ptr),Y
    STA io_buf
    INY
    LDA (fio_ptr),Y
    STA io_buf+1
    LDY #FD_POS_LO
    LDA (fio_ptr),Y
    CLC
    ADC io_buf
    STA io_buf
    INY
    LDA (fio_ptr),Y
    ADC io_buf+1
    STA io_buf+1
    ; Read byte at computed address
    LDY #0
    LDA (io_buf),Y
.endif
    PHA
    ; Increment 16-bit position
    LDY #FD_POS_LO
    LDA (fio_ptr),Y
    INC A
    STA (fio_ptr),Y
    BNE @pos_ok
    INY
    LDA (fio_ptr),Y
    INC A
    STA (fio_ptr),Y
@pos_ok:
    PLA
    CLC
    RTS
@eof:
    LDA #0
    SEC
    RTS

; ---------------------------------------------------------------------------
; _fputc — Write one byte to fd
; In:  A = byte, X = fd
; Out: C=0 OK;   C=1 error (file fds are read-only; free/invalid fd = error)
; Modifies: A, X, Y, fio_ptr, io_buf
; ---------------------------------------------------------------------------
_fputc:
    PHA                 ; save byte across _fd_setptr
    JSR fd_type
    BCS @err
    CMP #FDT_DEV
    BEQ @device
    ; FDT_FILE or FDT_FREE → error (files are read-only after save)
@err:
    PLA
    SEC
    RTS

@device:
    LDX #dev_putc_tbl - dev_tbl
    JSR dev_vector
    PLA                 ; restore byte into A
    JMP (io_buf)        ; tail-call device handler

; io_buf = handler of the device in fio_ptr's entry; X = table offset.
dev_vector:
    STX io_buf
    LDY #FD_DEV
    LDA (fio_ptr),Y     ; dev_id
    ASL A               ; * 2 → word index
    ADC io_buf
    TAY
    LDA dev_tbl,Y
    STA io_buf
    LDA dev_tbl+1,Y
    STA io_buf+1
    RTS

; ---------------------------------------------------------------------------
; Device handlers — each returns with A set and C flag indicating status
; ---------------------------------------------------------------------------

_dev_con_getc:
    JMP _acia_getc      ; blocks until char received; A=char, never sets C

_dev_con_putc:
    JSR _acia_putc
    CLC
    RTS

_dev_null_getc:
    LDA #0
    SEC                 ; EOF
    RTS

_dev_null_putc:
    CLC                 ; discard — success
    RTS

_dev_via_getc:
    LDA VIA_ORA         ; read parallel port A ($C011)
    CLC
    RTS

_dev_via_putc:
    STA VIA_ORA         ; write parallel port A
    CLC
    RTS

; ---------------------------------------------------------------------------
; _str_match — Compare string at os_ptr with string at fio_ptr (device table)
;
; Advances fio_ptr past the current entry regardless of outcome, ready for
; the next call.  Uses 65C02 CMP (zp),Y for zero-scratch comparison.
;
; In:  os_ptr = input string, fio_ptr = device name entry
; Out: C=0 match, C=1 no match
; Modifies: A, Y, fio_ptr.  Preserves: X, os_ptr.
; ---------------------------------------------------------------------------
_str_match:
    LDY #0
@loop:
    LDA (os_ptr),Y          ; input char
    CMP (fio_ptr),Y         ; compare with device name char (65C02: CMP (zp),Y)
    BNE @no_match
    LDA (fio_ptr),Y         ; reload device char to test for null terminator
    BEQ @match              ; both chars were null → strings are equal
    INY
    BRA @loop

@match:
    ; Advance fio_ptr by Y+1 to skip past the null terminator
    TYA
    INC A
    CLC
    ADC fio_ptr
    STA fio_ptr
    BCC @done_match
    INC fio_ptr+1
@done_match:
    CLC
    RTS

@no_match:
    ; Skip fio_ptr to the byte after the null terminator of this entry
@skip:
    LDA (fio_ptr),Y
    BEQ @skip_done
    INY
    BRA @skip
@skip_done:
    INY                     ; step past null itself
    TYA
    CLC
    ADC fio_ptr
    STA fio_ptr
    BCC @done_nm
    INC fio_ptr+1
@done_nm:
    SEC
    RTS
.else
.export _fio_init, _fopen, _fclose, _fgetc, _fputc
.if P65_ENABLE_PACK
.export _fio_files_open
.endif

.segment "CODE"

_fio_init:
    RTS

.if P65_ENABLE_PACK
_fio_files_open:
    CLC
    RTS
.endif

_fopen:
    LDA #$FF
    SEC
    RTS

_fclose:
_fgetc:
_fputc:
    SEC
    RTS
.endif
