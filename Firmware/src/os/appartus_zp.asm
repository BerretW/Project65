; appartus_zp.asm - AppartusOS zero page allocations
;
; Range $40-$53: clear of cc65 ($00-$1F), EWOZ ($24-$30), ihex ($36-$3F), utils ($xx)
; These are used exclusively by OS kernel routines.
;
; Naming convention: exported as .exportzp so other modules can .importzp them.

.segment "OSZEROPAGE": zeropage

os_arg0:    .res 1      ; $40 - scratch byte / general arg 0
os_arg1:    .res 1      ; $41 - scratch byte / general arg 1
os_ptr:     .res 2      ; $42-$43 - OS name/generic pointer (lo/hi)
rd_ptr:     .res 2      ; $44-$45 - RAMDisk dir-entry pointer (lo/hi)
rd_idx:     .res 1      ; $46 - current dir entry index (0..RD_MAX_FILES-1)
rd_tmp:     .res 1      ; $47 - RAMDisk scratch byte
parse_idx:  .res 1      ; $48 - shell command buffer parse position
rd_src:     .res 2      ; $49-$4A - memcpy source pointer (lo/hi)
rd_dst:     .res 2      ; $4B-$4C - memcpy dest pointer (lo/hi)
rd_size_lo: .res 1      ; $4D - file/copy size low byte
rd_size_hi: .res 1      ; $4E - file/copy size high byte

; --- VFS / file-descriptor layer ($4F-$53) ---
fd_tmp:     .res 1      ; $4F - scratch fd / chosen slot during _fopen
fio_ptr:    .res 2      ; $50-$51 - pointer to FD table entry or dev-name scan
io_buf:     .res 2      ; $52-$53 - computed read address (_fgetc file path)

.assert os_arg0 = $40, lderror, "OS zero page ABI moved"
.assert os_ptr = $42, lderror, "OS zero page ABI moved"
.assert rd_ptr = $44, lderror, "OS zero page ABI moved"
.assert rd_idx = $46, lderror, "OS zero page ABI moved"
.assert rd_tmp = $47, lderror, "OS zero page ABI moved"
.assert rd_src = $49, lderror, "OS zero page ABI moved"
.assert rd_dst = $4B, lderror, "OS zero page ABI moved"
.assert rd_size_lo = $4D, lderror, "OS zero page ABI moved"
.assert rd_size_hi = $4E, lderror, "OS zero page ABI moved"
.assert fd_tmp = $4F, lderror, "OS zero page ABI moved"
.assert fio_ptr = $50, lderror, "OS zero page ABI moved"
.assert io_buf = $52, lderror, "OS zero page ABI moved"

.exportzp os_arg0, os_arg1, os_ptr, rd_ptr, rd_idx, rd_tmp
.exportzp parse_idx, rd_src, rd_dst, rd_size_lo, rd_size_hi
.exportzp fd_tmp, fio_ptr, io_buf
