; Native VFS RAMDisk writer. One unpublished append extent; the old entry
; remains intact until CLOSE. Only the free pointer and owned banks change
; during WRITE. ABORT restores the original pointer and releases new banks.
; Existing RAM readers are independent; legacy SAVE/DEL and PACK are fenced.
.export _rdw_open, _rdw_write, _rdw_finish, _rdw_abort, ramw_active

.segment "BSS"
ramw_active: .res 1
ramw_index:  .res 1
ramw_name:   .res RD_NAME_LEN
ramw_base:   .res 2
ramw_pos:    .res 2
ramw_next:   .res 2
ramw_buffer: .res 2
ramw_flags:  .res 1

.segment "CODE"
; os_ptr = validated name, A = OPEN flags. Returns VFS error code/C.
_rdw_open:
    STA ramw_flags
    LDA ramw_active
    jne rdw_busy
    JSR _rd_check
    jcs rdw_corrupt
    JSR _rd_find
    BCS @new
    LDA ramw_flags
    AND #8
    BEQ rdw_exists
    JSR _fio_rd_open
    jcs rdw_busy
    JSR _rd_extent
    jcs rdw_corrupt
    BRA @slot
@new:
    JSR _rd_first
@next:
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    LSR
    BCC @slot
    JSR _rd_next_entry
    BCC @next
    BRA rdw_full
@slot:
    LDA rd_idx
    STA ramw_index
    LDY #0
@name:
    LDA (os_ptr),Y
    BEQ @pad
    JSR _con_upper
    STA ramw_name,Y
    INY
    CPY #RD_NAME_LEN
    BNE @name
    BRA @base
@pad:
    STA ramw_name,Y
    INY
    CPY #RD_NAME_LEN
    BNE @pad
@base:
    LDA RD_FREE_LO
    STA ramw_base
    LDA RD_FREE_HI
    STA ramw_base+1
    STZ ramw_pos
    STZ ramw_pos+1
    STZ ramw_next
    STZ ramw_next+1
    JSR rdw_reserve        ; empty file reserves one unit too
    BCS rdw_full
    INC ramw_active
    LDA #0
    RTS
rdw_exists:
    LDA #6
    BRA rdw_error
rdw_full:
    LDA #8
    BRA rdw_error
rdw_busy:
    LDA #4
    BRA rdw_error
rdw_corrupt:
    LDA #12
rdw_error:
    SEC
    RTS

; Preflight complete target length ramw_next, allocate before touching bytes.
rdw_reserve:
    LDA ramw_base
    STA rd_dst
    LDA ramw_base+1
    STA rd_dst+1
    LDA ramw_next
    STA rd_size_lo
    LDA ramw_next+1
    STA rd_size_hi
    ORA rd_size_lo
    BNE :+
    INC rd_size_lo         ; allocate one storage unit for empty file
:
    JSR _rd_units
    BCS @done
    JSR _rd_place
    BCS @done
    LDA rd_end
    STA RD_FREE_LO
    LDA rd_end+1
    STA RD_FREE_HI
@done:
    RTS

; rd_dst = fixed RAM source, rd_size = number of bytes.
; All-or-nothing per call: no bytes written on capacity/overflow errors.
_rdw_write:
    LDA rd_size_lo
    ORA rd_size_hi
    jeq @ok
    LDA rd_dst
    STA ramw_buffer
    LDA rd_dst+1
    STA ramw_buffer+1
    CLC
    LDA ramw_pos
    ADC rd_size_lo
    STA ramw_next
    LDA ramw_pos+1
    ADC rd_size_hi
    STA ramw_next+1
    BCS rdw_full
    JSR _rd_check
    BCS rdw_corrupt
    JSR rdw_reserve
    BCS rdw_full
    LDA ramw_buffer
    STA rd_src
    LDA ramw_buffer+1
    STA rd_src+1
@byte:
    BIT rd_mode
    BMI @bank
    CLC
    LDA ramw_base
    ADC ramw_pos
    STA io_buf
    LDA ramw_base+1
    ADC ramw_pos+1
    STA io_buf+1
    BRA @copy
@bank:
    CLC
    LDA ramw_base
    ADC ramw_pos+1
    LDX ramw_base+1
    BCC :+
    INX
:
    JSR _rd_window
    ORA #$80
    STA io_buf+1
    LDA ramw_pos
    STA io_buf
@copy:
    LDA (rd_src)
    STA (io_buf)
    INC rd_src
    BNE :+
    INC rd_src+1
:
    INC ramw_pos
    BNE :+
    INC ramw_pos+1
:
    LDA ramw_pos
    CMP ramw_next
    BNE @byte
    LDA ramw_pos+1
    CMP ramw_next+1
    BNE @byte
    BIT rd_mode
    BPL @ok
    JSR _rd_unbank
@ok:
    LDA #0
    CLC
    RTS

; Commit directory entry only when all outstanding readers of the old
; version close. The new data is ordinary DATA with load address zero.
_rdw_finish:
    JSR _rd_check
    jcs rdw_corrupt
    LDA ramw_index
    STA rd_idx
    JSR _fio_rd_open
    jcs rdw_busy
    JSR _rd_ptr_from_idx
    LDY #RDE_FLAGS
    LDA (rd_ptr),Y
    LSR
    BCS :+
    INC RD_NUM
:
    LDY #RD_NAME_LEN-1
@name:
    LDA ramw_name,Y
    JSR _rd_name_put
    DEY
    BPL @name
    LDY #RDE_LOAD_LO
    LDA #0
    STA (rd_ptr),Y
    INY
    STA (rd_ptr),Y
    INY
    LDA ramw_pos
    STA (rd_ptr),Y
    INY
    LDA ramw_pos+1
    STA (rd_ptr),Y
    INY
    LDA ramw_pos
    ORA ramw_pos+1
    BNE :+
    LDA #(RDF_VALID|RDF_EMPTY)
    BRA @flags
:
    LDA #RDF_VALID
@flags:
    STA (rd_ptr),Y
    INY
    LDA ramw_base
    STA (rd_ptr),Y
    INY
    LDA ramw_base+1
    STA (rd_ptr),Y
    STZ ramw_active
    LDA #0
    CLC
    RTS

_rdw_abort:
    LDA ramw_active
    BEQ @done
    LDA ramw_base
    STA RD_FREE_LO
    LDA ramw_base+1
    STA RD_FREE_HI
    STZ ramw_active
    BIT rd_mode
    BPL @done
    JSR _rd_trim
@done:
    LDA #0
    CLC
    RTS
