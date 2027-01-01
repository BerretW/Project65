; Compile-time feature defaults for AppartusOS. Override with ca65 -D.
.ifndef P65_ENABLE_VFS
P65_ENABLE_VFS = 1
.endif

.ifndef P65_ENABLE_PACK
P65_ENABLE_PACK = 1
.endif
.ifndef P65_ENABLE_EXRAM
P65_ENABLE_EXRAM = 0
.endif

; PACK is a shell command of the standard ROM only. An EXRAM ROM with
; P65_ENABLE_PACK has OS_RD_MAINT instead, and RDPACK.P65 does the compaction.
P65_SHELL_PACK = P65_ENABLE_PACK .and (.not P65_ENABLE_EXRAM)

; Experimental kernel with BASIC exclusively as a P65 foreground application.
.ifndef P65_EXTERNAL_BASIC
P65_EXTERNAL_BASIC = 0
.endif
.if P65_EXTERNAL_BASIC
.assert P65_ENABLE_EXRAM = 1, error, "External BASIC requires EXRAM firmware"
.endif

; Optional external shell boot experiment. Only on the external BASIC kernel.
.ifndef P65_EXTERNAL_SHELL
P65_EXTERNAL_SHELL = 0
.endif
.if P65_EXTERNAL_SHELL
.assert P65_EXTERNAL_BASIC = 1, error, "External shell requires external BASIC"
.endif

; Segment of per-operation kernel scratch: variables written before they are
; read in every call, never state kept between calls. Without BASIC in ROM they
; fit into the free kernel zero page below $40, which shortens the code.
.macro KERNEL_SCRATCH
.if P65_EXTERNAL_BASIC
.segment "ZEROPAGE"
.else
.segment "BSS"
.endif
.endmacro

; Development-only native storage selection; ultimately mandatory in all profiles.
.ifndef P65_NATIVE_FLASH
P65_NATIVE_FLASH = 0
.endif

; The native storage core takes the ROM space of the EXRAM profiles' monitor
; diagnostics DUMP, XMAP, XTEST (use EXRTEST.P65) and of the SDRUN/SDLOAD/SDSAVE
; shortcuts (use the same BASIC statements). Profile A has room and keeps them.
P65_ROM_DIAG = (.not P65_NATIVE_FLASH) .or (.not P65_ENABLE_EXRAM)
