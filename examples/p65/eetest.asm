; EETEST.P65 - W65C22 SPI mode 0 memory identification and bring-up.
; Dedicated PORTB only. The V11 joystick on JP1 is independent.
; PB0=MOSI, PB1=SCK, PB2=/CS0, PB3..6=/CS1..4, PB7=MISO.
; EEPROM write test only after recognized signature and explicit consent.
; SPI NOR and unidentified devices never receive array-write/erase commands.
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
    JSR detect_memory
    jcs unknown_memory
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

    LDA #$00               ; guard address (see detected type)
    JSR read_byte
    STA guard
    LDA #$01               ; actual test byte, last byte of detected device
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

    LDA flash_hi
    beq :+
    OS_PRINTLN flash_pass
    JMP success
:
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

unknown_memory:
    OS_PRINTLN unknown_bad
    JSR deselect
    SEC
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
    JMP fail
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

; A = data. Byte write to last byte of identified EEPROM.
; Not callable for NOR (no sector erase or program).
write_byte:
    STA write_data
    LDA flash_hi
    BNE @bad
    LDA addr_bytes
    CMP #2
    BEQ @allowed
    CMP #3
    BNE @bad
@allowed:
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

; A = 0 for guard, 1 for last byte.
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
    PHA
    LDA addr_bytes
    CMP #2
    BEQ @two
    PLA
    BEQ @three_send
    ; Flash last address high byte, or $01 for the 25LC1024.
    LDA flash_hi
    BNE @three_send
    LDA #1
@three_send:
    JSR transfer
    LDA #$FF
    BRA @middle
@two:
    PLA
    BNE @last
    LDA #$7F
    BRA @middle
@last:
    LDA #$FF
@middle:
    JSR transfer
    LDA #$FF
    JMP transfer

; Two independently read ID sequences must match. A floating bus is not
; accepted as a device. AB wake is read-only for the supported memories.
detect_memory:
    STZ flash_hi
    STZ addr_bytes
    LDA #$AB
    JSR command
    ; A fresh transaction starts well after the release delay at 4/8 MHz.
    LDA #$9F
    JSR stable_probe
    jcs @unknown
    OS_PRINT jedec_label
    JSR print_probe
    LDA id_first
    CMP #$EF
    BNE @eeprom
    LDA id_first+1
    CMP #$40
    jne @unknown
    LDA id_first+2
    CMP #$13
    jcc @unknown
    CMP #$19
    jcs @unknown
    ; W25Q40..W25Q128, 512 KiB..16 MiB; high address = 2^(ID-16)-1.
    SEC
    SBC #$13
    TAX
    LDA flash_top,X
    STA flash_hi
    LDA #3
    STA addr_bytes
    LDA flash_desc_lo,X
    PHA
    LDA flash_desc_hi,X
    TAX
    PLA
    ; ROM_PRINTNL takes A=low, X=high.
    JSR ROM_PRINTNL
    CLC
    RTS
@eeprom:
    ; Only an idle/high unsupported JEDEC reply allows EEPROM matching.
    LDA id_first
    AND id_first+1
    AND id_first+2
    CMP #$FF
    BNE @unknown
    LDA #$AB
    JSR stable_probe
    BCS @unknown
    OS_PRINT sig_label
    JSR print_probe
    ; 25LC512 returns $29 after TWO dummy bytes and repeats it.
    ; 25LC1024 returns $29 after THREE; floating SO reads $FF first.
    LDA id_first+1
    CMP #$29
    BNE @unknown
    LDA id_first+2
    CMP #$29
    BNE @unknown
    LDA id_first
    CMP #$29
    BEQ @ee512
    CMP #$FF
    BNE @unknown
    LDA #3
    STA addr_bytes
    OS_PRINTLN ee1024_desc
    CLC
    RTS
@ee512:
    LDA #2
    STA addr_bytes
    OS_PRINTLN ee512_desc
    CLC
    RTS
@unknown:
    SEC
    RTS

; Input A = $9F or $AB. Save and compare two independent probe results.
stable_probe:
    STA probe_cmd
    JSR probe_three
    LDX #2
@copy:
    LDA id_sample,X
    STA id_first,X
    DEX
    BPL @copy
    JSR probe_three
    LDX #2
@compare:
    LDA id_sample,X
    CMP id_first,X
    BNE @different
    DEX
    BPL @compare
    CLC
    RTS
@different:
    SEC
    RTS

probe_three:
    JSR select
    LDA probe_cmd
    JSR transfer
    LDA probe_cmd
    CMP #$AB
    BNE @read
    LDA #0
    JSR transfer
    LDA #0
    JSR transfer
@read:
    LDX #0
@next:
    LDA #0
    JSR transfer
    STA id_sample,X
    INX
    CPX #3
    BNE @next
    JMP deselect

print_probe:
    LDA id_first
    JSR ROM_PRINTHEX
    LDA #' '
    JSR ROM_PUTC
    LDA id_first+1
    JSR ROM_PRINTHEX
    LDA #' '
    JSR ROM_PUTC
    LDA id_first+2
    JSR ROM_PRINTHEX
    JMP ROM_PUTNL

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
    NOP
    NOP
    ORA #2
    STA SPI_PORT           ; rising edge
    NOP                    ; extra settling for MOSFET translators
    NOP
    NOP
    NOP
    CLC
    BIT SPI_PORT           ; sample MISO via N
    BPL @sampled
    SEC
@sampled:
    ROL rx
    LDA shadow
    STA SPI_PORT           ; falling edge
    NOP
    NOP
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
addr_bytes:     .byte 0
flash_hi:       .byte 0
probe_cmd:      .byte 0
id_first:       .res 3, 0
id_sample:      .res 3, 0

.segment "RODATA"
banner:         .asciiz "P65 SPI MEMORY TEST"
wiring:         .asciiz "PB0 MOSI PB1 SCK PB2 /CS PB7 MISO"
exclusive:      .asciiz "PORT B reserved for SPI (JP1 joystick independent)."
status_label:   .asciiz "STATUS: "
wel_pass:       .asciiz "PASS: WEL 0 -> 1 -> 0"
guard_label:    .asciiz "GUARD BYTE: "
original_label: .asciiz "ORIGINAL LAST BYTE: "
consent:        .asciiz "Write 55/AA at LAST BYTE and restore? Y = yes"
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

jedec_label:    .asciiz "JEDEC ID: "
sig_label:      .asciiz "RDID AFTER 2 DUMMY BYTES: "
ee512_desc:     .asciiz "EEPROM 25LC512: 64 KiB, guard 007FFF, end 00FFFF"
ee1024_desc:    .asciiz "EEPROM 25LC1024: 128 KiB, guard 00FFFF, end 01FFFF"
unknown_bad:    .asciiz "UNKNOWN/UNSTABLE ID: no array write attempted"
flash_pass:     .asciiz "EETEST PASS: NOR read only (no erase or program)"
flash_40:       .asciiz "WINBOND W25Q40: 512 KiB, end 07FFFF"
flash_80:       .asciiz "WINBOND W25Q80: 1 MiB, end 0FFFFF"
flash_16:       .asciiz "WINBOND W25Q16: 2 MiB, end 1FFFFF"
flash_32:       .asciiz "WINBOND W25Q32: 4 MiB, end 3FFFFF"
flash_64:       .asciiz "WINBOND W25Q64: 8 MiB, end 7FFFFF"
flash_128:      .asciiz "WINBOND W25Q128: 16 MiB, end FFFFFF"
flash_top:      .byte $07,$0F,$1F,$3F,$7F,$FF
flash_desc_lo:  .byte <flash_40,<flash_80,<flash_16,<flash_32,<flash_64,<flash_128
flash_desc_hi:  .byte >flash_40,>flash_80,>flash_16,>flash_32,>flash_64,>flash_128
