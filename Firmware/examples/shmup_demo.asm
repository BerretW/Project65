.setcpu "65C02"
.smart on
.autoimport on
.include "../src/io.inc65"
.macpack longbranch

.segment "ZEROPAGE"
game_x:       .res 2
game_y:       .res 1
enemy_x:      .res 2
enemy_y:      .res 1
bullet_x:     .res 2
bullet_y:     .res 1
score:        .res 2
bullet_active:.res 1
frame_lo:     .res 1
frame_hi:     .res 1
scroll_x:     .res 2
scroll_y:     .res 2
ptr_lo:       .res 1
ptr_hi:       .res 1
ptr_pages:    .res 1

.segment "CODE"

reset:
        lda #$80
        sta PICOVGA_CONTROL
        lda #$07
        sta PICOVGA_COLOR

        lda #0
        sta bullet_active
        sta bullet_x
        sta bullet_x+1
        sta bullet_y
        sta score
        sta score+1
        sta frame_lo
        sta frame_hi
        sta scroll_x
        sta scroll_x+1
        sta scroll_y
        sta scroll_y+1
        lda #152
        sta game_x
        lda #0
        sta game_x+1
        lda #200
        sta game_y
        lda #152
        sta enemy_x
        lda #0
        sta enemy_x+1
        lda #40
        sta enemy_y

        jsr upload_pga_tiles
        jsr upload_player
        jsr upload_enemy
        jsr upload_bullet
        jsr upload_enemy_bullet

main_loop:
        lda ACIA_STATUS
        and #ACIA_STATUS_RX_FULL
        beq @update
        lda ACIA_DATA
        cmp #'Q'
        beq quit
        cmp #'q'
        beq quit
        jsr handle_key
@update:
        jsr move_enemy
        jsr move_bullet
        jsr update_sprites
        jsr scroll_background
        jsr delay
        jmp main_loop

quit:
        ldx #2
@hide:
        lda #27
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        stx PICOVGA_DATA
        .repeat 4
        stz PICOVGA_DATA
        .endrepeat
        dex
        bpl @hide
        lda $C0FF
        cmp #164
        bcc @exit
        cmp #167
        bcs @exit
        ldx #0
@restore:
        lda terminal,x
        sta PICOVGA_DATA
        inx
        cpx #11
        bne @restore
@exit:
        rts
terminal: .byte 27,8,0,3,0,0,0,27,8,2,0

handle_key:
        cmp #' '
        beq @fire
        and #$df
        cmp #'A'
        beq @left
        cmp #'D'
        beq @right
        cmp #'W'
        beq @up
        cmp #'S'
        beq @down
        rts
@left:
        lda game_x
        bne @left_dec
        lda game_x+1
        beq @done
@left_dec:
        lda game_x
        sec
        sbc #1
        sta game_x
        lda game_x+1
        sbc #0
        sta game_x+1
        rts
@right:
        lda game_x
        lda game_x+1
        bne @done
        lda game_x
        cmp #255
        bcs @done
@right_inc:
        inc game_x
        bne @done
        inc game_x+1
        rts
@up:
        lda game_y
        cmp #40
        bne @up_dec
        rts
@up_dec:
        dec game_y
        rts
@down:
        lda game_y
        cmp #224
        bcc @down_inc
        rts
@down_inc:
        inc game_y
        rts
@fire:
        lda bullet_active
        bne @done
        lda #1
        sta bullet_active
        lda game_x
        sta bullet_x
        lda game_x+1
        sta bullet_x+1
        lda game_y
        sta bullet_y
@done:
        rts

move_enemy:
        inc frame_lo
        bne @done
        inc frame_hi
@done:
        lda frame_lo
        and #$03
        bne @return
        inc enemy_x
        bne @enemy_limit
        inc enemy_x+1
@enemy_limit:
        lda enemy_x+1
        bne @reverse
        lda enemy_x
        cmp #255
        bcc @return
@reverse:
        lda #0
        sta enemy_x
        sta enemy_x+1
@return:
        rts

move_bullet:
        lda bullet_active
        beq @done
        lda bullet_y
        sec
        sbc #4
        sta bullet_y
        bcs @check_hit
        lda #0
        sta bullet_active
@check_hit:
        lda bullet_active
        beq @done
        lda bullet_x
        sec
        sbc enemy_x
        bcs @x_abs
        eor #$FF
        clc
        adc #1
@x_abs:
        cmp #17
        bcs @done
        lda bullet_y
        sec
        sbc enemy_y
        bcs @y_abs
        eor #$FF
        clc
        adc #1
@y_abs:
        cmp #17
        bcs @done
        lda #0
        sta bullet_active
        lda score
        clc
        adc #1
        sta score
        lda score+1
        adc #0
        sta score+1
        lda #40
        sta enemy_y
@done:
        rts

update_sprites:
        lda #27
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda game_x
        sta PICOVGA_DATA
        lda game_x+1
        sta PICOVGA_DATA
        lda game_y
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA

        lda #27
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda enemy_x
        sta PICOVGA_DATA
        lda enemy_x+1
        sta PICOVGA_DATA
        lda enemy_y
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA

        lda #27
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        lda bullet_x
        sta PICOVGA_DATA
        lda bullet_x+1
        sta PICOVGA_DATA
        lda bullet_y
        sta PICOVGA_DATA
        lda bullet_active
        sta PICOVGA_DATA
        rts

scroll_background:
        lda $C0FF
        cmp #164
        bcc @done
        cmp #167
        bcs @done

        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda #5
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda scroll_x
        sta PICOVGA_DATA
        lda scroll_x+1
        sta PICOVGA_DATA
        lda scroll_y
        sta PICOVGA_DATA
        lda scroll_y+1
        sta PICOVGA_DATA

        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA

        inc scroll_y
        bne @done
        lda scroll_y+1
        eor #1
        sta scroll_y+1
@done:
        rts

upload_player:
        lda #27
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda game_x
        sta PICOVGA_DATA
        lda game_x+1
        sta PICOVGA_DATA
        lda game_y
        sta PICOVGA_DATA
        lda #7
        sta PICOVGA_DATA
        ldx #0
@loop:
        lda sprite_mono_0,x
        sta PICOVGA_DATA
        inx
        cpx #32
        bne @loop
        lda #1
        sta PICOVGA_DATA
        rts

upload_enemy:
        lda #27
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda enemy_x
        sta PICOVGA_DATA
        lda enemy_x+1
        sta PICOVGA_DATA
        lda enemy_y
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        ldx #0
@loop:
        lda sprite_mono_1,x
        sta PICOVGA_DATA
        inx
        cpx #32
        bne @loop
        lda #1
        sta PICOVGA_DATA
        rts

upload_bullet:
        lda #27
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #3
        sta PICOVGA_DATA
        ldx #0
@loop:
        lda sprite_mono_2,x
        sta PICOVGA_DATA
        inx
        cpx #32
        bne @loop
        lda #0
        sta PICOVGA_DATA
        rts

upload_enemy_bullet:
        lda #27
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda #3
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #5
        sta PICOVGA_DATA
        ldx #0
@loop:
        lda sprite_mono_3,x
        sta PICOVGA_DATA
        inx
        cpx #32
        bne @loop
        lda #0
        sta PICOVGA_DATA
        rts

upload_pga_tiles:
        lda $C0FF
        cmp #164
        jcc @done
        cmp #167
        jcs @done

        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #3
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda #26
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA

        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #3
        sta PICOVGA_DATA
        lda #4
        sta PICOVGA_DATA
        lda #3
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA

        lda #<shmup_tileset
        sta ptr_lo
        lda #>shmup_tileset
        sta ptr_hi
        jsr upload_tileset

        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #3
        sta PICOVGA_DATA
        lda #4
        sta PICOVGA_DATA
        lda #1
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
        sta PICOVGA_DATA

        lda #<shmup_tilemap
        sta ptr_lo
        lda #>shmup_tilemap
        sta ptr_hi
        jsr upload_map

        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #2
        sta PICOVGA_DATA
        lda #0
        sta PICOVGA_DATA
@done:
        rts

upload_tileset:
        lda #64
        sta ptr_pages
@page:
        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #4
        sta PICOVGA_DATA
        lda #128
        sta PICOVGA_DATA
        ldy #0
@byte:
        lda (ptr_lo),y
        sta PICOVGA_DATA
        iny
        cpy #128
        bne @byte
        lda ptr_lo
        clc
        adc #128
        sta ptr_lo
        lda ptr_hi
        adc #0
        sta ptr_hi
        dec ptr_pages
        bne @page
        rts

upload_map:
        lda #64
        sta ptr_pages
@page:
        lda #27
        sta PICOVGA_DATA
        lda #8
        sta PICOVGA_DATA
        lda #4
        sta PICOVGA_DATA
        lda #128
        sta PICOVGA_DATA
        ldy #0
@byte:
        lda (ptr_lo),y
        sta PICOVGA_DATA
        iny
        cpy #128
        bne @byte
        lda ptr_lo
        clc
        adc #128
        sta ptr_lo
        lda ptr_hi
        adc #0
        sta ptr_hi
        dec ptr_pages
        bne @page
        rts

delay:
        ldx #$40
@outer:
        ldy #$FF
@inner:
        dey
        bne @inner
        dex
        bne @outer
        rts

.segment "RODATA"
.include "shmup_assets.inc65"
