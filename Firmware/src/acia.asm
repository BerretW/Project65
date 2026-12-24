
          .setcpu		"65C02"
          .smart		on
          .autoimport	on

          .include "io.inc65"
					.include "macros_65C02.inc65"
					.include "zeropage.inc65"
          .zeropage

          tmpstack:			.res 1


          .importzp	tmp1, tmp2, tmp3, tmp4, ptr1, ptr2, ptr3, ptr4
          .globalzp tmpstack

                    .export _acia_init
                    .export _acia_putc
                    .export _acia_puts
					          .export _acia_getc
                    .export _acia_put_newline
                    .export _acia_scan
                    .export _acia_print_nl

                    .code

; void acia_init()
; Initialize the ACIA
_acia_init:        pha
                  lda #(ACIA_PARITY_DISABLE | ACIA_ECHO_DISABLE | ACIA_TX_INT_DISABLE_RTS_LOW | ACIA_RX_INT_DISABLE | ACIA_DTR_LOW)
                  sta ACIA_COMMAND
                  lda #(ACIA_STOP_BITS_1 | ACIA_DATA_BITS_8 | ACIA_CLOCK_INT | ACIA_BAUD_19200)
                  sta ACIA_CONTROL
                  pla
                  rts

; void acia_putc(char c)
; Send the character c to the serial line
; @in A (c) character to send
_acia_putc:
                    ; R6551 TDRE (status bit 4) gates every write.
                    pha
@wait_txd_empty:    lda ACIA_STATUS
                    and #ACIA_STATUS_TX_EMPTY
                    beq @wait_txd_empty
                    pla
                    sta ACIA_DATA
                    rts

; void acia_puts(const char * s)
; Send the zero terminated string pointed to by A/X
; @in A/X (s) pointer to the string to send
; @mod ptr1
_acia_puts:         phay
                    sta ptr1
                    stx ptr1 + 1
                    ldy #0
@next_char:         lda (ptr1),y
                    beq @eos
                    jsr _acia_putc
                    iny
                    bne @next_char
                    inc ptr1+1      ; Y wrapped 255→0: advance base ptr to next page
                    bra @next_char  ; continue from Y=0
@eos:               play
                    rts
; void acia_put_newline()
; Send a newline character
_acia_put_newline:  PHA
                    LDA #$0D
                    JSR _acia_putc
                    LDA #$0A
                    JSR _acia_putc
                    PLA
                    RTS

;---------------
; print string then new line
;---------------
_acia_print_nl:  JSR     _acia_puts
                 JMP     _acia_put_newline


; char acia_getc()
; Wait until a character was reveiced and return it
; @out A The received character
_acia_getc:
@wait_rxd_full:     lda ACIA_STATUS
                    and #ACIA_STATUS_RX_FULL
                    beq @wait_rxd_full
                    lda ACIA_DATA
                    rts

_acia_scan:         lda ACIA_STATUS           ;nacte status ACIA
                    and #ACIA_STATUS_RX_FULL  ;porovna status s RX_full bitem
                    beq @end                  ;pokud je vysledek 0 skoci na @end, pokud ne tak pokracuje
                    lda ACIA_DATA             ;nacte do A data z ACIA
                    RTS                       ;vyskočí z podprogramu
@end:               LDA #$00                   ;načte 0 do A
                    RTS                       ;vyskočí z podprogramu
