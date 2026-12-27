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
