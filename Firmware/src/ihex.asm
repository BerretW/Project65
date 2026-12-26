; ihex.asm – Intel HEX loader pro P65 minimal bootloader
;
; Formát záznamu:
;   :LLAAAATTDD...DDCC<CR><LF>
;   LL   = počet datových bajtů (1 bajt)
;   AAAA = cílová adresa big-endian (2 bajty)
;   TT   = typ: 00=data, 01=EOF, 02/04=extended address, ostatní přeskočeny
;   DD…  = datové bajty (LL kusů)
;   CC   = checksum (dvoujedn. doplněk součtu LL+AAAH+AAAL+TT+DD…)
;
; Čte bajt po bajtu ze sériového portu (ACIA, blokující).
; Přijímá jakoukoli příchozí BOM / CR / LF / mezery – čeká na ':'.
; ESC ($1B) přeruší nahrávání a vrátí $FF.
;
; Výstup: A = 0  → OK (všechny záznamy OK)
;         A = 1..254 → počet chybných záznamů nebo adres mimo RAM
;         A = $FF    → přerušeno klávesou ESC
;
; Průběhový výpis na ACIA:
;   '.' za každý OK záznam
;   'X' za chybný checksum nebo adresu mimo RAM
;   CR+LF před návratem
;
; ptr1 (cc65 ZP) se použije jako write pointer.

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on
.debuginfo  off

.importzp   ptr1

.segment "BSS"
ihex_errs:   .res 1     ; rejected records, saturates at 255
ihex_cksum:  .res 1     ; running sum of the current record
ihex_type:   .res 1
ihex_cnt:    .res 1     ; data bytes declared by the record
ihex_tmp:    .res 1
ihex_or:     .res 1     ; OR of all bytes of a record that is not stored
ihex_ext:    .res 1     ; nonzero: an extended address outside 64 KiB is active
ihex_bad:    .res 1

.export _ihex_load

.segment "CODE"

; Out: A = 0 OK, 1-254 number of rejected records, $FF cancelled with ESC
_ihex_load:
    stz ihex_errs
    stz ihex_ext
@record:
    jsr _acia_getc
    cmp #$1B
    bne @not_esc
    lda #$FF
    rts
@not_esc:
    cmp #':'
    bne @record
    stz ihex_cksum
    stz ihex_bad
    stz ihex_or
    jsr @rd_byte
    sta ihex_cnt
    tax                     ; X = remaining data bytes
    jsr @rd_byte
    sta ptr1+1
    jsr @rd_byte
    sta ptr1
    jsr @rd_byte
    sta ihex_type
    cmp #1
    beq @end_record
    cmp #0
    bne @other              ; only type 0 is stored

    ; The data must fit in $0000-$7FFF and no extended address may be active.
    lda ihex_ext
    bne @reject
    lda ptr1+1
    bmi @reject
    txa
    clc
    adc ptr1
    tay
    lda ptr1+1
    adc #0
    bpl @data               ; ends below $8000
    tya
    beq @data               ; ends exactly at $8000
@reject:
    inc ihex_bad
@other:
    lda #1                  ; read the data, but do not store it
    bra @start
@data:
    lda #0
@start:
    tay                     ; Y=0 store, Y=1 skip
    txa
    beq @data_end
@next:
    jsr @rd_byte
    cpy #0
    bne @skip
    sta (ptr1)
    inc ptr1
    bne @count
    inc ptr1+1
    bra @count
@skip:
    ora ihex_or
    sta ihex_or
@count:
    dex
    bne @next
@data_end:
    lda ihex_type
    cmp #2
    beq @extended
    cmp #4
    bne @verify
@extended:                  ; only a zero segment/linear base is supported
    lda ihex_cnt
    eor #2
    ora ptr1
    ora ptr1+1
    ora ihex_or
    sta ihex_ext
    sta ihex_bad
@verify:
    jsr @rd_byte
    lda ihex_cksum
    ora ihex_bad
    beq @good
    jsr @count_error
    lda #'X'
    bra @report
@good:
    lda #'.'
@report:
    jsr _acia_putc
    jmp @record

@end_record:
    jsr @rd_byte
    lda ihex_cksum
    beq @finish
    jsr @count_error
@finish:
    jsr _acia_put_newline
    lda ihex_errs
    rts

@count_error:
    inc ihex_errs
    bne @counted
    dec ihex_errs
@counted:
    rts

; Read two hex digits into A and add them to the checksum. Preserves X and Y.
; A character that is not a hex digit rejects the whole record.
@rd_byte:
    jsr @rd_nib
    asl
    asl
    asl
    asl
    sta ihex_tmp
    jsr @rd_nib
    ora ihex_tmp
    pha
    clc
    adc ihex_cksum
    sta ihex_cksum
    pla
    rts
@rd_nib:
    jsr _acia_getc
    jsr _hex_nib
    bcc @valid
    inc ihex_bad
@valid:
    and #$0F
    rts
