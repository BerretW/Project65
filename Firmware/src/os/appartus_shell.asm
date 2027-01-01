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
; As in ../kernel_api.inc, which clashes with io.inc65.
MOD_SLOTS     = 8
MOD_OWNER     = $08
P65_ERR_IMAGE = 1
MOD_ERR_SHUTDOWN = $F6

.importzp   os_arg0, os_arg1, os_ptr
.importzp   rd_ptr, rd_idx, rd_tmp
.importzp   parse_idx, rd_src, rd_dst, rd_size_lo, rd_size_hi
.importzp   MSG_ARGS, MSG_NOTFOUND, MSG_DONE, MSG_CANCEL
.importzp   MSG_LONG, MSG_HEXOK, MSG_BUSY
.importzp   MSG_XOK, MSG_XERR, MSG_XNONE, MSG_UNKNOWN, MSG_PROMPT

.export _os_main
.export _IRQ_Event, _NMI_Event

; ---------------------------------------------------------------------------
; BSS – OS buffers (in RAM, zeroed at startup by crt0)
; ---------------------------------------------------------------------------

.segment "BSS"

CMD_MAX = 63
cmd_buf:    .res CMD_MAX+1  ; raw input line
cmd_token:  .res 9          ; current parsed token (8 chars + NUL)
shell_executing: .res 1
.export _shell_execute, _shell_getline

RDF_RUN = $02

.segment "CODE"

; The IRQ code is sampled before any device is acknowledged. Expansion
; handlers live in fixed ROM/RAM; never change the EXRAM window in an ISR.
.import mod_current
.export _irq_bind, _irq_unbind, _irq_take, _irq_forget
.export _irq_bind_ack, _irq_fault_read, irq_fault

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
_NMI_Event:
    RTS

; ---------------------------------------------------------------------------
; _os_main - OS entry point (never returns)
; ---------------------------------------------------------------------------

_os_main:
    JSR _flash_vfs_reset
    ; OS_SHELL and RESET abandon their caller. Do not accumulate a hardware
    ; stack frame on every reset from the long-lived external shell.
    LDX #$FF
    TXS
    STZ shell_executing
    ; Check RAMDisk – format if no valid signature found
    JSR _p65_reset          ; probes EXRAM
    JSR _rd_mount
    BCC @rd_ok
    LDA #<str_rd_fmt
    LDX #>str_rd_fmt
    JSR _acia_print_nl
@rd_ok:
    LDA #<str_banner
    LDX #>str_banner
    JSR _acia_print_nl
    JSR shell_boot

; ---------------------------------------------------------------------------
; Main shell loop. Every handler is entered with JMP and ends in _shell_loop,
; or in _shell_reply with X = MSG_* offset of the text to print.
; ---------------------------------------------------------------------------

_shell_loop:
    LDA shell_executing
    BEQ :+
    RTS                         ; return to the fixed-ROM bridge, not another prompt
:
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
    LDA cmd_token
    CMP #'X'
    BEQ _shell_x_error
    LDX #MSG_UNKNOWN
    JSR _msg_puts
    LDA #<cmd_token
    LDX #>cmd_token
    JSR _acia_print_nl
    BRA _shell_loop

_shell_x_result:
    LDX #MSG_XOK
    BCC _shell_reply
_shell_x_error:
    LDX #MSG_XERR
    BRA _shell_reply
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
    shell_entry "EEWR", _cmd_eewr
    shell_entry "FORMAT", _cmd_format
    shell_entry "LOAD", _cmd_load
    shell_entry "RESET", _RST
    shell_entry "XLOAD", _cmd_xload
    shell_entry "XRUN", _cmd_xrun
    shell_entry "XLIST", _cmd_xlist
commands_end:
.assert commands_end-commands < 256, error, "Shell command table exceeds X index"

; ---------------------------------------------------------------------------
; EXRAM and P65 commands
; ---------------------------------------------------------------------------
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
    JSR ee_qualify          ; plain names are on EE0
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
    PLA
@vfs_nl_done:
    JSR _acia_put_newline
    JMP _shell_loop
@vfs_result:
    PLA
    SEC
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
    PHA                     ; P65_ERR_* 2-7 (docs/p65/P65_APPLICATION_ABI.md)
    LDA #<str_p65_error
    LDX #>str_p65_error
    JSR _acia_puts
    PLA
    JSR _print_byte
    JMP @vfs_nl_done
@serial:
    .byte "/SERIAL",0       ; _path_arg has added the slash

; XRUN [slot 1-8]; without an argument the most recently loaded module.
; Names are resolved by SHELL.P65.
_cmd_xrun:
    JSR _ex_probe
    JSR _tok_next
    BEQ @last
    LDA cmd_token+1
    BNE @args
    LDA cmd_token
    SEC
    SBC #'1'
    CMP #MOD_SLOTS
    BCS @args
    TAX
    LDA mod_state,X
    BNE @run
@error:
    JMP _shell_x_error
@args:
    JMP _shell_bad_args
@last:
    LDX mod_last
    BEQ @error
    DEX
@run:
    JSR _mod_run
    JMP _shell_x_result

; XLIST; the XINFO detail lives in SHELL.P65 (MOD_CTL_HEADER).
_cmd_xlist:
    JSR _ex_probe
    JSR xs_any
    BNE @list
    LDX #MSG_XNONE+1        ; without the leading space
    JMP _shell_reply
@list:
    JSR xs_list
    JMP _shell_loop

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

; C=0: X = slot of the resident module named SHELL.
find_shell:
    LDX #0
@slot:
    LDA mod_state,X
    BEQ @next
    JSR _mod_header
    BCS @next
    LDY #0
@char:
    LDA block+24,Y
    JSR _con_upper
    CMP shell_name,Y
    BNE @next
    INY
    CMP #0
    BNE @char
    CLC
    RTS
@next:
    INX
    CPX #MOD_SLOTS
    BNE @slot
    SEC
    RTS

_shell_cancelled:
    LDX #MSG_CANCEL
    JMP _shell_reply

.import ee_arg, ee_dir, ee_format, ee_qualify, _cmd_eewr, _flash_probe
.export cmd_token, _tok_next, _hex_arg, _path_arg, shell_confirm
.export _shell_loop, _shell_done, _shell_cancelled, _shell_bad_args

; ---------------------------------------------------------------------------
; General commands
; ---------------------------------------------------------------------------
_cmd_help:
    LDA #<str_help
    LDX #>str_help
    JMP shell_print

_cmd_ver:
    LDA #<str_banner
    LDX #>str_banner
shell_print:
    JSR _acia_print_nl
    JMP _shell_loop

_cmd_dir:
    jsr ee_arg
    jcc ee_dir
    JSR _tok_next
    jne _shell_bad_args
    JSR _rd_list
    JMP _shell_loop

_cmd_format:
    jsr ee_arg
    jcc ee_format
    JSR _tok_next
    jne _shell_bad_args
    LDA #<str_fmt_confirm
    LDX #>str_fmt_confirm
    JSR shell_confirm
    jne _shell_cancelled
    JSR _fio_init           ; close files that are about to disappear
    JSR _rd_init
    JMP _shell_done

; A/X = prompt; Z=1 when the answer is Y.
shell_confirm:
    JSR _acia_puts
    JSR _acia_getc
    JSR _acia_put_newline
    JSR _con_upper
    CMP #'Y'
    RTS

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

.import __BSS_RUN__, __BSS_SIZE__
.assert __BSS_RUN__ + __BSS_SIZE__ <= $1800, lderror, "OS overlaps GO program area"
.assert __BSS_RUN__ + __BSS_SIZE__ <= $1000, lderror, "OS overlaps shell workspace"
_shell_done:
    LDX #MSG_DONE
    JMP _shell_reply

; ---------------------------------------------------------------------------
; Argument parsing
; ---------------------------------------------------------------------------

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

.segment "RODATA"

str_p65_error:    .byte "?P65 ",0
str_xload_vfs: .asciiz "?VFS "
xs_types:   .byte "APP DRV LIB EXT SVC "
str_banner:
    .byte "AppartusOS v2.1",13,10
    .if .defined(P65_BUILD_ID)
        .include "p65_build_id.inc"
    .else
        .asciiz "ROM GIT UNKNOWN"
    .endif
str_rd_fmt:
    .byte "RAMDisk init...",0
str_help:
    .byte "MONITOR: HELP VER RESET LOAD",13,10
    .byte "DIR/FORMAT [EEn:] EEWR addr size name",13,10
    .byte "XLOAD file|SERIAL XLIST XRUN [n]",0
str_fmt_confirm:
    .byte "Format? (Y/N): ",0
str_load_wait:
    .byte "Send iHEX (ESC=abort)...",0
str_load_warn:
    .byte "?iHEX",0

.segment "CODE"
; The existing registry survives an OS soft reset. Reuse an already loaded
; SHELL instead of allocating a second copy, else load EE0:/SHELL.P65.
; Hardware faults are reported on the serial terminal; the monitor stays.
shell_boot:
    LDA _ex_count
    BNE :+
    LDA #<str_ex_fault
    LDX #>str_ex_fault
    JMP _acia_print_nl
:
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
    JSR find_shell
    BCC @run
    JSR _flash_probe
    BCS @ee_fault
    LDX #shell_path_end-shell_path-1
@path:
    LDA shell_path,X
    STA cmd_buf,X
    DEX
    BPL @path
    JSR shell_load
    BCC @loaded
    LDA #<str_no_shell
    LDX #>str_no_shell
    JSR _acia_puts
    LDA xload_vfs_error     ; VFS_ERR_* ($05 missing, $03/$0C media), 0 = image
    JSR _print_byte
    JMP _acia_put_newline
@ee_fault:
    LDA #<str_ee_fault
    LDX #>str_ee_fault
    JMP _acia_print_nl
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
    LDA #<cmd_buf
    STA os_ptr
    LDA #>cmd_buf
    STA os_ptr+1
    INC shell_boot_load
    JSR _p65_vfs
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
shell_path: .byte "EE0:/SHELL.P65",0
shell_path_end:
str_ex_fault: .asciiz "?EXRAM FAULT"
str_ee_fault: .asciiz "?EE0 FAULT"
str_no_shell: .asciiz "?NO SHELL "
