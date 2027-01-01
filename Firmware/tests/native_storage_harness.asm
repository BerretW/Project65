; Link stubs for testing the native SPI storage objects without a full ROM.
.setcpu "65C02"
.exportzp os_ptr
.export _vfs_legacy, _acia_print_nl, _acia_putc, _acia_put_newline
.export _con_putc_space

os_ptr = $42

.segment "CODE"
_vfs_legacy:
    lda #10
    sec
_acia_print_nl:
_acia_putc:
_acia_put_newline:
_con_putc_space:
    rts
