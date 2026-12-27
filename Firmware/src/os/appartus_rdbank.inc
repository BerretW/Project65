; appartus_rdbank.inc - EXRAM storage backend of appartus_ramdisk.asm
;
; Header and directory are at $7EF0-$7FFF. In EXRAM mode the storage address of
; a file (RDE_STOR) and the free pointer are 16-bit numbers of 256-byte pages in
; a logical disk; sizes stay in bytes. Logical bank n = pages n*64 to n*64+63 is
; held by physical bank rd_map[n], owner BANK_OWNER_RAMDISK. Banks are taken
; when a file needs them, so that rd_banks = ceil(free pointer / 64).
;
; "Units" below are what the storage address counts: bytes in the internal
; RAMDisk, pages in EXRAM. Everything here runs from ROM and restores the
; caller's bank (_ex_bank).

.import _ex_alloc, _ex_free, _ex_owned, _ex_release
.import _ex_owners, _ex_bank, _ex_count
.importzp io_buf

.export _rd_mount, _rd_load, _rd_peek, mem_top
.if P65_ENABLE_VFS
.export _rd_verify
.endif

BANK_OWNER_RAMDISK = $04
MMU = $C080
RD_MAP_SIZE = 32

; End of the BASIC arrays and of the GO area (high bytes). With a card the
; internal RAMDisk data area becomes program memory.
MEM_TOP_HI       = $5E
MEM_TOP_EXRAM_HI = $7E
.assert MEM_TOP_EXRAM_HI * 256 <= RD_DATA_END, error, "Program memory overlaps the RAMDisk metadata"

.segment "BSS"
rd_mode:    .res 1          ; 0 not mounted (hardware reset), 1 internal, $80 EXRAM
rd_banks:   .res 1          ; logical banks in use
rd_map:     .res RD_MAP_SIZE ; logical bank -> physical bank
mem_top:    .res 1          ; MEM_TOP_HI or MEM_TOP_EXRAM_HI, set by _rd_mount
rd_units:   .res 2          ; _rd_units result
save_units: .res 2          ; units of the data being saved
xfer_page:  .res 2
xfer_left:  .res 1
xfer_side:  .res 1
bank_tmp:   .res 1
bank_need:  .res 1

.segment "CODE"

; Select the backend and make sure the disk is usable; C=1 when it was formatted.
; Only the first call after a hardware reset chooses: the ownership table was
; zeroed then, so an EXRAM disk always starts empty. A soft RESET keeps both.
_rd_mount:
    LDA rd_mode
    BNE @keep
    INC rd_mode
    LDA #MEM_TOP_HI
    STA mem_top
    LDA _ex_count           ; probed by the caller
    BEQ @keep
    LDA #MEM_TOP_EXRAM_HI
    STA mem_top
    LDA #$80
    STA rd_mode
    BRA @format
@keep:
    JSR _rd_check
    BCC @done
@format:
.if P65_EXTERNAL_BASIC
    ; Recognized older layout is not a blank disk. Never erase it implicitly.
    LDA RD_HDR
    CMP #'A'
    BNE @standard
    LDA RD_HDR+1
    CMP #'P'
    BNE @standard
    LDA RD_HDR+2
    CMP #'3'
    BEQ @init
    CMP #'2'
    BNE @standard
    LDA RD_HDR+3
    CMP #'S'
    BEQ @incompatible
    CMP #'X'
    BEQ @incompatible
@standard:
    LDA $6000
    CMP #'A'
    BNE @init
    LDA $6001
    CMP #'P'
    BNE @init
    LDA $6002
    CMP #'O'
    BNE @init
    LDA $6003
    CMP #'S'
    BNE @init
@incompatible:
    LDA #<rd_incompatible
    LDX #>rd_incompatible
    JSR _acia_print_nl
    CLC
    RTS
@init:
.endif
    JSR _rd_init
    SEC
@done:
    RTS

; rd_units = units needed for rd_size bytes. C=1 when that does not fit a byte
; count of pages.
_rd_units:
.if P65_EXTERNAL_BASIC
    LDA rd_size_lo
    ORA rd_size_hi
    BNE :+
    LDA #1
    LDX #0
    BRA @store
:
.endif
    LDA rd_size_lo
    LDX rd_size_hi
    BIT rd_mode
    BPL @store
    CMP #1                  ; round up to whole pages
    TXA
    ADC #0
    BCS @done
    LDX #0
@store:
    STA rd_units
    STX rd_units+1
    CLC
@done:
    RTS

; rd_end = pointer at zero page X + rd_units; C=1 on overflow.
_rd_add_units:
    CLC
    LDA 0,X
    ADC rd_units
    STA rd_end
    LDA 1,X
    ADC rd_units+1
    STA rd_end+1
    RTS

; Validate the stored extent rd_src/rd_size: not empty, below the free pointer.
_rd_bank_extent:
    LDA rd_size_lo
    ORA rd_size_hi
.if P65_EXTERNAL_BASIC
    BNE :+
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    AND #RDF_EMPTY
:
.endif
    BEQ @bad
    JSR _rd_units
    BCS @done
    LDX #rd_src
    JSR _rd_add_units
    BCS @done
    LDA RD_FREE_LO
    CMP rd_end
    LDA RD_FREE_HI
    SBC rd_end+1
    BCC @bad
    CLC
@done:
    RTS
@bad:
    SEC
    RTS

; A = (X:A) / 64, the logical bank of page X:A (X < $40).
_rd_bankno:
    STX bank_tmp
    ASL A
    ROL bank_tmp
    ASL A
    ROL bank_tmp
    LDA bank_tmp
    RTS

; A = banks needed for X:A pages; C=1 when that is more than any disk has.
_rd_banks_for:
    CPX #$10
    BCS @done
    ADC #63
    BCC :+
    INX
:
    JSR _rd_bankno
    CLC
@done:
    RTS

; Select the bank of logical page X:A. Returns X = physical bank and A = page
; inside the window (0-$3F). End with _rd_unbank.
_rd_window:
    PHA
    JSR _rd_bankno
    AND #31
    TAX
    LDA rd_map,X
    AND #31
    TAX
    STA MMU,X
    PLA
    AND #$3F
    RTS

; Back to the caller's bank. Preserves A.
_rd_unbank:
    LDX _ex_bank
    STA MMU,X
    RTS

; A = byte Y:X of the file stored at io_buf. Preserves X and Y; clobbers io_buf.
_rd_peek:
    PHX
    PHY
    BIT rd_mode
    BMI @bank
    TXA
    CLC
    ADC io_buf
    STA io_buf
    TYA
    ADC io_buf+1
    STA io_buf+1
    LDA (io_buf)
    PLY
    PLX
    RTS
@bank:
    TYA
    CLC
    ADC io_buf
    LDX io_buf+1
    BCC :+
    INX
:
    JSR _rd_window
    ORA #$80
    STA io_buf+1
    PLY
    PLX
    STX io_buf
    PHX
    LDA (io_buf)
    JSR _rd_unbank
    PLX
    RTS

; _rd_load copies rd_size bytes from storage rd_src to RAM rd_dst, _rd_store
; from RAM rd_src to storage rd_dst. rd_size survives, the pointers do not.
_rd_load:
    LDX #0
    BRA _rd_xfer
_rd_store:
    LDX #2
; X = zero page offset from rd_src of the storage side.
_rd_xfer:
    BIT rd_mode
    BMI @bank
    JMP _mem_move
@bank:
    STX xfer_side
    LDA rd_src,X
    STA xfer_page
    LDA rd_src+1,X
    STA xfer_page+1
    STZ rd_src,X
    LDA rd_size_hi
    STA xfer_left           ; full pages
@page:
    LDA xfer_left
    ORA rd_size_lo
    BEQ @done
    LDA xfer_page
    LDX xfer_page+1
    JSR _rd_window
    ORA #$80
    LDX xfer_side
    STA rd_src+1,X
    LDY #0
@byte:
    LDA (rd_src),Y
    STA (rd_dst),Y
    INY
    BEQ @full
    LDA xfer_left
    BNE @byte
    CPY rd_size_lo
    BNE @byte
    BRA @done
@full:
    DEC xfer_left
    INC xfer_page
    BNE :+
    INC xfer_page+1
:
    LDA xfer_side           ; advance the RAM side
    EOR #2
    TAX
    INC rd_src+1,X
    BRA @page
@done:
    JMP _rd_unbank

; Preflight the block at rd_dst of rd_size bytes (rd_units units) and set rd_end.
; C=1 when it does not fit, with nothing allocated; else its banks are owned.
_rd_place:
    LDX #rd_dst
    BIT rd_mode
    BMI @bank
    JMP _rd_check_area
@bank:
    JSR _rd_add_units
    BCS @done
    LDA rd_end
    LDX rd_end+1
    JSR _rd_banks_for
    BCS @done
    STA bank_need
    SEC
    SBC rd_banks
    BCC @fits
    BEQ @fits
    STA bank_tmp            ; missing banks
    LDA #0
    JSR _ex_owned           ; A = free banks
    CMP bank_tmp
    BCC @full
@alloc:                     ; cannot fail: that many are free
    LDA #BANK_OWNER_RAMDISK
    JSR _ex_alloc
    LDX rd_banks
    STA rd_map,X
    INC rd_banks
    LDA rd_banks
    CMP bank_need
    BCC @alloc
@fits:
    CLC
@done:
    RTS
@full:
    SEC
    RTS

; Release the banks behind the free pointer.
_rd_trim:
    LDA RD_FREE_LO
    LDX RD_FREE_HI
    JSR _rd_banks_for
    BCS @done
    STA bank_need
@next:
    LDA bank_need
    CMP rd_banks
    BCS @done
    DEC rd_banks
    LDX rd_banks
    LDA rd_map,X
    TAX
    LDA #BANK_OWNER_RAMDISK
    JSR _ex_free
    BRA @next
@done:
    RTS

; After a delete: lower the free pointer to the end of the last file and release
; the banks behind it. Preserves rd_idx; clobbers rd_src and rd_size.
_rd_reclaim:
    LDA rd_idx
    PHA
    STZ xfer_page
    STZ xfer_page+1
    JSR _rd_first
@entry:
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    LSR
    BCC @next
    JSR _rd_extent
    BCS @done               ; damaged: keep everything
    LDA xfer_page
    CMP rd_end
    LDA xfer_page+1
    SBC rd_end+1
    BCS @next
    LDA rd_end
    STA xfer_page
    LDA rd_end+1
    STA xfer_page+1
@next:
    JSR _rd_next_entry
    BCC @entry
    LDA xfer_page
    STA RD_FREE_LO
    LDA xfer_page+1
    STA RD_FREE_HI
    JSR _rd_trim
@done:
    PLA
    STA rd_idx
    JMP _rd_ptr_from_idx

; C=1 unless the bank map matches the free pointer and the ownership table: the
; bank count fits the map and the card, and every mapped bank is in range, owned
; by the RAMDisk and listed once. This also bounds the free pointer by the
; capacity of the card.
_rd_bank_check:
    LDA RD_FREE_LO
    LDX RD_FREE_HI
    JSR _rd_banks_for
    BCS @done
    CMP rd_banks
    BNE @bad
    CMP #RD_MAP_SIZE+1
    BCS @done
    TAX
    LDA _ex_count
    CMP rd_banks
    BCC @bad
@bank:
    DEX
    BMI @good
    LDY rd_map,X
    CPY _ex_count
    BCS @done
    LDA _ex_owners,Y
    CMP #BANK_OWNER_RAMDISK
    BNE @bad
    TXA
    TAY
@unique:
    DEY
    BMI @bank
    LDA rd_map,Y
    CMP rd_map,X
    BNE @unique
@bad:
    SEC
@done:
    RTS
@good:
    CLC
    RTS

; Print the bytes a save could still use: (free + own banks) * 64 - used pages.
_rd_bank_free:
    LDA #0
    JSR _ex_owned
    CLC
    ADC rd_banks
    STA bank_tmp
    LDA #0
    LSR bank_tmp
    ROR A
    LSR bank_tmp
    ROR A                   ; bank_tmp:A = banks * 64 pages
    SEC
    SBC RD_FREE_LO
    PHA
    LDA bank_tmp
    SBC RD_FREE_HI
    JSR _print_byte
    PLA
    JSR _print_byte
    LDA #0
    JSR _print_byte
    JMP _acia_put_newline

.if P65_ENABLE_VFS
; Validate the entry at rd_ptr before it is opened. Preserves rd_src and rd_size.
_rd_verify:
.if !P65_EXTERNAL_BASIC
    CLC
    BIT rd_mode
    BPL @done
.endif
    LDA rd_src
    PHA
    LDA rd_src+1
    PHA
    LDA rd_size_lo
    PHA
    LDA rd_size_hi
    PHA
    JSR _rd_check
    BCS @restore
    JSR _rd_extent
@restore:
    PLA
    STA rd_size_hi
    PLA
    STA rd_size_lo
    PLA
    STA rd_src+1
    PLA
    STA rd_src
@done:
    RTS
.endif

.if P65_ENABLE_PACK
; OS_RD_MAINT, the ROM part of RDPACK.P65 (see kernel_api.inc). The map and the
; bank release stay here; the program moves the pages and the storage addresses.
; A = RD_MAINT_*. C=1: refused, nothing changed, A = RD_MAINT_ERR_*.
RD_MAINT_BANK        = 1     ; public values, as in kernel_api.inc
RD_MAINT_COMMIT      = 2
RD_MAINT_ERR_NONE    = 0
RD_MAINT_ERR_CORRUPT = 1
RD_MAINT_ERR_BUSY    = 2

_rd_maint:
    BIT rd_mode
    BPL @absent
    CMP #RD_MAINT_BANK
    BEQ @bank
    CMP #RD_MAINT_COMMIT+1
    BCS @absent
    TAY
    PHY
    JSR _rd_check           ; signature, bank map and bank owners
    PLY
    LDA #RD_MAINT_ERR_CORRUPT
    BCS @done
.if P65_ENABLE_VFS
    JSR _fio_files_open     ; keeps Y
    LDA #RD_MAINT_ERR_BUSY
    BCS @done
.endif
    CPY #RD_MAINT_COMMIT
    BCC @count
    JSR _rd_reclaim         ; only lowers the free page; returns C=0
@count:
    LDA rd_banks
    RTS
@bank:
    CPX rd_banks
    BCS @absent
    LDA rd_map,X
    RTS
@absent:
    SEC
    LDA #RD_MAINT_ERR_NONE
@done:
    RTS
.endif

.if P65_EXTERNAL_BASIC
.segment "RODATA"
rd_incompatible: .asciiz "?INVALID RAMDISK - BACKUP THEN FORMAT"
.endif
