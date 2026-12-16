; AppartusOS 100 Hz tick using VIA T1 on IRQ1.
.setcpu "65C02"
.include "../io.inc65"

.ifndef CPU_MHZ
CPU_MHZ = 4
.endif

.if CPU_MHZ <> 2 .and CPU_MHZ <> 4 .and CPU_MHZ <> 8
    .error "CPU_MHZ must be 2, 4, or 8"
.endif

; T1 runs at 200 Hz; two interrupts produce one 10 ms public tick.
T1_LATCH = CPU_MHZ * 5000 - 2

.export _tick_start, _tick_irq, _tick_read

.segment "BSS"
tick_count: .res 2
tick_half:  .res 1

.segment "CODE"

_tick_start:
    STZ tick_count
    STZ tick_count+1
    STZ tick_half
    LDA VIA_ACR
    AND #$3F
    ORA #$40
    STA VIA_ACR
    LDA #<T1_LATCH
    STA VIA_T1C_L
    LDA #>T1_LATCH
    STA VIA_T1C_H
    LDA #$C0
    STA VIA_IER
    CLI
    RTS

_tick_irq:
    LDA VIA_IFR
    AND VIA_IER
    AND #$40
    BEQ @done
    LDA VIA_T1C_L
    INC tick_half
    LDA tick_half
    CMP #2
    BCC @done
    STZ tick_half
    INC tick_count
    BNE @done
    INC tick_count+1
@done:
    RTS

; A = low byte, X = high byte; preserve caller's interrupt state and Y.
_tick_read:
    PHP
    SEI
    LDA tick_count
    LDX tick_count+1
    PLP
    RTS
