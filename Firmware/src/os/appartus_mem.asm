; appartus_mem.asm - shared block operations on fixed internal RAM.
;
; Arguments live in the OS zero page: rd_src, rd_dst, rd_size_hi:rd_size_lo.
; rd_size is always preserved, so callers may use it for metadata afterwards.
; The high bytes of rd_src and rd_dst are consumed. A, X and Y are clobbered.

.setcpu "65C02"

.importzp rd_src, rd_dst, rd_size_lo, rd_size_hi
.export _mem_move, _mem_zero
.export _rd_memcpy : absolute

_rd_memcpy = _mem_move          ; public name behind OS_RD_CPY ($FF4E)

.segment "CODE"

; Copy rd_size bytes; the ranges may overlap in either direction.
_mem_move:
    LDX rd_size_hi
    LDA rd_src
    CMP rd_dst
    LDA rd_src+1
    SBC rd_dst+1
    BCS @forward

    ; Destination is higher: start at the end and work down.
    TXA
    CLC
    ADC rd_src+1
    STA rd_src+1
    TXA
    CLC
    ADC rd_dst+1
    STA rd_dst+1
    INX
    LDY rd_size_lo
    BEQ @lower_page
@down:
    DEY
    LDA (rd_src),Y
    STA (rd_dst),Y
    TYA
    BNE @down
@lower_page:
    DEC rd_src+1
    DEC rd_dst+1
    DEX
    BNE @down
    RTS

@forward:
    LDY #0
    TXA
    BEQ @tail
@page:
    LDA (rd_src),Y
    STA (rd_dst),Y
    INY
    BNE @page
    INC rd_src+1
    INC rd_dst+1
    DEX
    BNE @page
@tail:
    CPY rd_size_lo
    BEQ @done
    LDA (rd_src),Y
    STA (rd_dst),Y
    INY
    BRA @tail
@done:
    RTS

; Clear rd_size bytes at rd_dst.
_mem_zero:
    LDX rd_size_hi
    LDY #0
    TYA
    CPX #0
    BEQ @tail
@page:
    STA (rd_dst),Y
    INY
    BNE @page
    INC rd_dst+1
    DEX
    BNE @page
@tail:
    CPY rd_size_lo
    BEQ @done
    STA (rd_dst),Y
    INY
    BRA @tail
@done:
    RTS
