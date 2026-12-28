; AppartusOS 100 Hz tick using VIA T1 on IRQ1.
.setcpu "65C02"
.include "../io.inc65"
.ifndef P65_EXTERNAL_BASIC
P65_EXTERNAL_BASIC = 0
.endif

.ifndef CPU_MHZ
CPU_MHZ = 4
.endif

.if CPU_MHZ <> 2 .and CPU_MHZ <> 4 .and CPU_MHZ <> 8
    .error "CPU_MHZ must be 2, 4, or 8"
.endif

; At 2 and 4 MHz one 16-bit T1 period is a full 10 ms tick. 8 MHz needs two.
TICK_DIVIDER = CPU_MHZ / 4 / 2 + 1
T1_LATCH = CPU_MHZ * 10000 / TICK_DIVIDER - 2

.export _tick_start, _tick_irq, _tick_read

.segment "BSS"
tick_count: .res 2
.if TICK_DIVIDER > 1
tick_half:  .res 1
.endif

.segment "CODE"

_tick_start:
    STZ tick_count
    STZ tick_count+1
.if TICK_DIVIDER > 1
    STZ tick_half
.endif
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
.if P65_EXTERNAL_BASIC
    BEQ @none
.else
    BEQ @done
.endif
    LDA VIA_T1C_L
.if TICK_DIVIDER > 1
    INC tick_half
    LDA tick_half
    CMP #TICK_DIVIDER
    BCC @done
    STZ tick_half
.endif
    INC tick_count
    BNE @done
    INC tick_count+1
@done:
.if P65_EXTERNAL_BASIC
    SEC
    RTS
@none:
    CLC
.endif
    RTS

; A = low byte, X = high byte; preserve caller's interrupt state and Y.
_tick_read:
    PHP
    SEI
    LDA tick_count
    LDX tick_count+1
    PLP
    RTS
