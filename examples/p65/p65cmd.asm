; P65CMD: first native two-pane file manager.
; Public ABI only: VFS and SHELL terminal service. All working data is
; initialized on entry in app RAM; the P65 image is never modified.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

ROWS = 16
WIDTH = 39
FIRST_ROW = 3
STATUS_ROW = 21
STAGE_SIZE = $3000
CHUNK = 512
ptr = $80
dst = $82
nameptr = $84

.macro term op
    LDX #op
    JSR terminal
.endmacro

.segment "HEADER"
    .res 64
.segment "BSS"
active: .res 1
work_panel: .res 1
volumes: .res 2
selection: .res 2
offset_lo: .res 2
offset_hi: .res 2
counts: .res 2
more: .res 2
errors: .res 2
dirfd: .res 1
srcfd: .res 1
dstfd: .res 1
failure: .res 1
created: .res 1
cleanup_failed: .res 1
same_volume: .res 1
old_sel: .res 1
draw_index: .res 1
draw_row: .res 1
draw_col: .res 1
selected_attr: .res 1
skip_lo: .res 1
skip_hi: .res 1
total_lo: .res 1
total_hi: .res 1
remaining_lo: .res 1
remaining_hi: .res 1
chunk_lo: .res 1
chunk_hi: .res 1
stage_ptr: .res 2
input_len: .res 1
inputbuf: .res 17
line: .res 80
req: .res VFS_REQ_SIZE
paths_left: .res VFS_PATH_MAX+1
paths_right: .res VFS_PATH_MAX+1
source: .res VFS_PATH_MAX+1
target: .res VFS_PATH_MAX+1
selected_name: .res VFS_PATH_MAX+1
extra: .res VFS_DIRENT_SIZE
left_list: .res ROWS*VFS_DIRENT_SIZE
right_list: .res ROWS*VFS_DIRENT_SIZE
stage: .res STAGE_SIZE

.segment "CODE"
    JMP start
    .byte 1,0,1
    .byte IFACE_TERMINAL,TERM_VERSION

start:
    LDA OS_VFS_ABI_BYTE
    CMP #VFS_ABI_VERSION
    jne unsupported
    STZ active
    STZ work_panel
    STZ dirfd
    STZ srcfd
    STZ dstfd
    STZ cleanup_failed
    STZ counts
    STZ counts+1
    STZ errors
    STZ errors+1
    STZ more
    STZ more+1
    STZ volumes
    LDA #1
    STA volumes+1
    LDA #0
    JSR set_root
    LDA #1
    JSR set_root
    term TERM_INIT
    jcs unsupported
    CMP #80
    jne exit
    CPY #24
    jne exit
    JSR reload_both
    LDA cleanup_failed
    jne retained_exit
    JSR paint
    LDA #<ready_msg
    LDY #>ready_msg
    JSR status
key_loop:
    LDA cleanup_failed
    jne retained_exit
    term TERM_GETKEY
    BCS key_loop
    CMP #27
    jeq exit
    CMP #TERM_KEY_F1+9
    jeq exit
    CMP #9
    jeq switch_panel
    CMP #TERM_KEY_LEFT
    jeq switch_panel
    CMP #TERM_KEY_RIGHT
    jeq switch_panel
    CMP #TERM_KEY_UP
    jeq key_up
    CMP #TERM_KEY_DOWN
    jeq key_down
    CMP #TERM_KEY_PAGEUP
    jeq page_up
    CMP #TERM_KEY_PAGEDOWN
    jeq page_down
    CMP #TERM_KEY_HOME
    jeq key_home
    CMP #TERM_KEY_END
    jeq key_end
    CMP #8
    jeq parent
    CMP #13
    jeq enter_selected
    CMP #TERM_KEY_F1
    jeq help
    CMP #TERM_KEY_F1+1
    jeq volume_next
    CMP #TERM_KEY_F1+4
    jeq copy_selected
    CMP #TERM_KEY_F1+5
    jeq rename_selected
    CMP #TERM_KEY_F1+6
    jeq mkdir_selected
    CMP #TERM_KEY_F1+7
    jeq delete_selected
    CMP #TERM_KEY_DELETE
    jeq delete_selected
    CMP #TERM_KEY_F1+8
    jeq refresh
    JMP key_loop

unsupported:
    OS_PRINTLN unsupported_msg
    SEC
    RTS
exit:
    term TERM_RESET
    CLC
    RTS
retained_exit:
    term TERM_RESET
    OS_PRINTLN retained_msg
    LDA dirfd
    JSR ROM_PRTBYTE
    LDA srcfd
    JSR ROM_PRTBYTE
    LDA dstfd
    JSR ROM_PRTBYTE
    JSR ROM_PUTNL
    SEC
    RTS
help:
    LDA #<help_msg
    LDY #>help_msg
    JSR status
    JMP key_loop

terminal:
    JSR OS_IFACE_CALL
    .byte IFACE_TERMINAL,TERM_VERSION
    RTS
vfs:
    LDA #<req
    LDY #>req
    JMP OS_VFS
clear_req:
    LDX #VFS_REQ_SIZE-1
:
    STZ req,X
    DEX
    BPL :-
    RTS

; Path pointer for panel X (no gate between pointer use and load).
panel_path:
    LDA path_l,X
    STA ptr
    LDA path_h,X
    STA ptr+1
    RTS
reset_page:
    LDX work_panel
    STZ selection,X
    STZ offset_lo,X
    STZ offset_hi,X
    RTS
set_root:
    STA work_panel
    TAX
    JSR panel_path
    LDA volumes,X
    TAX
    LDA root_l,X
    STA nameptr
    LDA root_h,X
    STA nameptr+1
    LDY #0
:
    LDA (nameptr),Y
    STA (ptr),Y
    INY
    CMP #0
    BNE :-
    JMP reset_page
volume_next:
    LDX active
    INC volumes,X
    LDA volumes,X
    CMP #3
    BCC :+
    STZ volumes,X
:
    LDA active
    JSR set_root
    JMP refresh_active
refresh:
    JSR reload_both
    LDA cleanup_failed
    jne retained_exit
    JSR paint
    LDA #<ready_msg
    LDY #>ready_msg
    JSR status
    JMP key_loop
refresh_active:
    LDA active
    JSR read_page
    LDA active
    JSR paint_panel
    JMP key_loop

reload_both:
    LDA #0
    JSR read_page
    LDA #1
    JMP read_page

; A=row, X=panel => ptr to 102-byte cached dirent (only local scratch).
entry_ptr:
    PHA
    LDA list_l,X
    STA ptr
    LDA list_h,X
    STA ptr+1
    PLA
    TAY
    BEQ @done
@next:
    CLC
    LDA ptr
    ADC #VFS_DIRENT_SIZE
    STA ptr
    BCC :+
    INC ptr+1
:
    DEY
    BNE @next
@done:
    RTS

; Load a page: always close the directory before returning. Skip older records
; without storing them, then cache 16 and probe one more entry for pagination.
read_page:
    STA work_panel
    LDA cleanup_failed
    jne @return
    LDX work_panel
    STZ counts,X
    STZ more,X
    STZ errors,X
    JSR clear_req
    LDX work_panel
    LDA path_l,X
    STA req+VFS_REQ_PATH
    LDA path_h,X
    STA req+VFS_REQ_PATH+1
    LDA offset_lo,X
    STA skip_lo
    LDA offset_hi,X
    STA skip_hi
    LDX #VFS_OP_OPENDIR
    JSR vfs
    jcs @error
    LDA req+VFS_REQ_FD
    STA dirfd
@read:
    LDA skip_lo
    ORA skip_hi
    BNE @extra
    LDX work_panel
    LDA counts,X
    CMP #ROWS
    BCS @extra
    JSR entry_ptr
    LDA ptr
    LDY ptr+1
    BRA @buffer
@extra:
    LDA #<extra
    LDY #>extra
@buffer:
    STA req+VFS_REQ_BUFFER
    STY req+VFS_REQ_BUFFER+1
    LDA #VFS_DIRENT_SIZE
    STA req+VFS_REQ_COUNT
    STZ req+VFS_REQ_COUNT+1
    LDA dirfd
    STA req+VFS_REQ_FD
    LDX #VFS_OP_READDIR
    JSR vfs
    BCS @error
    LDA req+VFS_REQ_DONE+1
    BNE @bad
    LDA req+VFS_REQ_DONE
    BEQ @close
    CMP #VFS_DIRENT_SIZE
    BNE @bad
    LDA skip_lo
    ORA skip_hi
    BEQ @record
    LDA skip_lo
    BNE :+
    DEC skip_hi
:
    DEC skip_lo
    BRA @read
@record:
    LDX work_panel
    LDA counts,X
    CMP #ROWS
    BEQ @has_more
    INC counts,X
    BRA @read
@has_more:
    INC more,X
@close:
    LDA dirfd
    STA req+VFS_REQ_FD
    LDX #VFS_OP_CLOSE
    JSR vfs
    BCS @error
    STZ dirfd
    LDX work_panel
    LDA counts,X
    BNE @clamp
    LDA offset_lo,X
    ORA offset_hi,X
    BEQ @zero
    JSR reset_page
    LDA work_panel
    JMP read_page
@clamp:
    CMP selection,X
    BCC @last
    BEQ @last
    BRA @return
@last:
    DEC A
    STA selection,X
    BRA @return
@zero:
    STZ selection,X
@return:
    RTS
@bad:
    LDA #VFS_ERR_IO
@error:
    LDX work_panel
    STA errors,X
    STZ counts,X
    STZ selection,X
    STZ more,X
    LDA dirfd
    JSR abort_fd
    BCS :+
    STZ dirfd
    RTS
:
    INC cleanup_failed
    RTS

abort_fd:
    CMP #0
    BEQ @ok
    STA req+VFS_REQ_FD
    LDX #VFS_OP_ABORT
    JMP vfs
@ok:
    CLC
    RTS

; Navigation only repaints old and new selected rows. Page changes repaint
; the active pane. Tab repaints one row in both panels plus their headers.
switch_panel:
    LDA active
    EOR #1
    STA active
    LDA #0
    STA work_panel
    JSR paint_header
    LDX work_panel
    LDA selection,X
    JSR paint_entry
    LDA #1
    STA work_panel
    JSR paint_header
    LDX work_panel
    LDA selection,X
    JSR paint_entry
    JMP key_loop
key_up:
    LDX active
    LDA selection,X
    jeq page_up
    STA old_sel
    DEC selection,X
    JMP paint_move
key_down:
    LDX active
    LDA selection,X
    STA old_sel
    INC A
    CMP counts,X
    jcs page_down
    STA selection,X
    JMP paint_move
key_home:
    LDX active
    LDA selection,X
    STA old_sel
    STZ selection,X
    JMP paint_move
key_end:
    LDX active
    LDA counts,X
    jeq key_loop
    LDA selection,X
    STA old_sel
    LDA counts,X
    DEC A
    STA selection,X
    JMP paint_move
paint_move:
    LDA active
    STA work_panel
    LDA old_sel
    JSR paint_entry
    LDX work_panel
    LDA selection,X
    JSR paint_entry
    JMP key_loop
page_up:
    LDX active
    LDA offset_lo,X
    ORA offset_hi,X
    jeq key_loop
    SEC
    LDA offset_lo,X
    SBC #ROWS
    STA offset_lo,X
    LDA offset_hi,X
    SBC #0
    STA offset_hi,X
    LDA #ROWS-1
    STA selection,X
    JMP refresh_active
page_down:
    LDX active
    LDA more,X
    jeq key_loop
    CLC
    LDA offset_lo,X
    ADC #ROWS
    TAY
    LDA offset_hi,X
    ADC #0
    jcs key_loop
    STA offset_hi,X
    TYA
    STA offset_lo,X
    STZ selection,X
    JMP refresh_active

; Build path and copy exact basename of selected entry. Reject malformed
; records/path traversal even though providers are expected to validate names.
selected:
    LDX active
    LDA selection,X
    CMP counts,X
    jcs invalid
    JSR entry_ptr
    LDY #VFS_DIRENT_ATTR
    LDA (ptr),Y
    STA selected_attr
    INY
    LDA (ptr),Y
    jeq invalid
    CMP #VFS_PATH_MAX+1
    jcs invalid
    TAX
    LDY #VFS_DIRENT_NAME
    LDA #0
    STA input_len
@name:
    LDA (ptr),Y
    CMP #32
    jcc invalid
    CMP #127
    jcs invalid
    CMP #'/'
    jeq invalid
    CMP #':'
    jeq invalid
    CMP #$5C
    jeq invalid
    PHY
    LDY input_len
    STA selected_name,Y
    INC input_len
    PLY
    INY
    DEX
    BNE @name
    LDA (ptr),Y
    jne invalid
    LDX input_len
    STZ selected_name,X
    LDA selected_name
    CMP #'.'
    BNE @build
    CPX #1
    jeq invalid
    CPX #2
    BNE @build
    LDA selected_name+1
    CMP #'.'
    jeq invalid
@build:
    LDA #<selected_name
    STA nameptr
    LDA #>selected_name
    STA nameptr+1
    LDA #<source
    STA dst
    LDA #>source
    STA dst+1
    LDX active
    JMP join_path

; X pane, nameptr basename, dst 96 bytes -> absolute path, C=1 overflow.
join_path:
    JSR panel_path
    LDY #0
@path:
    LDA (ptr),Y
    BEQ @separator
    STA (dst),Y
    INY
    CPY #VFS_PATH_MAX
    BCC @path
    BRA invalid
@separator:
    DEY
    LDA (ptr),Y
    INY
    CMP #'/'
    BEQ @append
    LDA #'/'
    STA (dst),Y
    INY
@append:
    LDX #0
@next:
    CPY #VFS_PATH_MAX+1
    BCS invalid
    PHY
    TXA
    TAY
    LDA (nameptr),Y
    PLY
    STA (dst),Y
    CMP #0
    BEQ @done
    INX
    INY
    BRA @next
@done:
    CLC
    RTS
invalid:
    LDA #VFS_ERR_INVALID
    SEC
    RTS

parent:
    LDX active
    JSR panel_path
    LDY #0
@length:
    LDA (ptr),Y
    BEQ @back
    INY
    BRA @length
@back:
    DEY
    LDA (ptr),Y
    CMP #'/'
    BNE @back
    DEY
    LDA (ptr),Y
    CMP #':'
    BEQ @root
    INY
    LDA #0
    STA (ptr),Y
    BRA @reload
@root:
    INY
    INY
    LDA #0
    STA (ptr),Y
@reload:
    LDA active
    STA work_panel
    JSR reset_page
    JMP refresh_active

enter_selected:
    JSR selected
    jcs op_error
    LDA selected_attr
    AND #VFS_ATTR_DIR
    BEQ launch_file
    ; Check target before committing the new current path.
    JSR clear_req
    JSR request_source
    LDA #<extra
    STA req+VFS_REQ_BUFFER
    LDA #>extra
    STA req+VFS_REQ_BUFFER+1
    LDA #VFS_DIRENT_SIZE
    STA req+VFS_REQ_COUNT
    LDX #VFS_OP_STAT
    JSR vfs
    jcs op_error
    LDA extra
    AND #VFS_ATTR_DIR
    jeq invalid_action
    LDX active
    JSR panel_path
    LDY #0
:
    LDA source,Y
    STA (ptr),Y
    INY
    CMP #0
    BNE :-
    LDA active
    STA work_panel
    JSR reset_page
    JMP refresh_active

launch_file:
    ; Only .P65 files are launchable; no arbitrary command injection.
    LDX input_len
    CPX #5
    BCC @not_p65
    DEX
    LDA selected_name,X
    CMP #'5'
    BNE @not_p65
    DEX
    LDA selected_name,X
    CMP #'6'
    BNE @not_p65
    DEX
    LDA selected_name,X
    AND #$DF
    CMP #'P'
    BNE @not_p65
    DEX
    LDA selected_name,X
    CMP #'.'
    BNE @not_p65
    LDA #<source
    LDY #>source
    LDX #MOD_CTL_LOAD_PATH
    JSR OS_MOD_CONTROL
    BCS @load_error
    PHA
    term TERM_RESET
    PLA
    LDX #MOD_CTL_RUN_ID
    JSR OS_MOD_CONTROL
    ; Another application may overwrite all app RAM. Never resume this view.
    BCC :+
    OS_PRINTLN run_failed
:
    CLC
    RTS
@load_error:
    CPX #0
    BEQ :+
    STX srcfd
    INC cleanup_failed
    JMP key_loop
:
    CPY #0
    BEQ @bad_image
    TYA
    JMP op_error
@bad_image:
    LDA #<run_failed
    LDY #>run_failed
    JSR status
    JMP key_loop
@not_p65:
    LDA #<not_p65_msg
    LDY #>not_p65_msg
    JSR status
    JMP key_loop

request_source:
    LDA #<source
    STA req+VFS_REQ_PATH
    LDA #>source
    STA req+VFS_REQ_PATH+1
    RTS
request_target:
    LDA #<target
    STA req+VFS_REQ_PATH
    LDA #>target
    STA req+VFS_REQ_PATH+1
    RTS

; Prompt for a basename (12.3 max), rejecting path separators. The provider
; validates naming rules itself. Names are not silently trimmed/truncated.
; A/Y prompt pointer. C=1 cancellation or empty input.
ask_name:
    JSR status
    STZ input_len
    LDA #0
    STA inputbuf
    LDA #0
    LDY #20
    term TERM_GOTOXY
    term TERM_ERASE_LINE
    LDA #1
    term TERM_CURSOR
@key:
    term TERM_GETKEY
    BCS @key
    CMP #27
    BEQ @cancel
    CMP #13
    BEQ @accept
    CMP #8
    BEQ @erase
    CMP #32
    BCC @key
    CMP #127
    BCS @key
    CMP #'/'
    BEQ @key
    CMP #':'
    BEQ @key
    CMP #$5C
    BEQ @key
    LDX input_len
    CPX #16
    BCS @key
    STA inputbuf,X
    INC input_len
    term TERM_PUTC
    BRA @key
@erase:
    LDA input_len
    BEQ @key
    DEC input_len
    LDA input_len
    LDY #20
    term TERM_GOTOXY
    LDA #' '
    term TERM_PUTC
    LDA input_len
    LDY #20
    term TERM_GOTOXY
    BRA @key
@accept:
    LDX input_len
    BEQ @cancel
    STZ inputbuf,X
    LDA inputbuf
    CMP #'.'
    BNE @ok
    CPX #1
    BEQ @cancel
    CPX #2
    BNE @ok
    LDA inputbuf+1
    CMP #'.'
    BEQ @cancel
@ok:
    JSR end_input
    CLC
    RTS
@cancel:
    JSR end_input
    SEC
    RTS
end_input:
    LDA #0
    term TERM_CURSOR
    LDA #0
    LDY #20
    term TERM_GOTOXY
    term TERM_ERASE_LINE
    RTS

; selected_name is included in confirmations to identify the destructive target.
confirm:
    ; Display prompt already rendered by caller; filename on row 20.
    LDA #<selected_name
    LDY #>selected_name
    JSR string_line
    LDA #0
    LDY #20
    term TERM_GOTOXY
    term TERM_ERASE_LINE
    JSR print_line
@key:
    term TERM_GETKEY
    BCS @key
    CMP #'Y'
    BEQ @yes
    CMP #'y'
    BEQ @yes
    CMP #'N'
    BEQ @no
    CMP #'n'
    BEQ @no
    CMP #27
    BNE @key
@no:
    JSR end_input
    SEC
    RTS
@yes:
    JSR end_input
    CLC
    RTS

cancel_action:
    LDA #<cancel_msg
    LDY #>cancel_msg
    JSR status
    JMP key_loop
invalid_action:
    LDA #VFS_ERR_INVALID
    JMP op_error

rename_selected:
    JSR selected
    jcs op_error
    LDA selected_attr
    AND #VFS_ATTR_DIR
    jne unsupported_action
    LDA #<rename_prompt
    LDY #>rename_prompt
    JSR ask_name
    jcs cancel_action
    JSR build_input_target
    jcs op_error
    JSR clear_req
    JSR request_source
    LDA #<target
    STA req+VFS_REQ_BUFFER
    LDA #>target
    STA req+VFS_REQ_BUFFER+1
    LDX #0
:
    LDA target,X
    INX
    CMP #0
    BNE :-
    STX req+VFS_REQ_COUNT
    LDX #VFS_OP_RENAME
    JSR vfs
    jcs op_error
    JMP done_action
mkdir_selected:
    LDA #<mkdir_prompt
    LDY #>mkdir_prompt
    JSR ask_name
    jcs cancel_action
    JSR build_input_target
    jcs op_error
    JSR clear_req
    JSR request_target
    LDX #VFS_OP_MKDIR
    JSR vfs
    jcs op_error
    JMP done_action
build_input_target:
    LDA #<inputbuf
    STA nameptr
    LDA #>inputbuf
    STA nameptr+1
    LDX active
build_target:
    LDA #<target
    STA dst
    LDA #>target
    STA dst+1
    JMP join_path
delete_selected:
    JSR selected
    jcs op_error
    LDA #<delete_prompt
    LDY #>delete_prompt
    JSR status
    JSR confirm
    jcs cancel_action
    JSR clear_req
    JSR request_source
    LDX #VFS_OP_DELETE
    LDA selected_attr
    AND #VFS_ATTR_DIR
    BEQ :+
    LDX #VFS_OP_RMDIR
:
    JSR vfs
    jcs op_error
    JMP done_action

unsupported_action:
    LDA #VFS_ERR_UNSUPPORTED
op_error:
    STA failure
    JSR show_error
    JMP key_loop
done_action:
    JSR reload_both
    LDA cleanup_failed
    jne retained_exit
    JSR paint
    LDA #<done_msg
    LDY #>done_msg
    JSR status
    JMP key_loop

; Copy selected regular file to the other panel's current directory.
; Create-only; never overwrite. Different volumes stream in 512-byte chunks.
; Same volume may support only one open session: stage <=12 KiB, verify EOF
; and close source before creating destination. Larger same-volume files are
; refused without touching the destination. A failed write may leave a
; partial new file; report explicitly instead of deleting blindly.
copy_selected:
    JSR selected
    jcs op_error
    LDA selected_attr
    AND #VFS_ATTR_DIR
    jne unsupported_action
    LDA #<selected_name
    STA nameptr
    LDA #>selected_name
    STA nameptr+1
    LDA active
    EOR #1
    TAX
    JSR build_target
    jcs op_error
    LDA #<copy_prompt
    LDY #>copy_prompt
    JSR status
    JSR confirm
    jcs cancel_action
    STZ created
    STZ same_volume
    STZ srcfd
    STZ dstfd
    LDX active
    LDA volumes,X
    CMP volumes+0
    BNE :+
    CMP volumes+1
    BNE :+
    INC same_volume
:
    JSR clear_req
    JSR request_source
    LDA #VFS_OPEN_READ
    STA req+VFS_REQ_FLAGS
    LDX #VFS_OP_OPEN
    JSR vfs
    jcs copy_error
    LDA req+VFS_REQ_FD
    STA srcfd
    LDA #<copying_msg
    LDY #>copying_msg
    JSR status
    JSR stage_start
    LDA same_volume
    BNE stage_read_begin
    JSR open_target
    jcs copy_error
@stream:
    LDA #<CHUNK
    STA chunk_lo
    LDA #>CHUNK
    STA chunk_hi
    JSR read_chunk
    jcs copy_error
    LDA req+VFS_REQ_DONE
    ORA req+VFS_REQ_DONE+1
    BEQ @complete
    LDA req+VFS_REQ_DONE
    STA chunk_lo
    LDA req+VFS_REQ_DONE+1
    STA chunk_hi
    JSR write_chunk
    jcs copy_error
    BRA @stream
@complete:
    JSR close_source
    jcs copy_error
    JMP copy_finish

stage_start:
    LDA #<stage
    STA stage_ptr
    LDA #>stage
    STA stage_ptr+1
    RTS
stage_read_begin:
    STZ total_lo
    STZ total_hi
    LDA #<STAGE_SIZE
    STA remaining_lo
    LDA #>STAGE_SIZE
    STA remaining_hi
@read:
    LDA remaining_lo
    ORA remaining_hi
    BEQ @probe
    JSR choose_chunk
    JSR read_chunk
    jcs copy_error
    LDA req+VFS_REQ_DONE
    ORA req+VFS_REQ_DONE+1
    BEQ @eof
    LDA req+VFS_REQ_DONE
    STA chunk_lo
    LDA req+VFS_REQ_DONE+1
    STA chunk_hi
    CLC
    LDA total_lo
    ADC chunk_lo
    STA total_lo
    LDA total_hi
    ADC chunk_hi
    STA total_hi
    JSR advance_stage
    BRA @read
@probe:
    ; Check for EOF without writing past the staging buffer.
    LDA #<extra
    STA stage_ptr
    LDA #>extra
    STA stage_ptr+1
    LDA #1
    STA chunk_lo
    STZ chunk_hi
    JSR read_chunk
    jcs copy_error
    LDA req+VFS_REQ_DONE
    ORA req+VFS_REQ_DONE+1
    BEQ @eof
    LDA srcfd
    JSR abort_fd
    BCS @retained
    STZ srcfd
    LDA #<limit_msg
    LDY #>limit_msg
    JSR status
    JMP key_loop
@retained:
    INC cleanup_failed
    JMP key_loop
@eof:
    JSR close_source
    jcs copy_error
    JSR open_target
    jcs copy_error
    JSR stage_start
    LDA total_lo
    STA remaining_lo
    LDA total_hi
    STA remaining_hi
@write:
    LDA remaining_lo
    ORA remaining_hi
    jeq copy_finish
    JSR choose_chunk
    JSR write_chunk
    jcs copy_error
    JSR advance_stage
    BRA @write

choose_chunk:
    LDA remaining_hi
    CMP #>CHUNK
    BCC @short
    LDA #<CHUNK
    STA chunk_lo
    LDA #>CHUNK
    STA chunk_hi
    RTS
@short:
    LDA remaining_lo
    STA chunk_lo
    LDA remaining_hi
    STA chunk_hi
    RTS
advance_stage:
    CLC
    LDA stage_ptr
    ADC chunk_lo
    STA stage_ptr
    LDA stage_ptr+1
    ADC chunk_hi
    STA stage_ptr+1
    SEC
    LDA remaining_lo
    SBC chunk_lo
    STA remaining_lo
    LDA remaining_hi
    SBC chunk_hi
    STA remaining_hi
    RTS
open_target:
    JSR clear_req
    JSR request_target
    LDA #VFS_OPEN_WRITE|VFS_OPEN_CREATE
    STA req+VFS_REQ_FLAGS
    LDX #VFS_OP_OPEN
    JSR vfs
    BCS :+
    LDA req+VFS_REQ_FD
    STA dstfd
    INC created
:
    RTS
close_source:
    LDA srcfd
    STA req+VFS_REQ_FD
    LDX #VFS_OP_CLOSE
    JSR vfs
    BCS :+
    STZ srcfd
:
    RTS
copy_finish:
    LDA dstfd
    STA req+VFS_REQ_FD
    LDX #VFS_OP_CLOSE
    JSR vfs
    BCS copy_error
    STZ dstfd
    STZ created
    JMP done_action
transfer_request:
    LDA stage_ptr
    STA req+VFS_REQ_BUFFER
    LDA stage_ptr+1
    STA req+VFS_REQ_BUFFER+1
    LDA chunk_lo
    STA req+VFS_REQ_COUNT
    LDA chunk_hi
    STA req+VFS_REQ_COUNT+1
    RTS
read_chunk:
    JSR transfer_request
    LDA srcfd
    STA req+VFS_REQ_FD
    LDX #VFS_OP_READ
    JSR vfs
    BCS @fail
    LDA chunk_lo
    CMP req+VFS_REQ_DONE
    LDA chunk_hi
    SBC req+VFS_REQ_DONE+1
    BCC transfer_bad
    CLC
@fail:
    RTS
write_chunk:
    JSR transfer_request
    LDA dstfd
    STA req+VFS_REQ_FD
    LDX #VFS_OP_WRITE
    JSR vfs
    BCS @fail
    LDA chunk_lo
    CMP req+VFS_REQ_DONE
    BNE transfer_bad
    LDA chunk_hi
    CMP req+VFS_REQ_DONE+1
    BNE transfer_bad
    CLC
@fail:
    RTS
transfer_bad:
    LDA #VFS_ERR_IO
    SEC
    RTS
copy_error:
    STA failure
    LDA dstfd
    JSR abort_fd
    BCS :+
    STZ dstfd
    BRA :++
:
    INC cleanup_failed
:
    LDA srcfd
    JSR abort_fd
    BCS :+
    STZ srcfd
    BRA :++
:
    INC cleanup_failed
:
    LDA cleanup_failed
    jne key_loop
    LDA created
    BEQ @show
    JSR reload_both
    JSR paint
    LDA #<partial_msg
    LDY #>partial_msg
    JSR status
    JMP key_loop
@show:
    JSR show_error
    JMP key_loop

; Rendering helpers. Displayed names are sanitized/truncated only visually;
; all operations use full dirent names and validated absolute paths.
paint:
    term TERM_CLEAR
    LDA #0
    term TERM_CURSOR
    LDA #7
    LDY #0
    term TERM_COLOR
    LDA #<title_msg
    LDY #>title_msg
    JSR string_line
    LDA #0
    LDY #0
    term TERM_GOTOXY
    JSR print_line
    LDA #0
    JSR paint_panel
    LDA #1
    JSR paint_panel
    LDA #<keys1
    LDY #>keys1
    JSR string_line
    LDA #0
    LDY #22
    term TERM_GOTOXY
    JSR print_line
    LDA #<keys2
    LDY #>keys2
    JSR string_line
    LDA #0
    LDY #23
    term TERM_GOTOXY
    JMP print_line

paint_panel:
    STA work_panel
    JSR paint_header
    STZ draw_index
@next:
    LDA draw_index
    JSR paint_entry
    INC draw_index
    LDA draw_index
    CMP #ROWS
    BCC @next
    JMP paint_footer

; Clear a fixed-width display line with no terminal wrap hazard.
blank_line:
    LDX #WIDTH-1
    LDA #' '
:
    STA line,X
    DEX
    BPL :-
    STZ line+WIDTH
    RTS
panel_col:
    LDX work_panel
    LDA panel_cols,X
    RTS
panel_color:
    LDA #7
    LDY #0
    term TERM_COLOR
    RTS
paint_header:
    JSR blank_line
    LDX work_panel
    JSR panel_path
    LDY #0
    LDA #'-'
    CPX active
    BNE :+
    LDA #'>'
:
    STA line
    LDX #2
@path:
    LDA (ptr),Y
    BEQ @show
    JSR safe_char
    STA line,X
    INY
    INX
    CPX #WIDTH
    BCC @path
    LDA (ptr),Y
    BEQ @show
    LDA #'~'
    STA line+WIDTH-1
@show:
    LDA #0
    LDY #6
    LDX work_panel
    CPX active
    BNE :+
    LDY #7
:
    term TERM_COLOR
    JSR panel_col
    LDY #1
    term TERM_GOTOXY
    JSR print_line
    JSR panel_color
    JSR blank_line
    LDA #<columns_msg
    STA ptr
    LDA #>columns_msg
    STA ptr+1
    LDY #0
:
    LDA (ptr),Y
    BEQ @cols
    STA line,Y
    INY
    BRA :-
@cols:
    JSR panel_col
    LDY #2
    term TERM_GOTOXY
    JMP print_line

paint_entry:
    STA draw_row
    JSR blank_line
    LDX work_panel
    LDA draw_row
    CMP counts,X
    BCS @color
    JSR entry_ptr
    LDY #VFS_DIRENT_ATTR
    LDA (ptr),Y
    AND #VFS_ATTR_DIR
    BEQ @file
    LDA #'D'
    BRA @kind
@file:
    LDA #'F'
@kind:
    STA line+2
    LDY #VFS_DIRENT_NAME
    LDX #4
@name:
    LDA (ptr),Y
    BEQ @size
    JSR safe_char
    STA line,X
    INX
    INY
    CPX #29
    BCC @name
    LDA (ptr),Y
    BEQ @size
    LDA #'~'
    STA line+28
@size:
    LDY #VFS_DIRENT_ATTR
    LDA (ptr),Y
    AND #VFS_ATTR_DIR
    BNE @dir
    LDY #VFS_DIRENT_BYTES+3
    LDX #30
@hex:
    LDA (ptr),Y
    JSR hex_byte
    DEY
    CPY #VFS_DIRENT_BYTES-1
    BNE @hex
    BRA @color
@dir:
    LDA #'<'
    STA line+30
    LDA #'D'
    STA line+31
    LDA #'I'
    STA line+32
    LDA #'R'
    STA line+33
    LDA #'>'
    STA line+34
@color:
    LDA #7
    LDY #0
    LDX work_panel
    CPX active
    BNE @normal
    LDA draw_row
    CMP counts,X
    BCS @normal
    CMP selection,X
    BNE @normal
    LDA #'>'
    STA line
    LDA #0
    LDY #6
    BRA @paint
@normal:
    LDA #7
@paint:
    term TERM_COLOR
    JSR panel_col
    STA draw_col
    LDA draw_row
    CLC
    ADC #FIRST_ROW
    TAY
    LDA draw_col
    term TERM_GOTOXY
    JSR print_line
    JMP panel_color

paint_footer:
    JSR blank_line
    LDX work_panel
    LDA errors,X
    BEQ @page
    LDA #'V'
    STA line
    LDA #'F'
    STA line+1
    LDA #'S'
    STA line+2
    LDA errors,X
    LDX #4
    JSR hex_byte
    BRA @paint
@page:
    LDA #'O'
    STA line
    LDA #'f'
    STA line+1
    LDA #'f'
    STA line+2
    LDA #':'
    STA line+3
    LDX work_panel
    LDA offset_hi,X
    PHA
    LDA offset_lo,X
    PHA
    LDX #6
    PLA
    PLY
    PHA
    TYA
    JSR hex_byte
    PLA
    JSR hex_byte
    LDX work_panel
    LDA more,X
    BEQ @paint
    LDA #'+'
    STA line+11
@paint:
    JSR panel_col
    LDY #19
    term TERM_GOTOXY
    JMP print_line

safe_char:
    CMP #32
    BCC @bad
    CMP #127
    BCS @bad
    RTS
@bad:
    LDA #'?'
    RTS
; A=byte, X=destination in line. Y unchanged, X advances two.
hex_byte:
    PHA
    LSR A
    LSR A
    LSR A
    LSR A
    JSR hex_digit
    PLA
    AND #$0F
hex_digit:
    CMP #10
    BCC :+
    ADC #6
:
    ADC #'0'
    STA line,X
    INX
    RTS

; Copy banked/static string into term-readable fixed RAM. Max 79 visible
; chars, avoid bottom-right cell auto-scroll on physical terminals.
string_line:
    STA ptr
    STY ptr+1
    LDY #0
@next:
    LDA (ptr),Y
    BEQ @done
    JSR safe_char
    STA line,Y
    INY
    CPY #79
    BCC @next
@done:
    LDA #0
    STA line,Y
    RTS
print_line:
    LDA #<line
    LDY #>line
    term TERM_PUTS
    RTS
status:
    JSR string_line
    JSR panel_color
    LDA #0
    LDY #STATUS_ROW
    term TERM_GOTOXY
    term TERM_ERASE_LINE
    JMP print_line
show_error:
    LDA #<error_msg
    LDY #>error_msg
    JSR string_line
    LDX #10
    LDA failure
    JSR hex_byte
    ; A simple and stable numeric VFS code plus a readable explanation.
    LDA #':'
    STA line+12
    LDA #' '
    STA line+13
    LDX failure
    CPX #13
    BCC :+
    LDX #0
:
    LDA err_l,X
    STA ptr
    LDA err_h,X
    STA ptr+1
    LDX #14
    LDY #0
:
    LDA (ptr),Y
    STA line,X
    BEQ @print
    INX
    INY
    BRA :-
@print:
    JSR panel_color
    LDA #0
    LDY #STATUS_ROW
    term TERM_GOTOXY
    term TERM_ERASE_LINE
    JMP print_line

.segment "RODATA"
path_l: .byte <paths_left,<paths_right
path_h: .byte >paths_left,>paths_right
list_l: .byte <left_list,<right_list
list_h: .byte >left_list,>right_list
root_l: .byte <sd_root,<ram_root,<floppy_root
root_h: .byte >sd_root,>ram_root,>floppy_root
panel_cols: .byte 0,40
sd_root: .asciiz "SD:/"
ram_root: .asciiz "RAM:/"
floppy_root: .asciiz "FD0:/"
title_msg: .asciiz "P65 COMMANDER 0.1  |  File manager"
columns_msg: .asciiz "  T Name                      Bytes HEX"
keys1: .asciiz "F1 Help  F2 Media  F5 Copy  F6 Rename  F7 Mkdir  F8 Delete  F9 Refresh  F10 Exit"
keys2: .asciiz "Tab Panel  Arrows Select  PgUp/PgDn Page  Enter Open/Run  Backspace Up"
ready_msg: .asciiz "Ready"
help_msg: .asciiz "F2 cycles SD/RAM/FD0. Enter opens directory or runs .P65; ESC exits."
unsupported_msg: .asciiz "P65CMD requires VFS and SHELL terminal interface."
retained_msg: .asciiz "P65CMD: cleanup failed, retained FD(s) dir/src/dst (hex):"
copy_prompt: .asciiz "Copy selected file to opposite panel (new file only)? Y/N"
delete_prompt: .asciiz "Delete selected entry (empty directory only)? Y/N"
rename_prompt: .asciiz "New basename (max 16 characters, ESC cancels):"
mkdir_prompt: .asciiz "New directory basename (max 16 characters, ESC cancels):"
copying_msg: .asciiz "Copying..."
done_msg: .asciiz "Done."
cancel_msg: .asciiz "Cancelled"
limit_msg: .asciiz "Same-volume copy limit 12 KiB. Destination not created."
partial_msg: .asciiz "Copy failed - destination may contain incomplete data. Check it."
not_p65_msg: .asciiz "Select a directory or .P65 application."
run_failed: .asciiz "P65CMD: module load/run failed."
error_msg: .asciiz "VFS error 00"
err_l: .byte <e0,<e1,<e2,<e3,<e4,<e5,<e6,<e7,<e8,<e9,<e10,<e11,<e12
err_h: .byte >e0,>e1,>e2,>e3,>e4,>e5,>e6,>e7,>e8,>e9,>e10,>e11,>e12
e0: .asciiz "unknown error"
e1: .asciiz "invalid selection or path"
e2: .asciiz "unknown volume"
e3: .asciiz "no usable media"
e4: .asciiz "busy"
e5: .asciiz "not found"
e6: .asciiz "already exists"
e7: .asciiz "read only"
e8: .asciiz "full"
e9: .asciiz "I/O failure"
e10: .asciiz "unsupported operation"
e11: .asciiz "invalid descriptor"
e12: .asciiz "corrupt filesystem"
