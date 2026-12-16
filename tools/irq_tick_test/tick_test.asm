; AppartusOS 1.7 IRQ timing test, loaded at $3100.
.setcpu "65C02"
.include "../../Firmware/src/kernel_api.inc"

.org $3100

start:
    CLD
    STZ seconds
    STZ seconds+1
    LDA #<intro
    LDX #>intro
    JSR ROM_PRINTLN
    JSR OS_TICK_READ
    STA last_tick
    STX last_tick+1

loop:
    JSR ROM_SCAN
    CMP #'Q'
    BEQ quit
    CMP #'q'
    BEQ quit

    JSR OS_TICK_READ
    STA now_tick
    STX now_tick+1
    SEC
    SBC last_tick
    STA elapsed_low
    TXA
    SBC last_tick+1
    BNE second_elapsed
    LDA elapsed_low
    CMP #100
    BCC loop

second_elapsed:
    CLC
    LDA last_tick
    ADC #100
    STA last_tick
    LDA last_tick+1
    ADC #0
    STA last_tick+1

    SED
    CLC
    LDA seconds
    ADC #1
    STA seconds
    LDA seconds+1
    ADC #0
    STA seconds+1
    CLD

    LDA #<seconds_label
    LDX #>seconds_label
    JSR ROM_PUTS
    LDA seconds+1
    JSR ROM_PRTBYTE
    LDA seconds
    JSR ROM_PRTBYTE
    LDA #<tick_label
    LDX #>tick_label
    JSR ROM_PUTS
    LDA now_tick+1
    JSR ROM_PRTBYTE
    LDA now_tick
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL
    BRA loop

quit:
    LDA #<done
    LDX #>done
    JSR ROM_PRINTLN
    RTS

last_tick:    .word 0
now_tick:     .word 0
elapsed_low:  .byte 0
seconds:      .word 0
intro:        .byte "IRQ TICK TEST: 100 TICKS/SECOND. Q=QUIT",0
seconds_label: .byte "SEC=",0
tick_label:   .byte " TICK=$",0
done:         .byte "IRQ TICK TEST DONE",0
