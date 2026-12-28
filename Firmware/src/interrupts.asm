.include "io.inc65"
.ifndef P65_EXTERNAL_BASIC
P65_EXTERNAL_BASIC = 0
.endif

.setcpu		"65C02"
.smart		on
.autoimport	on
.case		on

.export _IRQ_ISR
.export _NMI_ISR


.segment "CODE"

_NMI_ISR:         PHA
                  PHX
                  PHY
                  JSR _NMI_Event
@end:             PLY
                  PLX
                  PLA
                  RTI


_IRQ_ISR:         PHA
                  PHX
                  PHY
.if P65_EXTERNAL_BASIC
                  ; BRK shares the vector, but is not a hardware IRQ.
                  TSX
                  TXA
                  CLC
                  ADC #4
                  TAX
                  LDA $0100,X
                  AND #$10
                  BNE @restore
.endif
                  JSR _IRQ_Event
.if P65_EXTERNAL_BASIC
                  BCC @restore
                  ; Saved P is 4 bytes above SP (Y, X, A, then P).
                  ; Use 8-bit stack indexing so wrap stays in page one.
                  TSX
                  TXA
                  CLC
                  ADC #4
                  TAX
                  LDA $0100,X
                  ORA #$04
                  STA $0100,X
@restore:
.endif
                  PLY
                  PLX
                  PLA
                  RTI         ; RTI obnoví I-flag ze zásobníku — CLI před RTI bylo špatně
