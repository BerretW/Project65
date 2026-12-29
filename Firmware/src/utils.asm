.include "io.inc65"
.include "macros_65C02.inc65"

.zeropage
_delay_lo:				.res 1
_delay_hi:				.res 1
; Retain the previous zero-page layout for callers.
TQ:               .res 1
B:                .res 1

.setcpu		"65C02"
.smart		on
.autoimport	on
.case		on
.debuginfo	off
.importzp	ptr1
.macpack	longbranch

.ifdef P65_MINIMAL
.export _write_to_RAM, _start_ram
.endif
.export _delay
.export _init_vec
.export _input_scan
.export _get_input
.export _print_byte
.export _print_hex
.export _hex_nib
.export _irq_init
.export _nmi_init
.export TQ
.export B

.segment "CODE"

.import _acia_scan, _acia_getc
_input_scan = _acia_scan
_get_input = _acia_getc

_irq_init:  LDA #$7F
            STA VIA_IER
            STA VIA_IFR
            RTS

_nmi_init:  RTS

_print_hex:       PHA               ; preserve byte
                  LDA #$24         ; '$'
                  JSR _acia_putc
                  PLA               ; restore original byte
                                    ; falls through
_print_byte:      PHA ;Save A for LSD.
                  LSR
                  LSR
                  LSR ;MSD to LSD position.
                  LSR
                  JSR _PRHEX       ;Output hex digit.
                  PLA ;Restore A.
_PRHEX:           AND #$0F        ;Mask LSD for hex print.
                  ORA #$B0        ;Add "0".
                  CMP #$BA        ;Digit?
                  BCC @ECHO        ;Yes, output it.
                  ADC #$06        ;Add offset for letter.
@ECHO:             PHA ;*Save A
                  AND #$7F        ;*Change to "standard ASCII"
                  JSR _acia_putc    ;*ACIA not done yet, wait.
                  PLA ;*Restore A
                  RTS ;*Done, over and out...

; Decode one ASCII hex digit in A (upper or lower case).
; C=0 and A=0..15, or C=1 when A was not a hex digit. X and Y preserved.
_hex_nib:       CMP #'a'
                BCC @upper
                AND #$DF
@upper:         SEC
                SBC #'0'
                CMP #10
                BCC @ok
                SBC #'A'-'0'-10
                CMP #10
                BCC @bad
                CMP #16
                RTS
@bad:           SEC
@ok:            RTS

_init_vec:          LDA #<_IRQ_ISR
                    STA _irq_vec
                    LDA #>_IRQ_ISR
                    STA _irq_vec + 1
                    LDA #<_NMI_ISR
                    STA _nmi_vec
                    LDA #>_NMI_ISR
                    STA _nmi_vec + 1
                    RTS

.ifdef P65_MINIMAL
_start_ram:         LDX #$FF        ; reset HW stack – ramtest nema vlastni LDX/TXS
                    TXS
                    JMP (RAMDISK_RESET_VECTOR)

_write_to_RAM:
        				        LDY #0
        				        LDA #<(RAMDISK_START)
        				        LDX #>(RAMDISK_START)
        				        STA ptr1
        				        STX ptr1 + 1

@write:			    JSR _acia_getc
                ;JSR _lcd_putc
                STA (ptr1), Y
                INY
                CPY #$0
                BNE @end
                INX
                STX ptr1 + 1
                CPX #>(RAMDISK_END+1)
                BNE @end
                RTS             ; vrat se do bootloaderu; uzivatel spusti 's'
@end:			      JMP @write

.endif

_delay:
  STA _delay_lo  ; save state
  LDA #$00
  STA _delay_hi  ; high byte
delayloop:
  ADC #01
  BNE delayloop
  CLC
  INC _delay_hi
  BNE delayloop
  CLC
  ; exit
  LDA _delay_lo  ; restore state
  RTS
