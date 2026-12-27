; RDPACK.P65 - compacts the EXRAM RAMDisk; the PACK command of EXRAM ROMs.
; XLOAD it, then XRUN RDPACK. Built with -D RDPACK_HEX it is RDPACK.hex, for a
; disk that leaves no bank free to load a module: LOAD, then GO 1800.
;
; The ROM checks the header and the bank map and commits the result
; (OS_RD_MAINT). This program checks the whole directory before it moves
; anything, and changes only the storage page of each file.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

.ifndef RDPACK_HEX
.segment "HEADER"
    .res 64, 0
.endif

.segment "CODE"
    LDA OS_RD_MAINT         ; ROMs without the service have other code here
    CMP #$4C
    BNE no_service
    LDA #RD_MAINT_CHECK
    JSR OS_RD_MAINT
    BCS refused
    STZ pass
    JSR walk                ; check every file first
    BCS corrupt
    INC pass
    JSR walk                ; then move them
    BCS copy_failed
    LDA #RD_MAINT_COMMIT
    JSR OS_RD_MAINT
    BCS refused
    LDA RD_EXRAM_HDR+RDH_FREE
    CMP dest
    BNE corrupt
    LDA RD_EXRAM_HDR+RDH_FREE+1
    CMP dest+1
    BNE corrupt
    LDA #<str_packed
    LDX #>str_packed
    BRA print
refused:                    ; A = RD_MAINT_ERR_*
    CMP #RD_MAINT_ERR_CORRUPT
    BEQ corrupt
    CMP #RD_MAINT_ERR_BUSY
    BNE no_service
    LDA #<str_busy
    LDX #>str_busy
    BRA print
no_service:
    LDA #<str_service
    LDX #>str_service
    BRA print
copy_failed:
    LDA #<str_copy
    LDX #>str_copy
    BRA print
corrupt:
    LDA #<str_corrupt
    LDX #>str_corrupt
print:
    JMP ROM_PRINTNL

; One pass over the files in storage order; pass 1 also moves each file down to
; dest. C=1: the directory is inconsistent (pass 0) or a copy was refused.
; X and Y are byte offsets of directory entries.
walk:
    STZ cursor              ; end of the previous file
    STZ cursor+1
    STZ dest
    STZ dest+1
    STZ done
next_file:                  ; Y = the first file at or above cursor
    STZ count
    STZ found
    LDX #0
scan:
    LDA RD_EXRAM_DIR+RDE_FLAGS,X
    AND #RDF_VALID
    BEQ skip
    INC count
    LDA RD_EXRAM_DIR+RDE_STOR_LO,X
    CMP cursor
    LDA RD_EXRAM_DIR+RDE_STOR_HI,X
    SBC cursor+1
    BCC skip
    LDA found
    BEQ take
    LDA RD_EXRAM_DIR+RDE_STOR_LO,X
    CMP RD_EXRAM_DIR+RDE_STOR_LO,Y
    LDA RD_EXRAM_DIR+RDE_STOR_HI,X
    SBC RD_EXRAM_DIR+RDE_STOR_HI,Y
    BCS skip
take:
    TXA
    TAY
    INC found
skip:
    TXA
    CLC
    ADC #16
    TAX
    BNE scan

    LDA count
    CMP RD_EXRAM_HDR+RDH_COUNT
    jne bad
    LDA found
    jeq last

    LDA RD_EXRAM_DIR+RDE_SIZE_LO,Y
    ORA RD_EXRAM_DIR+RDE_SIZE_HI,Y
    BNE :+
    LDA RD_EXRAM_DIR+RDE_FLAGS,Y
    AND #RDF_EMPTY
    jeq bad                  ; a zero size without marker is corrupt
    LDA #1                  ; empty file reserves one page
    CLC
    BRA @units
:
    LDA RD_EXRAM_DIR+RDE_SIZE_LO,Y
    CMP #1                  ; units = size in pages, rounded up
    LDA RD_EXRAM_DIR+RDE_SIZE_HI,Y
    ADC #0
@units:
    STA units
    LDA #0
    ROL A
    STA units+1
    CLC
    LDA RD_EXRAM_DIR+RDE_STOR_LO,Y
    STA src
    ADC units
    STA cursor
    LDA RD_EXRAM_DIR+RDE_STOR_HI,Y
    STA src+1
    ADC units+1
    STA cursor+1
    jcs bad
    LDA RD_EXRAM_HDR+RDH_FREE
    CMP cursor
    LDA RD_EXRAM_HDR+RDH_FREE+1
    SBC cursor+1
    jcc bad                 ; past the free page

    LDA pass
    BEQ advance
    LDA src
    CMP dest
    BNE move
    LDA src+1
    CMP dest+1
    BEQ advance             ; already in place
move:
    STY entry
    LDA dest
    STA to
    LDA dest+1
    STA to+1
    LDA units
    STA left
    LDA units+1
    STA left+1
copy:                       ; ascending pages are safe: dest < src
    JSR copy_page
    BCS done_copy
    INC src
    BNE :+
    INC src+1
:
    INC to
    BNE :+
    INC to+1
:
    LDA left
    BNE :+
    DEC left+1
:
    DEC left
    LDA left
    ORA left+1
    BNE copy
    LDY entry               ; the data is in place; now point the entry at it
    LDA dest
    STA RD_EXRAM_DIR+RDE_STOR_LO,Y
    LDA dest+1
    STA RD_EXRAM_DIR+RDE_STOR_HI,Y
advance:
    CLC
    LDA dest
    ADC units
    STA dest
    LDA dest+1
    ADC units+1
    STA dest+1
    INC done
    JMP next_file
last:
    LDA done                ; fewer than count: two files overlap
    CMP count
    BNE bad
    CLC
    RTS
bad:
    SEC
done_copy:
    RTS

; Copy logical page src of the disk to page to. C=1 refused.
copy_page:
    LDA to
    LDX to+1
    JSR locate
    BCS @done
    STX dst_bank
    STA OS_ZP_RDDST+1
    LDA src
    LDX src+1
    JSR locate
    BCS @done
    STA OS_ZP_RDSRC+1
    STZ OS_ZP_RDSRC
    STZ OS_ZP_RDDST
    STZ OS_ZP_SIZELO
    LDA #1
    STA OS_ZP_SIZEHI
    LDY dst_bank
    LDA #BANK_OWNER_RAMDISK
    JMP OS_BANK_COPY        ; X = source bank
@done:
    RTS

; A/X = logical page lo/hi -> X = physical bank, A = page inside it.
; C=1: the page is past the banks of the disk.
locate:
    STA page
    STX bank
    ASL A
    ROL bank
    ASL A
    ROL bank                ; bank = page / 64
    LDX bank
    LDA #RD_MAINT_BANK
    JSR OS_RD_MAINT
    BCS @done
    TAX
    LDA page
    AND #$3F
@done:
    RTS

str_packed:  .asciiz "RAMDisk packed."
str_service: .asciiz "?NO PACK SERVICE"
str_corrupt: .asciiz "?INVALID RAMDISK"
str_busy:    .asciiz "?CLOSE FILES FIRST"
str_copy:    .asciiz "?EXRAM/P65 ERROR"

pass:     .res 1
count:    .res 1            ; valid entries
found:    .res 1
done:     .res 1            ; files handled in this pass
entry:    .res 1
dst_bank: .res 1
page:     .res 1
bank:     .res 1
cursor:   .res 2
dest:     .res 2            ; next compacted page
units:    .res 2
src:      .res 2
to:       .res 2
left:     .res 2
