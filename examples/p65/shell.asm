; SHELL.P65 - first-stage external AppartusOS shell.
; Native VFS clients are linked here, not in external-shell ROM.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

_acia_putc = ROM_PUTC
_acia_puts = ROM_PUTS
_acia_print_nl = ROM_PRINTNL
_acia_put_newline = ROM_PUTNL
_print_byte = ROM_PRTBYTE
SHELL_FILE_REPLACE = 1
_vfs = OS_VFS
_iface_call = OS_IFACE_CALL

.segment "BSS"
cmd_buf: .res 64
cmd_token: .res 9
parse_idx: .res 1
run_path: .res 2
run_id: .res 1
.assert cmd_buf = SHELL_WORKSPACE, lderror, "Shell workspace moved"

.segment "CODE"
    JMP entry
    ; APP extension table at $8043: one public service, no requirements.
    .byte 1, 1, 0
    .byte IFACE_TERMINAL, TERM_VERSION, 0
    .addr terminal_call
entry:
    ; Do not use the fixed workspace or new calls on a legacy ROM.
    LDX #4
@check:
    LDA OS_SHELL_SIG,X
    CMP signature,X
    BNE @unsupported
    DEX
    BPL @check
    LDX #MOD_CTL_SHELL_ENTER
    JSR OS_MOD_CONTROL
    BCS @busy
    LDA #<banner
    LDX #>banner
    JSR ROM_PRINTNL
    JSR cwd_init
    JSR auto_boot
    JMP _shell_loop
@busy:
    LDA #<busy
    LDX #>busy
    BRA @report
@unsupported:
    LDA #<unsupported
    LDX #>unsupported
@report:
    JSR ROM_PRINTNL
    SEC
    RTS

_shell_loop:
    STZ path_slot
    STZ dir_default
    JSR auto_next
    BCC shell_dispatch
    LDA #<prompt
    LDX #>prompt
    JSR ROM_PUTS
    LDA #<cmd_buf
    LDY #>cmd_buf
    JSR OS_SHELL_GETLINE
    BCS shell_long
shell_dispatch:
    STZ parse_idx
    JSR _tok_next
    BEQ _shell_loop
    JSR auto_allowed
    bcs _shell_bad_args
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
    JMP (commands+1,X)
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
    BRA shell_rom
shell_long:
    LDA #<too_long
    LDX #>too_long
    BRA shell_print

shell_rom:
    LDA #<cmd_buf
    LDY #>cmd_buf
    JSR OS_SHELL_EXEC
    BCC _shell_loop
_shell_bad_args:
    STZ auto_active
    LDA #<args
    LDX #>args
shell_print:
    JSR ROM_PRINTNL
    JMP _shell_loop

shell_dir:
    ; DIR without a path retains the legacy RAMDisk listing.
    LDX parse_idx
@space:
    LDA cmd_buf,X
    BEQ @default
    CMP #' '
    BNE @vfs
    INX
    BRA @space
@default:
    LDA cwd_active
    jeq shell_rom
    INC dir_default
@vfs:
    JMP shell_vfs_dir

; A bare path is the native RAMDisk name, just like VFS OPEN.
shell_del:
    LDX #VFS_REQ_SIZE-1
@clear:
    STZ copy_req,X
    DEX
    BPL @clear
    STZ copy_src
    STZ copy_dst
    JSR path_arg
    jcs _shell_bad_args
    STA copy_req+VFS_REQ_PATH
    STY copy_req+VFS_REQ_PATH+1
    JSR _tok_next
    jne _shell_bad_args
    LDX #VFS_OP_DELETE
    JSR copy_call
    jcs copy_fail
    LDA #<deleted
    LDX #>deleted
    JMP shell_print

shell_stat:
    LDX #VFS_REQ_SIZE-1
:
    STZ copy_req,X
    DEX
    BPL :-
    STZ copy_src
    STZ copy_dst
    JSR path_arg
    jcs _shell_bad_args
    STA copy_req+VFS_REQ_PATH
    STY copy_req+VFS_REQ_PATH+1
    JSR _tok_next
    jne _shell_bad_args
    LDA #<copy_buf
    STA copy_req+VFS_REQ_BUFFER
    LDA #>copy_buf
    STA copy_req+VFS_REQ_BUFFER+1
    LDA #VFS_DIRENT_SIZE
    STA copy_req+VFS_REQ_COUNT
    LDX #VFS_OP_STAT
    JSR copy_call
    jcs copy_fail
    LDA copy_req+VFS_REQ_DONE
    CMP #VFS_DIRENT_SIZE
    BNE @bad
    LDA copy_buf
    AND #VFS_ATTR_DIR
    BEQ @file
    LDA #'D'
    BRA @type
@file:
    LDA #'F'
@type:
    JSR _con_putc_space
    LDA copy_buf
    AND #VFS_ATTR_READONLY
    BEQ @rw
    LDA #'R'
    BRA @attr
@rw:
    LDA #'-'
@attr:
    JSR _con_putc_space
    LDX #0
    LDA copy_buf+VFS_DIRENT_LEN
    BNE @name
    LDA #'/'
    JSR ROM_PUTC
    BRA @size_start
@name:
    LDA copy_buf+VFS_DIRENT_NAME,X
    CMP #32
    BCC @unknown
    CMP #127
    BCC @print
@unknown:
    LDA #'?'
@print:
    JSR ROM_PUTC
    INX
    CPX copy_buf+VFS_DIRENT_LEN
    BNE @name
@size_start:
    JSR _con_space
    LDA #'$'
    JSR ROM_PUTC
    LDX #5
@size:
    LDA copy_buf,X
    PHX
    JSR ROM_PRTBYTE
    PLX
    DEX
    CPX #1
    BNE @size
    JSR ROM_PUTNL
    JMP _shell_loop
@bad:
    LDA #VFS_ERR_IO
    JMP copy_fail

shell_rename:
    LDX #VFS_REQ_SIZE-1
:
    STZ copy_req,X
    DEX
    BPL :-
    STZ copy_src
    STZ copy_dst
    JSR path_arg
    jcs _shell_bad_args
    STA copy_req+VFS_REQ_PATH
    STY copy_req+VFS_REQ_PATH+1
    JSR path_arg
    jcs _shell_bad_args
    STA copy_req+VFS_REQ_BUFFER
    STY copy_req+VFS_REQ_BUFFER+1
    STA OS_ZP_OSPTR
    STY OS_ZP_OSPTR+1
    LDY #0
@count:
    LDA (OS_ZP_OSPTR),Y
    INY
    CMP #0
    BNE @count
    STY copy_req+VFS_REQ_COUNT
    JSR _tok_next
    jne _shell_bad_args
    LDX #VFS_OP_RENAME
    JSR copy_call
    jcs copy_fail
    LDA #<renamed
    LDX #>renamed
    JMP shell_print

; No implicit overwrite. Accept exactly one optional /Y, no extra tokens.
shell_write_mode:
    JSR _tok_next
    BEQ @create
    CMP #'/'
    BNE @bad
    LDA cmd_token+1
    CMP #'Y'
    BNE @bad
    LDA cmd_token+2
    BNE @bad
    JSR _tok_next
    BNE @bad
    LDA #VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE
    BRA @set
@create:
    LDA #VFS_OPEN_WRITE|VFS_OPEN_CREATE
@set:
    STA copy_flags
    CLC
    RTS
@bad:
    SEC
    RTS

shell_format:
    JSR _tok_next
    jeq shell_rom
    JMP _cmd_format_fd

; Qualified paths are loaded and run by returned ID, never by mod_last:
; a failed load cannot accidentally execute a previous application.
shell_xrun:
    LDX parse_idx
@scan:
    LDA cmd_buf,X
    BEQ @resident
    CMP #':'
    BEQ @path
    CMP #'/'
    BEQ @path
    CMP #'.'
    BEQ @path
    INX
    BRA @scan
@resident:
    JMP shell_rom
@path:
    JSR path_arg
    jcs _shell_bad_args
    STA run_path
    STY run_path+1
    JSR _tok_next
    jne _shell_bad_args
    LDA run_path
    LDY run_path+1
    LDX #MOD_CTL_LOAD_PATH
    JSR OS_MOD_CONTROL
    BCS @load_error
    STA run_id
    LDX #MOD_CTL_RUN_ID
    JSR OS_MOD_CONTROL
    BCC @ok
    LDX run_id
    JSR OS_MOD_UNLOAD
@error:
    STZ auto_active
    LDA #<run_error
    LDX #>run_error
    JMP shell_print
@load_error:
    STZ auto_active
    CPY #0
    BEQ @error
    PHX
    PHY
    LDA #<str_xload_vfs
    LDX #>str_xload_vfs
    JSR ROM_PUTS
    PLA
    JSR ROM_PRTBYTE
    PLA
    JSR copy_open_fd
    JSR ROM_PUTNL
    JMP _shell_loop
@ok:
    LDA #<run_ok
    LDX #>run_ok
    JMP shell_print

shell_help:
    LDA #<help
    LDX #>help
    JSR ROM_PUTS
    JMP _shell_loop

shell_exit:
    JSR _tok_next
    jne _shell_bad_args
    LDX #MOD_CTL_SHELL_LEAVE
    JSR OS_MOD_CONTROL
    LDA #<monitor
    LDX #>monitor
    JSR ROM_PRINTNL
    CLC
    RTS

_con_putc_space:
    JSR ROM_PUTC
_con_space:
    LDA #' '
    JMP ROM_PUTC

; Shared COPY/DIR client uses the same bounded token parser semantics.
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
    CPY #8
    BEQ @char
    STA cmd_token,Y
    INY
    BRA @char
@end:
    LDA #0
    STA cmd_token,Y
    STX parse_idx
    LDA cmd_token
    RTS

.macro cmd name, handler
    .byte name,0
    .word handler
.endmacro
commands:
    cmd "HELP", shell_help
    cmd "?", shell_help
    cmd "COPY", _cmd_copy
    cmd "DIR", shell_dir
    cmd "CD", shell_cd
    cmd "PWD", shell_pwd
    cmd "MKDIR", shell_mkdir
    cmd "RMDIR", shell_rmdir
    cmd "AUTORUN", shell_autorun
    cmd "XLOAD", shell_xload
    cmd "DEL", shell_del
    cmd "SAVE", shell_save
    cmd "RUN", shell_run
    cmd "STAT", shell_stat
    cmd "RENAME", shell_rename
    cmd "REN", shell_rename
    cmd "DUMP", _cmd_dump
    cmd "XMAP", _cmd_xmap
    cmd "EXIT", shell_exit
    cmd "FORMAT", shell_format
    cmd "FDCINFO", _cmd_fdcinfo
    cmd "XRUN", shell_xrun
    cmd "XSAVE", shell_xsave
    cmd "XVER", shell_xver
    cmd "RECV", shell_recv
    cmd "SEND", shell_send
commands_end:

.segment "RODATA"
signature: .byte "SHLL",1
banner: .asciiz "AppartusOS SHELL.P65"
unsupported: .asciiz "?EXTERNAL SHELL ABI REQUIRED"
busy: .asciiz "?SHELL IN USE"
monitor: .asciiz "ROM monitor."
prompt: .asciiz "> "
too_long: .asciiz "?Line too long."
args: .asciiz "?Args."
deleted: .asciiz "Deleted."
renamed: .asciiz "Renamed."
run_ok: .asciiz "EXRAM OK"
run_error: .asciiz "?EXRAM/P65 ERROR"
str_xload_vfs: .asciiz "?VFS "
str_xload_fd: .asciiz " OPEN FD "
help:
    .byte "HELP VER DIR [path] SDDIR FREE COPY <src> <dst> [/Y]",13,10
    .byte "DUMP FORMAT LOAD SAVE DEL <path> STAT <path> RUN GO BASIC RESET EXIT",13,10
    .byte "RENAME <old> <new> (REN) CD PWD MKDIR RMDIR AUTORUN",13,10
    .byte "XLOAD file|SERIAL XLIST XRUN [id|name|path] XDEL id|name|ALL",13,10
    .byte "XSAVE <id|name> <path> [/Y]",13,10
    .byte "RECV <path> <8hex size> [/Y] | SEND <path>",13,10
    .byte "XINFO [id|name] XVER id|name XTEST XMAP IRQ [ON]",13,10
    .byte "FDCINFO FORMAT FD0: 360K|720K|1200K|1440K",13,10
    .byte "EXIT to ROM monitor for XBANK and destructive XTEST.",13,10,0

.include "os/appartus_copy.inc"
.include "shell_dirs.inc65"
.include "shell_autorun.inc65"
.include "shell_xsave.inc65"
.include "shell_diag.inc65"
.include "shell_legacy.inc65"
.include "shell_serial_file.inc65"
.segment "CODE"
.include "os/appartus_shell_fdc.inc"

.include "shell_terminal.inc65"
