; EETEST.P65 - W65C22 SPI mode 0 / Microchip 25LC1024 hardware bring-up.
; Dedicated PORTB only: disconnect the old joystick before running.
; PB0=MOSI, PB1=SCK, PB2=/CS0, PB3..6=/CS1..4, PB7=MISO.
; The only persistent write target is $01FFFF (after explicit consent).
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

SPI_PORT = VIA_BASE
SPI_DDR  = VIA_BASE + 2
SPI_ACR  = VIA_BASE + $0B
IDLE     = $7C
SELECTED = $78

.segment "HEADER"
    .res 64, 0
.segment "CODE"
start:
    OS_PRINTLN banner
    OS_PRINTLN wiring
    OS_PRINTLN exclusive
    ; Do not steal PB7 from T1; preserve its mode and all other ACR bits.
    LDA SPI_ACR
    jmi timer_conflict
    AND #$FD                ; disable PB input latch (sample live MISO)
    STA SPI_ACR
    LDA #IDLE              ; preload all CS high and clock low before DDR
    STA SPI_PORT
    STA shadow
    LDA #$7F
    STA SPI_DDR
    JSR wait_ready
    jcs status_fail
    OS_PRINT status_label
    LDA last_status
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL

    ; Verify actual communication: WEL must change 0 -> 1 -> 0.
    LDA #$04               ; WRDI (no array write)
    JSR command
    JSR read_status
    AND #$03
    jne status_fail
    LDA #$06               ; WREN
    JSR command
    JSR read_status
    AND #$03
    CMP #$02
    jne status_fail
    LDA #$04
    JSR command
    JSR read_status
    AND #$03
    jne status_fail
    OS_PRINTLN wel_pass

    LDA #$00               ; lower-half address used as alias guard
    JSR read_byte
    STA guard
    LDA #$01               ; actual test byte, last byte of 128 KiB
    JSR read_byte
    STA original
    OS_PRINT guard_label
    LDA guard
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    OS_PRINT original_label
    LDA original
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    LDA #$01
    JSR read_byte
    CMP original
    jne read_fail
    LDA #$00
    JSR read_byte
    CMP guard
    jne read_fail

    JSR read_status
    AND #$0C               ; any block protection may cover top byte
    jne protected
    OS_PRINTLN consent
    JSR ROM_GETC
    CMP #'Y'
    jeq write_test
    CMP #'y'
    jeq write_test
    OS_PRINTLN skipped
    JMP success

write_test:
    ; Two complementary patterns; check lower-half alias after each.
    LDA #$55
    JSR check_pattern
    jcs pattern_fail
    LDA #$AA
    JSR check_pattern
    jcs pattern_fail
    STZ failed_pattern
    BRA restore
pattern_fail:
    LDA #1
    STA failed_pattern
    OS_PRINTLN pattern_bad
restore:
    ; Always try to restore, even after timeout/mismatch.
    LDA original
    JSR write_byte
    jcs restore_fail
    LDA #$01
    JSR read_byte
    CMP original
    jne restore_fail
    LDA #$00
    JSR read_byte
    CMP guard
    jne restore_fail
    OS_PRINTLN restore_ok
    LDA failed_pattern
    jne fail
    OS_PRINTLN all_ok
success:
    JSR deselect
    CLC
    RTS

timer_conflict:
    OS_PRINTLN timer_bad
    SEC
    RTS
status_fail:
    ; Ensure WEL is cleared if the part responds.
    LDA #$04
    JSR command
    OS_PRINTLN status_bad
    OS_PRINT status_label
    LDA last_status
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    BRA fail
read_fail:
    OS_PRINTLN read_bad
    BRA fail
protected:
    OS_PRINTLN protect_bad
    BRA fail
restore_fail:
    OS_PRINTLN restore_bad
    OS_PRINT original_label
    LDA original
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
fail:
    LDA #$04
    JSR command
    OS_PRINTLN failed
    SEC
    RTS

; A = pattern. Carry set on failure.
check_pattern:
    STA expected
    JSR write_byte
    BCS @bad
    LDA #$01
    JSR read_byte
    CMP expected
    BNE @bad
    LDA #$00
    JSR read_byte
    CMP guard
    BNE @bad
    OS_PRINT pattern_label
    LDA expected
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    CLC
    RTS
@bad:
    SEC
    RTS

; A = data. Byte write to $01FFFF, with bounded WIP polling.
write_byte:
    STA write_data
    JSR wait_ready
    BCS @bad
    LDA #$06
    JSR command
    JSR read_status
    AND #$03
    CMP #$02
    BNE @bad
    JSR select
    LDA #$02
    JSR transfer
    LDA #$01
    JSR address_tail
    LDA write_data
    JSR transfer
    JSR deselect
    JSR wait_ready
    BCS @bad
    LDA last_status
    AND #$02               ; WEL must clear after completed write
    BNE @bad
    CLC
    RTS
@bad:
    SEC
    RTS

; A = upper address byte (0 or 1), low 16 bits always $FFFF.
read_byte:
    PHA
    JSR select
    LDA #$03
    JSR transfer
    PLA
    JSR address_tail
    LDA #0
    JSR transfer
    PHA
    JSR deselect
    PLA
    RTS

address_tail:
    JSR transfer
    LDA #$FF
    JSR transfer
    LDA #$FF
    JMP transfer

command:
    PHA
    JSR select
    PLA
    JSR transfer
    JMP deselect

read_status:
    JSR select
    LDA #$05
    JSR transfer
    LDA #0
    JSR transfer
    STA last_status
    JSR deselect
    LDA last_status
    RTS

; 256 status transactions: comfortably longer than the 6 ms EEPROM
; write cycle at 4/8 MHz. Floating/stuck-high MISO cannot hang us.
wait_ready:
    LDX #0
@poll:
    JSR read_status
    AND #$01
    BEQ @ready
    DEX
    BNE @poll
    SEC
    RTS
@ready:
    CLC
    RTS

select:
    LDA #SELECTED
    BRA port_write
deselect:
    LDA #IDLE
port_write:
    STA shadow
    STA SPI_PORT
    RTS

; Full duplex, MSB first, CPOL=0/CPHA=0.
; Input A, output A, preserves X. Y and flags clobbered.
; Never read-modify-write ORB: MISO is a live input.
transfer:
    STA tx
    STZ rx
    LDY #8
@bit:
    LDA shadow
    AND #$FC
    ASL tx
    BCC @zero
    ORA #1
@zero:
    STA shadow
    STA SPI_PORT           ; MOSI stable, SCK low
    ORA #2
    STA SPI_PORT           ; rising edge
    CLC
    BIT SPI_PORT           ; sample MISO via N
    BPL @sampled
    SEC
@sampled:
    ROL rx
    LDA shadow
    STA SPI_PORT           ; falling edge
    DEY
    BNE @bit
    LDA rx
    RTS

; Writable workspace in this application's own EXRAM bank.
shadow:         .byte 0
tx:             .byte 0
rx:             .byte 0
last_status:    .byte 0
guard:          .byte 0
original:       .byte 0
expected:       .byte 0
write_data:     .byte 0
failed_pattern: .byte 0

.segment "RODATA"
banner:         .asciiz "P65 SPI EEPROM TEST - 25LC1024"
wiring:         .asciiz "PB0 MOSI PB1 SCK PB2 /CS PB7 MISO"
exclusive:      .asciiz "PORT B reserved for SPI; disconnect joystick."
status_label:   .asciiz "STATUS: "
wel_pass:       .asciiz "PASS: WEL 0 -> 1 -> 0"
guard_label:    .asciiz "READ 00FFFF: "
original_label: .asciiz "ORIGINAL 01FFFF: "
consent:        .asciiz "Write 55/AA at 01FFFF and restore? Y = yes"
skipped:        .asciiz "PASS: communication/read only; write skipped"
pattern_label:  .asciiz "PASS: pattern and address guard "
pattern_bad:    .asciiz "FAIL: pattern, WIP timeout or address alias"
restore_ok:     .asciiz "PASS: original byte restored and verified"
restore_bad:    .asciiz "FAIL: RESTORE NOT VERIFIED - save original below"
read_bad:       .asciiz "FAIL: inconsistent read"
status_bad:     .asciiz "FAIL: status timeout or WEL did not toggle"
protect_bad:    .asciiz "FAIL: EEPROM block protection active"
timer_bad:      .asciiz "FAIL: PB7 assigned to timer 1"
all_ok:         .asciiz "EETEST PASS"
failed:         .asciiz "EETEST FAIL"
