; FORMAT with no arguments keeps the RAMDisk behavior.
; Floppy-specific policy and all destructive operations live in FDC.P65.
_cmd_format_fd:
    LDY #4
@unit:
    LDA cmd_token,Y
    CMP fmt_fd0,Y
    jne _shell_bad_args
    DEY
    BPL @unit
    JSR _tok_next
    jeq _shell_bad_args
    LDX #0
@profile:
    LDY #0
@compare:
    LDA fmt_profiles,X
    CMP cmd_token,Y
    BNE @next
    CMP #0
    BEQ @matched
    INX
    INY
    BRA @compare
@next:
    LDA fmt_profiles,X
    BEQ :+
    INX
    BRA @next
:
    INX
    INX
    CPX #(fmt_profiles_end-fmt_profiles)
    BCC @profile
    JMP _shell_bad_args
@matched:
    LDA fmt_profiles+1,X
    PHA
    JSR _tok_next
    BEQ :+
    PLA
    JMP _shell_bad_args
:
    PLA
    LDX #1                  ; FDC_CTL_FORMAT
    BRA shell_fdc_control

_cmd_fdcinfo:
    JSR _tok_next
    jne _shell_bad_args
    LDX #0                  ; FDC_CTL_DIAG
shell_fdc_control:
    JSR _iface_call
    .byte $11,1
    jcc _shell_loop
    PHA
    LDA #<fmt_error
    LDX #>fmt_error
    JSR _acia_puts
    PLA
    JSR _print_byte
    JSR _acia_put_newline
    JMP _shell_loop
fmt_error: .asciiz "?FDC ERROR "
fmt_fd0: .asciiz "FD0:"
fmt_profiles:
    .asciiz "1440K"
    .byte 0
    .asciiz "360K"
    .byte 1
    .asciiz "720K"
    .byte 2
    .asciiz "1200K"
    .byte 3
fmt_profiles_end:
