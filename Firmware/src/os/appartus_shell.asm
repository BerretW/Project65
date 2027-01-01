; appartus_shell.asm - AppartusOS interactive shell + kernel main
;
; Entry point: _os_main (called from main_appartus.c after HW init)
;
; Supported commands (case-insensitive input):
;   HELP / ?         - show command list
;   VER              - OS version
;   DIR              - list RAMDisk files
;   FREE             - show RAMDisk free space
;   PACK             - compact RAMDisk files
;   DUMP <start> <end> - display RAM or ROM in hex and ASCII
;   FORMAT           - re-initialise RAMDisk (clears all files)
;   LOAD             - receive Intel HEX via ACIA to RAM
;   SAVE <n> <a> <s> [DATA] - save RAM to RAMDisk, optionally marked as data
;   DEL  <name>      - delete file from RAMDisk
;   RUN  <name>      - run file from RAMDisk (program may RTS back)
;   GO <hex>         - call a program in working RAM without a disk copy
;   RESET            - soft reset (jump to $FF00)
;
; Command-line syntax notes:
;   <name>  up to 8 alphanumeric chars, no spaces
;   <a>     4-digit hex address in internal RAM, e.g. 4000
;   <s>     4-digit hex size, e.g. 0100
;
; Example session:
;   > LOAD
;   (send intel hex file over serial)
;   > SAVE HELLO 4000 0100
;   > DIR
;   > RUN HELLO

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on
.macpack    longbranch

.include "../io.inc65"
.include "appartus_features.inc"
.if P65_ENABLE_EXRAM
; As in ../kernel_api.inc, which clashes with io.inc65.
MOD_SLOTS     = 8
MOD_OWNER     = $08
P65_ERR_IMAGE = 1
MOD_ERR_SHUTDOWN = $F6

XS_NONE      = 0            ; xs_arg results
XS_ALL       = 1
XS_MISSING   = 2
XS_AMBIGUOUS = 3
.endif

.importzp   os_arg0, os_arg1, os_ptr
.importzp   rd_ptr, rd_idx, rd_tmp
.importzp   parse_idx, rd_src, rd_dst, rd_size_lo, rd_size_hi
.importzp   MSG_ARGS, MSG_SAVED, MSG_NOTFOUND, MSG_DELETED, MSG_DONE, MSG_CANCEL
.importzp   MSG_LONG, MSG_HEXOK, MSG_DUMP, MSG_BUSY
.importzp   MSG_XOK, MSG_XERR, MSG_XNONE, MSG_UNKNOWN, MSG_PROMPT
.if P65_SHELL_PACK
.importzp   MSG_PACKED
.endif

.export _os_main
.export _IRQ_Event, _NMI_Event
.if !P65_EXTERNAL_BASIC
.import _basic_main, _basic_sd_run, _basic_sd_load, _basic_sd_save, _basic_sd_repl
.endif
.if P65_ENABLE_EXRAM
.import mem_top
.endif

; ---------------------------------------------------------------------------
; BSS – OS buffers (in RAM, zeroed at startup by crt0)
; ---------------------------------------------------------------------------

.segment "BSS"

CMD_MAX = 63
cmd_buf:    .res CMD_MAX+1  ; raw input line
cmd_token:  .res 9          ; current parsed token (8 chars + NUL)
.if !P65_EXTERNAL_SHELL
.if P65_EXTERNAL_BASIC
os_name:    .res 18         ; 16 chars + overflow sentinel + NUL
.else
os_name:    .res 9
.endif
.endif
.if !P65_EXTERNAL_SHELL
dump_end:   .res 2
.endif
.if P65_EXTERNAL_SHELL
shell_executing: .res 1
.export _shell_execute, _shell_getline
.endif

RDF_RUN = $02

.segment "CODE"

.if P65_EXTERNAL_BASIC
; The IRQ code is sampled before any device is acknowledged. Expansion
; handlers live in fixed ROM/RAM; never change the EXRAM window in an ISR.
.import mod_current
.export _irq_bind, _irq_unbind, _irq_take, _irq_forget
.export _irq_bind_ack, _irq_fault_read

.segment "BSS"
irq_owner:   .res 7
irq_port:    .res 7            ; zero = copied ACK routine, else IRQD mask port
irq_mask:    .res 7
irq_pending: .res 7
irq_sample:  .res 1
irq_tick_handled: .res 1
irq_fault:   .res 1            ; zero = no fault; line+1 otherwise
irq_code:    .res 5*32         ; private fixed-RAM ISR code for IRQ2..6
.segment "CODE"

_IRQ_Event:
    LDA IRQ_STATUS
    AND #$0E
    LSR A
    PHA
    JSR _tick_irq              ; carry set when VIA timer was acknowledged
    LDA #0
    ROL A
    STA irq_tick_handled
    PLA
    TAY
    CPY #2
    BCC @system
    CPY #7
    BCS @system
    LDA irq_owner,Y
    BEQ @fault
    LDA #0                     ; acknowledge an event
    JSR irq_service
    BCS @fault
    LDA #1
    STA irq_pending,Y
    ; A level that remains active after ACK cannot be allowed to storm.
    LDA IRQ_STATUS
    AND #$0E
    LSR A
    STA irq_sample
    CPY irq_sample
    BEQ @fault
@done:
    CLC
    RTS
@system:
    ; CPY changed C; test the saved timer result instead (below).
    LDA irq_tick_handled
    BNE @done
@fault:
    TYA
    INC A
    STA irq_fault
    SEC                         ; ISR sets I in interrupted status before RTI
    RTS

; A=0 ACK, A=1 quiesce. Y=line. Synchronous, no bank switching.
irq_service:
    LDX irq_port,Y
    BEQ irq_ack_code
    LDA $C000,X
    AND irq_mask,Y
    STA $C000,X
    CLC
    RTS
irq_ack_code:
    PHY
    PHA
    TYA
    ASL A
    TAX
    PLA
    JSR irq_ack_jump
    PLY
    RTS
irq_ack_jump:
    JMP (irq_vectors,X)
irq_vectors:
    .word 0,0,irq_code,irq_code+32,irq_code+64,irq_code+96,irq_code+128

; Shared validation: X=line; no shell registration or stealing ownership.
irq_new:
    CPX #2
    BCC @bad
    CPX #7
    BCS @bad
    LDA mod_current
    BEQ @bad
    CMP #9
    BCS @bad
    LDA irq_owner,X
    BNE @bad
    CLC
    RTS
@bad:
    SEC
    RTS

; A=low I/O port, X=line, Y=AND mask. Existing IRQD ABI.
_irq_bind:
    PHP
    SEI
    PHA
    JSR irq_new
    PLA
    BCS irq_bind_bad
    CMP #$30
    BCC irq_bind_bad
    CMP #$80
    BCC @port_ok
    CMP #$A0
    BCC irq_bind_bad
@port_ok:
    STA irq_port,X
    TYA
    STA irq_mask,X
irq_publish:
    STZ irq_pending,X
    LDA mod_current
    STA irq_owner,X
    PLP
    CLC
    RTS
irq_bind_bad:
    PLP
    SEC
    RTS

; A/Y=source pointer to 32 bytes in the selected owned EXRAM window, X=line.
; Code is position independent, returns RTS, no kernel calls or bank changes.
_irq_bind_ack:
    PHP
    SEI
    STA os_ptr
    STY os_ptr+1
    JSR irq_new
    BCS irq_bind_bad
    CPY #$80
    BCC irq_bind_bad
    CPY #$C0
    BCS irq_bind_bad
    CPY #$BF
    BNE @copy
    LDA os_ptr
    CMP #$E1
    BCS irq_bind_bad
@copy:
    PHX
    TXA
    ASL A
    TAX
    LDA irq_vectors,X
    STA rd_dst
    LDA irq_vectors+1,X
    STA rd_dst+1
    LDY #31
@byte:
    LDA (os_ptr),Y
    STA (rd_dst),Y
    DEY
    BPL @byte
    PLX
    STZ irq_port,X
    BRA irq_publish

_irq_fault_read:
    LDA irq_fault
    RTS

; X = line; C=0 if caller owns it. A = pending flag (take clears it).
_irq_take:
    PHP
    SEI
    JSR irq_check
    BCS @bad
    LDA irq_pending,X
    STZ irq_pending,X
    PLP
    CLC
    RTS
@bad:
    PLP
    SEC
    RTS

_irq_unbind:
    PHP
    SEI
    JSR irq_check
    BCS @bad
    TXA
    TAY
    LDA #1
    JSR irq_service
    BCS @bad
    LDA #0
    STA irq_owner,Y
    STA irq_pending,Y
    PLP
    CLC
    RTS
@bad:
    PLP
    SEC
    RTS

irq_check:
    CPX #2
    BCC @bad
    CPX #7
    BCS @bad
    LDA mod_current
    BEQ @bad
    CMP irq_owner,X
    BNE @bad
    CLC
    RTS
@bad:
    SEC
    RTS

; X = deleted slot (zero based). Mask before releasing its registration.
_irq_forget:
    PHP
    SEI
    PHX
    INX
    TXA
    PHA
    LDY #6
@loop:
    PLA
    PHA
    CMP irq_owner,Y
    BNE @next
    LDA #1
    JSR irq_service
    BCC :+
    TYA
    INC A
    STA irq_fault
:
    LDA #0
    STA irq_owner,Y
    STA irq_pending,Y
@next:
    DEY
    CPY #2
    BCS @loop
    PLA
    PLX
    PLP
    RTS
.else
_IRQ_Event = _tick_irq
.endif
_NMI_Event:
    RTS

; ---------------------------------------------------------------------------
; _os_main - OS entry point (never returns)
; ---------------------------------------------------------------------------

_os_main:
.if P65_NATIVE_FLASH
    JSR _flash_vfs_reset
.else
    BIT $C0FF               ; a CPU reset can leave PicoVGA in SD fence mode,
    BPL @no_fence           ; where it has no API ID
    LDA #$F2
    STA $C0FF
@no_fence:
.endif
.if P65_EXTERNAL_SHELL
    ; OS_SHELL and RESET abandon their caller. Do not accumulate a hardware
    ; stack frame on every reset from the long-lived external shell.
    LDX #$FF
    TXS
    STZ shell_executing
.endif
    ; Check RAMDisk – format if no valid signature found
.if P65_ENABLE_EXRAM
    JSR _p65_reset          ; probes EXRAM
    JSR _rd_mount
    BCC @rd_ok
    LDA #<str_rd_fmt
    LDX #>str_rd_fmt
    JSR _acia_print_nl
.else
    JSR _rd_check
    BCC @rd_ok
    LDA #<str_rd_fmt
    LDX #>str_rd_fmt
    JSR _acia_print_nl
    JSR _rd_init
.endif
@rd_ok:
    LDA #<str_banner
    LDX #>str_banner
    JSR _acia_print_nl
    LDA #<str_sub
    LDX #>str_sub
    JSR _acia_print_nl
    JSR _acia_put_newline
.if P65_EXTERNAL_SHELL
    JSR shell_boot
.endif

; ---------------------------------------------------------------------------
; Main shell loop. Every handler is entered with JMP and ends in _shell_loop,
; or in _shell_reply with X = MSG_* offset of the text to print.
; ---------------------------------------------------------------------------

_shell_loop:
.if P65_EXTERNAL_SHELL
    LDA shell_executing
    BEQ :+
    RTS                         ; return to the fixed-ROM bridge, not another prompt
:
.endif
    LDX #MSG_PROMPT
    JSR _msg_puts
    LDA #<cmd_buf
    STA os_ptr
    LDA #>cmd_buf
    STA os_ptr+1
    LDA #CMD_MAX
    JSR _con_getline
    LDX #MSG_LONG
    BCS _shell_reply        ; never run a truncated command

shell_dispatch:
    STZ parse_idx
    JSR _tok_next
    BEQ _shell_loop

    ; One entry = exact NUL-terminated token followed by a handler address.
    ; X indexes the whole table, Y indexes the current input token.
    LDX #0
@next:
    LDY #0
@compare:
    LDA commands,X
    CMP cmd_token,Y
    BNE @skip
    CMP #0
    BEQ @match
    INX
    INY
    BRA @compare
@match:
    JMP (commands+1,X)      ; X points to the matched NUL
@skip:
    LDA commands,X
    BEQ @advance
    INX
    BRA @skip
@advance:
    INX
    INX
    INX
    CPX #(commands_end-commands)
    BNE @next
.if P65_ENABLE_EXRAM
    LDA cmd_token
    CMP #'X'
    BEQ _shell_x_error
.endif
    LDX #MSG_UNKNOWN
    JSR _msg_puts
    LDA #<cmd_token
    LDX #>cmd_token
    JSR _acia_print_nl
    BRA _shell_loop

.if P65_ENABLE_EXRAM
_shell_x_result:
    LDX #MSG_XOK
    BCC _shell_reply
_shell_x_error:
    LDX #MSG_XERR
    BRA _shell_reply
.endif
_shell_bad_args:
    LDX #MSG_ARGS
_shell_reply:
    JSR _msg_print
    BRA _shell_loop

.macro shell_entry token, handler
    .byte token, 0
    .word handler
.endmacro
commands:
    shell_entry "HELP", _cmd_help
    shell_entry "?", _cmd_help
    shell_entry "VER", _cmd_ver
    shell_entry "DIR", _cmd_dir
    shell_entry "FREE", _cmd_free
.if P65_EXTERNAL_BASIC
.if !P65_EXTERNAL_SHELL
    shell_entry "COPY", _cmd_copy
.endif
.endif
.if P65_SHELL_PACK
    shell_entry "PACK", _cmd_pack
.endif
    .if P65_ROM_DIAG .and .not P65_EXTERNAL_SHELL
    shell_entry "DUMP", _cmd_dump
    .endif
 .if P65_NATIVE_FLASH
    shell_entry "EEWR", _cmd_eewr
.else
    shell_entry "SDDIR", _cmd_sddir
.endif
.if P65_ROM_DIAG .and .not P65_EXTERNAL_BASIC
    shell_entry "SDRUN", _cmd_sdrun
    shell_entry "SDLOAD", _cmd_sdload
    shell_entry "SDSAVE", _cmd_sdsave
.endif
    shell_entry "FORMAT", _cmd_format
.if P65_EXTERNAL_BASIC
.if !P65_EXTERNAL_SHELL
    shell_entry "FDCINFO", _cmd_fdcinfo
.endif
    shell_entry "IRQ", _cmd_irq
.endif
    shell_entry "LOAD", _cmd_load
    .if !P65_EXTERNAL_SHELL
    shell_entry "SAVE", _cmd_save
    .endif
    .if !P65_EXTERNAL_SHELL
    shell_entry "DEL", _cmd_del
    .endif
    .if !P65_EXTERNAL_SHELL
    shell_entry "RUN", _cmd_run
    .endif
    shell_entry "GO", _cmd_go
    shell_entry "BASIC", _cmd_basic
    shell_entry "RESET", _RST
.if P65_ENABLE_EXRAM
    shell_entry "XLOAD", _cmd_xload
    shell_entry "XBANK", _cmd_xbank
    shell_entry "XRUN", _cmd_xrun
    shell_entry "XDEL", _cmd_xdel
    shell_entry "XINFO", _cmd_xinfo
    .if P65_ROM_DIAG
    shell_entry "XTEST", _cmd_xtest
    .endif
    .if P65_ROM_DIAG .and .not P65_EXTERNAL_SHELL
    shell_entry "XMAP", _cmd_xmap
    .endif
    shell_entry "XLIST", _cmd_xlist
.endif
commands_end:
.assert commands_end-commands < 256, error, "Shell command table exceeds X index"

; ---------------------------------------------------------------------------
; EXRAM and P65 commands
; ---------------------------------------------------------------------------
.if P65_EXTERNAL_BASIC
_cmd_irq:
    JSR _tok_next
    BEQ @report
    LDA cmd_token
    CMP #'O'
    BNE @bad
    LDA cmd_token+1
    CMP #'N'
    BNE @bad
    LDA cmd_token+2
    BNE @bad
    JSR _tok_next
    BNE @bad
    STZ irq_fault
    CLI
@report:
    LDA irq_fault
    BEQ @ok
    DEC A
    PHA
    LDA #<irq_fault_msg
    LDX #>irq_fault_msg
    JSR _acia_puts
    PLA
    JSR _print_byte
    JSR _acia_put_newline
    JMP _shell_loop
@ok:
    LDA #<irq_ok_msg
    LDX #>irq_ok_msg
    JMP shell_print
@bad:
    JMP _shell_bad_args
irq_fault_msg: .asciiz "IRQ FAULT "
irq_ok_msg:    .asciiz "IRQ OK"
.endif

.if P65_ENABLE_EXRAM
.if P65_ROM_DIAG .and .not P65_EXTERNAL_SHELL
; Read-only apart from the probe, which restores what it touches.
_cmd_xmap:
    JSR _ex_probe
    LDX #xm_exram-xm_text
    JSR xm_puts
    LDX #xm_none-xm_text
    LDA _ex_count
    BEQ @capacity
    LDX #xm_128-xm_text
    CMP #8
    BEQ @capacity
    LDX #xm_512-xm_text
@capacity:
    JSR xm_puts
    LDX #xm_bank-xm_text
    JSR xm_puts
    LDA _ex_bank
    JSR _print_byte
    LDX #xm_free-xm_text
    JSR xm_puts
    LDA #0
    JSR _ex_owned           ; A = Y = free banks
    JSR _print_byte
    LDX #xm_used-xm_text
    JSR xm_puts
    TYA
    EOR #$FF
    SEC
    ADC _ex_count           ; count - free
    JSR _print_byte
    LDY #0
@entry:
    TYA
    AND #3
    BNE @space
    JSR _acia_put_newline   ; ends the header line and every row of four
    CPY _ex_count           ; 0, 8 or 32: the end is always a row boundary
    BEQ @done
    BRA @bank
@space:
    JSR _con_space
@bank:
    TYA
    JSR _print_byte
    LDA #':'
    JSR _acia_putc
    LDA _ex_owners,Y
    JSR _print_byte
    INY
    BRA @entry
@done:
    JMP _shell_loop

; Print the XMAP string at offset X. Preserves Y.
xm_puts:
    LDA xm_text,X
    BEQ @done
    JSR _acia_putc
    INX
    BRA xm_puts
@done:
    RTS

.endif

_cmd_xbank:
.if P65_EXTERNAL_SHELL
    LDA shell_executing
    BEQ :+
    LDA #<shell_monitor_only
    LDX #>shell_monitor_only
    JMP shell_print
:
.endif
    JSR _tok_next
    BEQ shell_xerr
    LDY #0
    LDA #0
@digit:
    STA os_arg0
    LDA cmd_token,Y
    BEQ @end
    CPY #2
    BCS shell_xerr
    SEC
    SBC #'0'
    CMP #10
    BCS shell_xerr
    STA os_arg1
    LDA os_arg0
    CMP #4
    BCS shell_xerr
    ASL A
    STA os_arg0
    ASL A
    ASL A
    ADC os_arg0
    ADC os_arg1
    INY
    BRA @digit
@end:
    JSR _tok_next
    BNE shell_xerr
    LDA os_arg0
    JSR _ex_select
    JMP _shell_x_result
shell_xerr:                     ; also a branch trampoline for XLOAD
    JMP _shell_x_error

_cmd_xload:
    JSR _path_arg
    BCS shell_xerr
    LDY #0
@compare:
    LDA (os_ptr),Y
    CMP @serial,Y
    BNE @file
    INY
    CMP #0
    BNE @compare
    JSR _p65_serial
    BRA @loaded
@file:
    LDY #0
@colon:
    LDA (os_ptr),Y
    BEQ @sd                 ; no device prefix: an SD path
    INY
    CMP #':'
    BNE @colon
    INC os_ptr              ; drop the slash added by _path_arg
    BNE :+
    INC os_ptr+1
:
.if P65_EXTERNAL_BASIC
    JSR _p65_vfs
    BCC @loaded
    PHA
    LDA xload_vfs_error
    BEQ @vfs_result
    PHA
    LDA #<str_xload_vfs
    LDX #>str_xload_vfs
    JSR _acia_puts
    PLA
    JSR _print_byte
    LDA xload_vfs_req       ; retained only if provider refused cleanup
    BEQ @vfs_nl
    PHA
    LDA #<str_xload_fd
    LDX #>str_xload_fd
    JSR _acia_puts
    PLA
    JSR _print_byte
@vfs_nl:
    JSR _acia_put_newline
    PLA
    JMP _shell_loop
@vfs_result:
    PLA
    SEC
    BRA @loaded
 .else
    JSR _vfs_path           ; A = volume, 1 = SD
    jcs _shell_x_error
    CMP #1
    jne _shell_x_error
 .endif
@sd:
    JSR _p65_sd
@loaded:
    BCS @failed
    TAX                     ; new module ID
    DEX
    JSR xs_line
    CLC
    JMP _shell_x_result
@failed:
    CMP #P65_ERR_IMAGE
    BEQ shell_xerr
    ASL A                   ; codes 2-7 have their own message
    TAY
    LDA xs_load_errors-4,Y
    LDX xs_load_errors-3,Y
    BRA xs_print
@serial:
    .byte "/SERIAL",0       ; _path_arg has added the slash

_cmd_xrun:
    JSR _ex_probe
    JSR xs_arg
    BCC @run
    CMP #XS_NONE
    BNE xs_report
    LDX mod_last            ; XRUN alone: the most recently loaded module
    jeq _shell_x_error
    DEX
@run:
    JSR _mod_run
    JMP _shell_x_result

_cmd_xdel:
    JSR _ex_probe
    JSR xs_arg
    BCC @one
    CMP #XS_NONE
    jeq _shell_bad_args
    CMP #XS_ALL
    BNE xs_report
    JSR _mod_unload_all     ; C=1 when a shutdown refused
    LDA #MOD_ERR_SHUTDOWN
    BRA @done
@one:
    JSR _mod_unload
@done:
    BCS @failed
    JMP _shell_x_result
@failed:
    CMP #MOD_ERR_SHUTDOWN
    BEQ @refused
    LDA #<str_p65_inuse     ; active or required by another module
    LDX #>str_p65_inuse
    BRA xs_print
@refused:
    LDA #<str_p65_refused
    LDX #>str_p65_refused
    BRA xs_print

; A = XS_* error from xs_arg.
xs_report:
    LDX #>str_p65_missing
    CMP #XS_AMBIGUOUS
    BNE :+
    LDA #<str_p65_ambiguous
    LDX #>str_p65_ambiguous
    BRA xs_print
:
    LDA #<str_p65_missing
xs_print:
    JMP shell_print

.if P65_ROM_DIAG
_cmd_xtest:
    JSR _ex_used            ; the test would destroy the owner's data
    BCS @used
    LDA #<str_xtest
    LDX #>str_xtest
    JSR _acia_print_nl
@answer:
    JSR _acia_getc
    CMP #$0D
    BEQ @answer
    CMP #$0A
    BEQ @answer
    JSR _con_upper
    CMP #'Y'
    BEQ @confirm
    CMP #'N'
    BNE _cmd_xtest
    JMP _shell_cancelled
@confirm:
    JSR _ex_test
    JMP _shell_x_result
@used:
    LDA #<str_xused
    LDX #>str_xused
    BRA xs_print
.endif

_cmd_xlist:
    JSR _ex_probe
    JSR xs_any
    BNE @list
    LDX #MSG_XNONE+1        ; without the leading space
    JMP _shell_reply
@list:
    JSR xs_list
    JMP _shell_loop

; XINFO: bank/count, then the module list; XINFO id: one module in detail.
_cmd_xinfo:
    JSR _ex_probe
    LDA _ex_bank
    JSR _print_byte
    LDA #'/'
    JSR _acia_putc
    LDA _ex_count
    JSR _print_byte
    JSR xs_arg
    BCC @one
    CMP #XS_NONE
    BNE xs_report
    JSR xs_any
    BNE @all
    LDX #MSG_XNONE
    JMP _shell_reply
@all:
    JSR _acia_put_newline
    JSR xs_list
    JMP _shell_loop
@one:
    JSR _acia_put_newline
    JSR xs_line
    JSR _mod_header
    jcs _shell_x_error
    STX os_arg1
    LDX #7
@fields:
    LDA block,X             ; banks size[4] entry[3] ABI
    JSR xs_field
    INX
    CPX #16
    BNE @fields
    LDA block+20            ; hardware
    JSR xs_field
    JSR _con_at
    LDA os_arg1
    ORA #MOD_OWNER
    STA os_arg0
    LDY #0
@bank:                      ; physical banks in logical order
    CPY _ex_count
    BCS @end
    LDA _ex_owners,Y
    CMP os_arg0
    BNE @other
    TYA
    JSR xs_field
@other:
    INY
    BRA @bank
@end:
    JSR _acia_put_newline
    .if P65_EXTERNAL_SHELL
    JSR xs_build_info
    .endif
    LDX os_arg1
    JSR _mod_info           ; exported and required interfaces
    JMP _shell_loop

xs_field:
    PHA
    JSR _con_space
    PLA
    JMP _print_byte

.if P65_EXTERNAL_SHELL
; The original header CRC identifies the loaded image, including provenance.
xs_build_info:
    LDA #<xs_crc_label
    LDX #>xs_crc_label
    JSR _acia_puts
    LDX #3
@crc:
    LDA block+$10,X
    JSR _print_byte
    DEX
    BPL @crc
    JMP _acia_put_newline
.endif

; Z=1 when no module is loaded.
xs_any:
    LDX #MOD_SLOTS-1
    LDA #0
@slot:
    ORA mod_state,X
    DEX
    BPL @slot
    CMP #0
    RTS

xs_list:
    LDX #0
@slot:
    LDA mod_state,X
    BEQ @next
    JSR xs_line
@next:
    INX
    CPX #MOD_SLOTS
    BNE @slot
    RTS

; Print "1 APP 02 NAME" for the module in slot X. Preserves X.
xs_line:
    PHX
    TXA
    CLC
    ADC #'1'
    JSR _con_putc_space
    LDA mod_type,X
    DEC A
    ASL A
    ASL A
    TAY
@type:                      ; four characters per type
    LDA xs_types,Y
    JSR _acia_putc
    INY
    TYA
    AND #3
    BNE @type
    LDA mod_banks,X
    JSR _print_byte
    JSR _con_space
    JSR _mod_header
    BCS @end
    LDY #24
@name:
    LDA block,Y
    BEQ @end
    JSR _acia_putc
    INY
    CPY #56
    BNE @name
@end:
    PLX
    JMP _acia_put_newline

; Module named by the rest of the line: a slot number 1-8 or a name.
; C=0: X = slot. C=1: A = XS_NONE, XS_ALL, XS_MISSING or XS_AMBIGUOUS.
xs_arg:
    LDX parse_idx
@space:
    LDA cmd_buf,X
    BEQ @none
    CMP #' '
    BNE @start
    INX
    BRA @space
@none:
    LDA #XS_NONE
    SEC
    RTS
@start:
    STX os_arg0
@find_end:
    INX
    LDA cmd_buf,X
    BNE @find_end
@trim:
    DEX
    LDA cmd_buf,X
    CMP #' '
    BEQ @trim
    INX
    STZ cmd_buf,X
    TXA                     ; length 1: a slot number?
    SEC
    SBC os_arg0
    LDX os_arg0
    CMP #1
    BNE @not_number
    LDA cmd_buf,X
    SEC
    SBC #'1'
    CMP #MOD_SLOTS
    BCS @not_number
    TAX
    LDA mod_state,X
    BEQ @missing
    CLC
    RTS
@not_number:
    LDY #0
@all:
    LDA cmd_buf,X
    CMP xs_all,Y
    BNE @by_name
    INX
    INY
    CMP #0
    BNE @all
    LDA #XS_ALL
    SEC
    RTS
@by_name:
    LDA #$FF
    STA os_arg1             ; matching slot
    LDX #0
@slot:
    LDA mod_state,X
    BEQ @next
    JSR _mod_header
    BCS @next
    PHX
    LDX os_arg0
    LDY #24
@char:
    LDA block,Y
    JSR _con_upper          ; the typed line is upper case
    CMP cmd_buf,X
    BNE @differs
    INX
    INY
    CMP #0
    BNE @char
    PLX
    LDA os_arg1
    BPL @ambiguous
    STX os_arg1
    BRA @next
@differs:
    PLX
@next:
    INX
    CPX #MOD_SLOTS
    BNE @slot
    LDX os_arg1
    BMI @missing
    CLC
    RTS
@missing:
    LDA #XS_MISSING
    SEC
    RTS
@ambiguous:
    LDA #XS_AMBIGUOUS
    SEC
    RTS
.endif

_shell_cancelled:
    LDX #MSG_CANCEL
    JMP _shell_reply

; ---------------------------------------------------------------------------
; SD commands
; ---------------------------------------------------------------------------
.if P65_NATIVE_FLASH
.import _flash_format, _sd_create, _sd_replace, _sd_write_block, _sd_finish
.import _sd_cleanup, _sd_close, storage_unit
.segment "BSS"
ee_src: .res 2
ee_len: .res 2
.segment "RODATA"
flash_replace_prompt: .asciiz "Replace? (Y/N): "
ee_root: .byte "/"
.segment "CODE"
; C=0: the next token is EEn: and storage_unit selects it. C=1: line unchanged.
ee_arg:
    lda parse_idx
    pha
    jsr _tok_next
    plx
    lda cmd_token
    cmp #'E'
    bne @no
    lda cmd_token+1
    cmp #'E'
    bne @no
    lda cmd_token+3
    cmp #':'
    bne @no
    lda cmd_token+2
    sec
    sbc #'0'
    cmp #5
    bcs @no
    sta storage_unit
    rts
@no:
    stx parse_idx
    sec
    rts

ee_dir:
    lda #<ee_root
    sta os_ptr
    lda #>ee_root
    sta os_ptr+1
    ldx #1
    jsr _sd_list
ee_result:
    stz storage_unit        ; other commands use EE0
    jmp _shell_sd_result

ee_format:
    lda #<str_fmt_confirm
    ldx #>str_fmt_confirm
    jsr shell_confirm
    bne @cancel
    jsr _flash_format
    bcs ee_result
    stz storage_unit
    jmp _shell_done
@cancel:
    stz storage_unit
    jmp _shell_cancelled

; Recovery without P65 applications: LOAD the file as Intel HEX to
; $1800..$5DFF, then EEWR start size NAME (hex). Writes the exact length.
_cmd_eewr:
    jsr _hex_arg
    bcs @bad
    cpx #$18
    bcc @bad
    sta ee_src
    stx ee_src+1
    jsr _hex_arg
    bcs @bad
    sta ee_len
    stx ee_len+1
    ora ee_len+1
    beq @bad
    clc
    lda ee_src
    adc ee_len
    tay
    lda ee_src+1
    adc ee_len+1
    bcs @bad
    cpy #1
    sbc #0                  ; high byte of the last address
    cmp #$5E
    bcs @bad
    jsr _path_arg
    bcs @bad
    jsr _sd_create
    bcc @write
    cmp #8                  ; exists
    bne @result
    lda #<flash_replace_prompt
    ldx #>flash_replace_prompt
    jsr shell_confirm
    bne @cancel
    jsr _sd_replace
    bcs @result
@write:
    lda ee_src
    sta os_ptr
    lda ee_src+1
    sta os_ptr+1
    ldx ee_len
    ldy ee_len+1
    jsr _sd_write_block
    bcs @abort
    jsr _sd_finish
    bcs @abort
    jmp _shell_done
@abort:
    jsr _sd_cleanup         ; keeps the error in A
@result:
    jmp _shell_sd_result
@cancel:
    jsr _sd_close
    jmp _shell_cancelled
@bad:
    jmp _shell_bad_args
.else
_cmd_sddir:
    JSR _path_arg
    BCC @list
    LDA cmd_buf,X
    BNE _shell_sd_bad_path
    LDA #'/'                ; no argument: list the root directory
    STA cmd_buf
    LDA #<cmd_buf
    STA os_ptr
    LDA #>cmd_buf
    STA os_ptr+1
    LDX #1
@list:
    JSR _sd_list
    BRA _shell_sd_result
.endif

.if P65_ROM_DIAG .and .not P65_EXTERNAL_BASIC
_cmd_sdrun:
    JSR _path_arg
    BCS _shell_sd_bad_path
    JSR _basic_sd_run       ; returns after BYE
    BRA _shell_sd_result
_cmd_sdsave:
    JSR _path_arg
    BCS _shell_sd_bad_path
    JSR _basic_sd_save
    BRA _shell_sd_result
_cmd_sdload:
    JSR _path_arg
    BCS _shell_sd_bad_path
    JSR _basic_sd_load
    BCS _shell_sd_result
    JSR _basic_sd_repl      ; returns after BYE
    JMP _shell_loop
.endif
_shell_sd_bad_path:
    LDA #2
_shell_sd_result:
    BCC @done
    JSR _sd_error
@done:
    JMP _shell_loop

; ---------------------------------------------------------------------------
; General commands
; ---------------------------------------------------------------------------
_cmd_help:
    LDA #<str_help
    LDX #>str_help
    JSR _acia_puts
    JMP _shell_loop

_cmd_ver:
    LDA #<str_banner
    LDX #>str_banner
shell_print:
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_dir:
.if P65_NATIVE_FLASH
    jsr ee_arg
    jcc ee_dir
.endif
.if P65_EXTERNAL_BASIC .and .not P65_EXTERNAL_SHELL
    LDX parse_idx
    STX copy_start
    JSR _tok_next
    LDX copy_start
    STX parse_idx
    LDA cmd_token
    jne shell_vfs_dir
.elseif P65_EXTERNAL_SHELL
    JSR _tok_next
    BEQ :+
    LDA #<shell_module_only
    LDX #>shell_module_only
    BRA shell_print
:
.endif
    JSR _rd_list
    JMP _shell_loop

_cmd_free:
    JSR _rd_free
    JMP _shell_loop

.if P65_SHELL_PACK
_cmd_pack:
    JSR _tok_next
    LDX #MSG_ARGS
    TAY
    BNE @reply
    JSR _fio_files_open
    LDX #MSG_BUSY
    BCS @reply
    JSR _rd_pack            ; C=1: X = MSG_CORRUPT
    BCS @reply
    LDX #MSG_PACKED
@reply:
    JMP _shell_reply
.endif

.if P65_ROM_DIAG .and .not P65_EXTERNAL_SHELL
; DUMP start end, inclusive; only internal RAM and ROM are read.
_cmd_dump:
    JSR _hex_arg
    BCS @bad
    STA rd_src
    STX rd_src+1
    JSR _hex_arg
    BCS @bad
    STA dump_end
    STX dump_end+1
    JSR _tok_next
    BNE @bad
    LDA dump_end
    CMP rd_src
    LDA dump_end+1
    SBC rd_src+1
    BCC @bad
    LDA rd_src+1            ; both ends in ROM, or both in internal RAM
    CMP #$C1
    BCS @row
    LDA dump_end+1
    BPL @row
@bad:
    LDX #MSG_DUMP
    JMP _shell_reply
@row:
    LDA rd_src+1
    JSR _print_byte
    LDA rd_src
    JSR _print_byte
    LDA #':'
    JSR _acia_putc
    LDY #0
@byte:
    JSR _con_space
    LDA (rd_src),Y
    JSR _print_byte
    TYA                     ; C=1 after the last requested byte
    CLC
    ADC rd_src
    TAX
    LDA rd_src+1
    ADC #0
    CPX dump_end
    BNE @more
    CMP dump_end+1
    BEQ @ascii
@more:
    INY
    CPY #16
    BNE @byte
    DEY
    CLC
@ascii:
    PHP
    STY dump_last
    JSR _con_space
    LDA #'|'
    JSR _acia_putc
    LDY #0
@char:
    LDA (rd_src),Y
    CMP #$20
    BCC @dot
    CMP #$7F
    BCC @print
@dot:
    LDA #'.'
@print:
    JSR _acia_putc
    CPY dump_last
    BEQ @row_end
    INY
    BRA @char
@row_end:
    LDA #'|'
    JSR _acia_putc
    JSR _acia_put_newline
    PLP
    BCS @done
    LDA rd_src
    ADC #16
    STA rd_src
    BCC @row
    INC rd_src+1
    BRA @row
@done:
    JMP _shell_loop

.endif

_cmd_format:
.if P65_NATIVE_FLASH
    jsr ee_arg
    jcc ee_format
.endif
.if P65_EXTERNAL_BASIC
    JSR _tok_next
    BEQ @ram
.if P65_EXTERNAL_SHELL
    LDA #<shell_module_only
    LDX #>shell_module_only
    BRA shell_print
.else
    JMP _cmd_format_fd
.endif
@ram:
.endif
    LDA #<str_fmt_confirm
    LDX #>str_fmt_confirm
    JSR shell_confirm
    BNE @cancel
    JSR _fio_init           ; close files that are about to disappear
    JSR _rd_init
    JMP _shell_done
@cancel:
    JMP _shell_cancelled

; A/X = prompt; Z=1 when the answer is Y.
shell_confirm:
    JSR _acia_puts
    JSR _acia_getc
    JSR _acia_put_newline
    JSR _con_upper
    CMP #'Y'
    RTS

.if P65_EXTERNAL_BASIC .and .not P65_EXTERNAL_SHELL
.include "appartus_shell_fdc.inc"
.endif

_cmd_load:
    LDA #<str_load_wait
    LDX #>str_load_wait
    JSR _acia_print_nl
    JSR _ihex_load
    LDX #MSG_HEXOK
    CMP #0
    BEQ @reply
    LDX #MSG_CANCEL
    CMP #$FF
    BEQ @reply
    LDA #<str_load_warn
    LDX #>str_load_warn
    JMP shell_print
@reply:
    JMP _shell_reply

.if !P65_EXTERNAL_SHELL
; SAVE <name> <addr> <size> [DATA]
_cmd_save:
.if P65_EXTERNAL_BASIC
    JSR _file_arg
.else
    JSR _tok_next
    LDX #0
@name:
    LDA cmd_token,X
    STA os_name,X
    BEQ @named
    INX
    BRA @name
@named:
.endif
    JSR _hex_arg
    BCS @bad_args
    STA rd_src
    STX rd_src+1
    JSR _hex_arg
    BCS @bad_args
    STA rd_size_lo
    STX rd_size_hi
    LDA rd_src              ; a program is loaded where it was saved from
    STA os_arg0
    LDA rd_src+1
    STA os_arg1
    JSR _tok_next
    LDX #0
@check_data:
    LDA cmd_token,X
    CMP @data_name,X
    BNE @program
    INX
    CMP #0
    BNE @check_data
    BRA @flags              ; A=0: data
@data_name:
    .byte "DATA",0
@program:
    LDA #RDF_RUN
@flags:
    STA rd_tmp
    LDA #<os_name
    STA os_ptr
    LDA #>os_name
    STA os_ptr+1
    JSR _rd_save            ; an empty name is refused as ?Args.
    BCS @reply
    LDX #MSG_SAVED
    BRA @reply
@bad_args:
    LDX #MSG_ARGS
@reply:
    JMP _shell_reply

_cmd_del:
    JSR _find_arg
    BCS @reply
    JSR _rd_del
    BCS @reply
    LDX #MSG_DELETED
@reply:
    JMP _shell_reply

.endif

.import __BSS_RUN__, __BSS_SIZE__
.assert __BSS_RUN__ + __BSS_SIZE__ <= $1800, lderror, "OS overlaps GO program area"
.if P65_EXTERNAL_SHELL
.assert __BSS_RUN__ + __BSS_SIZE__ <= $1000, lderror, "OS overlaps shell workspace"
.endif
_cmd_go:
    JSR _hex_arg
    BCS _shell_args
    CPX #$18
    BCC _shell_args
.if P65_ENABLE_EXRAM
    CPX mem_top             ; $5E00, or $7E00 with a card
.else
    CPX #$5E
.endif
    BCS _shell_args
    STA rd_src
    STX rd_src+1
    JSR _tok_next
    BNE _shell_args
    LDA #<str_start
    LDX #>str_start
    JSR _acia_print_nl
    JSR _go_call
_shell_done:
    LDX #MSG_DONE
    JMP _shell_reply
_go_call:
    JMP (rd_src)
_shell_args:
    JMP _shell_bad_args

.if !P65_EXTERNAL_SHELL
_cmd_run:
    JSR _find_arg
    BCS @reply
    JSR _rd_run
    BCC _shell_done
@reply:
    JMP _shell_reply

.endif

_cmd_basic:
.if P65_EXTERNAL_BASIC
    ; BASIC is a shortcut for XRUN BASIC, not a second interpreter.
    LDX #5
@copy:
    LDA basic_module_name,X
    STA cmd_buf,X
    DEX
    BPL @copy
    STZ parse_idx
    JMP _cmd_xrun
.else
    JSR _basic_main
    JMP _shell_loop
.endif

; ---------------------------------------------------------------------------
; Argument parsing
; ---------------------------------------------------------------------------

.if !P65_EXTERNAL_SHELL
; Look up the RAMDisk file named by the next token.
; C=0 found (rd_idx, rd_ptr); C=1, X = message.
_find_arg:
.if P65_EXTERNAL_BASIC
    JSR _file_arg
    JMP _rd_find

; Independent parser: retain a 17th character so validation rejects
; overflow rather than silently accepting a valid 16-byte prefix.
_file_arg:
    LDX parse_idx
@skip:
    LDA cmd_buf,X
    CMP #' '
    BNE @start
    INX
    BRA @skip
@start:
    LDY #0
@char:
    LDA cmd_buf,X
    BEQ @end
    CMP #' '
    BEQ @end
    INX
    CPY #17
    BEQ @char
    STA os_name,Y
    INY
    BRA @char
@end:
    LDA #0
    STA os_name,Y
    STX parse_idx
    LDA #<os_name
    STA os_ptr
    LDA #>os_name
    STA os_ptr+1
    RTS
.else
    JSR _tok_next
    LDX #MSG_ARGS
    TAY
    SEC
    BEQ @done
    LDA #<cmd_token
    STA os_ptr
    LDA #>cmd_token
    STA os_ptr+1
    JMP _rd_find
@done:
    RTS
.endif

.endif

; Take the rest of the line as an SD path; a missing leading slash is added.
; C=0: os_ptr/X = path and length. C=1: no path (cmd_buf,X = 0) or a space.
_path_arg:
    LDX parse_idx
@space:
    LDA cmd_buf,X
    BEQ @bad
    INX
    CMP #' '
    BEQ @space
    DEX
    CMP #'/'
    BEQ @start
    DEX                     ; the preceding character is always a space
    LDA #'/'
    STA cmd_buf,X
@start:
    TXA
    CLC
    ADC #<cmd_buf
    STA os_ptr
    LDA #>cmd_buf
    ADC #0
    STA os_ptr+1
    LDY #0
@length:
    LDA (os_ptr),Y
    BEQ @end
    INY
    CMP #' '
    BNE @length
@bad:
    SEC
    RTS
@end:
    TYA
    TAX
    CLC
    RTS

; Extract the next space-delimited token from cmd_buf into cmd_token (up to 8
; characters + NUL, empty when none is left). Advances parse_idx.
_tok_next:
    LDX parse_idx
@space:
    LDA cmd_buf,X
    BEQ @start
    CMP #' '
    BNE @start
    INX
    BRA @space
@start:
    LDY #0
@char:
    LDA cmd_buf,X
    BEQ @end
    CMP #' '
    BEQ @end
    INX
    CPY #8                  ; drop the rest of a longer token
    BEQ @char
    STA cmd_token,Y
    INY
    BRA @char
@end:
    LDA #0
    STA cmd_token,Y
    STX parse_idx
    LDA cmd_token           ; Z=1 when there is no token
    RTS

; Parse the next token as 1-4 hex digits: A=low, X=high, C=1 on error.
; Clobbers os_arg0 and os_arg1.
_hex_arg:
    JSR _tok_next
    STZ os_arg0
    STZ os_arg1
    LDX #0
@digit:
    LDA cmd_token,X
    BEQ @end
    CPX #4
    BCS @done
    JSR _hex_nib
    BCS @done
    ASL
    ASL
    ASL
    ASL
    LDY #4
@shift:
    ASL
    ROL os_arg0
    ROL os_arg1
    DEY
    BNE @shift
    INX
    BRA @digit
@end:
    CPX #1                  ; at least one digit
    LDA os_arg0
    LDX os_arg1
    BCS @valid
    SEC
    RTS
@valid:
    CLC
@done:
    RTS

.segment "BSS"
.if P65_ROM_DIAG .and .not P65_EXTERNAL_SHELL
dump_last:  .res 1
.endif          ; index of the last byte in the current row

.segment "RODATA"

.if P65_ENABLE_EXRAM
.if P65_ROM_DIAG
str_xtest:  .byte "ERASE ALL EXRAM? Y/N",0
str_xused:  .byte "?EXRAM IN USE",0
.endif
str_p65_legacy:   .byte "?OLD P65 (V1)",0
str_p65_slots:    .byte "?NO FREE SLOT",0
str_p65_banks:    .byte "?NOT ENOUGH BANKS",0
str_p65_missing:  .byte "?NO SUCH P65",0
str_p65_ambiguous: .byte "?AMBIGUOUS NAME",0
str_p65_conflict: .byte "?CONFLICT",0     ; interface or BASIC keyword
str_p65_depend:   .byte "?MISSING IFACE",0
str_p65_init:     .byte "?INIT FAILED",0
str_p65_inuse:    .byte "?IN USE",0
str_p65_refused:  .byte "?REFUSED",0
.if P65_EXTERNAL_BASIC
str_xload_vfs: .asciiz "?VFS "
str_xload_fd:  .asciiz " OPEN FD "
.endif
xs_load_errors:   .word str_p65_legacy, str_p65_slots, str_p65_banks
                  .word str_p65_conflict, str_p65_depend, str_p65_init
xs_types:   .byte "APP DRV LIB EXT SVC "
xs_all:     .byte "ALL",0
.if P65_ROM_DIAG .and .not P65_EXTERNAL_SHELL
xm_text:
xm_exram:   .byte "EXRAM: ",0
xm_none:    .byte "0",0
xm_128:     .byte "128",0
xm_512:     .byte "512",0
xm_bank:    .byte " KiB",13,10,"BANK: ",0
xm_free:    .byte " FREE: ",0
xm_used:    .byte " USED: ",0
.endif
.endif
str_banner:
.if P65_EXTERNAL_SHELL
    .byte "AppartusOS v2.1",13,10
    .if .defined(P65_BUILD_ID)
        .include "p65_build_id.inc"
    .else
        .asciiz "ROM GIT UNKNOWN"
    .endif
xs_crc_label: .asciiz "CRC32 "
.else
    .byte "AppartusOS v2.1",0
.endif
str_sub:
    .byte "HELP for help.",0
str_rd_fmt:
    .byte "RAMDisk init...",0
str_help:
.if P65_EXTERNAL_SHELL
.if P65_NATIVE_FLASH
    .byte "ROM MONITOR: HELP VER DIR FREE FORMAT LOAD",13,10
    .byte "DIR/FORMAT EEn: EEWR addr size name",13,10
.else
    .byte "ROM MONITOR: HELP VER DIR SDDIR FREE FORMAT LOAD",13,10
.endif
    .byte "GO BASIC RESET XLOAD XLIST XRUN XDEL XINFO",13,10
.if P65_ROM_DIAG
    .byte "IRQ XBANK XTEST",13,10,0
.else
    .byte "IRQ XBANK",13,10,0
.endif
.else
.if P65_NATIVE_FLASH
    .byte "HELP VER DIR "
.else
    .byte "HELP VER DIR SDDIR "
.endif
.if P65_ROM_DIAG .and .not P65_EXTERNAL_BASIC
    .byte "SDRUN SDLOAD SDSAVE "
.endif
    .byte "FREE "
.if P65_EXTERNAL_BASIC
    .byte "COPY <src> <dst> DIR <path>",13,10
.endif
.if P65_SHELL_PACK
    .byte "PACK "
.endif
.if P65_ROM_DIAG
    .byte "DUMP "
.endif
    .byte "FORMAT LOAD",13,10
.if P65_NATIVE_FLASH
    .byte "DIR/FORMAT EEn: EEWR addr size name",13,10
.endif
.if P65_ENABLE_EXRAM
    .byte "SAVE <n> <a> <sz> [DATA] DEL RUN GO <addr> BASIC RESET",13,10
.else
    .byte "SAVE <n> <a> <sz> [DATA] DEL RUN GO <1800-5DFF> BASIC RESET",13,10
.endif
.if P65_ENABLE_EXRAM
    .byte "XLOAD file|SERIAL XLIST XRUN [id|name] XDEL id|name|ALL XINFO [id|name]",13,10
.if P65_EXTERNAL_BASIC
    .byte "IRQ [ON]",13,10
.endif
.if P65_EXTERNAL_BASIC
    .byte "FDCINFO FORMAT FD0: 360K|720K|1200K|1440K",13,10
.endif
.if P65_ROM_DIAG
    .byte "XBANK 0-31 XTEST XMAP",13,10
.else
    .byte "XBANK 0-31",13,10
.endif
.endif
    .byte 0
.endif
.if P65_EXTERNAL_BASIC
basic_module_name: .asciiz "BASIC"
.endif
str_fmt_confirm:
    .byte "Format? (Y/N): ",0
str_load_wait:
    .byte "Send iHEX for internal RAM $0000-$7FFF (ESC=abort)...",0
str_load_warn:
    .byte "?iHEX record or address.",0
str_start:
    .byte "Starting RAM.",0

.if P65_EXTERNAL_BASIC .and .not P65_EXTERNAL_SHELL
.include "appartus_copy.inc"
.endif

.if P65_EXTERNAL_SHELL
.segment "CODE"
; The existing registry survives an OS soft reset. Reuse an already loaded
; SHELL instead of allocating a second copy, else load preferred SD path.
shell_boot:
    LDA _ex_count
    BEQ @done
    LDA #<shell_skip
    LDX #>shell_skip
    JSR _acia_print_nl
    ; Bounded by CPU cycles rather than the IRQ tick: works even if a
    ; peripheral has been quarantined. Hold ESC while resetting.
    LDX #0
    LDY #0
@poll:
    JSR _acia_poll
    BCS @next
    CMP #$1B
    BEQ @done
@next:
    INX
    BNE @poll
    INY
    BNE @poll
    LDX #5
@name:
    LDA shell_name,X
    STA cmd_buf,X
    DEX
    BPL @name
    STZ parse_idx
    JSR xs_arg
    BCC @run
    CMP #XS_MISSING
    BNE @done
    JSR _sd_present
    BCS @done
.if !P65_NATIVE_FLASH
    LDA #<shell_path
    LDX #>shell_path
    LDY #shell_path_end-shell_path
    JSR shell_load
    BCC @loaded
.endif
    LDA #<shell_root
    LDX #>shell_root
    LDY #shell_root_end-shell_root
    JSR shell_load
    BCS @done
@loaded:
    TAX
    DEX
@run:
    INC shell_boot_run
    JSR _mod_run
    STZ shell_boot_run
@done:
    RTS
shell_load:
    STA os_ptr
    STX os_ptr+1
    TYA
    TAX
    INC shell_boot_load
    JSR _p65_sd
    STZ shell_boot_load
    RTS

; Fixed-RAM 64-byte buffer address A/Y. No bank change.
_shell_getline:
    PHA
    LDA mod_current
    BEQ @bad
    CMP shell_owner
    BNE @bad
    PLA
    STA os_ptr
    STY os_ptr+1
    LDA #63
    JMP _con_getline
@bad:
    PLA
    SEC
    RTS

; Copy caller's command into ROM monitor buffer before running any code that
; can switch the bank. 64th byte must be NUL. The dispatcher is not reentrant.
_shell_execute:
    LDX shell_executing
    BNE @bad
    STA os_ptr
    LDA mod_current
    BEQ @bad
    CMP shell_owner
    BNE @bad
    STY os_ptr+1
    LDY #0
@copy:
    LDA (os_ptr),Y
    STA cmd_buf,Y
    BEQ @ready
    INY
    CPY #64
    BCC @copy
@bad:
    SEC
    RTS
@ready:
    INC shell_executing
    LDA _ex_bank
    PHA
    JSR shell_dispatch
    PLA
    TAX
    STA $C080,X
    STA _ex_bank
    STZ shell_executing
    CLC
    RTS
.segment "RODATA"
shell_skip: .asciiz "ESC=ROM monitor"
shell_name: .asciiz "SHELL"
.if !P65_NATIVE_FLASH
shell_path: .byte "/SYSTEM/SHELL.P65"
shell_path_end:
.endif
shell_root: .byte "/SHELL.P65"
shell_root_end:
shell_monitor_only: .asciiz "?EXIT TO ROM MONITOR"
shell_module_only: .asciiz "?REQUIRES SHELL.P65"
.endif
