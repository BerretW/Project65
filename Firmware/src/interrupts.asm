.include "io.inc65"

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
                  JSR _IRQ_Event
                  PLY
                  PLX
                  PLA
                  RTI         ; RTI obnoví I-flag ze zásobníku — CLI před RTI bylo špatně
