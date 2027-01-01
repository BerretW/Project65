; Native P65F1 kernel backend. All code and immutable data in ROM;
; mutable directory, allocation map and page buffer in fixed internal RAM.
; Entry contract: A/Y=request, X=VFS_OP_* for _flash_dispatch.
; _flash_control: X=0 format, A=$A5/Y=$5A after operator confirmation.
; _flash_probe: C clear on supported JEDEC device; _flash_reset drops handles.
; This backend has no call to the P65 module system in ROM mode.
P65_FLASH_ROM = 1
.include "os/appartus_flash_core.inc"
