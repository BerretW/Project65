; appartus_jmptbl_ext.asm - AppartusOS extended jump table
;
; This file appends OS kernel entries to the JMPTBL segment.
; The base ROM entries ($FF00-$FF32) come from jumptable.asm.
; OS entries begin at $FF36 and are appended sequentially.
;
; IMPORTANT: This file is linked AFTER jumptable.asm in the OS build
; so its JMPTBL entries land immediately after $FF35.
;
; See kernel_api.inc for the named constants for user programs.

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on
.include "appartus_features.inc"

.segment "JMPTBL"

; $FF36 - Enter OS shell (main loop, does not return)
_JOS_SHELL:     JMP _os_main

; $FF39 - Initialise / format RAMDisk
_JOS_RD_INIT:   JMP _rd_init

; $FF3C - Print RAMDisk directory to ACIA
_JOS_RD_LIST:   JMP _rd_list

; $FF3F - Find file: os_ptr→name  C=0 found (rd_idx), C=1 not found
_JOS_RD_FIND:   JMP _rd_find

; $FF42 - Save RAM region to RAMDisk (see _rd_save for calling convention)
_JOS_RD_SAVE:   JMP _rd_save

; $FF45 - Delete file by rd_idx
_JOS_RD_DEL:    JMP _rd_del

; $FF48 - Copy+run file by rd_idx
_JOS_RD_RUN:    JMP _rd_run

; $FF4B - Print RAMDisk free space to ACIA
_JOS_RD_FREE:   JMP _rd_free

; $FF4E - RAMDisk memcpy helper (rd_src→rd_dst, rd_size_hi:lo bytes)
_JOS_RD_CPY:    JMP _rd_memcpy

; $FF51 - Initialise FD table and pre-open stdin/stdout/stderr as CON
_JFIO_INIT:     JMP _fio_init

; $FF54 - Open file or device by name (A=name_lo, X=name_hi) → A=fd; C=1 error
_JFOPEN:        JMP _fopen

; $FF57 - Close file descriptor (X=fd); FD 0-2 are protected
_JFCLOSE:       JMP _fclose

; $FF5A - Read byte from fd (X=fd) → A=byte; C=1 EOF/error
_JFGETC:        JMP _fgetc

; $FF5D - Write byte to fd (A=byte, X=fd) → C=1 error
_JFPUTC:        JMP _fputc

; PicoVGA API
_JPICO_PUTC:    JMP _picovga_putc    ; $FF60 A=character/control code
_JPICO_CLEAR:   JMP _picovga_clear   ; $FF63 preserve control bits
_JPICO_COLOR:   JMP _picovga_color   ; $FF66 A=foreground + 16*background
_JPICO_CURSOR:  JMP _picovga_cursor  ; $FF69 X=column, Y=row

_JTICK_READ:    JMP _tick_read       ; $FF6C A=low, X=high (10 ms ticks)
_JSD_COMMAND:   JMP _sd_command      ; $FF6F A=op, X=length, os_ptr=payload
_JSD_OPEN:      JMP _sd_open         ; $FF72 A=34/43, X=length, os_ptr=path
_JSD_IO:        JMP _sd_io           ; $FF75 A=0 read or 1 close

.if P65_ENABLE_EXRAM
    .assert * = $FF78, lderror, "EXRAM ABI moved"
    JMP _ex_select                 ; $FF78
    JMP _ex_get                    ; $FF7B
    JMP _ex_call                   ; $FF7E
    JMP _ex_read                   ; $FF81
    JMP _ex_write                  ; $FF84
    JMP _ex_info                   ; $FF87
    JMP _ex_alloc                  ; $FF8A
    JMP _ex_free                   ; $FF8D
    JMP _ex_claim                  ; $FF90
    JMP _ex_owned                  ; $FF93
    JMP _ex_copy                   ; $FF96
    JMP _mod_call                  ; $FF99
    JMP _mod_bank                  ; $FF9C
    JMP _mod_load                  ; $FF9F
    JMP _mod_get_current           ; $FFA2
    JMP _iface_find                ; $FFA5
    JMP _iface_call                ; $FFA8
    JMP _mod_unload_id             ; $FFAB
    JMP _bas_ext_api               ; $FFAE
    .assert * = $FFB1, lderror, "OS_RD_MAINT moved"
.if P65_ENABLE_PACK
    JMP _rd_maint                  ; $FFB1
.else
    SEC                            ; $FFB1: CHECK reports RD_MAINT_ERR_NONE
    RTS
    NOP
.endif
.endif

; $FFB4 - OS_VFS, fixed in every build; the standard ROM leaves a gap below it
.segment "VFSTBL"
    JMP _vfs                       ; $FFB4
.if P65_ENABLE_VFS .or P65_NATIVE_FLASH
    .byte 1                        ; $FFB7: VFS_ABI_VERSION
.else
    .byte 0
.endif

.if P65_EXTERNAL_BASIC
; No ROM BASIC callback code occupies ROMTAIL in this build.
.segment "ROMTAIL"
    .assert * = $FFB8, lderror, "SD write ABI moved"
    .byte 1
    JMP _sd_create
    JMP _sd_replace
    JMP _sd_putc
    JMP _sd_finish
    JMP _sd_close
    .assert * = $FFC8, lderror, "VFS provider ABI moved"
    .byte "VFSP",1                ; optional provider capability signature
    .assert * = $FFCD, lderror, "IRQ ABI moved"
    .byte "IRQD",1
    JMP _irq_bind                 ; $FFD2
    JMP _irq_unbind               ; $FFD5
    JMP _irq_take                 ; $FFD8
    .assert * = $FFDB, lderror, "IRQ ACK ABI moved"
    .byte "IRQA",1
    JMP _irq_bind_ack             ; $FFE0
    JMP _irq_fault_read           ; $FFE3
.if P65_EXTERNAL_SHELL
    .assert * = $FFE6, lderror, "External shell ABI moved"
    .byte "SHLL",1
    JMP _shell_execute            ; $FFEB
    JMP _shell_getline            ; $FFEE
    JMP _mod_control              ; $FFF1
.endif
.endif

.export _JOS_SHELL, _JOS_RD_INIT, _JOS_RD_LIST, _JOS_RD_FIND
.export _JOS_RD_SAVE, _JOS_RD_DEL, _JOS_RD_RUN, _JOS_RD_FREE
.export _JOS_RD_CPY
.export _JFIO_INIT, _JFOPEN, _JFCLOSE, _JFGETC, _JFPUTC
