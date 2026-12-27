; ROM host bindings for the shared BASIC interpreter.
; Keep every external dependency explicit: no implicit ca65 imports.
; These are internal link-time symbols, NOT an application ABI.
; The banked interpreter must replace this binding with public kernel
; calls and a bank-safe extension bridge rather than hardcoding ROM addresses.

; Kernel scratch and message IDs.
.importzp   os_arg0, os_arg1, os_ptr, rd_tmp, rd_src, rd_dst
.importzp   rd_size_lo, rd_size_hi
.importzp   MSG_SAVED, MSG_LONG

; Serial, console, memory and time.
.import     _acia_print_nl, _acia_putc, _acia_puts, _acia_put_newline, _acia_scan
.import     _con_getline, _con_newline, _con_putc, _con_putc_space, _con_upper
.import     _hex_nib, _mem_move, _mem_zero, _msg_print, _tick_read
.import     con_out

; Legacy RAMDisk / SD services. A P65 host needs bank-safe file I/O.
.import     _rd_load, _rd_open, _rd_peek, _rd_save
.import     _sd_cleanup, _sd_close, _sd_create, _sd_error, _sd_finish
.import     _sd_getc, _sd_open, _sd_replace

.if P65_ENABLE_EXRAM
; ROM-only extension dispatcher: it can inspect a different bank while
; running from ROM. Do not bind these symbols directly in BASIC.P65.
.importzp   io_buf
.import     mem_top
.import     mod_state, mod_type, mod_ebank, mod_elo, mod_ehi, mod_active
.import     mod_busy, block, gate_a, gate_x, gate_y, gate_p, gate_vec
.import     mod_current, load_slot, gate_enter, intact, map_module
.import     restore_bank, end_foreground, _ex_bank, _ex_select
.endif
