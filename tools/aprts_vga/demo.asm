; Smoke test for the current APARTS_BUS FPGA register map.
; The FPGA card is selected at $CE00 (ISA DEV1).
;
; Build from this directory with build.bat, then upload demo.hex with LOAD.
; Prints immediate/delayed register readback before touching SRAM.
; If register tests pass, clears SRAM, verifies a byte and draws a red pixel.

.setcpu "65C02"

ROM_PRINTNL = $FF18
ROM_PUTNL   = $FF15
ROM_PUTS    = $FF0C
ROM_PUTC    = $FF09
ROM_PRTBYTE = $FF1B

VGA_BASE    = $CE00
VGA_BG      = VGA_BASE + $0
VGA_ADDR_HI = VGA_BASE + $1
VGA_ADDR_M  = VGA_BASE + $2
VGA_ADDR_L  = VGA_BASE + $3
VGA_DATA    = VGA_BASE + $4
VGA_BUS_DIAG = VGA_BASE + $7
VGA_LAST_ADDR = VGA_BASE + $8
VGA_LAST_DATA = VGA_BASE + $9
VGA_ID_INV  = VGA_BASE + $C
VGA_MODE    = VGA_BASE + $D
VGA_ID      = VGA_BASE + $E
VGA_STATUS  = VGA_BASE + $F

VIA1_BASE   = $CC00
VIA1_IFR    = VIA1_BASE + 13
VIA1_IER    = VIA1_BASE + 14
VIA1_T1C_H  = VIA1_BASE + 5

.org $3100

start:
    SEI
    JSR disable_nmi_timer

    LDA #<msg_start
    LDX #>msg_start
    JSR ROM_PRINTNL

    JSR identify_fpga
    BCC fpga_found
    LDA #<msg_id_error
    LDX #>msg_id_error
    JMP report_error
fpga_found:
    JSR register_diagnostic
    BCC registers_ok
    JMP register_error
registers_ok:

    ; Clear all 512 KiB, then wait with a bounded timeout.
    LDA #$00
    STA VGA_STATUS
    JSR wait_ready
    BCS timeout_error

    ; Write and read back a byte at SRAM address zero.
    JSR set_addr_zero
    LDA #$5A
    STA VGA_DATA
    JSR wait_ready
    BCS timeout_error

    JSR set_addr_zero
    LDA VGA_DATA
    CMP #$5A
    BNE sram_error

    ; Draw a red pixel at the top-left of the framebuffer.
    LDA #$00
    STA VGA_BG
    STA VGA_MODE
    JSR set_addr_zero
    LDA #$E0
    STA VGA_DATA
    JSR wait_ready
    BCS timeout_error

    JSR restore_nmi_timer
    CLI
    LDA #<msg_ok
    LDX #>msg_ok
    JSR ROM_PRINTNL
    JSR ROM_PUTNL
    RTS

register_error:
    LDA #<msg_register_error
    LDX #>msg_register_error
    BRA report_error

sram_error:
    LDA #<msg_sram_error
    LDX #>msg_sram_error
    BRA report_error

timeout_error:
    LDA #<msg_timeout
    LDX #>msg_timeout

report_error:
    JSR ROM_PRINTNL
    JSR ROM_PUTNL
    JSR restore_nmi_timer
    CLI
    RTS

disable_nmi_timer:
    LDA #$40
    STA VIA1_IER
    STA VIA1_IFR
    RTS

restore_nmi_timer:
    LDA #$4D
    STA VIA1_T1C_H
    LDA #$C0
    STA VIA1_IER
    RTS

set_addr_zero:
    LDA #$00
    STA VGA_ADDR_HI
    STA VGA_ADDR_M
    STA VGA_ADDR_L
    RTS

; Carry set on timeout; carry clear when the FPGA reports ready.
wait_ready:
    LDX #$FF
    LDY #$FF
wait_ready_loop:
    LDA VGA_STATUS
    AND #$01
    BNE wait_ready_ok
    DEX
    BNE wait_ready_loop
    DEY
    BNE wait_ready_loop
    SEC
    RTS
wait_ready_ok:
    CLC
    RTS

identify_fpga:
    LDA VGA_ID_INV
    STA actual_id_inv
    LDA VGA_ID
    STA actual_id
    LDA #<msg_id
    LDX #>msg_id
    JSR ROM_PUTS
    LDA actual_id_inv
    JSR ROM_PRTBYTE
    LDA #' '
    JSR ROM_PUTC
    LDA actual_id
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL
    JSR print_bus_diagnostic
    LDA actual_id_inv
    CMP #$5A
    BNE identify_failed
    LDA actual_id
    CMP #$A5
    BNE identify_failed
    CLC
    RTS
identify_failed:
    SEC
    RTS

print_bus_diagnostic:
    LDA #<msg_bus_diag
    LDX #>msg_bus_diag
    JSR ROM_PUTS
    LDA VGA_BUS_DIAG
    JSR ROM_PRTBYTE
    LDA #' '
    JSR ROM_PUTC
    LDA VGA_LAST_ADDR
    JSR ROM_PRTBYTE
    LDA #' '
    JSR ROM_PUTC
    LDA VGA_LAST_DATA
    JSR ROM_PRTBYTE
    JMP ROM_PUTNL

register_diagnostic:
    STZ diagnostic_failed
    STZ pattern_index
    LDA #<msg_initial
    LDX #>msg_initial
    JSR ROM_PUTS
    LDA VGA_BG
    JSR ROM_PRTBYTE
    LDA #' '
    JSR ROM_PUTC
    LDA VGA_MODE
    JSR ROM_PRTBYTE
    LDA #' '
    JSR ROM_PUTC
    LDA VGA_STATUS
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL

pattern_loop:
    LDX pattern_index
    LDA test_patterns,X
    STA expected_bg
    STA VGA_BG
    LDA VGA_BG
    STA immediate_bg

    LDA expected_bg
    EOR #$FF
    STA expected_mid
    STA VGA_ADDR_M
    ; Deliberate settling delay: distinguish write latency from a missing response.
    LDX #$FF
settle_loop:
    DEX
    BNE settle_loop
    LDA VGA_BG
    STA delayed_bg
    LDA VGA_ADDR_M
    STA actual_mid

    LDA immediate_bg
    CMP expected_bg
    BNE pattern_failed
    LDA delayed_bg
    CMP expected_bg
    BNE pattern_failed
    LDA actual_mid
    CMP expected_mid
    BEQ print_pattern
pattern_failed:
    LDA #$01
    STA diagnostic_failed
print_pattern:
    LDA #<msg_bg_write
    LDX #>msg_bg_write
    JSR ROM_PUTS
    LDA expected_bg
    JSR ROM_PRTBYTE
    LDA #<msg_immediate
    LDX #>msg_immediate
    JSR ROM_PUTS
    LDA immediate_bg
    JSR ROM_PRTBYTE
    LDA #<msg_delayed
    LDX #>msg_delayed
    JSR ROM_PUTS
    LDA delayed_bg
    JSR ROM_PRTBYTE
    LDA #<msg_mid_write
    LDX #>msg_mid_write
    JSR ROM_PUTS
    LDA expected_mid
    JSR ROM_PRTBYTE
    LDA #<msg_immediate
    LDX #>msg_immediate
    JSR ROM_PUTS
    LDA actual_mid
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL

    INC pattern_index
    LDA pattern_index
    CMP #test_patterns_end - test_patterns
    BEQ diagnostic_done
    JMP pattern_loop
diagnostic_done:
    JSR print_bus_diagnostic
    LDA diagnostic_failed
    BEQ diagnostic_ok
    SEC
    RTS
diagnostic_ok:
    CLC
    RTS

diagnostic_failed: .byte 0
pattern_index:     .byte 0
expected_bg:       .byte 0
immediate_bg:      .byte 0
delayed_bg:        .byte 0
expected_mid:      .byte 0
actual_mid:        .byte 0
actual_id_inv:     .byte 0
actual_id:         .byte 0
test_patterns:     .byte $00, $FF, $55, $AA, $E0
test_patterns_end:

msg_start:         .byte "APARTS VGA diagnostic v3 at $CE00", 0
msg_id:            .byte "ID CE0C/CE0E (expect 5A A5): ", 0
msg_bus_diag:      .byte "BUS flags/last_addr/last_data: ", 0
msg_id_error:      .byte "FAIL: read-only FPGA ID; check bitstream/CS/MEMR/data path", 0
msg_initial:       .byte "Initial BG/MODE/STATUS: ", 0
msg_bg_write:      .byte "CE00 W=", 0
msg_immediate:     .byte " R=", 0
msg_delayed:       .byte " LATE=", 0
msg_mid_write:     .byte "  CE02 W=", 0
msg_ok:            .byte "PASS: register and SRAM readback; red pixel written", 0
msg_register_error:.byte "FAIL: FPGA register readback at $CE00", 0
msg_sram_error:    .byte "FAIL: SRAM readback at $CE04", 0
msg_timeout:       .byte "FAIL: FPGA status timeout at $CE0F", 0
