; FDC.P65: 82077AA floppy driver. Block interface $10 version 1 (kernel_api.inc)
; for drive 0, standard PC floppy media, read/write. Polled, non-DMA; initialization never
; touches the media. A capable kernel gates IRQ6 in fixed ROM; FIFO/result
; processing remains polled. Legacy kernels use masked device IRQs.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

FDC_DOR   = $C0E2
FDC_MSR   = $C0E4
FDC_FIFO  = $C0E5
FDC_CCR   = $C0E7
DOR_IDLE  = $04                 ; controller enabled, IRQ pin masked (AT mode)
DOR_MOTOR = $14                 ; drive 0 selected, motor on
FDC_IRQ_LINE = 6
DOR_IRQ = $08
; Select the native drive/media profile at build time; all variants
; export the same block interface and module identity.
.ifndef FDC_SPT
FDC_AUTO = 1
.else
FDC_AUTO = 0
.endif
.ifndef FDC_SPT
FDC_SPT = 18
.endif
.ifndef FDC_CYLINDERS
FDC_CYLINDERS = 80
.endif
.ifndef FDC_RATE
FDC_RATE = 0                    ; CCR: 0=500, 1=300, 2=250 kb/s
.endif
.ifndef FDC_DOUBLE_STEP
FDC_DOUBLE_STEP = 0
.endif
SECTORS = FDC_CYLINDERS * 2 * FDC_SPT
MAX_COUNT = 63                  ; more cannot fit below $8000
INFO_SIZE = 8

.segment "HEADER"
    .res 64

.segment "CODE"
    jmp  no_entry               ; $8040: a driver is not a program
    jmp  init                   ; $8043
    jmp  shutdown               ; $8046
    .byte 1, 2, 0               ; $8049: two exports, no requirements
    .byte IFACE_FLOPPY, 1, 0
    .addr block_call
    .byte IFACE_FDC_CONTROL, 1, 0
    .addr control_call

no_entry:
    sec
    rts

; C=1 (XLOAD reports "?INIT FAILED") when no 82077AA answers.
init:
    cld
    stz detected
    stz irq_enable
    ldx #4
@sig:
    lda OS_IRQ_SIG,x
    cmp irq_signature,x
    bne @reset
    dex
    bpl @sig
    lda #<FDC_DOR
    ldx #FDC_IRQ_LINE
    ldy #$F7
    jsr OS_IRQ_BIND
    bcs @fail
    lda #DOR_IRQ
    sta irq_enable
@reset:
    jmp reset_controller
@fail:
    sec
    rts

shutdown:
    jsr motor_off
    lda irq_enable
    beq @done
    ldx #FDC_IRQ_LINE
    jsr OS_IRQ_UNBIND
    bcs @fail
    stz irq_enable
@done:
    clc
@fail:
    rts

irq_signature: .byte "IRQD",IRQ_ABI_VERSION

; Only arm at the start of a new mechanical operation. IRQ service masks
; the pin; it never consumes FIFO or SENSE INTERRUPT STATUS results.
arm_irq:
    lda irq_enable
    beq @done
    ldx #FDC_IRQ_LINE
    jsr OS_IRQ_TAKE
    lda FDC_DOR
    ora #DOR_IRQ
    sta FDC_DOR
@done:
    rts

; X = function, A/Y = request. C=0, A=0; C=1, A = BLK_ERR_*.
block_call:
    php
    cld
    jsr  dispatch
    bcs  @failed
    plp
    clc
    lda  #0
    rts
@failed:
    plp
    sec
    rts

dispatch:
    cpy  #$02
    bcc  bad_request
    cpy  #$7F
    bcc  @copy
    bne  bad_request
    cmp  #<($8000-BLK_REQ_SIZE+1)
    bcs  bad_request
@copy:
    sta  OS_ZP_OSPTR
    sty  OS_ZP_OSPTR+1
    sta  req_addr
    sty  req_addr+1
    ldy  #BLK_REQ_SIZE-1
:
    lda  (OS_ZP_OSPTR),y
    sta  request,y
    dey
    bpl  :-
    cpx  #BLK_RESET+1
    bcs  bad_request
    lda  request+BLK_REQ_UNIT
    beq  :+
    lda  #BLK_ERR_ABSENT
    sec
    rts
:
    txa
    asl  a
    tax
    jsr  @jump
.if FDC_AUTO
    bcc :+
    cmp #BLK_ERR_NO_MEDIA
    beq @invalidate
    cmp #BLK_ERR_TIMEOUT
    bne @restore_error
@invalidate:
    stz detected
@restore_error:
    sec
:
.endif
    php
    pha
    lda  request+BLK_REQ_FLAGS
    and  #BLK_F_KEEP
    bne  :+
    jsr  motor_off
:
    pla
    plp
    rts
@jump:
    jmp  (functions,x)

functions:
    .addr do_info, do_read, do_write, do_status, do_reset

bad_request:
    lda  #BLK_ERR_REQUEST
    sec
    rts

do_info:
    lda  request+BLK_REQ_BUFFER+1
    cmp  #$02
    bcc  bad_request
    cmp  #$7F
    bcc  :+
    bne  bad_request
    lda  request+BLK_REQ_BUFFER
    cmp  #<($8000-INFO_SIZE+1)
    bcs  bad_request
:
.if FDC_AUTO
    lda detected
    bne :+
    lda #BLK_ERR_NO_MEDIA
    sec
    rts
:
.endif
    lda  request+BLK_REQ_BUFFER
    sta  OS_ZP_OSPTR
    lda  request+BLK_REQ_BUFFER+1
    sta  OS_ZP_OSPTR+1
    ldy  #INFO_SIZE-1
:
    lda  info,y
    sta  (OS_ZP_OSPTR),y
    dey
    bpl  :-
    clc
    rts
info:
    .word 512
    .dword SECTORS
    .byte BLK_INFO_REMOVABLE | FDC_DOUBLE_STEP, 0
.assert * - info = INFO_SIZE, error, "info size"

do_reset:
.if FDC_AUTO
    jsr check_change
.endif
    jsr  reset_controller
    bcs  :+
    jmp  prepare
:
    lda  #BLK_ERR_TIMEOUT
    rts

; Ready, media present and write protect, written to the request.
do_status:
.if FDC_AUTO
    jsr check_change
    lda detected
    bne :+
    jsr detect_profile
    bcc :+
    cmp #BLK_ERR_NO_MEDIA
    bne @done
    lda #BLK_ST_READY
    jmp @store
:
.endif
    jsr  prepare
    bcs  @done
    lda  #$04                   ; SENSE DRIVE STATUS
    jsr  send
    bcs  @done
    lda  #0
    jsr  send
    bcs  @done
    jsr  fdc_result
    jcs  timeout
    sta  st3
    lda  #0
    jsr  probe_id
    bcs  @done
    bit  st3
    bvc  @store
    cmp  #BLK_ST_READY | BLK_ST_MEDIA
    bne  @store
    ora  #BLK_ST_WP
@store:
    pha
    lda req_addr
    sta OS_ZP_OSPTR
    lda req_addr+1
    sta OS_ZP_OSPTR+1
    pla
    ldy  #BLK_REQ_STATUS
    sta  (OS_ZP_OSPTR),y
    clc
@done:
    rts

; A = head/drive select. C=0, A=READY or READY|MEDIA.
; READ ID is the same non-destructive media probe for STATUS and failed I/O.
; No readable ID (including no index pulses) means media unavailable; FDC
; cannot reliably tell a blank/unreadable track from an empty drive.
probe_id:
    sta  probe_head
    lda  #$4A
    jsr  send
    bcs  @done
    lda  probe_head
    jsr  send
    bcs  @done
    jsr  wait_long
    bcc  @result
    jsr  reset_controller
    jcs  timeout
    bra  @missing
@result:
    jsr  fdc_results
    jcs  timeout
    lda  status
    and  #$C8                   ; IC and not-ready
    bne  @missing
    lda  status+1
    ora  status+2
    bne  @missing
    lda  #BLK_ST_READY | BLK_ST_MEDIA
    clc
    rts
@missing:
    lda  #BLK_ST_READY
    clc
@done:
    rts

; A = default read/write error. Keep genuine CRC/overrun/sector errors
; distinct from unavailable media and write protection. Controllers can
; return several kinds of abnormal results for empty/unreadable media.
; Re-probe the actual head after any failed transfer: a readable ID
; preserves the original error, an unavailable ID reports media error.
classify_sector_error:
    sta  sector_error
    lda  status
    and  #$08                   ; ST0 NR
    bne  @missing
    lda  sector_error
    cmp  #BLK_ERR_WRITE
    bne  @check_id
    lda  status+1
    and  #$02                   ; ST1 NW: write protected
    beq  @check_id
    lda  #BLK_ERR_PROTECTED      ; confirm that a medium actually exists
    sta  sector_error
@check_id:
    lda  command+1
    jsr  probe_id
    bcs  @done                 ; preserve real controller timeout
    and  #BLK_ST_MEDIA
    beq  @missing
@default:
    lda  sector_error
    sec
@done:
    rts
@missing:
    lda  #BLK_ERR_NO_MEDIA
    sec
    rts

timeout:
    lda  fmt_phase
    beq  :+
    jsr  fmt_capture            ; preserve evidence before resetting hardware
:
    jsr  reset_controller
    lda  #BLK_ERR_TIMEOUT
    sec
    rts

do_read:
    lda  #$46
    bra  transfer
do_write:
    lda #$45
transfer:
    sta requested_cmd

    ldx  request+BLK_REQ_COUNT
    jeq  bad_request
    cpx  #MAX_COUNT+1
    jcs  bad_request
    lda  request+BLK_REQ_BUFFER+1
    cmp  #$02
    jcc  bad_request
    txa
    asl  a
    adc  request+BLK_REQ_BUFFER+1   ; C=0: count < 128
    cmp  #$80
    bcc  :+
    jne  bad_request
    lda  request+BLK_REQ_BUFFER
    jne  bad_request
:
    lda  request+BLK_REQ_LBA+2
    ora  request+BLK_REQ_LBA+3
    jne  @range
.if FDC_AUTO
    lda requested_cmd
    cmp #$46
    bne @change
    lda request+BLK_REQ_LBA
    ora request+BLK_REQ_LBA+1
    bne @change
    lda motor
    beq @detect
    jsr check_change
    lda detected
    bne @selected
@detect:
    jsr detect_profile
    jcs @done
    bra @selected
@change:
    jsr check_change
@selected:
    lda detected
    bne :+
    lda #BLK_ERR_NO_MEDIA
    sec
    rts
:
.endif
    lda requested_cmd
    sta command
    cmp #$45
    bne :+
    lda step_mode
    beq :+
    lda #BLK_ERR_PROTECTED
    sec
    rts
:
    clc
    lda  request+BLK_REQ_LBA
    sta  lba
    adc  request+BLK_REQ_COUNT
    tax
    lda  request+BLK_REQ_LBA+1
    sta  lba+1
    adc  #0
    bcs  @range
    cmp  info+3
    bcc  :+
    bne  @range
    cpx  info+2
    beq  :+
    bcs  @range
:
    lda  request+BLK_REQ_BUFFER
    sta  buffer
    lda  request+BLK_REQ_BUFFER+1
    sta  buffer+1
@sector:
    jsr  read_sector
    bcs  @done
    inc  lba
    bne  :+
    inc  lba+1
:
    inc  buffer+1
    inc  buffer+1
    dec  request+BLK_REQ_COUNT
    bne  @sector
    clc
@done:
    rts
@range:
    lda  #BLK_ERR_RANGE
    sec
    rts

; One sector at lba into buffer; CRC errors are retried after recalibrating.
read_sector:
    lda  #3
    sta  tries
@again:
    jsr  prepare
    bcs  @done
    lda  command
    cmp  #$45
    beq  @write
    jsr  read_once
    bcc  @done
    cmp  #BLK_ERR_READ
    bne  @fail
    dec  tries
    beq  @fail
    stz  calibrated
    bra  @again
@fail:
    sec
@done:
    rts
@write:
    jmp  write_once

read_once:
    jsr  chs
    jsr  seek
    jcs  @done
    ldx  #0
:
    lda  command,x
    jsr  send
    jcs  @done
    inx
    cpx  #9
    bne  :-
    lda  buffer
    sta  @store0+1
    sta  @store1+1
    lda  buffer+1
    sta  @store0+2
    inc  a
    sta  @store1+2
    jsr  wait_long
    jcs  @no_data
    cmp  #$C0
    beq  @results               ; the command failed before any data
    php
    sei                         ; a sector arrives in about 8 ms
    ldx  #0
@page0:
    ldy  #0
@wait0:
    lda  FDC_MSR
    and  #$E0
    cmp  #$E0
    beq  @byte0
    cmp  #$C0
    beq  @short
    dey
    bne  @wait0
    bra  @short
@byte0:
    lda  FDC_FIFO
@store0:
    sta  $FFFF,x
    inx
    bne  @page0
@page1:
    ldy  #0
@wait1:
    lda  FDC_MSR
    and  #$E0
    cmp  #$E0
    beq  @byte1
    cmp  #$C0
    beq  @short
    dey
    bne  @wait1
    bra  @short
@byte1:
    lda  FDC_FIFO
@store1:
    sta  $FFFF,x
    inx
    bne  @page1
    plp
    jsr  fdc_results
    jcs  timeout
    lda  status+2               ; ST2
    bne  @bad
    lda  status+1               ; ST1
    and  #$7F
    bne  @bad
    lda  status
    and  #$D8
    beq  @ok
    cmp  #$40                   ; no TC: abnormal end at end of cylinder
    bne  @bad
    lda  status+1
    cmp  #$80
    bne  @bad
@ok:
    clc
@done:
    rts
@short:
    plp
    lda  FDC_MSR
    and  #$E0
    cmp  #$C0
    jne  timeout
@results:
    jsr  fdc_results
    jcs  timeout
@bad:
    lda  #BLK_ERR_READ
    jmp  classify_sector_error
@no_data:                       ; no index pulses: no media
    jsr  reset_controller
    bcs  :+
    lda  #BLK_ERR_NO_MEDIA
    sec
    rts
:
    lda  #BLK_ERR_TIMEOUT
    sec
    rts

; Wait up to about 1.5 s at 4 MHz for the execution or result phase.
; C=0: A = MSR & $E0. Preserves X.
wait_long:
    lda  #5
    sta  TIMEOUT_HI
    stz  wait_mid
    ldy  #0
@loop:
    lda  FDC_MSR
    and  #$E0
    cmp  #$E0
    beq  @done
    cmp  #$C0
    beq  @done
    dey
    bne  @loop
    dec  wait_mid
    bne  @loop
    dec  TIMEOUT_HI
    bne  @loop
    sec
    rts
@done:
    clc
    rts

; Separate WRITE DATA path so the hardware-proven read timing and
; READ ID/status wait state remain unchanged. No retry after a write error.
write_once:
    stz  fmt_write_offset
    lda  #1                     ; seek / send command
    sta  fmt_write_stage
    jsr  chs
    jsr  seek
    jcs  @done
    lda  buffer
    sta  @load0+1
    sta  @load1+1
    lda  buffer+1
    sta  @load0+2
    inc  a
    sta  @load1+2
    ldx  #0
:
    lda  command,x
    jsr  send
    jcs  @done
    inx
    cpx  #9
    bne  :-
    lda  #2                     ; wait for initial FIFO request
    sta  fmt_write_stage
    jsr  wait_write
    jcs  @no_data
    cmp  #$C0
    jeq  @results
    php
    sei
    lda  #3                     ; first 256 bytes
    sta  fmt_write_stage
    ldx  #0
@page0:
    ldy  #0
@wait0:
    lda  FDC_MSR
    and  #$E0
    cmp  #$A0
    beq  @byte0
    cmp  #$C0
    jeq  @short
    dey
    bne  @wait0
    ; In non-DMA mode the controller can accept initial bytes before
    ; the sector arrives, then deassert RQM while its FIFO is full.
    ; Allow up to ~2 revolutions ONLY during the initial FIFO prefill.
    cpx  #$20
    bcs  @short
    jsr  wait_write_prefill
    bcs  @short
    cmp  #$A0
    beq  @byte0
    bra  @short
@byte0:
@load0:
    lda  $FFFF,x
    sta  FDC_FIFO
    inx
    bne  @page0
    lda  #4                     ; second 256 bytes
    sta  fmt_write_stage
@page1:
    ldy  #0
@wait1:
    lda  FDC_MSR
    and  #$E0
    cmp  #$A0
    beq  @byte1
    cmp  #$C0
    beq  @short
    dey
    bne  @wait1
    bra  @short
@byte1:
@load1:
    lda  $FFFF,x
    sta  FDC_FIFO
    inx
    bne  @page1
    plp
    lda  #5                     ; result phase after 512 bytes
    sta  fmt_write_stage
    jsr  fdc_results
    jcs  timeout
    lda  status+2
    bne  @bad
    lda  status+1
    and  #$7F
    bne  @bad
    lda  status
    and  #$D8
    beq  @ok
    cmp  #$40
    bne  @bad
    lda  status+1
    cmp  #$80
    bne  @bad
@ok:
    clc
@done:
    rts
@short:
    stx  fmt_write_offset
    plp
    lda  FDC_MSR
    and  #$E0
    cmp  #$C0
    jne  timeout
@results:
    jsr  fdc_results
    jcs  timeout
@bad:
    lda  #BLK_ERR_WRITE
    jmp  classify_sector_error
@no_data:
    lda  fmt_phase
    beq  :+
    jsr  fmt_capture
:
    jsr  reset_controller
    bcs  :+
    lda  #BLK_ERR_NO_MEDIA
    sec
    rts
:
    lda  #BLK_ERR_TIMEOUT
    sec
    rts

; Longer initial FIFO refill wait, bounded even if hardware stalls.
wait_write_prefill:
    lda  #2
    bra  wait_write_count
wait_write:
    lda  #5
wait_write_count:
    sta  TIMEOUT_HI
    stz  wait_mid
    ldy  #0
@loop:
    lda  FDC_MSR
    and  #$E0
    cmp  #$A0
    beq  @done
    cmp  #$C0
    beq  @done
    dey
    bne  @loop
    dec  wait_mid
    bne  @loop
    dec  TIMEOUT_HI
    bne  @loop
    sec
    rts
@done:
    clc
    rts

; Command byte; a controller that does not take it is reset. C=1, A=BLK_ERR_*.
send:
    jsr  fdc_send
    bcs  :+
    rts
:
    jmp  timeout

; C=1: not an 82077AA. Leaves the motor off and the head position unknown.
reset_controller:
    stz  calibrated
    stz  motor
    stz  FDC_DOR
    lda  #1
    jsr  delay
    lda  #DOR_IDLE
    ora  irq_enable
    sta  FDC_DOR
    lda  media_rate
    sta  FDC_CCR
    lda  #1
    jsr  delay
    ldx  #4
@drain:
    lda  #$08                   ; SENSE INTERRUPT STATUS
    jsr  fdc_send
    bcs  @fail
    jsr  fdc_result
    bcs  @fail
    cmp  #$80
    beq  @version
    jsr  fdc_result
    bcs  @fail
    dex
    bne  @drain
@version:
    lda  #$10                   ; VERSION: $90 = 82077AA
    jsr  fdc_send
    bcs  @fail
    jsr  fdc_result
    bcs  @fail
    cmp  #$90
    bne  @fail
    ldx  #0
@config:
    lda  fdc_config_bytes,x
    jsr  fdc_send
    bcs  @fail
    inx
    cpx  #7
    bne  @config
    jsr  motor_off               ; leave controller IRQ masked while idle
    clc
    rts
@fail:
    jsr  motor_off
    sec
    rts

motor_off:
    lda  #DOR_IDLE
    sta  FDC_DOR
    stz  motor
    rts

; Select/spin up the motor without stepping (DIR must be sampled first).
motor_on:
    lda  motor
    bne  @done
    lda  #DOR_MOTOR
    sta  FDC_DOR
    lda  #8
    jsr  delay
    inc  motor
@done:
    rts

; Motor running and head position known. C=1, A = BLK_ERR_TIMEOUT.
prepare:
    jsr motor_on
    lda calibrated
    bne @done
    jsr arm_irq
    lda  #$07                   ; RECALIBRATE
    jsr  send
    bcs  @exit
    lda  #0
    jsr  send
    bcs  @exit
    lda  #$0C
    jsr  delay
    jsr  sense_seek
    jcs  timeout
    cmp  #0
    jne  timeout
    stz  cylinder
    inc  calibrated
@done:
    clc
@exit:
    rts

; C=0: A = present cylinder after a completed seek.
sense_seek:
    lda  #$08
    jsr  fdc_send
    bcs  @done
    jsr  fdc_result
    bcs  @done
    and  #$F8
    cmp  #$20
    bne  @fail
    jmp  fdc_result
@fail:
    sec
@done:
    rts

; lba -> command cylinder, head, sector.
chs:
    lda  lba
    ldx  lba+1
    ldy  #0                     ; cylinder
@cylinder:
    cpx  #0
    bne  :+
    cmp  sectors_cyl
    bcc  @head
:
    sec
    sbc  sectors_cyl
    bcs  :+
    dex
:
    iny
    bra  @cylinder
@head:
    sty  command+2
    ldx  #0
    cmp  sectors_track
    bcc  :+
    sbc  sectors_track
    inx
:
    inc  a
    sta  command+4
    sta  command+6              ; EOT = this sector
    stx  command+3
    txa
    asl  a
    asl  a
    sta  command+1              ; head, drive 0
    rts

seek:
    lda  command+2
    ldx  step_mode
    beq :+
    asl  a
:
    sta  seek_target
    cmp  cylinder
    beq  @done
    jsr  arm_irq
    lda  #$0F
    jsr  send
    bcs  @exit
    lda  command+1
    jsr  send
    bcs  @exit
    lda  seek_target
    jsr  send
    bcs  @exit
    lda  #$06
    jsr  delay
    jsr  sense_seek
    jcs  timeout
    cmp  seek_target
    jne  timeout
    sta  cylinder
@done:
    clc
@exit:
    rts

.include "fdc_core.inc65"

command:                        ; READ DATA, MFM
    .byte $46, $00, $00, $00, $00, $02, $00
.if FDC_SPT = 9
    .byte $2A, $FF
.else
    .byte $1B, $FF
.endif
request:    .res BLK_REQ_SIZE
req_addr: .word 0
requested_cmd: .byte 0
media_rate: .byte FDC_RATE
sectors_track: .byte FDC_SPT
sectors_cyl: .byte 2*FDC_SPT
step_mode: .byte FDC_DOUBLE_STEP
detected: .byte 0
irq_enable: .byte 0

status      = FDC_ST0
FDC_ST0:    .res 7              ; ST0 ST1 ST2 C H R N
st3:        .res 1
probe_head: .res 1
sector_error: .res 1
TIMEOUT_HI: .res 1
wait_mid:   .res 1
motor:      .res 1
calibrated: .res 1
cylinder:   .res 1
seek_target: .res 1
lba:        .res 2
buffer:     .res 2
tries:      .res 1

.include "fdc_media.inc65"
.include "fdc_format.inc65"

.scope raw_diag
.include "fdcinfo_core.inc65"
.endscope
