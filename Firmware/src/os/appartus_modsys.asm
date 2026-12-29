; appartus_modsys.asm - system modules: extension tables, interfaces,
; dependencies and init/shutdown (kernel ABI 3).
;
; A module's extension table is read from its own logical bank 0 whenever it is
; needed, so no interface registry is kept in fixed RAM:
;   .byte 1, exports, requirements        ; table version, 0-8 entries each
;   exports x (.byte id, version, bank / .addr routine)   ; IDs ascending
;   requirements x .byte id, minimum version              ; IDs ascending
; One resident provider per interface ID; requirements must already be
; resident when a module is loaded, so dependency cycles cannot arise.
; See docs/p65/P65_MODULE_GUIDE.md.

.setcpu "65C02"
.include "../kernel_api.inc"
.ifndef P65_EXTERNAL_BASIC
P65_EXTERNAL_BASIC = 0
.endif
.ifndef P65_EXTERNAL_SHELL
P65_EXTERNAL_SHELL = 0
.endif
.if P65_EXTERNAL_SHELL
.import mod_current
.endif
.if P65_EXTERNAL_BASIC
.import _provider_pinned
.export _provider_find
.endif
.import _ex_bank, _ex_nth, _mod_delete, _acia_putc, _acia_puts
.import _acia_put_newline, _print_byte, _con_space, _con_at
.import mod_state, mod_type, mod_banks, mod_ebank, mod_elo, mod_ehi, mod_crc
.import mod_last, mod_active, mod_busy, mod_init, load_slot, signature
.import gate_a, gate_x, gate_y, gate_p, gate_vec, gate_enter, gate_refuse
.import call_entry, inline_args, end_foreground, _bas_ext_check
.importzp os_ptr
.export map_module, intact, restore_bank, activate
.export _mod_unload, _mod_unload_id, _mod_unload_all, _mod_info
.export _iface_find, _iface_call

STATE_LOADING = 1
STATE_READY   = 2

.segment "BSS"
find_id:      .res 1
find_min:     .res 1
find_count:   .res 1
find_version: .res 1
req_slot:     .res 1            ; module whose table is walked
req_protect:  .res 1            ; slot that must not be required, $FF = loading
req_i:        .res 1
list_stride:  .res 1
list_prev:    .res 1
all_bit:      .res 1            ; XDEL ALL: slot bit and refused slots
all_refused:  .res 1
target_low:   .res 1
target_mid:   .res 1
target_high:  .res 1

.segment "CODE"
; Undo a temporary mapping done below. Preserves A, X, Y and flags.
restore_bank:
    PHP
    PHX
    LDX _ex_bank
    STA $C080,X
    PLX
    PLP
    RTS

; X = slot. C=0: all banks are still owned and logical bank 0 is mapped.
; Preserves X.
map_module:
    PHX
    TXA
    ORA #MOD_OWNER
    LDY mod_banks,X
    DEY
    JSR _ex_nth
    BCS @done
    LDY #0
    JSR _ex_nth
    STA $C080,X
@done:
    PLX
    RTS

; map_module, and the header still matches the loaded image. Preserves X.
intact:
    JSR map_module
    BCS @end
    PHX
    LDY #6
@magic:
    LDA $8000,Y
    CMP signature,Y
    BNE @changed
    DEY
    BPL @magic
    TXA
    ASL A
    ASL A
    TAX
    LDY #16
@crc:
    LDA $8000,Y
    CMP mod_crc,X
    BNE @changed
    INX
    INY
    CPY #20
    BNE @crc
    PLX
    CLC
    RTS
@changed:
    PLX
    SEC
@end:
    RTS

; A = logical bank, Y/X = address, header of the image mapped. C=0 when the
; address is inside the image, after its header.
check_target:
    CMP #32
    BCS @done
    STA target_high
    TXA
    SEC
    SBC #$80
    CMP #$40
    BCS @done
    STA target_mid              ; offset = bank * $4000 + address - $8000
    LDA target_high
    LSR A
    ROR target_low
    LSR A
    ROR target_low
    STA target_high
    LDA target_low
    AND #$C0
    ORA target_mid
    STA target_mid
    ORA target_high
    BNE @size
    CPY #64                     ; the header is not code
    BCS @size
    SEC
    RTS
@size:
    CPY $8008
    LDA target_mid
    SBC $8009
    LDA target_high
    SBC $800A                   ; C=0: offset < size
@done:
    RTS

; X = slot. C=0: os_ptr = its extension table, bank 0 mapped. Preserves X.
table_open:
    JSR intact
    BCS @end
    LDA $803E
    STA os_ptr
    LDA $803F
    STA os_ptr+1
    SEC
    BEQ @end
    CLC
@end:
    RTS

; Open the table of req_slot. C=0: Y = offset of export req_i.
next_export:
    LDX req_slot
    JSR table_open
    BCS @end
    LDY #1
    LDA req_i
    CMP (os_ptr),Y
    BCS @end
    ASL A
    ASL A
    ADC req_i
    ADC #3
    TAY
@end:
    RTS

; Open the table of req_slot. C=0: Y = offset of requirement req_i.
next_requirement:
    LDX req_slot
    JSR table_open
    BCS @end
    LDY #2
    LDA req_i
    CMP (os_ptr),Y
    BCS @end
    ASL A
    STA find_min
    DEY
    LDA (os_ptr),Y
    ASL A
    ASL A
    ADC (os_ptr),Y
    ADC find_min
    ADC #3
    TAY
@end:
    RTS

; Find the provider of the requirement at os_ptr+Y.
find_entry:
    LDA (os_ptr),Y
    PHA
    INY
    LDA (os_ptr),Y
    TAY
    PLA
; A = interface ID, Y = minimum version. C=0: X = provider slot, A = logical
; bank, gate_vec = routine, find_version set. Leaves a provider bank mapped.
iface_find:
    STA find_id
    STY find_min
    LDX #0
@slot:
    LDA mod_state,X
    CMP #STATE_READY
    BCC @next
    JSR table_open
    BCS @next
    LDY #1
    LDA (os_ptr),Y
    STA find_count
    LDY #3
@export:
    DEC find_count
    BMI @next
    LDA (os_ptr),Y
    CMP find_id
    BEQ @found
    TYA
    CLC
    ADC #5
    TAY
    BRA @export
@next:
    INX
    CPX #MOD_SLOTS
    BNE @slot
@fail:
    SEC
    RTS
@found:                         ; one provider per ID: a low version is final
    INY
    LDA (os_ptr),Y
    CMP find_min
    BCC @fail
    STA find_version
    INY
    LDA (os_ptr),Y
    PHA
    INY
    LDA (os_ptr),Y
    STA gate_vec
    INY
    LDA (os_ptr),Y
    STA gate_vec+1
    PLA
    CLC
    RTS

.if P65_EXTERNAL_BASIC
; Resolve a specific module's own filesystem export. A=interface, X=module ID.
; Unlike global iface_find, permits that module during its own init. Restores
; current mapping on all exits. C=0: X=module ID, A=bank, gate_vec=entry.
_provider_find:
    STA find_id
    DEX
    CPX #MOD_SLOTS
    BCS @bad
    LDA mod_state,X
    CMP #STATE_READY
    BCS @live
    INX
    CPX mod_init
    BNE @bad_id
    DEX
@live:
    JSR table_open
    BCS @bad
    LDY #1
    LDA (os_ptr),Y
    STA find_count
    LDY #3
@scan:
    DEC find_count
    BMI @bad
    LDA (os_ptr),Y
    CMP find_id
    BEQ @found
    TYA
    CLC
    ADC #5
    TAY
    BRA @scan
@found:
    INY
    LDA (os_ptr),Y
    CMP #1                      ; ABI v1, no incompatible version zero
    BCC @bad
    INY
    LDA (os_ptr),Y
    PHA
    INY
    LDA (os_ptr),Y
    STA gate_vec
    INY
    LDA (os_ptr),Y
    STA gate_vec+1
    PLA
    INX
    CLC
    JMP restore_bank
@bad:
    INX
@bad_id:
    SEC
    JMP restore_bank
.endif

; Check the requirements of req_slot. req_protect=$FF: each must have a
; provider. Otherwise none may be provided by slot req_protect. C=1 refused.
requires_check:
    STZ req_i
@next:
    JSR next_requirement
    BCS @ok
    JSR find_entry
    BCS @missing
    CPX req_protect
    BEQ @refuse
    BRA @more
@missing:
    LDA req_protect
    BPL @more
@refuse:
    SEC
    RTS
@more:
    INC req_i
    BRA @next
@ok:
    CLC
    RTS

; Ascending non-zero IDs below $FF with non-zero versions; export targets
; inside the image. A = stride, X = count, Y = offset of the first entry.
check_list:
    STA list_stride
    STZ list_prev
@next:
    DEX
    BMI @ok
    LDA (os_ptr),Y
    CMP #$FF
    BEQ @bad
    CMP list_prev
    BEQ @bad
    BCC @bad
    STA list_prev
    INY
    LDA (os_ptr),Y              ; version
    BEQ @bad
    LDA list_stride
    CMP #2
    BEQ @skip
    PHX
    PHY
    INY
    LDA (os_ptr),Y              ; bank
    PHA
    INY
    LDA (os_ptr),Y
    PHA
    INY
    LDA (os_ptr),Y
    TAX
    PLY
    PLA
    JSR check_target
    PLY
    PLX
    BCS @bad
    INY
    INY
    INY
@skip:
    INY
    BRA @next
@ok:
    CLC
    RTS
@bad:
    SEC
    RTS

; The loader has stored and verified the image in load_slot. Validate its entry
; points and table, check interfaces, run init and publish it.
; C=0: A = module ID. C=1: A = P65_ERR_*.
bad_image:
    LDA #P65_ERR_IMAGE
    SEC
    RTS

activate:
    LDX load_slot
    JSR intact
    BCS bad_image
    LDY mod_elo,X
    LDA mod_ehi,X
    PHA
    LDA mod_ebank,X
    PLX
    JSR check_target
    BCS bad_image
    LDX #4                      ; init $3A, shutdown $3C, table $3E
@optional:
    LDA $803A,X
    ORA $803B,X
    BEQ @absent
    PHX
    LDY $803A,X
    LDA $803B,X
    TAX
    LDA #0
    JSR check_target
    PLX
    BCS bad_image
@absent:
    DEX
    DEX
    BPL @optional

    LDX load_slot
    STX req_slot
    JSR table_open
    BCS @init
    LDY #0
    LDA (os_ptr),Y
    DEC A
    BNE @image
    INY
    LDA (os_ptr),Y
    CMP #9
    BCS @image
    STA find_count
    INY
    LDA (os_ptr),Y
    CMP #9
    BCS @image
    STA find_id                 ; requirement count
    ASL A
    STA find_min
    LDA find_count
    ASL A
    ASL A
    ADC find_count
    ADC find_min
    ADC #2                      ; offset of the last table byte
    ADC os_ptr
    TAY
    LDA os_ptr+1
    ADC #0
    TAX
    LDA #0
    JSR check_target
    BCS @image
    LDX find_count
    LDY #3
    LDA #5
    JSR check_list
    BCS @image
    LDX find_id
    LDA #2
    JSR check_list
    BCS @image

    LDA #$FF
    STA req_protect
    JSR requires_check
    LDA #P65_ERR_DEPEND
    BCS @fail
    STZ req_i
@export:                        ; own exports stay invisible while loading
    JSR next_export
    BCS @init
    LDA (os_ptr),Y
    LDY #0
    JSR iface_find
    LDA #P65_ERR_CONFLICT
    BCC @fail
    INC req_i
    BRA @export
@image:
    LDA #P65_ERR_IMAGE
@fail:
    SEC
    RTS

@init:
    LDX load_slot
    JSR intact
    BCS @image
    LDA mod_type,X
    CMP #P65_TYPE_BASIC_EXT
    BNE @run_init
    JSR _bas_ext_check          ; keyword list and conflicts
    BCS @fail
@run_init:
    LDA $803A
    ORA $803B
    BEQ @ready
    LDA $803A
    STA gate_vec
    LDA $803B
    STA gate_vec+1
    INX
    STX mod_init                ; lets the gate enter the loading module
    DEX
    LDA #0
    JSR call_entry
    STZ mod_init
    LDA #P65_ERR_INIT
    BCS @fail
@ready:
    LDX load_slot
    LDA #STATE_READY
    STA mod_state,X
    LDA mod_type,X
    INX
    CMP #P65_TYPE_APP
    BNE :+
    STX mod_last
:
    TXA
    CLC
    RTS

; X = module ID. C=0 removed; C=1, A = MOD_ERR_*.
_mod_unload_id:
    DEX
    CPX #MOD_SLOTS
    BCC _mod_unload
    LDA #MOD_ERR_ID
    SEC
    RTS

unload_refused:
    SEC
    JMP restore_bank

; X = slot. Refuses a busy manager, an active or required module and a
; shutdown that returns C=1. C=0 removed; C=1, A = MOD_ERR_*. Preserves X.
_mod_unload:
    LDA #MOD_ERR_BUSY
    LDY mod_busy
    BNE unload_refused
    LDA #MOD_ERR_ID
    LDY mod_state,X
    BEQ unload_refused
    LDA #MOD_ERR_INUSE
    LDY mod_active,X
    BNE unload_refused
.if P65_EXTERNAL_BASIC
    JSR _provider_pinned
    BCC :+
    LDA #MOD_ERR_INUSE
    JMP unload_refused
:
.endif
    STX req_protect
    LDY #MOD_SLOTS-1
@dependent:
    CPY req_protect
    BEQ @next
    LDA mod_state,Y
    CMP #STATE_READY
    BCC @next
    PHY
    STY req_slot
    JSR requires_check
    PLY
    LDX req_protect
    LDA #MOD_ERR_DEPEND
    BCS unload_refused
@next:
    DEY
    BPL @dependent
    LDX req_protect
    JSR intact                  ; a damaged module cannot run its shutdown
    BCS @remove
    LDA $803C
    ORA $803D
    BEQ @remove
    LDA $803C
    STA gate_vec
    LDA $803D
    STA gate_vec+1
    PHX
    INC mod_busy
    LDA #0
    JSR call_entry
    STZ mod_busy
    PLX
    LDA #MOD_ERR_SHUTDOWN
    BCS unload_refused
@remove:
    JSR _mod_delete
    CLC
    JMP restore_bank

; Unload consumers before providers. Modules that refuse (and the providers
; they need) stay; C=1 then. Each shutdown is asked at most once.
_mod_unload_all:
    STZ all_refused
@pass:
    LDY #0
    LDA #$80
    STA all_bit
    LDX #MOD_SLOTS-1
@slot:
    LDA all_bit
    AND all_refused
    BNE @next
    PHY
    JSR _mod_unload
    PLY
    BCC @removed
    CMP #MOD_ERR_SHUTDOWN
    BNE @next
    LDA all_bit
    TSB all_refused
    BRA @next
@removed:
    INY
@next:
    LSR all_bit
    DEX
    BPL @slot
    TYA
    BNE @pass
.if P65_EXTERNAL_SHELL
    ; A resident foreground shell is not part of XDEL ALL.
    LDA mod_current
    BNE :+
.endif
    JSR end_foreground
.if P65_EXTERNAL_SHELL
:
.endif
    LDX #MOD_SLOTS-1
    LDA #0
@left:
.if P65_EXTERNAL_SHELL
    TAY
    TXA
    INC A
    CMP mod_current
    BEQ @current
    TYA
.endif
    ORA mod_state,X
.if P65_EXTERNAL_SHELL
    BRA @skip_current
@current:
    TYA
@skip_current:
.endif
    DEX
    BPL @left
    CMP #1
    RTS

; OS_IFACE_FIND: A = ID, Y = minimum version -> C=0, X = module ID,
; A = version; C=1, A = MOD_ERR_IFACE.
_iface_find:
    JSR iface_find
    JSR restore_bank
    LDA #MOD_ERR_IFACE
    BCS @end
    INX
    LDA find_version
@end:
    RTS

; JSR OS_IFACE_CALL / .byte id, minimum version. A, X, Y and flags pass to the
; provider and back. The provider is resolved anew on every call.
_iface_call:
    PHP
    STA gate_a
    LDA #2
    JSR inline_args
    PLA
    LDY #1
    JSR find_entry
    JSR restore_bank
    BCS @missing
    INX
    JMP gate_enter
@missing:
    PHX
    LDA #MOD_ERR_IFACE
    JMP gate_refuse

; X = slot: print the interfaces of one module for XINFO.
_mod_info:
    STX req_slot
    STZ req_i
@export:
    JSR next_export
    BCS @requirements
    LDA #<str_exp
    LDX #>str_exp
    JSR print_pair
    JSR _acia_put_newline
    INC req_i
    BRA @export
@requirements:
    STZ req_i
@requirement:
    JSR next_requirement
    BCS @end
    LDA #<str_req
    LDX #>str_req
    JSR print_pair
    JSR _con_at
    JSR find_entry
    LDA #'?'
    BCS :+
    TXA
    ADC #'1'
:
    JSR _acia_putc
    JSR _acia_put_newline
    INC req_i
    BRA @requirement
@end:
    JMP restore_bank

; A/X = label, os_ptr+Y = ID and version. Preserves Y.
print_pair:
    PHY
    JSR _acia_puts
    PLY
    LDA (os_ptr),Y
    JSR _print_byte
    JSR _con_space
    INY
    LDA (os_ptr),Y
    DEY
    JMP _print_byte

.segment "RODATA"
str_exp:    .byte "EXP ",0
str_req:    .byte "REQ ",0
