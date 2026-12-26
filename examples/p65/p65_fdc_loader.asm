; Project65 / AppartusOS - standalone floppy P65 loader R4
; W65C02, reconstructed from the delivered R3 Intel HEX, annotated.
; R4: a new load replaces the previous P65 program instead of failing with 07.
; Linked at $1800. No disk writes.
; Public entries: loader_entry=$1800, run_entry=$2200.
.setcpu "65C02"
.segment "CODE"

OS_PTR_LO              = $0042
OS_PTR_HI              = $0043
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
BANK_CAPACITY          = $2A26
SAVED_BANK             = $2A27
IMAGE_BANKS            = $2A28
ENTRY_BANK             = $2A29
ENTRY_LO               = $2A2A
ENTRY_HI               = $2A2B
CLAIMED_BANKS          = $2A2C
COPY_BANK              = $2A2D
FIRST_SECTOR           = $2A2E
EXPECTED_CRC           = $2A30
CRC_ACC                = $2A34
TEMP_LO                = $2A38
TEMP_HI                = $2A39
RETRY_COUNT            = $2A3A
RETRY_ORIGINAL_LBA     = $2A3B
RETRY_FAT2             = $2A3C
LOADED_MAGIC0          = $2A3D
LOADED_MAGIC1          = $2A3E
MENU_TABLE             = $2B00
FAT_CACHE              = $3000
EXRAM_WINDOW           = $8000
FDC_DOR                = $C0E2
FDC_MSR                = $C0E4
FDC_FIFO               = $C0E5
FDC_CCR                = $C0E7
ROM_PUTC               = $FF09
ROM_PUTS               = $FF0C
ROM_GETC               = $FF0F
ROM_PUTNL              = $FF15
ROM_PRTBYTE            = $FF1B
OS_EXRAM_SELECT        = $FF78
OS_EXRAM_BANK          = $FF7B
OS_BANK_CALL           = $FF7E
OS_EXRAM_INFO          = $FF87
OS_BANK_FREE           = $FF8D
OS_BANK_CLAIM          = $FF90
OS_BANK_COUNT          = $FF93


; Public loader entry: GO 1800. R3 clears the loaded marker before any I/O.
loader_entry:
    jmp  loader_reset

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

; Send one command byte; carry set on timeout. X preserved.
fdc_send:
    pha
    stz  TIMEOUT_HI
    ldy  #$00
wait_send:
    lda  FDC_MSR
    and  #$C0
    cmp  #$80
    beq  send_ready
    dey
    bne  wait_send
    dec  TIMEOUT_HI
    bne  wait_send
    pla
    sec
    rts
send_ready:
    pla
    sta  FDC_FIFO
    clc
    rts

; Read result-phase byte, not execution data.
fdc_result:
    stz  TIMEOUT_HI
    ldy  #$00
wait_result:
    lda  FDC_MSR
    and  #$E0
    cmp  #$C0
    beq  result_ready
    dey
    bne  wait_result
    dec  TIMEOUT_HI
    bne  wait_result
    sec
    rts
result_ready:
    lda  FDC_FIFO
    clc
    rts

; Read execution-phase byte. Do not consume result if execution ended.
fdc_data:
    stz  TIMEOUT_HI
    ldy  #$00
wait_data:
    lda  FDC_MSR
    and  #$E0
    cmp  #$E0
    beq  data_ready
    cmp  #$C0
    beq  data_timeout
    dey
    bne  wait_data
    dec  TIMEOUT_HI
    bne  wait_data
data_timeout:
    sec
    rts
data_ready:
    lda  FDC_FIFO
    clc
    rts
fdc_results:
    ldx  #$00
result_loop:
    jsr  fdc_result
    bcs  L_1C7C
    sta  FDC_ST0,x
    inx
    cpx  #$07
    bne  result_loop
    clc
L_1C7C:
    rts

; Approx. 82 ms per A unit at 4 MHz.
delay:
    ldx  #$00
delay_middle:
    ldy  #$00
delay_inner:
    dey
    bne  delay_inner
    dex
    bne  delay_middle
    dec  a
    bne  delay
    rts

; CONFIGURE followed by SPECIFY: FIFO and non-DMA mode.
fdc_config_bytes:
    .byte $13,$00,$17,$00,$03,$DF,$03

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
msg_heading:
    .byte "P65 FLOPPY LOADER",$0D,$0A," # NAME          SIZE (HEX)",$0D,$0A,$00
msg_old_end:
    .byte "END OF DIRECTORY",$0D,$0A,$00
msg_dir:
    .byte "<DIR>",$00
msg_error:
    .byte "FDC ERROR: ",$00
msg_status:
    .byte "ST0 ST1 ST2 C H R N: ",$00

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
probe_exram:
    jsr  OS_EXRAM_INFO
    bcs  L_1D9D
    jmp  no_exram
L_1D9D:
    sta  BANK_CAPACITY
    jsr  OS_EXRAM_BANK
    sta  SAVED_BANK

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
read_first_cluster:
    jsr  cluster_read
    bcc  validate_header
    jmp  report_error

; Validate P65C header, size, bank count, entry range and supported requirements.
validate_header:
    ldx  #$00
check_magic:
    lda  SECTOR_BUF,x
    cmp  p65_magic,x
    beq  L_1DF7
    jmp  bad_file
L_1DF7:
    inx
    cpx  #$07
    bne  check_magic
    lda  SECTOR_BUF+$07
    bne  L_1E04
    jmp  bad_file
L_1E04:
    cmp  BANK_CAPACITY
    bcc  L_1E11
    bne  L_1E0E
    jmp  L_1E11
L_1E0E:
    jmp  no_exram
L_1E11:
    sta  IMAGE_BANKS
    lda  SECTOR_BUF+$08
    cmp  REMAIN_LO
    beq  L_1E1F
    jmp  bad_file
L_1E1F:
    lda  SECTOR_BUF+$09
    cmp  REMAIN_MID
    beq  L_1E2A
    jmp  bad_file
L_1E2A:
    lda  SECTOR_BUF+$0A
    cmp  REMAIN_HI
    beq  L_1E35
    jmp  bad_file
L_1E35:
    lda  SECTOR_BUF+$0B
    beq  L_1E3D
    jmp  bad_file
L_1E3D:
    lda  REMAIN_MID
    ora  REMAIN_HI
    bne  check_bank_count
    lda  REMAIN_LO
    cmp  #$41
    bcs  check_bank_count
    jmp  bad_file
check_bank_count:
    sec
    lda  REMAIN_LO
    sbc  #$01
    lda  REMAIN_MID
    sbc  #$00
    sta  TEMP_LO
    lda  REMAIN_HI
    sbc  #$00
    cmp  #$08
    bcc  L_1E69
    jmp  bad_file
L_1E69:
    asl  a
    asl  a
    sta  TEMP_HI
    lda  TEMP_LO
    lsr  a
    lsr  a
    lsr  a
    lsr  a
    lsr  a
    lsr  a
    ora  TEMP_HI
    inc  a
    cmp  IMAGE_BANKS
    beq  check_entry_bank
    jmp  bad_file
check_entry_bank:
    lda  SECTOR_BUF+$0C
    cmp  IMAGE_BANKS
    bcc  L_1E8E
    jmp  bad_file
L_1E8E:
    sta  ENTRY_BANK
    lda  SECTOR_BUF+$0D
    sta  ENTRY_LO
    lda  SECTOR_BUF+$0E
    sta  ENTRY_HI
    cmp  #$80
    bcs  L_1EA4
    jmp  bad_file
L_1EA4:
    cmp  #$C0
    bcc  L_1EAB
    jmp  bad_file
L_1EAB:
    lda  ENTRY_BANK
    bne  check_entry_offset
    lda  ENTRY_HI
    cmp  #$80
    bne  check_entry_offset
    lda  ENTRY_LO
    cmp  #$40
    bcs  check_entry_offset
    jmp  bad_file
check_entry_offset:
    lda  ENTRY_BANK
    lsr  a
    lsr  a
    sta  TEMP_HI
    lda  ENTRY_BANK
    and  #$03
    asl  a
    asl  a
    asl  a
    asl  a
    asl  a
    asl  a
    sta  TEMP_LO
    lda  ENTRY_HI
    and  #$3F
    ora  TEMP_LO
    sta  TEMP_LO
    lda  ENTRY_LO
    cmp  REMAIN_LO
    lda  TEMP_LO
    sbc  REMAIN_MID
    lda  TEMP_HI
    sbc  REMAIN_HI
    bcc  check_abi
    jmp  bad_file
check_abi:
    lda  SECTOR_BUF+$0F
    cmp  #$02
    bcc  check_hardware
    jmp  bad_file

; Hardware mask supports EXRAM/PicoVGA bits only; actual PicoVGA presence not probed.
check_hardware:
    lda  SECTOR_BUF+$14
    and  #$FC
    beq  L_1F0D
    jmp  bad_file
L_1F0D:
    lda  SECTOR_BUF+$15
    ora  SECTOR_BUF+$16
    ora  SECTOR_BUF+$17
    beq  L_1F1B
    jmp  bad_file
L_1F1B:
    ldx  #$00
crc_init:
    lda  SECTOR_BUF+$10,x
    sta  EXPECTED_CRC,x
    lda  #$FF
    sta  CRC_ACC,x
    inx
    cpx  #$04
    bne  crc_init
    stz  CLAIMED_BANKS

; Replace the previous P65 program (also the XLOADed FDC.P65 itself), as XLOAD
; does. Banks of other owners are left alone; OS_BANK_FREE refuses them.
    ldx  BANK_CAPACITY
free_old_bank:
    dex
    lda  #$02
    jsr  OS_BANK_FREE
    txa
    bne  free_old_bank

; Reserve banks 0..n-1 as P65 owner $02; never overwrite a failed claim.
claim_bank:
    ldx  CLAIMED_BANKS
    lda  #$02
    jsr  OS_BANK_CLAIM
    bcc  L_1F3D
    jmp  claim_error
L_1F3D:
    inc  CLAIMED_BANKS
    lda  CLAIMED_BANKS
    cmp  IMAGE_BANKS
    bne  claim_bank
    stz  COPY_BANK
    lda  #$00
    jsr  OS_EXRAM_SELECT
    bcc  L_1F55
    jmp  load_error
L_1F55:
    lda  #$80
    sta  image_copy_dest+2
    lda  #$01
    sta  FIRST_SECTOR

; Copy file data to EXRAM, update CRC; header CRC bytes are treated as zero.
copy_sector:
    lda  #$28
    sta  image_copy_source+2
    ldx  #$00
image_copy_source:
    lda  SECTOR_BUF,x
image_copy_dest:
    sta  EXRAM_WINDOW,x
    pha
    lda  FIRST_SECTOR
    beq  crc_actual_byte
    lda  image_copy_source+2
    cmp  #$28
    bne  crc_actual_byte
    cpx  #$10
    bcc  crc_actual_byte
    cpx  #$14
    bcs  crc_actual_byte
    pla
    lda  #$00
    bra  update_crc
crc_actual_byte:
    pla
update_crc:
    jsr  crc32_byte
    lda  REMAIN_LO
    bne  decrement_remaining
    lda  REMAIN_MID
    bne  L_1F97
    dec  REMAIN_HI
L_1F97:
    dec  REMAIN_MID
decrement_remaining:
    dec  REMAIN_LO
    lda  REMAIN_LO
    ora  REMAIN_MID
    ora  REMAIN_HI
    bne  L_1FAB
    jmp  check_image_crc
L_1FAB:
    inx
    beq  L_1FB1
    jmp  image_copy_source
L_1FB1:
    inc  image_copy_dest+2
    lda  image_copy_dest+2
    cmp  #$C0
    bne  advance_source_page
    lda  #$80
    sta  image_copy_dest+2
    inc  COPY_BANK
    lda  COPY_BANK
    jsr  OS_EXRAM_SELECT
    bcc  L_1FCE
    jmp  load_error
L_1FCE:
    ldx  #$00
advance_source_page:
    inc  image_copy_source+2
    lda  image_copy_source+2
    cmp  #$2A
    beq  fat_next_cluster
    jmp  image_copy_source

; FAT12 cluster chain: offset = cluster + floor(cluster/2), select 12 bits.
fat_next_cluster:
    stz  FIRST_SECTOR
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
    jsr  cluster_read
    bcc  L_204E
    jmp  load_error
L_204E:
    jmp  copy_sector

; Finalize reflected CRC32, compare expected bytes; R3 returns without running.
check_image_crc:
    ldx  #$00
crc_compare_loop:
    lda  CRC_ACC,x
    eor  #$FF
    cmp  EXPECTED_CRC,x
    beq  L_2060
    jmp  crc_error
L_2060:
    inx
    cpx  #$04
    bne  crc_compare_loop
    jmp  load_complete

crc_error:
    lda  #$08
    bra  release_claimed_banks
claim_error:
    lda  #$07
    bra  release_claimed_banks
load_error:
    lda  ERROR_CODE
    bne  release_claimed_banks
    lda  #$06

; On failure release only successfully claimed banks and restore bank selection.
release_claimed_banks:
    sta  ERROR_CODE
    lda  CLAIMED_BANKS
    beq  restore_bank
    dec  CLAIMED_BANKS
    ldx  CLAIMED_BANKS
    lda  #$02
    jsr  OS_BANK_FREE
    bra  release_loop
release_loop:
    lda  CLAIMED_BANKS
    bne  L_20B5
    bra  restore_bank
L_20B5:
    dec  CLAIMED_BANKS
    ldx  CLAIMED_BANKS
    lda  #$02
    jsr  OS_BANK_FREE
    bra  release_loop
restore_bank:
    lda  SAVED_BANK
    jsr  OS_EXRAM_SELECT
    jmp  report_error
no_files:
    lda  #<msg_no_files
    ldx  #>msg_no_files
    jsr  ROM_PUTS
    jmp  finish
no_exram:
    lda  #$07
    bra  file_error
bad_file:
    lda  #$06
file_error:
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

; CRC-32/ISO-HDLC, reflected polynomial $EDB88320.
crc32_byte:
    eor  CRC_ACC
    sta  CRC_ACC
    ldy  #$08
crc_bit:
    lsr  CRC_ACC+3
    ror  CRC_ACC+2
    ror  CRC_ACC+1
    ror  CRC_ACC
    bcc  crc_next_bit
    lda  CRC_ACC
    eor  #$20
    sta  CRC_ACC
    lda  CRC_ACC+1
    eor  #$83
    sta  CRC_ACC+1
    lda  CRC_ACC+2
    eor  #$B8
    sta  CRC_ACC+2
    lda  CRC_ACC+3
    eor  #$ED
    sta  CRC_ACC+3
crc_next_bit:
    dey
    bne  crc_bit
    rts
p65_magic:
    .byte $50,$36,$35,$43,$01,$40,$00
msg_prompt:
    .byte "SELECT 1-9, 0=EXIT: ",$00
msg_old_run:
    .byte "CRC OK - RUNNING. XDEL AFTER RETURN.",$0D,$0A,$00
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

; Pad to keep manual execution entry fixed at $2200.
    .res $2200 - $1800 - (* - loader_entry), $EA

; Public manual run entry: GO 2200. Marker, EXRAM and owner count must match.
run_entry:
    php
    cld
    lda  LOADED_MAGIC0
    cmp  #$A5
    bne  not_loaded
    lda  LOADED_MAGIC1
    cmp  #$5A
    bne  not_loaded
    jsr  OS_EXRAM_INFO
    bcc  not_loaded
    cmp  IMAGE_BANKS
    bcc  not_loaded
    lda  #$02
    jsr  OS_BANK_COUNT
    bcs  not_loaded
    cmp  IMAGE_BANKS
    bne  not_loaded
    lda  ENTRY_LO
    sta  a:OS_PTR_LO
    lda  ENTRY_HI
    sta  a:OS_PTR_HI
    lda  ENTRY_BANK
    plp
    jmp  OS_BANK_CALL
not_loaded:
    lda  #<msg_not_loaded
    ldx  #>msg_not_loaded
    jsr  ROM_PUTS
    plp
    rts

; Invalidate old loaded marker before jumping to FDC initialization.
loader_reset:
    stz  LOADED_MAGIC0
    stz  LOADED_MAGIC1
    php
    cld
    sei
    jmp  fdc_initialize

; Successful load: stop motor, restore prior bank, print message, mark resident, RTS.
load_complete:
    lda  #$0C
    sta  FDC_DOR
    lda  SAVED_BANK
    jsr  OS_EXRAM_SELECT
    lda  #<msg_loaded
    ldx  #>msg_loaded
    jsr  ROM_PUTS
    lda  #$A5
    sta  LOADED_MAGIC0
    lda  #$5A
    sta  LOADED_MAGIC1
    plp
    rts
msg_not_loaded:
    .byte "NO LOADED P65 / EXRAM NOT READY",$0D,$0A,$00
msg_loaded:
    .byte "CRC OK - P65 LOADED. GO 2200 TO RUN.",$0D,$0A,$00

.assert loader_entry = $1800, lderror, "loader entry moved"
.assert run_entry = $2200, lderror, "run entry moved"
