.setcpu "65C02"
.macpack longbranch
.include "../kernel_api.inc"
.import _ex_probe, _ex_select, _ex_call, _ex_bank, _ex_count, _sd_open, _sd_io
.import _ex_release, _ex_reserve, _ex_owners
.import _tick_read, _acia_putc, _acia_poll, _picovga_check, _sd_present
.importzp os_ptr, rd_src, rd_dst
.export _p65_sd, _p65_serial, _p65_run, _p65_reset, _p65_unload, p65_valid, p65_header

; Program lifecycle: begin() reserves banks 0 to n-1 for BANK_OWNER_P65 before
; the first byte is written. From then on every way of losing the program goes
; through _p65_unload, so p65_valid=0 leaves no P65 bank behind.

.segment "BSS"
p65_valid:  .res 1
p65_header: .res 64
pending:    .res 64
left:       .res 3
crc:        .res 4
index:      .res 1
count:      .res 1
bank:       .res 1
block:      .res 128
sequence:   .res 1
number:     .res 1
inverse:    .res 1
crc16:      .res 2
retries:    .res 1
reply:      .res 1
tick:       .res 1

.segment "RODATA"
signature: .byte "P65C",1,64,0

.segment "CODE"
_p65_reset:
    JSR _p65_unload
    JMP _ex_probe

; Forget the program, free all of its banks and select bank 0. Safe to repeat
; and without a card: only the table in internal RAM decides what is freed.
_p65_unload:
    STZ p65_valid
    LDA #BANK_OWNER_P65
    JSR _ex_release
    STZ _ex_bank
    STZ $C080
    RTS

; A = present requirements, C = unsupported by this machine.
requirements:
    STA index
    AND #$DC
    BNE @bad
    LDA index
    AND #$22
    BEQ @ok                 ; no optional device needed
    JSR _picovga_check
    BCS @bad
    LDA index
    AND #$20
    BEQ @ok
    JSR _sd_present
    BCS @bad
@ok:
    CLC
    RTS
@bad:
    SEC
    RTS


_p65_run:
    LDA p65_valid
    BEQ @bad
    JSR _ex_probe
    BCC @bad
    LDA _ex_count
    CMP p65_header+7
    BCC @bad
    LDX p65_header+7        ; 1-32: banks 0 to n-1 must still be ours
@owner:
    LDA _ex_owners-1,X
    CMP #BANK_OWNER_P65
    BNE @stale
    DEX
    BNE @owner
    JSR compare_header
    BNE @stale
    LDA p65_header+20
    JSR requirements
    BCS @end
    LDA p65_header+13
    STA os_ptr
    LDA p65_header+14
    STA os_ptr+1
    LDA p65_header+12
    JMP _ex_call
@stale:
    JSR _p65_unload         ; a bank or the image was lost; frees only P65 banks
@bad:
    SEC
@end:
    RTS

; First block includes the complete header. Validate before changing SRAM.
begin:
    CPX #64
    jcc invalid
    LDY #63
@copy:
    LDA (rd_src),Y
    STA pending,Y
    DEY
    BPL @copy
    LDY #6
@magic:
    LDA pending,Y
    CMP signature,Y
    jne invalid
    DEY
    BPL @magic
    LDA pending+8
    ORA pending+9
    ORA pending+10
    jeq invalid
    LDA pending+11
    ORA pending+21
    ORA pending+22
    ORA pending+23
    jne invalid
    LDA pending+15
    CMP #2
    jcs invalid
    LDY #63
@reserved:
    LDA pending,Y
    jne invalid
    DEY
    CPY #55
    BNE @reserved
    LDY #24
@name:
    LDA pending,Y
    BEQ @name_padding
    CMP #32                     ; no terminal control characters in names
    jcc invalid
    CMP #127
    jcs invalid
    INY
    CPY #56
    BNE @name
    jmp invalid
@name_padding:
    LDA pending,Y
    jne invalid
    INY
    CPY #56
    BNE @name_padding
@length:
    SEC
    LDA pending+8
    SBC #1
    STA left
    LDA pending+9
    SBC #0
    STA left+1
    LDA pending+10
    SBC #0
    CMP #8
    jcs invalid
    ASL left+1
    ROL A
    ASL left+1
    ROL A
    TAY                        ; bank containing final byte
    INY
    CPY pending+7
    jne invalid
    DEY
    CPY pending+12
    jcc invalid
    LDA pending+14
    CMP #$80
    jcc invalid
    CMP #$C0
    jcs invalid
    LDA pending+12
    BNE @bound
    LDA pending+14
    CMP #$80
    BNE @bound
    LDA pending+13
    CMP #64
    jcc invalid
@bound:
    CPY pending+12
    BNE @hardware
    SEC
    LDA pending+8
    SBC #1
    LDA pending+9
    SBC #0
    AND #$3F
    ORA #$80
    CMP pending+14
    jcc invalid
    BNE @hardware
    LDA left
    CMP pending+13
    jcc invalid
@hardware:
    LDA pending+20
    JSR requirements
    jcs invalid
    JSR _ex_probe
    jcc invalid
    LDA _ex_count
    CMP pending+7
    jcc invalid
    LDA #BANK_OWNER_P65     ; last check; nothing has been changed until here
    LDX pending+7
    JSR _ex_reserve
    jcs invalid
    STZ p65_valid
    STZ bank
    STZ rd_dst
    LDA #0
    JSR _ex_select
    LDA #$80
    STA rd_dst+1
    LDX #2
@length_copy:
    LDA pending+8,X
    STA left,X
    DEX
    BPL @length_copy
    LDA #$FF
    LDX #3
@crc_init:
    STA crc,X
    DEX
    BPL @crc_init
    CLC
    RTS

remaining:
    LDA left
    ORA left+1
    ORA left+2
    RTS

; count bytes at rd_src, taking at most the declared remaining length.
append:
    STZ index
@next:
    JSR remaining
    jeq @done
    LDY index
    CPY count
    jeq @done
    LDA (rd_src),Y
    STA (rd_dst)
    LDX rd_dst+1
    CPX #$80
    BNE @checksum
    LDX bank
    BNE @checksum
    LDX rd_dst
    CPX #16
    BCC @checksum
    CPX #20
    BCS @checksum
    LDA #0
@checksum:
    EOR crc
    STA crc
    LDX #8
    LDA crc+3               ; keep the high byte in A for all eight bits
@bit:
    LSR A
    ROR crc+2
    ROR crc+1
    ROR crc
    BCC @repeat
    EOR #$ED
    TAY
    LDA crc+2
    EOR #$B8
    STA crc+2
    LDA crc+1
    EOR #$83
    STA crc+1
    LDA crc
    EOR #$20
    STA crc
    TYA
@repeat:
    DEX
    BNE @bit
    STA crc+3
    LDA left
    BNE @low
    LDA left+1
    BNE @middle
    DEC left+2
@middle:
    DEC left+1
@low:
    DEC left
    INC index
    INC rd_dst
    jne @next
    INC rd_dst+1
    LDA rd_dst+1
    CMP #$C0
    jne @next
    JSR remaining
    BEQ @done                   ; never select bank 32
    INC bank
    LDA bank
    JSR _ex_select
    LDA #$80
    STA rd_dst+1
    JMP @next
@done:
    RTS

check:
    JSR remaining
    BNE invalid
    LDX #3
@crc:
    LDA crc,X
    EOR #$FF
    CMP pending+16,X
    BNE invalid
    DEX
    BPL @crc
    CLC
    RTS

invalid:
    SEC
    RTS

commit:
    LDX #63
@meta:
    LDA pending,X
    STA p65_header,X
    DEX
    BPL @meta
    INC p65_valid
    CLC
restore:
    PHP
    LDA #0
    JSR _ex_select
    PLP
    RTS

read_sd:
    LDA #0
    JSR _sd_io
    LDA os_ptr
    STA rd_src
    LDA os_ptr+1
    STA rd_src+1
    STX count
    RTS

_p65_sd:
    LDA #34
    JSR _sd_open
    BCS invalid
    JSR read_sd
    BCS @reject
    JSR begin
    BCS @reject
@block:
    JSR append
    LDA index
    CMP count
    BNE @abort
    JSR read_sd
    BCS @abort
    CPX #0
    BNE @block
    JSR check
    BCS @abort
    LDA #1
    JSR _sd_io
    BCC commit
@abort:                         ; the old program has been overwritten
    JSR _p65_unload
@reject:                        ; nothing has been changed
    LDA #1
    JSR _sd_io
    SEC
    BRA restore

; Poll for up to one second. A may contain any byte, including zero.
receive:
    PHX
    JSR _tick_read
    STA tick
@wait:
    JSR _acia_poll
    BCC @done
    JSR _tick_read
    SEC
    SBC tick
    CMP #100
    BCC @wait
@done:
    PLX
    RTS


packet:
    JSR receive
    BCS @bad
    STA number
    JSR receive
    BCS @bad
    STA inverse
    LDX #0
    STZ crc16
    STZ crc16+1
@data:
    JSR receive
    BCS @bad
    STA block,X
    EOR crc16+1
    LDY #8
@crc:
    ASL crc16
    ROL A
    BCC :+
    EOR #$10
    PHA
    LDA crc16
    EOR #$21
    STA crc16
    PLA
:
    DEY
    BNE @crc
    STA crc16+1
    INX
    BPL @data
    JSR receive
    BCS @bad
    PHA
    JSR receive
    BCS @pop
    CMP crc16
    BNE @pop
    PLA
    CMP crc16+1
    BNE @bad
    LDA number
    EOR inverse
    CMP #$FF
    BNE @bad
    CLC
    RTS
@pop:
    PLA
@bad:
    SEC
    RTS

_p65_serial:
    STZ count
    LDA #1
    STA sequence
    LDA #10
    STA retries
    LDA #'C'
@send:
    STA reply
    JSR _acia_putc
@wait:
    JSR receive
    BCS @retry
    CMP #$18
    BEQ @abort
    CMP #4
    BEQ @eot
    CMP #1
    BNE @retry
    JSR packet
    BCS @nak
    LDA number
    CMP sequence
    BEQ @new
    LDA count
    BEQ @nak
    LDA number
    INC A
    CMP sequence
    BEQ @ack
@nak:
    LDA #$15
    STA reply
@retry:
    DEC retries
    BEQ @abort
    LDA reply
    CMP #6
    BNE @send
    BRA @nak
@new:
    LDA #<block
    STA rd_src
    LDA #>block
    STA rd_src+1
    LDX #128
    LDA count
    BNE @subsequent
    JSR begin
    BCS @abort
    LDA #128
    STA count
    BRA @append
@subsequent:
    JSR remaining
    BEQ @abort
@append:
    JSR append
    INC sequence
@ack:
    LDA #10
    STA retries
    LDA #6
    BRA @send
@eot:
    LDA count
    BEQ @abort
    JSR check
    BCS @abort
    LDA #6
    JSR _acia_putc
    JMP commit
@abort:
    LDA count               ; set once begin() has given up the old program
    BEQ @cancel
    JSR _p65_unload
@cancel:
    LDA #$18
    JSR _acia_putc
    JSR _acia_putc
    SEC
    JMP restore

.segment "ROMTAIL"
; Do not use cached launch metadata after a direct emulator import.
compare_header:
    LDX _ex_bank
    STZ $C080
    LDY #0
@next:
    LDA $8000,Y
    CMP p65_header,Y
    BNE @restore
    INY
    CPY #64
    BNE @next
@restore:
    STA $C080,X             ; keeps Z: set when the headers match
    RTS
