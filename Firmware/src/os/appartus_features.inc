; Segment of per-operation kernel scratch: variables written before they are
; read in every call, never state kept between calls. They fit into the free
; kernel zero page below $40, which shortens the code.
.macro KERNEL_SCRATCH
.segment "ZEROPAGE"
.endmacro
