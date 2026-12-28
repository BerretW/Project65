; Standalone read-only 82077AA diagnostic, drive 0. No filesystem/driver required.
; All values are hexadecimal except the data-rate labels.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

FDC_DOR = $C0E2
FDC_MSR = $C0E4
FDC_FIFO = $C0E5
FDC_CCR = $C0E7
DOR_IDLE = $0C
DOR_MOTOR = $1C

.segment "HEADER"
    .res 64
.segment "CODE"
    jmp start

start:
    cld
    OS_PRINTLN title
    lda #IFACE_FLOPPY
    ldy #1
    jsr OS_IFACE_FIND
    bcs :+
    OS_PRINTLN busy
    clc
    rts
:
    stz rate
    stz found
    jsr reset_controller
    jcs absent
    OS_PRINT version_msg
    lda version
    jsr ROM_PRTBYTE
    jsr ROM_PUTNL
    lda version
    cmp #$90
    jne absent
rate_loop:
    lda #$4A                   ; MFM READ ID
    sta id_cmd
    jsr probe
    ; FM is useful on older single-density media. Try only if MFM had no IDs.
    lda rate_found
    bne next_rate
    lda #$0A                   ; FM READ ID
    sta id_cmd
    jsr probe
next_rate:
    inc rate
    lda rate
    cmp #3
    bcc rate_loop
    lda found
    bne :+
    OS_PRINTLN no_ids
:
    ; Reset and recalibrate to track zero if possible; always stop motor.
    stz rate
    jsr prepare
    lda #DOR_IDLE
    sta FDC_DOR
    OS_PRINTLN done_msg
    clc
    rts
absent:
    lda #DOR_IDLE
    sta FDC_DOR
    OS_PRINTLN absent_msg
    OS_PRINTLN done_msg
    clc
    rts

probe:
    stz rate_found
    stz track_head
    OS_PRINT rate_msg
    ldx rate
    lda rate_ptr_lo,x
    pha
    lda rate_ptr_hi,x
    tax
    pla
    jsr ROM_PUTS
    lda id_cmd
    cmp #$4A
    bne :+
    OS_PRINTLN mfm_msg
    bra :++
:
    OS_PRINTLN fm_msg
:
    jsr prepare
    jcs probe_failed
    ; Read physical status first, independent of the media's format.
    lda #$04
    jsr fdc_send
    jcs probe_failed
    lda #0
    jsr fdc_send
    jcs probe_failed
    jsr fdc_result
    jcs probe_failed
    sta st3
    OS_PRINT st3_msg
    lda st3
    jsr ROM_PRTBYTE
    lda st3
    and #$40
    beq :+
    OS_PRINT wp_msg
:
    lda st3
    and #$10
    beq :+
    OS_PRINT track0_msg
:
    lda st3
    and #$20
    beq :+
    OS_PRINT ready_msg
:
    lda st3
    and #$08
    beq :+
    OS_PRINT sides_msg
:
    OS_PRINT dir_msg
    lda FDC_CCR                 ; reads DIR; writes CCR
    jsr ROM_PRTBYTE
    jsr ROM_PUTNL
    stz head
    OS_PRINT h0_msg
    jsr read_id
    bcs head0_failed
    inc found
    inc rate_found
    ; Sample additional sector IDs on cylinder zero, head zero.
    lda FDC_ST0+6
    sta size_code
    lda FDC_ST0+3
    sta first_cyl
    jsr sample_ids
    ; Boot sector only if conventional C=0 H=0 N=2 and sector 1 was observed.
    lda first_cyl
    bne head0_failed
    lda size_code
    cmp #2
    bne head0_failed
    lda seen+1
    beq head0_failed
    jsr read_boot
head0_failed:
    ; Clean controller state even after a timeout, then probe other head.
    jsr prepare
    jcs probe_failed
    lda #4
    sta head
    OS_PRINT h1_msg
    jsr read_id
    bcs @head1_done
    inc found
    lda rate_found
    bne :+
    lda #4
    sta track_head
:
    inc rate_found
    jsr sample_ids
@head1_done:
    lda rate_found
    beq probe_end
    ; Check physical cylinders 1 and 2, only a short safe seek.
    lda track_head
    sta head
    lda #1
    sta target
    jsr probe_track
    lda #2
    sta target
    jsr probe_track
    bcs probe_end
    lda FDC_ST0+3
    cmp #1
    bne :+
    OS_PRINTLN double_msg
    bra probe_end
:
    cmp #2
    bne probe_end
    OS_PRINTLN single_msg
probe_end:
    lda #DOR_IDLE
    sta FDC_DOR
    rts
probe_failed:
    OS_PRINTLN timeout_msg
    bra probe_end

probe_track:
    OS_PRINT physical_msg
    lda target
    jsr ROM_PRTBYTE
    OS_PRINT colon_msg
    jsr prepare
    bcs @fail
    lda #$0F
    jsr fdc_send
    bcs @fail
    lda head
    jsr fdc_send
    bcs @fail
    lda target
    jsr fdc_send
    bcs @fail
    lda #6
    jsr delay
    jsr sense_seek
    bcs @fail
    cmp target
    bne @fail
    jsr read_id
    rts
@fail:
    OS_PRINTLN timeout_msg
    sec
    rts

; C=0 means valid ID. Print all 7 result bytes including error status.
read_id:
    jsr get_id
    bcs @timeout
    jsr print_results
    lda FDC_ST0
    and #$C8
    bne @invalid
    lda FDC_ST0+1
    ora FDC_ST0+2
    bne @invalid
    clc
    rts
@timeout:
    OS_PRINTLN timeout_msg
@invalid:
    sec
    rts

get_id:
    lda id_cmd
    jsr fdc_send
    bcs @done
    lda head
    jsr fdc_send
    bcs @done
    jsr wait_long
    bcs @done
    cmp #$C0
    bne @bad
    jmp fdc_results
@bad:
    sec
@done:
    rts

; Up to 24 samples after first ID, report observed (not guaranteed complete).
sample_ids:
    ldx #0
:
    stz seen,x
    inx
    bne :-
    lda #24
    sta samples
@record:
    ldx FDC_ST0+5
    inc seen,x
    dec samples
    beq @report
    jsr get_id
    bcs @report
    lda FDC_ST0
    and #$C8
    bne @report
    lda FDC_ST0+1
    ora FDC_ST0+2
    beq @record
@report:
    OS_PRINT sectors_msg
    ldx #0
@list:
    lda seen,x
    beq @skip
    phx
    txa
    jsr ROM_PRTBYTE
    lda #' '
    jsr ROM_PUTC
    plx
@skip:
    inx
    bne @list
    jsr ROM_PUTNL
    rts

; Read only C0/H0/R1/512 bytes, MFM or FM as detected.
read_boot:
    lda id_cmd
    and #$40
    ora #$06
    sta boot_command
    lda rate
    beq :+
    lda #$2A
    bra :++
:
    lda #$1B
:
    sta boot_command+7
    ldx #0
:
    lda boot_command,x
    jsr fdc_send
    bcs @fail
    inx
    cpx #9
    bne :-
    jsr wait_long
    bcs @fail
    cmp #$E0
    bne @fail
    php
    sei
    ldx #0
@page0:
    ldy #0
@wait0:
    lda FDC_MSR
    and #$E0
    cmp #$E0
    beq @byte0
    cmp #$C0
    beq @short
    dey
    bne @wait0
    bra @short
@byte0:
    lda FDC_FIFO
    sta sector,x
    inx
    bne @page0
@page1:
    ldy #0
@wait1:
    lda FDC_MSR
    and #$E0
    cmp #$E0
    beq @byte1
    cmp #$C0
    beq @short
    dey
    bne @wait1
    bra @short
@byte1:
    lda FDC_FIFO
    sta sector+$100,x
    inx
    bne @page1
    plp
    jsr fdc_results
    bcs @fail
    lda FDC_ST0+2
    bne @fail
    lda FDC_ST0+1
    and #$7F
    bne @fail
    lda FDC_ST0
    and #$D8
    beq @ok
    cmp #$40
    bne @fail
    lda FDC_ST0+1
    cmp #$80
    bne @fail
@ok:
    jmp report_boot
@short:
    plp
@fail:
    OS_PRINTLN boot_fail
    rts

report_boot:
    OS_PRINT boot_msg
    lda sector+510
    jsr ROM_PRTBYTE
    lda sector+511
    jsr ROM_PRTBYTE
    jsr ROM_PUTNL
    OS_PRINTLN bpb_msg
    OS_PRINT bps_msg
    ldx #11
    jsr print_word
    OS_PRINT spc_msg
    lda sector+13
    jsr ROM_PRTBYTE
    OS_PRINT rs_msg
    ldx #14
    jsr print_word
    OS_PRINT fats_msg
    lda sector+16
    jsr ROM_PRTBYTE
    jsr ROM_PUTNL
    OS_PRINT root_msg
    ldx #17
    jsr print_word
    OS_PRINT total_msg
    ldx #19
    jsr print_word
    OS_PRINT media_msg
    lda sector+21
    jsr ROM_PRTBYTE
    OS_PRINT spf_msg
    ldx #22
    jsr print_word
    jsr ROM_PUTNL
    OS_PRINT spt_msg
    ldx #24
    jsr print_word
    OS_PRINT heads_msg
    ldx #26
    jsr print_word
    jsr ROM_PUTNL
    ; A hint only: match conventional BPB and observed data rate.
    lda id_cmd
    cmp #$4A
    bne @end
    lda sector+11
    ora sector+25
    ora sector+27
    bne @end
    lda sector+12
    cmp #2
    bne @end
    lda sector+26
    cmp #2
    bne @end
    ldx #0
@match:
    lda profiles,x
    cmp sector+19
    bne @next
    lda profiles+1,x
    cmp sector+20
    bne @next
    lda profiles+2,x
    cmp sector+24
    bne @next
    lda profiles+3,x
    cmp rate
    bne @next
    phx
    OS_PRINT hint_msg
    plx
    lda profiles+4,x
    pha
    lda profiles+5,x
    tax
    pla
    jsr ROM_PRINTNL
    rts
@next:
    txa
    clc
    adc #6
    tax
    cpx #30
    bcc @match
@end:
    rts

profiles:
    .word 720
    .byte 9,2
    .addr p360
    .word 1440
    .byte 9,2
    .addr p720
    .word 2400
    .byte 15,0
    .addr p1200
    .word 2880
    .byte 18,0
    .addr p1440
    .word 720
    .byte 9,1
    .addr p360hd
p360: .asciiz "FDC360.P65"
p720: .asciiz "FDC720.P65"
p1200: .asciiz "FDC1200.P65"
p1440: .asciiz "FDC.P65"
p360hd: .asciiz "FDC360HD.P65 (READ ONLY)"

print_word:
    phx
    lda sector+1,x
    jsr ROM_PRTBYTE
    plx
    lda sector,x
    jmp ROM_PRTBYTE
print_results:
    OS_PRINT result_msg
    ldx #0
:
    phx
    lda FDC_ST0,x
    jsr ROM_PRTBYTE
    lda #' '
    jsr ROM_PUTC
    plx
    inx
    cpx #7
    bne :-
    jmp ROM_PUTNL

reset_controller:
    stz FDC_DOR
    lda #1
    jsr delay
    lda #DOR_IDLE
    sta FDC_DOR
    lda rate
    sta FDC_CCR
    lda #1
    jsr delay
    ldx #4
@drain:
    lda #$08
    jsr fdc_send
    bcs @done
    jsr fdc_result
    bcs @done
    cmp #$80
    beq @version
    jsr fdc_result
    bcs @done
    dex
    bne @drain
@version:
    lda #$10
    jsr fdc_send
    bcs @done
    jsr fdc_result
    bcs @done
    sta version
    cmp #$90
    bne @bad
    ldx #0
@config:
    lda fdc_config_bytes,x
    jsr fdc_send
    bcs @done
    inx
    cpx #7
    bne @config
    clc
@done:
    rts
@bad:
    sec
    rts

prepare:
    jsr reset_controller
    bcs @exit
    lda #DOR_MOTOR
    sta FDC_DOR
    lda #8
    jsr delay
    lda #$07
    jsr fdc_send
    bcs @exit
    lda #0
    jsr fdc_send
    bcs @exit
    lda #$0C
    jsr delay
    jsr sense_seek
    bcs @exit
    cmp #1
@exit:
    rts

sense_seek:
    lda #$08
    jsr fdc_send
    bcs @done
    jsr fdc_result
    bcs @done
    and #$F8
    cmp #$20
    bne @bad
    jmp fdc_result
@bad:
    sec
@done:
    rts

wait_long:
    lda #5
    sta TIMEOUT_HI
    stz wait_mid
    ldy #0
@loop:
    lda FDC_MSR
    and #$E0
    cmp #$E0
    beq @done
    cmp #$C0
    beq @done
    dey
    bne @loop
    dec wait_mid
    bne @loop
    dec TIMEOUT_HI
    bne @loop
    sec
    rts
@done:
    clc
    rts

.include "fdc_core.inc65"

title: .asciiz "FDCINFO READ ONLY - FD0"
busy: .asciiz "UNLOAD FDC/FAT12 FIRST"
absent_msg: .asciiz "NO COMPATIBLE 82077AA RESPONSE"
version_msg: .asciiz "CONTROLLER VERSION "
rate_msg: .asciiz "RATE "
r500: .asciiz "500 KBPS"
r300: .asciiz "300 KBPS"
r250: .asciiz "250 KBPS"
rate_ptr_lo: .byte <r500,<r300,<r250
rate_ptr_hi: .byte >r500,>r300,>r250
mfm_msg: .asciiz " MFM"
fm_msg: .asciiz " FM"
st3_msg: .asciiz "ST3 "
wp_msg: .asciiz " WP"
track0_msg: .asciiz " TRACK0"
dir_msg: .asciiz " DIR="
double_msg: .asciiz "TRACK 02 -> C01: DOUBLE STEP LIKELY"
single_msg: .asciiz "TRACK 02 -> C02: SINGLE STEP LIKELY"
hint_msg: .asciiz "BPB/RATE DRIVER CANDIDATE: "
ready_msg: .asciiz " READY"
sides_msg: .asciiz " TWO-SIDED"
h0_msg: .asciiz "T00 H0 "
h1_msg: .asciiz "T00 H1 "
physical_msg: .asciiz "PHYSICAL TRACK "
colon_msg: .asciiz " "
result_msg: .asciiz "ST0 ST1 ST2 C H R N: "
timeout_msg: .asciiz "TIMEOUT/NO RESULT"
sectors_msg: .asciiz "SAMPLED SECTOR IDS: "
boot_msg: .asciiz "BOOT SIGNATURE "
boot_fail: .asciiz "BOOT READ FAILED"
bpb_msg: .asciiz "RAW BPB (HEX, NOT VALIDATED)"
bps_msg: .asciiz "BPS="
spc_msg: .asciiz " SPC="
rs_msg: .asciiz " RES="
fats_msg: .asciiz " FATS="
root_msg: .asciiz "ROOT="
total_msg: .asciiz " TOTAL="
media_msg: .asciiz " MEDIA="
spf_msg: .asciiz " SPF="
spt_msg: .asciiz "SPT="
heads_msg: .asciiz " HEADS="
no_ids: .asciiz "NO READABLE IDS: EMPTY/UNFORMATTED/UNSUPPORTED"
done_msg: .asciiz "FDCINFO DONE"
boot_command: .byte $46,0,0,0,1,2,1,$2A,$FF
rate: .res 1
found: .res 1
rate_found: .res 1
version: .res 1
id_cmd: .res 1
head: .res 1
track_head: .res 1
target: .res 1
st3: .res 1
size_code: .res 1
first_cyl: .res 1
samples: .res 1
TIMEOUT_HI: .res 1
wait_mid: .res 1
FDC_ST0: .res 7
seen: .res 256
sector: .res 512
