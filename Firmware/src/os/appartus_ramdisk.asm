; appartus_ramdisk.asm - AppartusOS RAMDisk filesystem
;
; Physical layout ($6000-$7FFF = 8 KB of V11 internal RAM).
;
;   $6000-$600F   Header (16 bytes)
;     +0  "APOS"  signature (4 bytes)
;     +4  num_files (1 byte, 0-16)
;     +5  free_ptr lo (absolute addr of next free data byte)
;     +6  free_ptr hi
;     +7  reserved (9 bytes)
;
;   $6010-$610F   Directory (16 entries x 16 bytes = 256 bytes)
;     Each entry:
;     +0  name[8]     filename, null-padded (up to 8 chars)
;     +8  load_lo     program run/load address lo
;     +9  load_hi     program run/load address hi
;     +10 size_lo     data size lo
;     +11 size_hi     data size hi
;     +12 flags       bit0=VALID, bit1=RUNNABLE
;     +13 stor_lo     storage address inside RAMDisk lo
;     +14 stor_hi     storage address inside RAMDisk hi
;     +15 reserved
;
;   $6110-$7FFF   File data area (7920 bytes)
;
; EXRAM builds with a card keep only the header ("APOX") and the directory here
; and store the data in EXRAM banks, see appartus_rdbank.inc.
;
; Exported routines:
;   _rd_init    - Format/initialise RAMDisk
;   _rd_check   - Check signature; C=0 valid, C=1 invalid
;   _rd_find    - Find file by name in os_ptr; C=0 found (rd_idx), C=1 not found
;   _rd_list    - Print directory listing to ACIA
;   _rd_open    - Find a file and validate its stored extent
;   _rd_save    - Create or replace a file from a RAM region
;   _rd_del     - Delete entry by rd_idx
;   _rd_run     - Copy+run file by rd_idx
;   _rd_free    - Print free/total space to ACIA
;   _rd_pack    - Validate and compact RAMDisk data (standard ROM)
;   _rd_maint   - OS_RD_MAINT for RDPACK.P65 (EXRAM ROM, appartus_rdbank.inc)
;
; Errors are returned as C=1 with X = MSG_* offset for _msg_print. This module
; is the only code that reads or writes RAMDisk metadata.

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on
.macpack    longbranch

.include "../io.inc65"
.include "appartus_features.inc"

.importzp   os_arg0, os_arg1, os_ptr
.importzp   rd_ptr, rd_idx, rd_tmp
.importzp   rd_src, rd_dst, rd_size_lo, rd_size_hi
.importzp   MSG_ARGS, MSG_FULL, MSG_CORRUPT, MSG_BUSY, MSG_NOTFOUND, MSG_RUNERR

.import _mem_move, _mem_zero
.if P65_ENABLE_VFS
.import _fio_rd_open
.endif

.export _rd_init, _rd_check, _rd_find, _rd_open
.export _rd_list, _rd_save, _rd_del, _rd_run, _rd_free
.if P65_SHELL_PACK
.export _rd_pack
.endif
.if P65_ENABLE_EXRAM && P65_ENABLE_PACK
.export _rd_maint
.endif

.segment "BSS"
.if P65_ENABLE_EXRAM
KERNEL_SCRATCH
rd_units:   .res 2            ; _rd_units result (appartus_rdbank.inc)
bank_tmp:   .res 1
.endif
KERNEL_SCRATCH
rd_end:       .res 2            ; exclusive end of the last validated range
.segment "BSS"
save_src:     .res 2            ; _rd_save arguments; same order as rd_src,
save_base:    .res 2            ; rd_dst and rd_size in the OS zero page
save_size:    .res 2
save_inplace: .res 1            ; nonzero: the free pointer must not move
.if P65_EXTERNAL_BASIC
rd_name_dot: .res 1
.endif
.if P65_SHELL_PACK
pack_cursor:  .res 2
pack_dest:    .res 2
pack_best:    .res 2
pack_size:    .res 2
pack_index:   .res 1
pack_done:    .res 1
pack_total:   .res 1
pack_pass:    .res 1
.endif

; ---------------------------------------------------------------------------
; RAMDisk constants
; ---------------------------------------------------------------------------

RD_MAX_FILES = 16
RD_DIR_ENT   = 16                   ; bytes per dir entry
.if P65_EXTERNAL_BASIC
RD_NAME_LEN  = 16
.else
RD_NAME_LEN  = 8
.endif
RD_HDR_SIZE  = 16

RD_END_ADDR  = $7FFF
RD_END_EXCL  = RD_END_ADDR + 1

; Programs may be started only between the OS variables and the RAMDisk. With
; EXRAM file data in banks, they may use everything below the header.
RD_RUN_MIN   = $1800
RD_RUN_END   = RAMDISK_START

; Header and directory. EXRAM builds keep them at the top of RAM so that the
; data area is free for programs when a card holds the files.
.if P65_ENABLE_EXRAM
RD_HDR       = $7EF0
RD_DIR       = $7F00
RD_DATA      = RAMDISK_START        ; $6000 – internal file data area
.if P65_EXTERNAL_BASIC
RD_SUFFIX    = RD_HDR - 128         ; 8 columns of 16 suffix bytes
RD_DATA_END  = RD_SUFFIX
.else
RD_DATA_END  = RD_HDR
.endif
.assert RD_DIR + RD_MAX_FILES*RD_DIR_ENT = RD_END_EXCL, error, "Directory must end at $8000"
.else
RD_HDR       = RAMDISK_START        ; $6000
RD_DIR       = RAMDISK_START + $10  ; $6010 – directory start (16 × 16 = 256 B)
RD_DATA      = RAMDISK_START + $110 ; $6110 – file data area start
RD_DATA_END  = RD_END_EXCL
.endif

; Header field absolute addresses
RD_NUM       = RD_HDR + 4           ; num_files byte
RD_FREE_LO   = RD_HDR + 5           ; free_ptr lo
RD_FREE_HI   = RD_HDR + 6           ; free_ptr hi

; Dir entry field offsets (relative to entry base)
RDE_NAME     = 0
RDE_LOAD_LO  = 8
RDE_LOAD_HI  = 9
RDE_SIZE_LO  = 10
RDE_SIZE_HI  = 11
RDE_FLAGS    = 12
RDE_STOR_LO  = 13
RDE_STOR_HI  = 14

; Flag bits
RDF_VALID    = $01
RDF_RUN      = $02
RDF_EMPTY    = $04          ; intentionally empty VFS file (one unit)

.segment "CODE"

; Validate a range whose start is the zero-page pointer at X and whose length is
; rd_size. C=0 when it is not empty and ends at or below $8000; rd_end is then
; its exclusive end. Preserves X, Y, the pointer and rd_size.
; _rd_check_area also requires the start to lie in the RAMDisk data area.
_rd_check_area:
    LDA 0,X
    CMP #<RD_DATA
    LDA 1,X
    SBC #>RD_DATA
    BCC _rd_range_bad
.if P65_ENABLE_EXRAM
    JSR _rd_check_range
    BCS @done
    LDA rd_end              ; C=1 when rd_end is above the data area
    CMP #<(RD_DATA_END+1)
    LDA rd_end+1
    SBC #>(RD_DATA_END+1)
@done:
    RTS
.endif
_rd_check_range:
    LDA rd_size_lo
    ORA rd_size_hi
    BEQ _rd_range_bad
    LDA 1,X
    BMI _rd_range_bad
    CLC
    LDA 0,X
    ADC rd_size_lo
    STA rd_end
    LDA 1,X
    ADC rd_size_hi
    STA rd_end+1
    BCS _rd_range_bad
    BPL @valid
    CMP #>RD_END_EXCL
    BNE _rd_range_bad
    LDA rd_end
    BNE _rd_range_bad
@valid:
    CLC
    RTS
_rd_range_bad:
    SEC
    RTS

; Advance to the next directory entry; C=1 past the last one.
_rd_next_entry:
    INC rd_idx
    LDA rd_idx
    CMP #RD_MAX_FILES
    BCS _rd_ptr_done
    BCC _rd_ptr_from_idx
; rd_idx = 0 and point rd_ptr at it.
_rd_first:
    STZ rd_idx
; Set rd_ptr = &RD_DIR[rd_idx]. C=0 on return. Modifies A only.
_rd_ptr_from_idx:
    LDA rd_idx
    ASL
    ASL
    ASL
    ASL
    CLC
.if P65_ENABLE_EXRAM
    ; The EXRAM layout has a page-aligned directory ($7F00).
    .assert <RD_DIR = 0, error, "EXRAM directory alignment"
    STA rd_ptr
    LDA #>RD_DIR
.else
    ADC #<RD_DIR
    STA rd_ptr
    LDA #>RD_DIR
    ADC #0
.endif
    STA rd_ptr+1
_rd_ptr_done:
    RTS

; Load the stored extent of the entry at rd_ptr into rd_src and rd_size and
; validate it. C=1 means damaged metadata. Clobbers A, X and Y.
_rd_extent:
    LDY #RDE_STOR_HI
    LDA (rd_ptr),Y
    STA rd_src+1
    DEY
    LDA (rd_ptr),Y
    STA rd_src
    LDY #RDE_SIZE_HI
    LDA (rd_ptr),Y
    STA rd_size_hi
    DEY
    LDA (rd_ptr),Y
    STA rd_size_lo
.if P65_ENABLE_EXRAM
    BIT rd_mode
    BPL :+
    JMP _rd_bank_extent
:
    LDX #rd_src
.if P65_EXTERNAL_BASIC
    LDA rd_size_lo
    ORA rd_size_hi
    BNE :+
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    AND #RDF_EMPTY
    BEQ @empty_bad
    INC rd_size_lo
    JSR _rd_check_area
    STZ rd_size_lo
    RTS
@empty_bad:
    SEC
    RTS
:
.endif
    JMP _rd_check_area
.else
    LDX #rd_src
    BRA _rd_check_area
.endif

; ---------------------------------------------------------------------------
; _rd_init - Format the RAMDisk (write header, zero directory)
; Modifies: A, X, Y, rd_dst, rd_size
; ---------------------------------------------------------------------------
_rd_init:
.if P65_EXTERNAL_BASIC
    STZ ramw_active
    LDX #127
@clear_suffix:
    STZ RD_SUFFIX,X
    DEX
    BPL @clear_suffix
.endif
    LDX #RD_HDR_SIZE-1
@header:
    LDA rd_blank_header,X
    STA RD_HDR,X
    DEX
    BPL @header
.if P65_ENABLE_EXRAM
    BIT rd_mode
    BPL @directory
    LDA #'X'
    STA RD_HDR+3
    STZ RD_FREE_LO
    STZ RD_FREE_HI
    LDA #BANK_OWNER_RAMDISK
    JSR _ex_release
    STZ rd_banks
@directory:
.endif
    LDA #<RD_DIR
    STA rd_dst
    LDA #>RD_DIR
    STA rd_dst+1
    STZ rd_size_lo
    LDA #>(RD_MAX_FILES*RD_DIR_ENT)
    STA rd_size_hi
    JMP _mem_zero

; ---------------------------------------------------------------------------
; _rd_check - Verify RAMDisk signature, and in EXRAM mode the bank map
; Output: C=0 valid, C=1 invalid
; Modifies: A, X, Y
; _rd_check_banked does this in EXRAM mode only on legacy profiles.
; ---------------------------------------------------------------------------
.if P65_ENABLE_EXRAM
_rd_check_banked:
.if !P65_EXTERNAL_BASIC
    BIT rd_mode
    BMI _rd_check
    CLC
    RTS
.endif
.endif
_rd_check:
.if P65_ENABLE_EXRAM
    LDA #'S'
    BIT rd_mode
    BPL :+
    LDA #'X'
:
    CMP RD_HDR+3
    BNE @bad
    LDX #2
.else
    LDX #3
.endif
@byte:
    LDA RD_HDR,X
    CMP rd_blank_header,X
    BNE @bad
    DEX
    BPL @byte
.if P65_ENABLE_EXRAM
    BIT rd_mode
    BPL @valid
    JSR _rd_bank_check
    BCS @bad
@valid:
.endif
    CLC
    RTS
@bad:
    LDX #MSG_CORRUPT
    SEC
    RTS

; ---------------------------------------------------------------------------
; _rd_find - Find file by name
; Input:  os_ptr = pointer to null-terminated name (8 chars legacy, 12.3 AP3)
; Output: C=0 found (rd_idx = dir index), C=1 not found
; Modifies: A, X, Y, rd_ptr, rd_idx
; ---------------------------------------------------------------------------
.if P65_EXTERNAL_BASIC
.export _rd_name_valid
; Flat filename: 1..12 base characters, optionally dot + 1..3.
; Printable ASCII FAT-safe characters; no spaces; case-insensitive.
; X = chars left in current component, Y = position.
_rd_name_valid:
    STZ rd_name_dot
    LDY #0
    LDX #12
@char:
    LDA (os_ptr),Y
    BEQ @end
    CMP #'.'
    BEQ @dot
    ; Permit portable FAT short-name punctuation (e.g. tilde aliases).
    CMP #$21
    BCC @bad
    CMP #$7F
    BCS @bad
    PHX
    LDX #rd_bad_chars_end-rd_bad_chars-1
@punct:
    CMP rd_bad_chars,X
    BEQ @bad_pop
    DEX
    BPL @punct
    PLX
@advance:
    DEX
    BMI @bad
    INY
    BRA @char
@dot:
    CPY #0
    BEQ @bad
    ; A second dot is forbidden, even before extension characters.
    LDA rd_name_dot
    BNE @bad
    INC rd_name_dot
    LDX #3
    INY
    BRA @char
@end:
    CPY #0
    BEQ @bad
    LDA rd_name_dot
    BEQ @ok
    CPX #3
    BEQ @bad
@ok:
    CLC
    RTS
@bad_pop:
    PLX
@bad:
    LDX #MSG_ARGS
    SEC
    RTS

; first eight bytes stay ABI-compatible; suffix column n starts at
; RD_SUFFIX + 16*n, indexed by directory slot. Preserve X/Y.
_rd_name_get:
    CPY #8
    BCS @suffix
    LDA (rd_ptr),Y
    RTS
@suffix:
    PHX
    JSR _rd_suffix_index
    LDA RD_SUFFIX-$80,X
    PLX
    CMP #0
    RTS
_rd_name_put:
    CPY #8
    BCS @suffix
    STA (rd_ptr),Y
    RTS
@suffix:
    PHX
    PHA
    JSR _rd_suffix_index
    PLA
    STA RD_SUFFIX-$80,X
    PLX
    RTS
_rd_suffix_index:
    TYA
    ASL
    ASL
    ASL
    ASL
    ORA rd_idx
    TAX
    RTS
.endif

 .if P65_EXTERNAL_SHELL
.export _rd_rename
; os_ptr=source, rd_dst=destination, both validated native RAM names.
; Preserve all entry fields except the name; no data relocation.
_rd_rename:
    LDA ramw_active
    BNE @busy
    JSR _rd_find
    BCS @missing
    JSR _fio_rd_open
    BCS @busy
    LDA rd_idx
    PHA
    LDA rd_dst
    STA os_ptr
    LDA rd_dst+1
    STA os_ptr+1
    JSR _rd_find
    PLA
    BCC @exists
    CPX #MSG_NOTFOUND
    BNE @corrupt
    STA rd_idx
    JSR _rd_ptr_from_idx
    LDY #0
@name:
    LDA (os_ptr),Y
    BEQ @pad
    JSR _con_upper
    JSR _rd_name_put
    INY
    CPY #RD_NAME_LEN
    BNE @name
    BRA @ok
@pad:
    JSR _rd_name_put
    INY
    CPY #RD_NAME_LEN
    BNE @pad
@ok:
    LDA #0
    CLC
    RTS
@missing:
    CPX #MSG_NOTFOUND
    BNE @corrupt
    LDA #5
    BRA @error
@exists:
    LDA #6
    BRA @error
@busy:
    LDA #4
    BRA @error
@corrupt:
    LDA #12
@error:
    SEC
    RTS
.endif

_rd_find:
.if P65_EXTERNAL_BASIC
    JSR _rd_name_valid
    BCS @invalid
    JSR _rd_check
    BCS @invalid
.endif
    JSR _rd_first
@scan:
    ; Skip invalid entries
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    AND #RDF_VALID
    BEQ @next
    ; Compare the full name, including any suffix.
    LDY #0
@cmp:
    LDA (os_ptr),Y          ; user name char
    BEQ @user_end           ; user name ended early
.if P65_EXTERNAL_BASIC
    JSR _con_upper
    PHA
    JSR _rd_name_get
    STA rd_name_dot
    PLA
    CMP rd_name_dot
.else
    CMP (rd_ptr),Y          ; compare with dir entry name
.endif
    BNE @next               ; mismatch
    INY
    CPY #RD_NAME_LEN
    BNE @cmp
    ; All stored bytes matched
    CLC
    RTS
@user_end:
    ; user name shorter than 8: entry matches if entry[Y] is 0 too
.if P65_EXTERNAL_BASIC
    JSR _rd_name_get
.else
    LDA (rd_ptr),Y
.endif
    BNE @next               ; entry has more chars = different name
    CLC
    RTS
@next:
    JSR _rd_next_entry
    BCC @scan
    LDX #MSG_NOTFOUND
.if P65_EXTERNAL_BASIC
@invalid:
.endif
    RTS

; ---------------------------------------------------------------------------
; _rd_open - Locate a file for reading
; Input:  os_ptr = file name
; Output: C=0, rd_src = first stored byte, rd_size = length, rd_idx, rd_ptr
;         C=1, X = MSG_CORRUPT or MSG_NOTFOUND
; ---------------------------------------------------------------------------
_rd_open:
    JSR _rd_check
    BCS @done
    JSR _rd_find
    BCS @done
    JSR _rd_extent
    LDX #MSG_CORRUPT
@done:
    RTS

; ---------------------------------------------------------------------------
; _rd_list - Print directory listing to ACIA
; Modifies: A, X, Y, rd_ptr, rd_idx
; ---------------------------------------------------------------------------
_rd_list:
.if P65_EXTERNAL_BASIC
    JSR _rd_check
    jcs _msg_print
.endif
    LDA #<str_dir_hdr
    LDX #>str_dir_hdr
    JSR _acia_puts
    STZ rd_tmp              ; number of files printed
    JSR _rd_first
@entry:
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    LSR
    BCC @next
    INC rd_tmp
    LDA rd_idx
    CLC
    ADC #'0'
    JSR _con_putc_space
    LDY #0
@name:
.if P65_EXTERNAL_BASIC
    JSR _rd_name_get
.else
    LDA (rd_ptr),Y
.endif
    BNE @name_char
    LDA #' '
@name_char:
    JSR _acia_putc
    INY
    CPY #RD_NAME_LEN
    BNE @name
    JSR _con_space
    LDY #RDE_SIZE_HI
    JSR @word
    JSR _con_at
    LDY #RDE_LOAD_HI
    JSR @word
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    AND #RDF_RUN
    BEQ @data
    LDA #<str_run_flag
    LDX #>str_run_flag
    BRA @type
@data:
    LDA #<str_data_flag
    LDX #>str_data_flag
@type:
    JSR _acia_print_nl
@next:
    JSR _rd_next_entry
    BCC @entry
    LDA rd_tmp
    BNE @done
    LDA #<str_empty
    LDX #>str_empty
    JMP _acia_print_nl
@word:
    LDA (rd_ptr),Y
    JSR _print_byte
    DEY
    LDA (rd_ptr),Y
    JMP _print_byte
@done:
    RTS

; ---------------------------------------------------------------------------
; _rd_save - Create a file, or replace the file with the same name
; Input:  os_ptr    = file name, 1-8 characters, NUL-terminated
;         rd_src    = first byte to save
;         rd_size   = number of bytes
;         os_arg0/1 = load/run address lo/hi
;         rd_tmp    = RDF_RUN for a program, 0 for data
; Output: C=0 saved
;         C=1, X = MSG_ARGS, MSG_CORRUPT, MSG_BUSY or MSG_FULL. The disk is
;         unchanged: every check is finished before the first byte is copied.
; Modifies: A, X, Y, rd_ptr, rd_idx, rd_src, rd_dst
;
; Storage for the data is chosen in this order:
;   1. the old block, when it is the last one: it can grow and shrink there
;   2. the old block, when the new data fits
;   3. the free space behind the last file
; ---------------------------------------------------------------------------
_rd_save:
.if P65_EXTERNAL_BASIC
    LDA ramw_active
    BEQ :+
    LDX #MSG_BUSY
    SEC
    RTS
:
.endif
    JSR _rd_check
    BCS @fail
.if P65_EXTERNAL_BASIC
    JSR _rd_name_valid
    BCS @bad_args
.else
    LDA (os_ptr)
    BEQ @bad_args
.endif
    LDX #rd_src
    JSR _rd_check_range
    BCS @bad_args
    LDX #5                  ; looking up the old file overwrites these
@keep:
    LDA rd_src,X
    STA save_src,X
    DEX
    BPL @keep
.if P65_ENABLE_EXRAM
    JSR _rd_units
    LDA rd_units
    STA save_units
    LDA rd_units+1
    STA save_units+1
.endif
    STZ save_inplace
    LDA RD_FREE_LO
    STA save_base
    LDA RD_FREE_HI
    STA save_base+1

    JSR _rd_find
    BCS @new
.if P65_ENABLE_VFS
    JSR _fio_rd_open
    LDX #MSG_BUSY
    BCS @fail
.endif
    JSR _rd_extent
    LDX #MSG_CORRUPT
    BCS @fail
    JSR _rd_is_last
    BEQ @old_block
.if P65_ENABLE_EXRAM
    JSR _rd_units           ; of the old file
    LDA rd_units
    CMP save_units
    LDA rd_units+1
    SBC save_units+1
.else
    LDA rd_size_lo
    CMP save_size
    LDA rd_size_hi
    SBC save_size+1
.endif
    BCC @place              ; too small: allocate behind the last file
    INC save_inplace
@old_block:
    LDA rd_src
    STA save_base
    LDA rd_src+1
    STA save_base+1
    BRA @place

@bad_args:
    LDX #MSG_ARGS
@fail:
    SEC
    RTS

@new:
    JSR _rd_first
@slot:
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    LSR
    BCC @place
    JSR _rd_next_entry
    BCC @slot
@full:
    LDX #MSG_FULL
    BRA @fail

@place:
    LDX #5
@restore:
    LDA save_src,X
    STA rd_src,X
    DEX
    BPL @restore
.if P65_ENABLE_EXRAM
    LDA save_units
    STA rd_units
    LDA save_units+1
    STA rd_units+1
    JSR _rd_place           ; last check; takes any new banks
    BCS @full
    JSR _rd_store           ; rd_size and rd_end survive
.else
    LDX #rd_dst
    JSR _rd_check_area
    BCS @full

    JSR _mem_move           ; rd_size and rd_end survive
.endif
    LDY #0
@name:
    LDA (os_ptr),Y
    BEQ @pad
.if P65_EXTERNAL_BASIC
    JSR _con_upper
    JSR _rd_name_put
.else
    STA (rd_ptr),Y
.endif
    INY
    CPY #RD_NAME_LEN
    BNE @name
    BRA @fields
@pad:
.if P65_EXTERNAL_BASIC
    JSR _rd_name_put
.else
    STA (rd_ptr),Y
.endif
    INY
    CPY #RD_NAME_LEN
    BNE @pad
@fields:                    ; Y = RDE_LOAD_LO; the rest follows in order
.if P65_EXTERNAL_BASIC
    LDY #RDE_LOAD_LO
.endif
    LDA os_arg0
    STA (rd_ptr),Y
    INY
    LDA os_arg1
    STA (rd_ptr),Y
    INY
    LDA rd_size_lo
    STA (rd_ptr),Y
    INY
    LDA rd_size_hi
    STA (rd_ptr),Y
    INY
    LDA (rd_ptr),Y
    LSR
    BCS @flags
    INC RD_NUM
@flags:
    LDA rd_tmp
    AND #RDF_RUN
    ORA #RDF_VALID
    STA (rd_ptr),Y
    INY
    LDA save_base
    STA (rd_ptr),Y
    INY
    LDA save_base+1
    STA (rd_ptr),Y
    LDA save_inplace
    BNE @saved
    LDA rd_end
    STA RD_FREE_LO
    LDA rd_end+1
    STA RD_FREE_HI
@saved:
.if P65_ENABLE_EXRAM
    BIT rd_mode
    BPL :+
    JSR _rd_trim            ; the last file may have shrunk
:
.endif
    CLC
    RTS

; Z=1 when the extent just validated ends at the free pointer.
_rd_is_last:
    LDA rd_end
    CMP RD_FREE_LO
    BNE @done
    LDA rd_end+1
    CMP RD_FREE_HI
@done:
    RTS

; ---------------------------------------------------------------------------
; _rd_del - Delete file by rd_idx
; The space of the last file is released immediately; other space needs PACK.
; Input:  rd_idx = entry to delete
; Output: C=0 OK; C=1, X = MSG_NOTFOUND, MSG_BUSY or MSG_CORRUPT (bank map)
; Modifies: A, X, Y, rd_ptr, rd_src, rd_size
; ---------------------------------------------------------------------------
_rd_del:
.if P65_EXTERNAL_BASIC
    LDA ramw_active
    BEQ :+
    LDX #MSG_BUSY
    SEC
    RTS
:
.endif
.if P65_ENABLE_EXRAM
    JSR _rd_check_banked    ; releasing banks needs an intact map
    BCS @done
.endif
    JSR _rd_valid_entry
    BCS @done
.if P65_ENABLE_VFS
    JSR _fio_rd_open
    LDX #MSG_BUSY
    BCS @done
.endif
    JSR _rd_extent
    BCS @remove             ; a damaged entry can still be removed
    JSR _rd_is_last
    BNE @remove
    LDA rd_src
    STA RD_FREE_LO
    LDA rd_src+1
    STA RD_FREE_HI
@remove:
    LDY #RDE_FLAGS
    LDA #0
    STA (rd_ptr),Y
    DEC RD_NUM
.if P65_ENABLE_EXRAM
    BIT rd_mode
    BPL :+
    JSR _rd_reclaim
:
.endif
    CLC
@done:
    RTS

; Set rd_ptr from rd_idx. C=0 and A = flags for a used entry, else C=1.
_rd_valid_entry:
    LDX #MSG_NOTFOUND
    LDA rd_idx
    CMP #RD_MAX_FILES
    BCS @done
    JSR _rd_ptr_from_idx
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    LSR
    BCS @used
    SEC
    RTS
@used:
    ROL
    CLC
@done:
    RTS

; ---------------------------------------------------------------------------
; _rd_run - Copy a program to its load address and call it
; Input:  rd_idx = dir entry index
; Output: C=0 the program returned with RTS
;         C=1, X = MSG_* - not started: no such entry, a DATA file, damaged
;         metadata, or a target outside RD_RUN_MIN..RD_RUN_END-1
; Modifies: A, X, Y, rd_ptr, rd_src, rd_dst, rd_size, os_ptr
; ---------------------------------------------------------------------------
_rd_run:
.if P65_ENABLE_EXRAM
    JSR _rd_check_banked
    BCS @done
.endif
    JSR _rd_valid_entry
    BCS @done
    AND #RDF_RUN
    BEQ @refuse
    JSR _rd_extent
    LDX #MSG_CORRUPT
    BCS @done
    LDY #RDE_LOAD_LO
    LDA (rd_ptr),Y
    STA rd_dst
    STA os_ptr
    INY
    LDA (rd_ptr),Y
    STA rd_dst+1
    STA os_ptr+1
    CMP #>RD_RUN_MIN
    BCC @refuse
    LDX #rd_dst
    JSR _rd_check_range
    BCS @refuse
.if P65_ENABLE_EXRAM
    BIT rd_mode
    BPL @internal
    LDA rd_end              ; end must not reach into the header
    CMP #<(RD_DATA_END+1)
    LDA rd_end+1
    SBC #>(RD_DATA_END+1)
    BRA @limit
@internal:
.endif
    LDA rd_end              ; end - 1 must be below RD_RUN_END
    CMP #1
    LDA rd_end+1
    SBC #>RD_RUN_END
@limit:
    BCS @refuse
.if P65_ENABLE_EXRAM
    JSR _rd_load
.else
    JSR _mem_move
.endif
    JSR @call
    CLC
@done:
    RTS
@refuse:
    LDX #MSG_RUNERR
    SEC
    RTS
@call:
    JMP (os_ptr)

; ---------------------------------------------------------------------------
; _rd_free - Print free and total space info to ACIA
; Modifies: A, X
; ---------------------------------------------------------------------------
_rd_free:
    JSR _rd_check
    BCS @invalid
    LDA #<str_free
    LDX #>str_free
    JSR _acia_puts
.if P65_ENABLE_EXRAM
    BIT rd_mode
    BPL :+
    JMP _rd_bank_free
:
.endif
    SEC
    LDA #<RD_DATA_END
    SBC RD_FREE_LO
    PHA
    LDA #>RD_DATA_END
    SBC RD_FREE_HI
    JSR _print_byte
    PLA
    JSR _print_byte
    JMP _acia_put_newline
@invalid:
    JMP _msg_print

; Validate all extents before moving files in ascending storage order.
; C=1 means the header or directory is inconsistent; no data was moved.
.if P65_SHELL_PACK
_rd_pack:
    JSR _rd_check
    jcs @error
    LDA RD_FREE_HI
    CMP #>RD_DATA
    jcc @error
    BNE @check_upper
    LDA RD_FREE_LO
    CMP #<RD_DATA
    jcc @error
@check_upper:
    LDA RD_FREE_HI
    CMP #>RD_END_EXCL
    BCC @start
    jne @error
    LDA RD_FREE_LO
    jne @error
@start:
    STZ pack_pass
@pass:
    LDA #<RD_DATA
    STA pack_cursor
    STA pack_dest
    LDA #>RD_DATA
    STA pack_cursor+1
    STA pack_dest+1
    STZ pack_done
@find:
    LDA #$FF
    STA pack_index
    STZ pack_total
    JSR _rd_first
@scan:
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    AND #RDF_VALID
    BEQ @next
    INC pack_total
    LDY #RDE_STOR_LO
    LDA (rd_ptr),Y
    STA rd_src
    INY
    LDA (rd_ptr),Y
    STA rd_src+1
    CMP pack_cursor+1
    BCC @next
    BNE @candidate
    LDA rd_src
    CMP pack_cursor
    BCC @next
@candidate:
    LDA pack_index
    CMP #$FF
    BEQ @best
    LDA rd_src+1
    CMP pack_best+1
    BCC @best
    BNE @next
    LDA rd_src
    CMP pack_best
    BCS @next
@best:
    LDA rd_src
    STA pack_best
    LDA rd_src+1
    STA pack_best+1
    LDA rd_idx
    STA pack_index
@next:
    JSR _rd_next_entry
    BCC @scan
    LDA pack_total
    CMP RD_NUM
    jne @error
    LDA pack_index
    CMP #$FF
    jeq @pass_done
    STA rd_idx
    JSR _rd_ptr_from_idx
    LDY #RDE_SIZE_LO
    LDA (rd_ptr),Y
    STA pack_size
    INY
    LDA (rd_ptr),Y
    STA pack_size+1
    ORA pack_size
    jeq @error
    CLC
    LDA pack_best
    ADC pack_size
    STA pack_cursor
    LDA pack_best+1
    ADC pack_size+1
    STA pack_cursor+1
    BCS @error
    CMP RD_FREE_HI
    BCC @extent_ok
    BNE @error
    LDA pack_cursor
    CMP RD_FREE_LO
    BCC @extent_ok
    BNE @error
@extent_ok:
    LDA pack_pass
    BEQ @advance
    LDA pack_best
    STA rd_src
    LDA pack_best+1
    STA rd_src+1
    LDA pack_dest
    STA rd_dst
    LDA pack_dest+1
    STA rd_dst+1
    LDY #RDE_STOR_LO
    LDA pack_dest
    STA (rd_ptr),Y
    INY
    LDA pack_dest+1
    STA (rd_ptr),Y
    LDA pack_size
    STA rd_size_lo
    LDA pack_size+1
    STA rd_size_hi
    JSR _mem_move
@advance:
    CLC
    LDA pack_dest
    ADC pack_size
    STA pack_dest
    LDA pack_dest+1
    ADC pack_size+1
    STA pack_dest+1
    INC pack_done
    JMP @find
@pass_done:
    LDA pack_done
    CMP pack_total
    BNE @error
    LDA pack_pass
    BNE @finish
    INC pack_pass
    JMP @pass
@finish:
    LDA pack_dest
    STA RD_FREE_LO
    LDA pack_dest+1
    STA RD_FREE_HI
    CLC
    RTS
@error:
    LDX #MSG_CORRUPT
    SEC
    RTS
.endif

; ---------------------------------------------------------------------------
; Strings
; ---------------------------------------------------------------------------

.segment "RODATA"

.if P65_EXTERNAL_BASIC
str_dir_hdr:  .byte "# NAME             SIZE LOAD  TYPE",13,10,0
rd_bad_chars: .byte $22,"*+,/:;<=>?[",$5C,"]|"
rd_bad_chars_end:
.else
str_dir_hdr:  .byte "# NAME     SIZE LOAD  TYPE",13,10,0
.endif
str_run_flag: .byte " [RUN]",0
str_data_flag:.byte " [DAT]",0
str_empty:    .byte "(empty)",0
str_free:     .byte "Free: $",0
; Header of an empty disk; the first four bytes are also the signature.
rd_blank_header:
.if P65_ENABLE_EXRAM
.if P65_EXTERNAL_BASIC
    .byte "AP3S",0
.else
    .byte "AP2S",0           ; the layout with the header at RD_HDR
.endif
.else
    .byte "APOS",0
.endif
    .word RD_DATA
    .res 9,0

.if P65_ENABLE_EXRAM
.include "appartus_rdbank.inc"
.endif

.if P65_EXTERNAL_BASIC
.include "appartus_rdwrite.inc"
.endif

.if P65_EXTERNAL_BASIC
.export _rd_dir_next
.segment "CODE"
; A=directory cursor, rd_dst=cleared VFS record. X=next cursor or FF EOF.
_rd_dir_next:
    PHA
    JSR _rd_check
    PLA
    BCS @bad
    STA rd_idx
@next:
    LDA rd_idx
    CMP #RD_MAX_FILES
    BCS @end
    JSR _rd_ptr_from_idx
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    AND #RDF_VALID
    BNE @entry
    INC rd_idx
    BRA @next
@entry:
    JSR _rd_extent
    BCS @bad
    LDY #RDE_SIZE_LO
    LDA (rd_ptr),Y
    LDY #2
    STA (rd_dst),Y
    LDY #RDE_SIZE_HI
    LDA (rd_ptr),Y
    LDY #3
    STA (rd_dst),Y
    LDX #0
@name:
    TXA
    TAY
    JSR _rd_name_get
    BEQ @name_done
    PHA
    TYA
    CLC
    ADC #6
    TAY
    PLA
    STA (rd_dst),Y
    INX
    CPX #RD_NAME_LEN
    BNE @name
@name_done:
    TXA
    BEQ @bad
    LDY #1
    STA (rd_dst),Y
    LDX rd_idx
    INX
    CLC
    RTS
@end:
    LDX #$FF
    CLC
    RTS
@bad:
    LDA #12
    SEC
    RTS
.endif
