; ROM monitor storage commands (DIR/FORMAT EEn:, EEWR) on the native VFS.
; This is the recovery path: it must work with an empty or damaged EE0.
.setcpu "65C02"
.smart on
.macpack longbranch
.include "kernel_api.inc"
.importzp os_ptr, parse_idx
.import _flash_vfs, _flash_dispatch, fs_rq
.import cmd_token, _tok_next, _hex_arg, _path_arg, shell_confirm
.import _shell_loop, _shell_done, _shell_cancelled, _shell_bad_args
.import _acia_putc, _acia_puts, _acia_put_newline, _con_space, _print_byte

.export ee_arg, ee_dir, ee_format, ee_error, ee_qualify, _cmd_eewr

OP_FORMAT = 13                  ; appartus_flash_core.inc

.segment "BSS"
ee_req: .res VFS_REQ_SIZE
ee_src: .res 2
ee_len: .res 2
ee_entry: .res VFS_DIRENT_SIZE

.segment "CODE"

; C=0: the next token is EEn: (n = 0..4). C=1: the line is unchanged.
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
    rts
@no:
    stx parse_idx
    sec
    rts

; os_ptr/X = "/name" or "/EEn:..." from _path_arg. A name without a device
; becomes "EE0:/name" in place (the command word precedes it in the buffer).
ee_qualify:
    ldy #0
@colon:
    lda (os_ptr),y
    beq @prefix
    iny
    cmp #':'
    bne @colon
    inc os_ptr                  ; drop the slash added by _path_arg
    bne :+
    inc os_ptr+1
:
    rts
@prefix:
    sec
    lda os_ptr
    sbc #4
    sta os_ptr
    bcs :+
    dec os_ptr+1
:
    ldy #3
@copy:
    lda ee0,y
    sta (os_ptr),y
    dey
    bpl @copy
    rts
ee0: .byte "EE0:"

; os_ptr = path
request:
    ldx #VFS_REQ_SIZE-1
@clear:
    stz ee_req,x
    dex
    bpl @clear
    lda os_ptr
    sta ee_req+VFS_REQ_PATH
    lda os_ptr+1
    sta ee_req+VFS_REQ_PATH+1
    rts

call:                           ; X = operation
    lda #<ee_req
    ldy #>ee_req
    jmp _flash_vfs

ee_dir:
    lda #'/'                    ; cmd_token "EEn:" -> "EEn:/"
    sta cmd_token+4
    stz cmd_token+5
    lda #<cmd_token
    sta os_ptr
    lda #>cmd_token
    sta os_ptr+1
    jsr request
    ldx #VFS_OP_OPENDIR
    jsr call
    bcs ee_error
@next:
    lda #<ee_entry
    sta ee_req+VFS_REQ_BUFFER
    lda #>ee_entry
    sta ee_req+VFS_REQ_BUFFER+1
    lda #VFS_DIRENT_SIZE
    sta ee_req+VFS_REQ_COUNT
    ldx #VFS_OP_READDIR
    jsr call
    bcs abort
    lda ee_req+VFS_REQ_DONE
    beq close
    lda #'F'
    jsr _acia_putc
    jsr _con_space
    ldx #0
@name:
    lda ee_entry+VFS_DIRENT_NAME,x
    jsr _acia_putc
    inx
    cpx ee_entry+VFS_DIRENT_LEN
    bcc @name
    jsr _acia_put_newline
    bra @next

close:
    ldx #VFS_OP_CLOSE
    jsr call
    bcs abort
    jmp _shell_loop

abort:
    pha
    ldx #VFS_OP_ABORT
    jsr call
    pla
; A = VFS_ERR_*
ee_error:
    pha
    lda #<error_text
    ldx #>error_text
    jsr _acia_puts
    pla
    jsr _print_byte
    jsr _acia_put_newline
    jmp _shell_loop
error_text: .asciiz "?EE ERROR "

; cmd_token still holds "EEn:" from ee_arg.
ee_format:
    lda #<format_prompt
    ldx #>format_prompt
    jsr shell_confirm
    jne _shell_cancelled
    ldx #VFS_REQ_SIZE-1
@clear:
    stz fs_rq,x
    dex
    bpl @clear
    lda cmd_token+2
    and #7
    sta fs_rq+VFS_REQ_UNIT
    ldx #OP_FORMAT
    jsr _flash_dispatch
    bcs ee_error
    jmp _shell_done
format_prompt: .asciiz "Format EE? (Y/N): "

; Recovery without P65 applications: LOAD the file as Intel HEX to
; $1800..$5DFF, then EEWR start size NAME (hex). Writes the exact length.
_cmd_eewr:
    jsr _hex_arg
    jcs bad
    cpx #$18
    jcc bad
    sta ee_src
    stx ee_src+1
    jsr _hex_arg
    jcs bad
    sta ee_len
    stx ee_len+1
    ora ee_len+1
    jeq bad
    clc
    lda ee_src
    adc ee_len
    tay
    lda ee_src+1
    adc ee_len+1
    jcs bad
    cpy #1
    sbc #0                      ; high byte of the last address
    cmp #$5E
    jcs bad
    jsr _path_arg
    jcs bad
    jsr ee_qualify
    jsr request
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE)
    sta ee_req+VFS_REQ_FLAGS
    ldx #VFS_OP_OPEN
    jsr call
    bcc @write
    cmp #VFS_ERR_EXISTS
    jne ee_error
    lda #<replace_prompt
    ldx #>replace_prompt
    jsr shell_confirm
    jne _shell_cancelled
    lda #(VFS_OPEN_WRITE|VFS_OPEN_CREATE|VFS_OPEN_TRUNCATE)
    sta ee_req+VFS_REQ_FLAGS
    ldx #VFS_OP_OPEN
    jsr call
    jcs ee_error
@write:
    ldx #1
@buffer:
    lda ee_src,x
    sta ee_req+VFS_REQ_BUFFER,x
    lda ee_len,x
    sta ee_req+VFS_REQ_COUNT,x
    dex
    bpl @buffer
    ldx #VFS_OP_WRITE
    jsr call
    jcs abort
    ldx #VFS_OP_CLOSE           ; publishes the file
    jsr call
    jcs abort
    jmp _shell_done
bad:
    jmp _shell_bad_args
replace_prompt: .asciiz "Replace? (Y/N): "
