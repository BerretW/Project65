; crt0_p65.asm - P65 startup pro cc65 >= V2.19
;
; Poskytuje symbol _init ktery jumptable.asm vklada jako RESET vektor.
; Pouziva copydata/zerobss/callmain z none.lib.
; Kompatibilni s cc65 c_sp konvenci.
;
; Startup sekvence:
;   1. Nastav hw zasobnik ($01FF)
;   2. Nastav cc65 softwarovy zasobnik na __STACKSTART__
;   3. copydata  - inicializovana data z ROM -> RAM
;   4. zerobss   - nuluj BSS
;   5. zavolej _main() (Appartus) nebo callmain (argc=0, argv=0)
;   6. Po navratu soft reset

.setcpu     "65C02"
.smart      on
.autoimport on
.case       on

.import     copydata, zerobss
.ifdef P65_NO_LIB_CRT0
.import     _main
.else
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

        ; Zkopiruj inicializovana data z ROM do RAM
        jsr     copydata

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
