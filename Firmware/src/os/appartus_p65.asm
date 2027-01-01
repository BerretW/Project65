; appartus_p65.asm - resident module manager and P65 version 2 loader
;
; Up to MOD_SLOTS modules stay resident. Slot s (module ID s+1) owns its banks
; as owner MOD_OWNER+s; its logical bank L is the L-th lowest physical bank with
; that owner, so no bank map is stored and banks need not be contiguous.
; Every byte of an image arrives through a source (open/read/close), so serial,
; SD and future drivers share the validation and allocation below.
; Extension tables, interfaces and init/shutdown are in appartus_modsys.asm.
; See docs/p65/P65_APPLICATION_ABI.md.

.setcpu "65C02"
.macpack longbranch
.include "../kernel_api.inc"
.ifndef P65_NATIVE_FLASH
P65_NATIVE_FLASH = 0
.endif
.ifndef P65_EXTERNAL_BASIC
P65_EXTERNAL_BASIC = 0
.endif
.ifndef P65_EXTERNAL_SHELL
P65_EXTERNAL_SHELL = 0
.endif
.if P65_EXTERNAL_SHELL
.export shell_boot_load, shell_owner, shell_boot_run
.import _msg_print
.importzp MSG_RUNERR
.endif
.if P65_EXTERNAL_BASIC
.import _provider_forget, _provider_reset_files, _vfs, _irq_forget
.export _p65_vfs, xload_vfs_error, xload_vfs_req
.endif
.import _ex_probe, _ex_select, _ex_bank, _ex_count, _ex_nth
.import _ex_release, _ex_owners, _sd_open, _sd_io, _sd_close
.import _tick_read, _acia_putc, _acia_poll, _picovga_check, _sd_present
.importzp os_ptr, rd_src, rd_dst
.import activate, intact, map_module, restore_bank
.export _mod_load, _mod_call, _mod_bank, _mod_get_current
.export _mod_run, _mod_delete, _mod_header, _p65_reset
.export _p65_sd, _p65_serial
.export mod_state, mod_type, mod_banks, mod_ebank, mod_elo, mod_ehi, mod_crc
.export mod_last, mod_active, mod_busy, mod_init, load_slot, signature, block
.export gate_a, gate_x, gate_y, gate_p, gate_vec, gate_enter, gate_refuse
.export call_entry, inline_args, end_foreground, mod_current

STATE_FREE    = 0
STATE_LOADING = 1
STATE_READY   = 2
STATE_RUNNING = 3               ; must be STATE_READY+1

.segment "BSS"
; Registry: one byte (CRC: four) per slot.
mod_state:  .res MOD_SLOTS
mod_type:   .res MOD_SLOTS
mod_banks:  .res MOD_SLOTS
mod_ebank:  .res MOD_SLOTS      ; logical entry bank
mod_elo:    .res MOD_SLOTS
mod_ehi:    .res MOD_SLOTS
mod_hw:     .res MOD_SLOTS
mod_crc:    .res MOD_SLOTS*4    ; identifies the image in logical bank 0
mod_current: .res 1             ; ID of the running module, 0 = shell
mod_last:   .res 1              ; most recently loaded ID, 0 = none

; Call gate. Consumed before the target runs, so calls may nest.
gate_a:     .res 1
gate_x:     .res 1
gate_y:     .res 1
gate_p:     .res 1
gate_vec:   .res 2
tmp_bank:   .res 1

; Loader (not reentrant)
source:     .res 7              ; flags, open, read, close
load_bank:  .res 1              ; bank to restore
load_slot:  .res 1              ; $FF until banks are claimed
load_result: .res 1
need:       .res 1
left:       .res 3
crc:        .res 4
index:      .res 1
count:      .res 1
lbank:      .res 1

; Serial source; block is also the shell's header buffer.
block:      .res 128
sequence:   .res 1
number:     .res 1
inverse:    .res 1
crc16:      .res 2
retries:    .res 1
reply:      .res 1
received_any: .res 1
tick:       .res 1
sd_path:    .res 3              ; pointer, length
.if P65_EXTERNAL_BASIC
xload_vfs_req: .res VFS_REQ_SIZE
xload_vfs_error: .res 1
xload_filled: .res 1
.endif

mod_active: .res MOD_SLOTS      ; gate entries currently on the stack
.if P65_EXTERNAL_SHELL
shell_boot_load: .res 1          ; enforce SHELL identity before activation
shell_boot_run: .res 1           ; reset path executing the boot shell
shell_owner: .res 1              ; exclusive fixed-RAM shell workspace owner
.endif
mod_busy:   .res 1              ; nonzero while loading or shutting down
mod_init:   .res 1              ; ID whose init is running, else 0

.segment "RODATA"
signature:  .byte "P65C",2,64,0
.if P65_EXTERNAL_SHELL
boot_shell_name: .asciiz "SHELL"
.endif
serial_source:
    .byte P65_SOURCE_PADDED
    .word serial_open, serial_read, serial_close
sd_source:
    .byte 0
    .word sd_open, sd_read, sd_close
.if P65_EXTERNAL_BASIC
vfs_source:
    .byte 0
    .word xload_open, xload_read, xload_close
.endif

.segment "CODE"
; Soft and hardware reset: resident modules stay, an unfinished load is
; dropped and the foreground scratch banks are freed. A hardware reset has
; already cleared the registry and the ownership table.
_p65_reset:
.if P65_EXTERNAL_SHELL
    STZ shell_boot_load
    STZ shell_boot_run
    STZ shell_owner
.endif
    STZ mod_busy
    STZ mod_init
    LDX #MOD_SLOTS-1
@slot:
    STZ mod_active,X
    LDA mod_state,X
    CMP #STATE_LOADING
    BNE @kept
    JSR _mod_delete
@kept:
    LDA mod_state,X
    CMP #STATE_RUNNING
    BNE @next
    DEC mod_state,X             ; ready
@next:
    DEX
    BPL @slot
    JSR end_foreground
.if P65_EXTERNAL_BASIC
    JSR _provider_reset_files
.endif
    JMP _ex_probe

end_foreground:
    STZ mod_current
    STZ _ex_bank
    STZ $C080
end_scratch:
    LDA #BANK_OWNER_P65
    JMP _ex_release

; X = slot (0-7). Frees only this module's banks. Preserves X.
_mod_delete:
.if P65_EXTERNAL_BASIC
    JSR _provider_forget
    JSR _irq_forget
.endif
    STZ mod_state,X
    INX
    CPX mod_last
    BNE :+
    STZ mod_last
:
    DEX
    PHX
    TXA
    ORA #MOD_OWNER
    JSR _ex_release
    PLX
    RTS

; A = present requirements, C = unsupported by this machine. Preserves X.
requirements:
    PHA
    AND #$DC
    BNE @bad
    PLA
    PHA
    AND #$22
    BEQ @ok                     ; no optional device needed
    JSR _picovga_check
    BCS @bad
    PLA
    PHA
    AND #$20
    BEQ @ok
    JSR _sd_present
    BCS @bad
@ok:
    PLA
    CLC
    RTS
@bad:
    PLA
    SEC
    RTS

; ---------------------------------------------------------------------------
; Loader
; ---------------------------------------------------------------------------

; A/X = source table: flags, then open, read and close addresses (internal RAM
; or ROM, as the loader switches banks).
;   open  C=1 refused (close is then not called)
;   read  C=0, rd_src = data, A = length (0 = end); C=1 error
;   close C=0 commit, C=1 abort; C=1 on failure
; C=0: A = new module ID. C=1: A = P65_ERR_*. The selected bank is restored.
_mod_load:
    LDY mod_busy
    BEQ @idle
    LDA #P65_ERR_BUSY
    SEC
    RTS
@idle:
    INC mod_busy
    STA os_ptr
    STX os_ptr+1
    LDY #6
@copy:
    LDA (os_ptr),Y
    STA source,Y
    DEY
    BPL @copy
    LDA _ex_bank
    STA load_bank
    LDA #$FF
    STA load_slot
    LDA #P65_ERR_IMAGE
    STA load_result
    JSR source_open
    BCS @report
    JSR source_read
    BCS @abort
    JSR begin
    BCS @abort
@block:
    JSR append
    BIT source                  ; bit 7: the last chunk may be padded
    BMI @next
    LDA index
    CMP count
    BNE @abort                  ; longer than declared
@next:
    JSR source_read
    BCS @abort
    CMP #0
    BEQ @end
    JSR remaining
    BNE @block
    BRA @abort
@end:
    JSR check
    BCS @abort
    CLC
    JSR source_close
    BCS @report
    JSR activate
    STA load_result             ; module ID or P65_ERR_*
    BCC @done
@abort:
    SEC
    JSR source_close
@report:
    LDX load_slot
    BMI :+
    JSR _mod_delete             ; releases only the banks claimed above
:
    SEC
@done:
    PHP
    LDA load_bank
    JSR _ex_select
    STZ mod_busy
    LDA load_result
    PLP
    RTS

source_open:
    JMP (source+1)
source_read:
    JSR @call
    STA count
    RTS
@call:
    JMP (source+3)
source_close:
    JMP (source+5)

; The first chunk includes the complete header. Validate everything before
; claiming banks, then fill the slot and prepare append.
begin:
    LDA count
    CMP #64
    BCC @bad_header
    LDY #0
@magic:
    LDA (rd_src),Y
    CMP signature,Y
    BNE @magic_failed
    INY
    CPY #7
    BNE @magic
    BRA @module
@magic_failed:
    CPY #4
    BNE @bad_header
    CMP #1
    BNE @bad_header
    LDA #P65_ERR_LEGACY         ; version 1 assumed physical banks 0 to n-1
    jmp refuse
@bad_header:
    JMP fail
@module:
.if P65_EXTERNAL_SHELL
    LDA shell_boot_load
    BNE @boot_type
    LDA shell_owner
    BEQ @normal
    LDY #24
    LDX #0
@duplicate:
    LDA (rd_src),Y
    CMP boot_shell_name,X
    BNE @normal
    INY
    INX
    CPX #6
    BNE @duplicate
    LDA #P65_ERR_CONFLICT
    JMP refuse
@boot_type:
    LDY #56
    LDA (rd_src),Y
    CMP #P65_TYPE_APP
    BNE @bad
    LDY #24
    LDX #0
@boot_name:
    LDA (rd_src),Y
    CMP boot_shell_name,X
    BNE @bad
    INY
    INX
    CPX #6
    BNE @boot_name
@normal:
.endif
    LDY #56
    LDA (rd_src),Y              ; any module type
    DEC A
    CMP #P65_TYPE_SERVICE
    BCS @bad
    INY
    LDA (rd_src),Y              ; module interface version
    CMP #1
    BNE @bad
    LDY #8
    LDA (rd_src),Y
    INY
    ORA (rd_src),Y
    INY
    ORA (rd_src),Y
    BEQ @bad
    INY                         ; 11
    LDA (rd_src),Y
    LDY #21
    ORA (rd_src),Y
    INY
    ORA (rd_src),Y
    INY
    ORA (rd_src),Y
    BNE @bad
    LDY #15
    LDA (rd_src),Y
    CMP #P65_KERNEL_ABI+1
    BCS @bad
    LDY #24
@name:
    LDA (rd_src),Y
    BEQ @name_padding
    CMP #32                     ; no terminal control characters in names
    BCC @bad
    CMP #127
    BCS @bad
    INY
    CPY #56
    BNE @name
@bad:
    jmp fail
@name_padding:
    LDA (rd_src),Y
    BNE @bad
    INY
    CPY #56
    BNE @name_padding

    ; left = size-1; its bits 14-18 are the final logical bank
    SEC
    LDY #8
    LDA (rd_src),Y
    SBC #1
    STA left
    INY
    LDA (rd_src),Y
    SBC #0
    STA left+1
    INY
    LDA (rd_src),Y
    SBC #0
    CMP #8
    BCS @bad
    ASL left+1
    ROL A
    ASL left+1
    ROL A
    INC A
    LDY #7
    CMP (rd_src),Y
    BNE @bad
    LDY #20                     ; the entry is checked after loading
    LDA (rd_src),Y
    JSR requirements
    BCS @bad
    JSR _ex_probe
    BCC @bad

    LDX #0
@slot:
    LDA mod_state,X
    BEQ @slot_found
    INX
    CPX #MOD_SLOTS
    BNE @slot
    LDA #P65_ERR_SLOTS
    jmp refuse
@slot_found:
    LDY #7
    LDA (rd_src),Y
    STA need
    TAY
    DEY
    PHX
    LDA #0
    JSR _ex_nth                 ; are there enough free banks?
    PLX
    BCC @enough
    LDA #P65_ERR_BANKS
    jmp refuse
@enough:
    STX load_slot
    LDA #STATE_LOADING
    STA mod_state,X
@claim:                         ; low banks first; the RAMDisk takes high ones
    LDY #0
    LDA #0
    JSR _ex_nth
    LDA load_slot
    ORA #MOD_OWNER
    STA _ex_owners,X
    DEC need
    BNE @claim

    LDX load_slot
    LDY #56
    LDA (rd_src),Y
    STA mod_type,X
    LDY #7
    LDA (rd_src),Y
    STA mod_banks,X
    LDY #12
    LDA (rd_src),Y
    STA mod_ebank,X
    INY
    LDA (rd_src),Y
    STA mod_elo,X
    INY
    LDA (rd_src),Y
    STA mod_ehi,X
    LDY #20
    LDA (rd_src),Y
    STA mod_hw,X
    TXA
    ASL A
    ASL A
    TAX
    LDY #16
@crc_copy:
    LDA (rd_src),Y
    STA mod_crc,X
    INX
    INY
    CPY #20
    BNE @crc_copy

    LDY #8
    LDA (rd_src),Y
    STA left
    INY
    LDA (rd_src),Y
    STA left+1
    INY
    LDA (rd_src),Y
    STA left+2
    LDA #$FF
    LDX #3
@crc_init:
    STA crc,X
    DEX
    BPL @crc_init
    STZ lbank
    STZ rd_dst
    LDA #$80
    STA rd_dst+1
    JSR select_logical
    CLC
    RTS

refuse:
    STA load_result
fail:
    SEC
    RTS

; Select logical bank lbank of the module being loaded.
select_logical:
    LDA load_slot
    ORA #MOD_OWNER
    LDY lbank
    JSR _ex_nth
    TXA
    JMP _ex_select

remaining:
    LDA left
    ORA left+1
    ORA left+2
    RTS

; count bytes at rd_src, taking at most the declared remaining length.
append:
    JSR select_logical          ; the source may have selected another bank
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
    LDX lbank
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
    BEQ @done                   ; never select past the last bank
    INC lbank
    JSR select_logical
    LDA #$80
    STA rd_dst+1
    JMP @next
@done:
    RTS

check:
    JSR remaining
    BNE @bad
    LDA load_slot
    ASL A
    ASL A
    TAY
    LDX #0
@crc:
    LDA crc,X
    EOR #$FF
    CMP mod_crc,Y
    BNE @bad
    INY
    INX
    CPX #4
    BNE @crc
    CLC
    RTS
@bad:
    JMP fail

; ---------------------------------------------------------------------------
; SD source
; ---------------------------------------------------------------------------

; os_ptr = path, X = length
_p65_sd:
    LDA os_ptr
    STA sd_path
    LDA os_ptr+1
    STA sd_path+1
    STX sd_path+2
    LDA #<sd_source
    LDX #>sd_source
    JMP _mod_load

sd_open:
    LDA sd_path
    STA os_ptr
    LDA sd_path+1
    STA os_ptr+1
    LDX sd_path+2
    LDA #34
    JMP _sd_open

sd_read:
    LDA #0
    JSR _sd_io
    LDA os_ptr
    STA rd_src
    LDA os_ptr+1
    STA rd_src+1
    TXA
    RTS

sd_close:
    BCS @abort
    JMP _sd_close
@abort:
    JSR _sd_close
    SEC
    RTS

.if P65_EXTERNAL_BASIC
; Qualified XLOAD source: any VFS filesystem (including native RAM/SD).
; The existing serial and unqualified SD sources remain unchanged.
; os_ptr = full device-qualified, NUL-terminated fixed-RAM path.
_p65_vfs:
    LDX #VFS_REQ_SIZE-1
@clear:
    STZ xload_vfs_req,X
    DEX
    BPL @clear
    STZ xload_vfs_error
    LDA os_ptr
    STA xload_vfs_req+VFS_REQ_PATH
    LDA os_ptr+1
    STA xload_vfs_req+VFS_REQ_PATH+1
    LDA #VFS_OPEN_READ
    STA xload_vfs_req+VFS_REQ_FLAGS
    LDA #<vfs_source
    LDX #>vfs_source
    JMP _mod_load

xload_open:
    LDX #VFS_OP_OPEN
    BRA xload_call

; Coalesce legal short reads so the image header is always contiguous.
; VFS uses OS scratch zero page and may switch banks: the loader's
; persistent destination must survive each callback. Never buffer in EXRAM.
xload_read:
    LDA rd_dst
    PHA
    LDA rd_dst+1
    PHA
    STZ xload_filled
@next:
    LDA #128
    SEC
    SBC xload_filled
    STA xload_vfs_req+VFS_REQ_COUNT
    CLC
    LDA #<block
    ADC xload_filled
    STA xload_vfs_req+VFS_REQ_BUFFER
    LDA #>block
    ADC #0
    STA xload_vfs_req+VFS_REQ_BUFFER+1
    LDX #VFS_OP_READ
    JSR xload_call
    BCS @restore
    LDA xload_vfs_req+VFS_REQ_DONE
    BEQ @eof
    CLC
    ADC xload_filled
    STA xload_filled
    CMP #128
    BNE @next
@eof:
    CLC
@restore:
    PLA
    STA rd_dst+1
    PLA
    STA rd_dst
    LDA #<block
    STA rd_src
    LDA #>block
    STA rd_src+1
    LDA xload_filled
    RTS

; A successful CLOSE is required before activation. If CLOSE refuses, try
; ABORT but still fail the load. Loader may call abort again after activation
; failed; fd=0 after successful cleanup makes that path idempotent.
; If the provider refuses both, preserve the pin and expose the fd to shell.
xload_close:
    BCS @abort
    LDA xload_vfs_req+VFS_REQ_FD
    BEQ @ok
    LDX #VFS_OP_CLOSE
    JSR xload_call
    BCC @closed
@abort:
    LDA xload_vfs_req+VFS_REQ_FD
    BEQ @failed
    LDX #VFS_OP_ABORT
    JSR xload_call
    BCS @failed
    STZ xload_vfs_req+VFS_REQ_FD
@failed:
    SEC
    RTS
@closed:
    STZ xload_vfs_req+VFS_REQ_FD
@ok:
    CLC
    RTS

xload_call:
    LDA #<xload_vfs_req
    LDY #>xload_vfs_req
    JSR _vfs
    BCC :+
    STA xload_vfs_error
:
    RTS
.endif

; ---------------------------------------------------------------------------
; Serial XMODEM-CRC source
; ---------------------------------------------------------------------------

_p65_serial:
    LDA #<serial_source
    LDX #>serial_source
    JMP _mod_load

serial_open:
    LDA #'C'
    STA reply
    LDA #1
    STA sequence
    LDA #10
    STA retries
    STZ received_any
    CLC
    RTS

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

; Sends the pending reply ('C', ACK or NAK), then waits for the next block.
; The ACK of a block is sent only after the loader has stored it.
serial_read:
    LDA reply
@send:
    STA reply
    JSR _acia_putc
@wait:
    JSR receive
    BCS @retry
    CMP #$18
    BEQ @cancel
    CMP #4
    BEQ @eot
    CMP #1
    BNE @retry
    JSR packet
    BCS @nak
    LDA number
    CMP sequence
    BEQ @new
    LDA received_any
    BEQ @nak
    LDA number
    INC A
    CMP sequence
    BNE @nak
    LDA #10                     ; repeated block: acknowledge it again
    STA retries
    LDA #6
    BRA @send
@nak:
    LDA #$15
    STA reply
@retry:
    DEC retries
    BEQ @cancel
    LDA reply
    CMP #6
    BNE @send
    BRA @nak
@new:
    INC sequence
    LDA #1
    STA received_any
    LDA #10
    STA retries
    LDA #6
    STA reply
    LDA #<block
    STA rd_src
    LDA #>block
    STA rd_src+1
    LDA #128
    CLC
    RTS
@eot:
    LDA received_any
    BEQ @cancel
    LDA #0
    CLC
    RTS
@cancel:
    SEC
    RTS

serial_close:
    BCS @abort
    LDA #6                      ; final ACK of EOT, after the CRC check
    JSR _acia_putc
    CLC
    RTS
@abort:
    LDA #$18
    JSR _acia_putc
    JSR _acia_putc
    SEC
    RTS

; ---------------------------------------------------------------------------
; Call gate
; ---------------------------------------------------------------------------

; X = module ID, A = logical bank. C=0: X = physical bank, A = owner.
; C=1: A = MOD_ERR_*.
resolve:
    STA tmp_bank
    DEX
    CPX #MOD_SLOTS
    BCS @id
    LDA mod_state,X
    CMP #STATE_READY
    BCS @live
    INX
    CPX mod_init                ; only its own init may enter a loading module
    BNE @id
    DEX
@live:
    LDA tmp_bank
    CMP mod_banks,X
    BCS @bank
    TXA
    ORA #MOD_OWNER
    LDY tmp_bank
    JSR _ex_nth
    BCS @bank
    RTS
@id:
    LDA #MOD_ERR_ID
    SEC
    RTS
@bank:
    LDA #MOD_ERR_BANK
    SEC
    RTS

; Called after PHP and STA gate_a; A = number of parameter bytes behind the
; caller's JSR. Saves X, Y and the pushed flags for the gate, returns past the
; parameters and leaves them at os_ptr+1.
inline_args:
    STA tmp_bank
    STX gate_x
    STY gate_y
    TSX
    LDA $0103,X
    STA gate_p
    CLC
    LDA $0104,X
    STA os_ptr
    ADC tmp_bank
    STA $0104,X
    LDA $0105,X
    STA os_ptr+1
    ADC #0
    STA $0105,X
    RTS

; JSR OS_MOD_CALL / .byte module (0 = current), logical bank / .addr target
_mod_call:
    PHP
    STA gate_a
    LDA #4
    JSR inline_args
    PLA                         ; the flags are in gate_p
    LDY #4
    LDA (os_ptr),Y
    STA gate_vec+1
    DEY
    LDA (os_ptr),Y
    STA gate_vec
    DEY
    LDA (os_ptr),Y
    PHA
    DEY
    LDA (os_ptr),Y
    BNE @named
    LDA mod_current
@named:
    TAX
    PLA
    BRA gate_enter

; X = slot, A = logical bank, gate_vec = target. Entry, init and shutdown:
; A = module ID, X = Y = 0, C and D clear, I as the caller.
call_entry:
    PHA
    PHP
    PLA
    AND #$04
    STA gate_p
    STZ gate_x
    STZ gate_y
    INX
    STX gate_a
    PLA

; X = module ID, A = logical bank, gate_vec = target, gate_a/x/y/p = registers.
; The target ends with RTS; its registers and flags are returned.
gate_enter:
    PHX
    JSR resolve
    BCS gate_refuse
    LDA gate_vec+1
    CMP #$80
    BCC @entry
    CMP #$C0
    BCS @entry
    PLY                         ; module ID
    LDA _ex_bank
    PHA
    LDA mod_current
    PHA
    STY mod_current
    TXA
    STA $C080,X
    STA _ex_bank
    TYA
    TAX
    INC mod_active-1,X
    LDA gate_p
    PHA
    LDA gate_a
    LDX gate_x
    LDY gate_y
    PLP
    JSR @jump
    STA gate_a
    STX gate_x
    STY gate_y
    PHP
    PLA
    STA gate_p
    LDX mod_current
    DEC mod_active-1,X
    PLA
    STA mod_current
    PLA
    TAX
    STA $C080,X
    STA _ex_bank
    BRA gate_return
@jump:
    JMP (gate_vec)
@entry:
    LDA #MOD_ERR_ENTRY
gate_refuse:
    PLX
    STA gate_a
    LDA #1                      ; C of the returned flags
    TSB gate_p
gate_return:
    LDX gate_x
    LDY gate_y
    LDA gate_p
    PHA
    LDA gate_a
    PLP
    CLD
    RTS

; X = module (0 = current), A = logical bank. C=0: A = physical bank,
; X = owner; C=1: A = MOD_ERR_*. Preserves Y.
_mod_bank:
    PHY
    CPX #0
    BNE :+
    LDX mod_current
:
    JSR resolve
    BCS @end
    PHA
    TXA
    PLX
@end:
    PLY
    RTS

_mod_get_current:
    LDA mod_current
    CLC
    RTS

; ---------------------------------------------------------------------------
; Shell services
; ---------------------------------------------------------------------------

; X = slot: copy its 64-byte header to block. C=1 if its banks are gone.
; Preserves X.
_mod_header:
    JSR map_module
    BCS @done
    LDY #63
@copy:
    LDA $8000,Y
    STA block,Y
    DEY
    BPL @copy
    JSR restore_bank
    CLC
@done:
    RTS

; X = slot. Run a resident APP in the foreground; C=1 when it was refused.
; A module whose banks or header changed is removed.
_mod_run:
    LDA mod_state,X
    CMP #STATE_READY
    BNE @bad
    LDA mod_type,X
    CMP #P65_TYPE_APP
    BNE @bad
    PHX
    JSR _ex_probe
    PLX
    BCC @bad
    JSR intact
    JSR restore_bank
    BCS @stale
    LDA mod_hw,X
    JSR requirements
    BCS @end
    LDA #STATE_RUNNING
    STA mod_state,X
    LDA mod_elo,X
    STA gate_vec
    LDA mod_ehi,X
    STA gate_vec+1
    PHP                         ; the shell's flags, restored on return
    PHX
    LDA mod_ebank,X
    JSR call_entry
    PLX
.if P65_EXTERNAL_SHELL
    TXA
    INC A
    CMP shell_owner
    BNE :+
    STZ shell_owner
:
.endif
    LDA mod_state,X
    CMP #STATE_RUNNING
    BNE @finished
    DEC mod_state,X
@finished:
    JSR end_scratch
    PLP
    CLC                         ; the program's own flags are not reported
    RTS
@stale:
    JSR _mod_delete
@bad:
    SEC
@end:
    RTS

.if P65_EXTERNAL_SHELL
.export _mod_control
.segment "CODE"
_mod_control:
.if P65_NATIVE_FLASH
    CPX #MOD_CTL_STORAGE_QUERY
    BNE :+
    LDA #1
    CLC
    RTS
:
.endif
    CPX #MOD_CTL_LOAD_PATH
    BEQ @load
    CPX #MOD_CTL_SHELL_ENTER
    BEQ @enter
    CPX #MOD_CTL_SHELL_LEAVE
    BEQ @leave
    CPX #MOD_CTL_BANK_OWNER
    BEQ @owner
    CPX #MOD_CTL_RD_REPLY
    BEQ @rd_reply
    CPX #MOD_CTL_BOOT_QUERY
    BEQ @boot
    CPX #MOD_CTL_RUN_ID
    BNE @bad
    TAX
    DEX
    CPX #MOD_SLOTS
    BCS @bad
    JMP _mod_run
@boot:
    LDA mod_current
    BEQ @bad
    CMP shell_owner
    BNE @bad
    LDA shell_boot_run
    CLC
    RTS
@rd_reply:
    CMP #MSG_RUNERR+1
    BCS @bad
    TAX
    JSR _msg_print
    CLC
    RTS
@owner:
    TAX
    CPX _ex_count
    BCS @bad
    LDA _ex_owners,X
    CLC
    RTS
@load:
    STA os_ptr
    STY os_ptr+1
    JSR _p65_vfs
    LDX xload_vfs_req
    LDY xload_vfs_error
    RTS
@enter:
    LDA shell_owner
    BNE @bad
    LDA mod_current
    BEQ @bad
    STA shell_owner
    CLC
    RTS
@leave:
    LDA mod_current
    BEQ @bad
    CMP shell_owner
    BNE @bad
    STZ shell_owner
    CLC
    RTS
@bad:
    LDA #MOD_ERR_ENTRY
    SEC
    RTS
.endif
