; Project65 / AppartusOS - floppy P65 loader R5
; W65C02, reconstructed from the delivered R3 Intel HEX, annotated.
; R5: loads through the kernel module manager (OS_P65_LOAD), so it validates
; images like XLOAD and never touches other modules' banks. Needs kernel ABI 2.
; Linked at $1800. No disk writes. Public entry: loader_entry=$1800.
; Two builds: standalone FDC.hex (own 82077AA code) and FDCLOAD.P65, which
; reads sectors through the FDC.P65 driver (kernel ABI 3).
.setcpu "65C02"
.segment "CODE"

OS_ZP_RDSRC            = $0049
SECTOR_BUF             = $2800
SECTOR_BUF_PAGE1       = $2900
FDC_ST0                = $2A00
FDC_ST1                = $2A01
FDC_ST2                = $2A02
ERROR_CODE             = $2A07
SEEK_ST0               = $2A08
SEEK_PCN               = $2A09
TIMEOUT_HI             = $2A0A
LBA_LO                 = $2A10
LBA_HI                 = $2A11
CURRENT_CYL            = $2A12
FAT_COUNT              = $2A13
ROOT_LEFT_LO           = $2A14
ROOT_LEFT_HI           = $2A15
ROOT_ENTRY_OFFSET      = $2A16
ROOT_PAGE              = $2A17
DIV_LO                 = $2A18
DIV_HI                 = $2A19
UNUSED_COUNT_LO        = $2A1D
UNUSED_COUNT_HI        = $2A1E
MENU_COUNT             = $2A20
CLUSTER_LO             = $2A21
CLUSTER_HI             = $2A22
REMAIN_LO              = $2A23
REMAIN_MID             = $2A24
REMAIN_HI              = $2A25
TEMP_LO                = $2A38
TEMP_HI                = $2A39
RETRY_COUNT            = $2A3A
RETRY_ORIGINAL_LBA     = $2A3B
RETRY_FAT2             = $2A3C
SRC_CHUNK              = $2A3D
SRC_LEN                = $2A3E
IMAGE_TYPE             = $2A3F          ; P65 header byte $38
MENU_TABLE             = $2B00
FAT_CACHE              = $3000
; -D FDC_USE_BLOCK=1 builds the FDCLOAD.P65 client of the FDC.P65 driver.
.ifdef FDC_USE_BLOCK
OS_IFACE_CALL          = $FFA8
IFACE_FLOPPY           = $10
BLK_INFO               = 0
BLK_READ               = 1
BLK_STATUS             = 3
BLK_ST_MEDIA           = 2
BLK_F_KEEP             = 1
BLK_ERR_NO_MEDIA       = 3
BLK_ERR_READ           = 5
BLK_REQ_STATUS         = 1
BLK_REQ_LBA            = 2
BLK_REQ_FLAGS          = 9
.endif
FDC_DOR                = $C0E2
FDC_MSR                = $C0E4
FDC_FIFO               = $C0E5
FDC_CCR                = $C0E7
ROM_PUTC               = $FF09
ROM_PUTS               = $FF0C
ROM_GETC               = $FF0F
ROM_PUTNL              = $FF15
ROM_PRTBYTE            = $FF1B
OS_P65_LOAD            = $FF9F


; Public loader entry: GO 1800.
loader_entry:
    jmp  loader_start

.ifndef FDC_USE_BLOCK
; Reset the 82077AA, motor on, 500 kbps; drain IRQ status and set non-DMA mode.
fdc_initialize:
    lda  #$FF
    ldx  #$06
clear_status:
    sta  FDC_ST0,x
    dex
    bpl  clear_status
    stz  ERROR_CODE
    stz  FDC_DOR
    lda  #$01
    jsr  delay
    lda  #$1C
    sta  FDC_DOR
    stz  FDC_CCR
    lda  #$0C
    jsr  delay
    ldx  #$04
drain_interrupts:
    lda  #$08
    jsr  fdc_send
    bcc  L_1831
    jmp  init_error
L_1831:
    jsr  fdc_result
    bcc  L_1839
    jmp  init_error
L_1839:
    cmp  #$80
    beq  configure_fdc
    jsr  fdc_result
    bcc  L_1845
    jmp  init_error
L_1845:
    dex
    bne  drain_interrupts
configure_fdc:
    ldx  #$00
config_loop:
    lda  fdc_config_bytes,x
    jsr  fdc_send
    bcc  L_1855
    jmp  init_error
L_1855:
    inx
    cpx  #$07
    bne  config_loop
    lda  #$07
    jsr  fdc_send
    bcc  L_1864
    jmp  init_error
L_1864:
    lda  #$00
    jsr  fdc_send
    bcc  L_186E
    jmp  init_error
L_186E:
    lda  #$0C
    jsr  delay
    lda  #$08
    jsr  fdc_send
    bcc  L_187D
    jmp  init_error
L_187D:
    jsr  fdc_result
    bcc  L_1885
    jmp  init_error
L_1885:
    sta  SEEK_ST0
    and  #$F8
    cmp  #$20
    beq  L_1891
    jmp  seek_error
L_1891:
    jsr  fdc_result
    bcc  L_1899
    jmp  init_error
L_1899:
    sta  SEEK_PCN
    beq  read_boot_sector
    jmp  seek_error
.endif

; Read boot sector; only standard 1.44 MB FAT12 geometry is accepted.
read_boot_sector:
    stz  LBA_LO
    stz  LBA_HI
    stz  CURRENT_CYL
    jsr  read_sector
    bcc  validate_bpb
    jmp  report_error
validate_bpb:
    lda  SECTOR_BUF+$0B
    beq  L_18BA
    jmp  bad_bpb
L_18BA:
    lda  SECTOR_BUF+$0C
    cmp  #$02
    beq  L_18C4
    jmp  bad_bpb
L_18C4:
    lda  SECTOR_BUF+$18
    cmp  #$12
    beq  L_18CE
    jmp  bad_bpb
L_18CE:
    lda  SECTOR_BUF+$19
    beq  L_18D6
    jmp  bad_bpb
L_18D6:
    lda  SECTOR_BUF+$1A
    cmp  #$02
    beq  L_18E0
    jmp  bad_bpb
L_18E0:
    lda  SECTOR_BUF+$1B
    beq  L_18E8
    jmp  bad_bpb
L_18E8:
    lda  SECTOR_BUF+$0D
    cmp  #$01
    beq  L_18F2
    jmp  bad_bpb
L_18F2:
    lda  SECTOR_BUF+$0E
    cmp  #$01
    beq  L_18FC
    jmp  bad_bpb
L_18FC:
    lda  SECTOR_BUF+$0F
    beq  L_1904
    jmp  bad_bpb
L_1904:
    lda  SECTOR_BUF+$10
    cmp  #$02
    beq  L_190E
    jmp  bad_bpb
L_190E:
    lda  SECTOR_BUF+$11
    cmp  #$E0
    beq  L_1918
    jmp  bad_bpb
L_1918:
    lda  SECTOR_BUF+$12
    beq  L_1920
    jmp  bad_bpb
L_1920:
    lda  SECTOR_BUF+$16
    cmp  #$09
    beq  L_192A
    jmp  bad_bpb
L_192A:
    lda  SECTOR_BUF+$17
    beq  calculate_root_lba
    jmp  bad_bpb

; Root LBA = reserved sectors + number of FATs * sectors per FAT.
calculate_root_lba:
    lda  SECTOR_BUF+$10
    bne  L_193A
    jmp  bad_bpb
L_193A:
    sta  FAT_COUNT
    lda  SECTOR_BUF+$11
    sta  ROOT_LEFT_LO
    lda  SECTOR_BUF+$12
    sta  ROOT_LEFT_HI
    ora  ROOT_LEFT_LO
    bne  L_1951
    jmp  bad_bpb
L_1951:
    lda  SECTOR_BUF+$16
    ora  SECTOR_BUF+$17
    bne  L_195C
    jmp  bad_bpb
L_195C:
    lda  SECTOR_BUF+$0E
    sta  LBA_LO
    lda  SECTOR_BUF+$0F
    sta  LBA_HI
    ora  LBA_LO
    bne  add_fat_sectors
    jmp  bad_bpb
add_fat_sectors:
    clc
    lda  LBA_LO
    adc  SECTOR_BUF+$16
    sta  LBA_LO
    lda  LBA_HI
    adc  SECTOR_BUF+$17
    sta  LBA_HI
    bcc  L_1988
    jmp  bad_bpb
L_1988:
    dec  FAT_COUNT
    bne  add_fat_sectors
    lda  #<msg_heading
    ldx  #>msg_heading
    jsr  ROM_PUTS
    stz  UNUSED_COUNT_LO
    stz  UNUSED_COUNT_HI
    stz  ROOT_PAGE
    stz  MENU_COUNT

; Scan directory root, skip deleted/LFN/volume/directory entries. List first nine P65 files.
read_root_sector:
    jsr  read_sector
    bcc  L_19A8
    jmp  report_error
L_19A8:
    stz  ROOT_ENTRY_OFFSET
scan_root_entry:
    ldx  ROOT_ENTRY_OFFSET
    lda  SECTOR_BUF,x
    bne  L_19B6
    jmp  directory_done
L_19B6:
    cmp  #$E5
    beq  skip_entry
    lda  SECTOR_BUF+$0B,x
    and  #$08
    bne  skip_entry
    lda  SECTOR_BUF+$0B,x
    and  #$10
    bne  skip_entry
    lda  SECTOR_BUF+$08,x
    cmp  #$50
    bne  skip_entry
    lda  SECTOR_BUF+$09,x
    cmp  #$36
    bne  skip_entry
    lda  SECTOR_BUF+$0A,x
    cmp  #$35
    bne  skip_entry
    lda  MENU_COUNT
    cmp  #$09
    bcs  skip_entry
    jsr  remember_file
    jsr  print_entry
skip_entry:
    lda  ROOT_LEFT_LO
    bne  L_19F2
    dec  ROOT_LEFT_HI
L_19F2:
    dec  ROOT_LEFT_LO
    lda  ROOT_LEFT_LO
    ora  ROOT_LEFT_HI
    bne  L_1A00
    jmp  directory_done
L_1A00:
    clc
    lda  ROOT_ENTRY_OFFSET
    adc  #$20
    sta  ROOT_ENTRY_OFFSET
    bcc  scan_root_entry
    lda  ROOT_PAGE
    bne  advance_root_sector
    inc  ROOT_PAGE
    ldx  #$00

; Second 256-byte page is moved down to reuse the entry scanner.
copy_root_second_page:
    lda  SECTOR_BUF_PAGE1,x
    sta  SECTOR_BUF,x
    inx
    bne  copy_root_second_page
    bra  scan_root_entry
advance_root_sector:
    stz  ROOT_PAGE
    inc  LBA_LO
    beq  L_1A2B
    jmp  read_root_sector
L_1A2B:
    inc  LBA_HI
    jmp  read_root_sector
directory_done:
    jmp  choose_file
bad_bpb:
    lda  #$05
    sta  ERROR_CODE
    jmp  report_error
init_error:
    lda  #$01
    bra  store_initial_error
seek_error:
    lda  #$02
store_initial_error:
    sta  ERROR_CODE

; Print internal error code and seven FDC result bytes.
report_error:
    lda  #<msg_error
    ldx  #>msg_error
    jsr  ROM_PUTS
    lda  ERROR_CODE
    jsr  ROM_PRTBYTE
.ifdef FDC_USE_BLOCK
    jsr  ROM_PUTNL
finish:
    stz  request+BLK_REQ_FLAGS  ; a request without KEEP stops the motor
    ldx  #BLK_INFO
    jsr  block_call
    plp
    rts
.else
    jsr  ROM_PUTNL
    lda  #<msg_status
    ldx  #>msg_status
    jsr  ROM_PUTS
    ldx  #$00
print_status_loop:
    lda  FDC_ST0,x
    phx
    jsr  ROM_PRTBYTE
    lda  #$20
    jsr  ROM_PUTC
    plx
    inx
    cpx  #$07
    bne  print_status_loop
    jsr  ROM_PUTNL
finish:
    lda  #$0C
    sta  FDC_DOR
    plp
    rts
.endif
print_entry:
    lda  MENU_COUNT
    clc
    adc  #$30
    jsr  ROM_PUTC
    lda  #$20
    jsr  ROM_PUTC
    ldx  ROOT_ENTRY_OFFSET
    ldy  #$08
print_name:
    lda  SECTOR_BUF,x
    jsr  safe_char
    inx
    dey
    bne  print_name
    lda  #$2E
    jsr  safe_char
    ldy  #$03
print_extension:
    lda  SECTOR_BUF,x
    jsr  safe_char
    inx
    dey
    bne  print_extension
    lda  #$20
    jsr  safe_char
    lda  SECTOR_BUF,x
    and  #$10
    beq  print_size
    lda  #<msg_dir
    ldx  #>msg_dir
    jsr  ROM_PUTS
    bra  print_entry_newline
print_size:
    lda  ROOT_ENTRY_OFFSET
    clc
    adc  #$1F
    tax
    ldy  #$04
print_size_loop:
    lda  SECTOR_BUF,x
    phx
    phy
    jsr  ROM_PRTBYTE
    ply
    plx
    dex
    dey
    bne  print_size_loop
print_entry_newline:
    jsr  ROM_PUTNL
    rts
safe_char:
    cmp  #$20
    bcc  L_1AE0
    cmp  #$7F
    bcc  emit_char
L_1AE0:
    lda  #$3F
emit_char:
    phx
    phy
    jsr  ROM_PUTC
    ply
    plx
    rts

; R2/R3 entry: retry result-phase failures and use FAT2 when appropriate.
read_sector:
    jmp  retry_read

.ifdef FDC_USE_BLOCK
; A = low LBA byte; one sector into SECTOR_BUF through the block interface.
read_sector_once_after_lda:
    sta  request+BLK_REQ_LBA
    lda  LBA_HI
    sta  request+BLK_REQ_LBA+1
    ldx  #BLK_READ
    jsr  block_call
    bcc  :+
    jmp  block_error
:
    rts
.else
; Single-sector reader. A already contains the low LBA byte.
read_sector_once_after_lda:
    sta  DIV_LO
    lda  LBA_HI
    sta  DIV_HI
    ldx  #$00

; LBA/18 -> track number and remainder; track/2 -> cylinder and head.
divide_lba:
    lda  DIV_HI
    bne  subtract_track
    lda  DIV_LO
    cmp  #$12
    bcc  chs_remainder
subtract_track:
    sec
    lda  DIV_LO
    sbc  #$12
    sta  DIV_LO
    lda  DIV_HI
    sbc  #$00
    sta  DIV_HI
    inx
    bne  L_1B1B
    jmp  range_error
L_1B1B:
    bra  divide_lba
chs_remainder:
    cpx  #$A0
    bcc  set_chs
    jmp  range_error
set_chs:
    lda  DIV_LO
    inc  a
    sta  cmd_sector
    sta  cmd_eot
    txa
    and  #$01
    sta  cmd_head
    asl  a
    asl  a
    sta  cmd_drive_head
    txa
    lsr  a
    sta  cmd_cylinder
    cmp  CURRENT_CYL
    beq  seek_done
    lda  #$0F
    jsr  fdc_send
    bcc  L_1B4D
    jmp  read_init_error
L_1B4D:
    lda  cmd_drive_head
    jsr  fdc_send
    bcc  L_1B58
    jmp  read_init_error
L_1B58:
    lda  cmd_cylinder
    jsr  fdc_send
    bcc  L_1B63
    jmp  read_init_error
L_1B63:
    lda  #$06
    jsr  delay
    lda  #$08
    jsr  fdc_send
    bcc  L_1B72
    jmp  read_init_error
L_1B72:
    jsr  fdc_result
    bcc  L_1B7A
    jmp  read_init_error
L_1B7A:
    sta  SEEK_ST0
    and  #$F8
    cmp  #$20
    beq  L_1B86
    jmp  read_seek_error
L_1B86:
    jsr  fdc_result
    bcc  L_1B8E
    jmp  read_init_error
L_1B8E:
    sta  SEEK_PCN
    cmp  cmd_cylinder
    beq  L_1B99
    jmp  read_seek_error
L_1B99:
    sta  CURRENT_CYL

; Send READ DATA (MFM, EOT=R), consume two pages of non-DMA data.
seek_done:
    ldx  #$00
send_read_command:
    lda  read_command,x
    jsr  fdc_send
    bcc  L_1BA9
    jmp  read_init_error
L_1BA9:
    inx
    cpx  #$09
    bne  send_read_command
    ldx  #$00
read_page0:
    jsr  fdc_data
    bcc  L_1BB8
    jmp  read_data_error
L_1BB8:
    sta  SECTOR_BUF,x
    inx
    bne  read_page0
read_page1:
    jsr  fdc_data
    bcc  L_1BC6
    jmp  read_data_error
L_1BC6:
    sta  SECTOR_BUF_PAGE1,x
    inx
    bne  read_page1
    jsr  fdc_results
    bcc  validate_fdc_result
    jmp  read_result_error

; Accept normal termination or expected EOT without TC; reject other FDC errors.
validate_fdc_result:
    lda  FDC_ST2
    bne  read_result_error
    lda  FDC_ST1
    and  #$7F
    bne  read_result_error
    lda  FDC_ST0
    and  #$D8
    beq  read_ok
    cmp  #$40
    bne  read_result_error
    lda  FDC_ST1
    cmp  #$80
    bne  read_result_error
read_ok:
    clc
    rts
range_error:
    lda  #$05
    bra  read_error
read_init_error:
    lda  #$01
    bra  read_error
read_seek_error:
    lda  #$02
    bra  read_error
read_data_error:
    jsr  fdc_results
    lda  #$03
    bra  read_error
read_result_error:
    lda  #$04
read_error:
    sta  ERROR_CODE
    sec
    rts
.endif

.ifndef FDC_USE_BLOCK
.include "fdc_core.inc65"

; READ DATA command template, patched by CHS conversion.
read_command:
    .byte $46
cmd_drive_head:
    .byte $00
cmd_cylinder:
    .byte $00
cmd_head:
    .byte $00
cmd_sector:
    .byte $01
cmd_size:
    .byte $02
cmd_eot:
    .byte $01,$1B,$FF
.endif
msg_heading:
    .byte "P65 FLOPPY LOADER",$0D,$0A," # NAME          SIZE (HEX)",$0D,$0A,$00
msg_old_end:
    .byte "END OF DIRECTORY",$0D,$0A,$00
msg_dir:
    .byte "<DIR>",$00
msg_error:
    .byte "FDC ERROR: ",$00
.ifndef FDC_USE_BLOCK
msg_status:
    .byte "ST0 ST1 ST2 C H R N: ",$00
.endif

; Store cluster and 32-bit file size in an 8-byte menu slot.
remember_file:
    lda  MENU_COUNT
    asl  a
    asl  a
    asl  a
    tay
    ldx  ROOT_ENTRY_OFFSET
    lda  SECTOR_BUF+$1A,x
    sta  MENU_TABLE,y
    lda  SECTOR_BUF+$1B,x
    sta  MENU_TABLE+1,y
    lda  SECTOR_BUF+$1C,x
    sta  MENU_TABLE+2,y
    lda  SECTOR_BUF+$1D,x
    sta  MENU_TABLE+3,y
    lda  SECTOR_BUF+$1E,x
    sta  MENU_TABLE+4,y
    lda  SECTOR_BUF+$1F,x
    sta  MENU_TABLE+5,y
    inc  MENU_COUNT
    rts

; Menu input: one digit, zero exits; no automatic execution.
choose_file:
    lda  MENU_COUNT
    bne  L_1D41
    jmp  no_files
L_1D41:
    lda  #<msg_prompt
    ldx  #>msg_prompt
    jsr  ROM_PUTS
read_selection:
    jsr  ROM_GETC
    cmp  #$30
    bne  L_1D52
    jmp  finish
L_1D52:
    cmp  #$31
    bcc  read_selection
    sec
    sbc  #$31
    cmp  MENU_COUNT
    bcs  read_selection
    asl  a
    asl  a
    asl  a
    tax
    lda  MENU_TABLE,x
    sta  CLUSTER_LO
    lda  MENU_TABLE+1,x
    sta  CLUSTER_HI
    lda  MENU_TABLE+2,x
    sta  REMAIN_LO
    lda  MENU_TABLE+3,x
    sta  REMAIN_MID
    lda  MENU_TABLE+4,x
    sta  REMAIN_HI
    lda  MENU_TABLE+5,x
    beq  L_1D88
    jmp  bad_file
L_1D88:
    lda  REMAIN_HI
    cmp  #$09
    bcc  L_1D92
    jmp  bad_file
L_1D92:
    jsr  ROM_PUTNL

; Load nine FAT sectors to $3000-$41FF; operand high bytes self-modify.
cache_fat:
    lda  #$01
    sta  LBA_LO
    stz  LBA_HI
    lda  #$30
    sta  fat_copy_dest+2
fat_read_loop:
    jsr  read_sector
    bcc  L_1DBB
    jmp  report_error
L_1DBB:
    ldx  #$00
    lda  #$28
    sta  fat_copy_source+2
fat_copy_source:
    lda  SECTOR_BUF,x
fat_copy_dest:
    sta  FAT_CACHE,x
    inx
    bne  fat_copy_source
    inc  fat_copy_source+2
    inc  fat_copy_dest+2
    lda  fat_copy_source+2
    cmp  #$2A
    bne  fat_copy_source
    inc  LBA_LO
    lda  LBA_LO
    cmp  #$0A
    bne  fat_read_loop

; The kernel loader validates, allocates and checks the image.
    lda  #<fdc_source
    ldx  #>fdc_source
    jsr  OS_P65_LOAD
    bcs  L_load_failed
    jmp  load_complete
L_load_failed:
    jmp  load_failed

no_files:
    lda  #<msg_no_files
    ldx  #>msg_no_files
    jsr  ROM_PUTS
    jmp  finish
bad_file:
    lda  #$06
    sta  ERROR_CODE
    jmp  report_error

; Reject invalid clusters; for standard 1.44 MB FAT12 LBA = cluster + 31.
cluster_read:
    lda  CLUSTER_HI
    cmp  #$0B
    bcc  L_20F1
    bne  bad_cluster
    lda  CLUSTER_LO
    cmp  #$21
    bcs  bad_cluster
L_20F1:
    lda  CLUSTER_HI
    bne  cluster_to_lba
    lda  CLUSTER_LO
    cmp  #$02
    bcc  bad_cluster
cluster_to_lba:
    clc
    lda  CLUSTER_LO
    adc  #$1F
    sta  LBA_LO
    lda  CLUSTER_HI
    adc  #$00
    sta  LBA_HI
    jmp  read_sector
bad_cluster:
    lda  #$06
    sta  ERROR_CODE
    sec
    rts

msg_prompt:
    .byte "SELECT 1-9, 0=EXIT: ",$00
msg_no_files:
    .byte "NO P65 FILES",$0D,$0A,$00

; Retry error 04 up to 3 attempts. If LBA 1..9 fails, try matching FAT2 sector.
retry_read:
    stz  RETRY_FAT2
    lda  LBA_LO
    sta  RETRY_ORIGINAL_LBA
retry_reset_count:
    lda  #$03
    sta  RETRY_COUNT
retry_attempt:
    lda  LBA_LO
    jsr  read_sector_once_after_lda
    bcc  retry_success
    lda  ERROR_CODE
    cmp  #$04
    bne  retry_failure
    dec  RETRY_COUNT
    bne  retry_attempt
    lda  RETRY_FAT2
    bne  retry_failure
    lda  LBA_HI
    bne  retry_failure
    lda  LBA_LO
    cmp  #$01
    bcc  retry_failure
    cmp  #$0A
    bcs  retry_failure
    clc
    adc  #$09
    sta  LBA_LO
    inc  RETRY_FAT2
    bra  retry_reset_count
retry_failure:
    sec
    bra  retry_restore_lba
retry_success:
    stz  ERROR_CODE
    clc
retry_restore_lba:
    php
    lda  RETRY_ORIGINAL_LBA
    sta  LBA_LO
    plp
    rts

.ifdef FDC_USE_BLOCK
; The driver masks interrupts only for the data transfer itself.
loader_start:
    php
    cld
    jmp  block_start

block_start:
    stz  ERROR_CODE
    lda  #BLK_F_KEEP        ; the motor runs until finish
    sta  request+BLK_REQ_FLAGS
    ldx  #BLK_STATUS
    jsr  block_call
    bcc  :+
    jsr  block_error
    jmp  report_error
:
    lda  request+BLK_REQ_STATUS
    and  #BLK_ST_MEDIA
    bne  :+
    lda  #$10+BLK_ERR_NO_MEDIA
    sta  ERROR_CODE
    jmp  report_error
:
    jmp  read_boot_sector

; X = function. Calls the floppy driver with the request below.
block_call:
    lda  #<request
    ldy  #>request
    jsr  OS_IFACE_CALL
    .byte IFACE_FLOPPY, 1
    rts

; A = failure. ERROR_CODE: $04 read/CRC (retried, FAT2 fallback), $10 + other
; block errors, or MOD_ERR_* ($F0+) without a driver.
block_error:
    cmp  #$F0
    bcs  :+
    cmp  #BLK_ERR_READ
    bne  other_error
    lda  #$04
    bra  :+
other_error:
    ora  #$10
:
    sta  ERROR_CODE
    sec
    rts

request:
    .byte 0, 0              ; unit 0, status
    .dword 0                ; LBA
    .byte 1                 ; sectors
    .word SECTOR_BUF
    .byte 0                 ; flags
.else
; Interrupts stay off: the FDC polling must not be delayed.
loader_start:
    php
    cld
    sei
    jmp  fdc_initialize
.endif

; A = OS_P65_LOAD result. FDC failures also set ERROR_CODE.
load_failed:
    pha
    lda  ERROR_CODE
    beq  p65_failed
    pla
    jmp  report_error
p65_failed:
    lda  #<msg_p65_error
    ldx  #>msg_p65_error
    jsr  ROM_PUTS
    pla
    jsr  ROM_PRTBYTE
    jsr  ROM_PUTNL
    jmp  finish
load_complete:
    pha
    lda  #<msg_loaded
    ldx  #>msg_loaded
    jsr  ROM_PUTS
    lda  #<msg_xrun
    ldx  #>msg_xrun
    ldy  IMAGE_TYPE
    cpy  #$01               ; only applications can be started
    beq  :+
    lda  #<msg_module
    ldx  #>msg_module
:
    jsr  ROM_PUTS
    pla
    ora  #'0'               ; module IDs are 1-8
    jsr  ROM_PUTC
    jsr  ROM_PUTNL
    jmp  finish
msg_p65_error:
    .byte "P65 ERROR: ",$00
msg_loaded:
    .byte "CRC OK - LOADED. ",$00
msg_xrun:
    .byte "XRUN ",$00
msg_module:
    .byte "MODULE ",$00

; OS_P65_LOAD source for the selected file, read sector by sector along the
; FAT chain. The kernel validates the image and allocates its banks.
fdc_source:
    .byte $00               ; the directory size must match the header
    .word src_open, src_read, src_close

src_open:
    stz  SRC_CHUNK
    jsr  cluster_read
    bcs  :+
    lda  SECTOR_BUF+$38
    sta  IMAGE_TYPE
:
    rts

; Returns up to 128 bytes of the current sector; A=0 after the file size.
src_read:
    lda  REMAIN_LO
    ora  REMAIN_MID
    ora  REMAIN_HI
    clc
    beq  src_done
    lda  SRC_CHUNK
    cmp  #$04
    bcc  src_chunk
    jsr  next_cluster
    bcs  src_done
    stz  SRC_CHUNK
src_chunk:
    lda  SRC_CHUNK
    lsr  a
    tax
    lda  #$00
    ror  a
    sta  OS_ZP_RDSRC
    txa
    clc
    adc  #>SECTOR_BUF
    sta  OS_ZP_RDSRC+1
    inc  SRC_CHUNK
    lda  REMAIN_MID
    ora  REMAIN_HI
    bne  src_full
    lda  REMAIN_LO
    cmp  #$80
    bcc  src_take
src_full:
    lda  #$80
src_take:
    sta  SRC_LEN
    sec
    lda  REMAIN_LO
    sbc  SRC_LEN
    sta  REMAIN_LO
    lda  REMAIN_MID
    sbc  #$00
    sta  REMAIN_MID
    lda  REMAIN_HI
    sbc  #$00
    sta  REMAIN_HI
    lda  SRC_LEN
    clc
src_done:
    rts                     ; C=1 from next_cluster reports a read error

src_close:
    bcs  src_done
    clc
    rts

; FAT12 cluster chain: offset = cluster + floor(cluster/2), select 12 bits.
next_cluster:
    lda  CLUSTER_LO
    sta  TEMP_LO
    lda  CLUSTER_HI
    lsr  a
    sta  TEMP_HI
    ror  TEMP_LO
    clc
    lda  TEMP_LO
    adc  CLUSTER_LO
    sta  fat_get_low+1
    lda  TEMP_HI
    adc  CLUSTER_HI
    clc
    adc  #$30
    sta  fat_get_low+2
fat_get_low:
    lda  FAT_CACHE
    sta  TEMP_LO
    inc  fat_get_low+1
    bne  L_2014
    inc  fat_get_low+2
L_2014:
    lda  fat_get_low+1
    sta  fat_get_high+1
    lda  fat_get_low+2
    sta  fat_get_high+2
fat_get_high:
    lda  FAT_CACHE
    sta  TEMP_HI
    lda  CLUSTER_LO
    and  #$01
    beq  fat_store_cluster
    ldy  #$04
fat_odd_shift:
    lsr  TEMP_HI
    ror  TEMP_LO
    dey
    bne  fat_odd_shift
fat_store_cluster:
    lda  TEMP_LO
    sta  CLUSTER_LO
    lda  TEMP_HI
    and  #$0F
    sta  CLUSTER_HI
    jmp  cluster_read

.assert loader_entry = $1800, lderror, "loader entry moved"
