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
