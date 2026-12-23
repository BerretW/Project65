; crt0_p65.asm - P65 startup pro cc65 >= V2.19
;
; Poskytuje symbol _init ktery jumptable.asm vklada jako RESET vektor.
; AppartusOS nemá inicializovaný DATA segment; ostatní buildy kopírují DATA.
; Všechny buildy nulují BSS a používají potřebné cc65 runtime helpers.
; Kompatibilni s cc65 c_sp konvenci.
;
; Startup sekvence:
;   1. Nastav hw zasobnik ($01FF)
;   2. Nastav cc65 softwarovy zasobnik na __STACKSTART__
;   3. copydata  - inicializovana data z ROM -> RAM (kromě AppartusOS)
;   4. zerobss   - nuluj BSS
;   5. zavolej _main() (Appartus) nebo callmain (argc=0, argv=0)
;   6. Po navratu soft reset

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on

.import     zerobss
.ifdef P65_NO_LIB_CRT0
.import     __DATA_SIZE__
.assert     __DATA_SIZE__ = 0, lderror, "AppartusOS startup requires an empty DATA segment"
.import     _main
.else
.import     copydata
.import     callmain
.endif
.importzp   c_sp
.import     __STACKSTART__

.export     _init
.ifdef P65_NO_LIB_CRT0
; The custom startup satisfies cc65's marker without linking its unused crt0.
.export     __STARTUP__ : absolute = 1
.endif

.segment    "STARTUP"

_init:
        ; Inicializuj hw zasobnik 6502 na $01FF
        ldx     #$FF
        txs

        ; Nastav cc65 softwarovy zasobnik na vrchol RAM oblasti
        lda     #<(__STACKSTART__)
        sta     c_sp
        lda     #>(__STACKSTART__)
        sta     c_sp+1

        ; AppartusOS currently has no initialized DATA; fail the link if that changes.
.ifndef P65_NO_LIB_CRT0
        jsr     copydata
.endif

        ; Nuluj BSS segment
        jsr     zerobss

        ; Appartus main has no arguments; other builds use cc65's callmain.
.ifdef P65_NO_LIB_CRT0
        jsr     _main
.else
        jsr     callmain
.endif

        ; Po navratu z main - soft restart (nemel by nastat)
        jmp     _init
