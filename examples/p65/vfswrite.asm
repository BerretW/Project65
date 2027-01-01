; VFSWRITE.P65 / VFSRAM.P65: non-overwriting VFS WRITE smoke test.
; Creates EE0:/VFSWR.BIN (must not already exist), writes a deterministic
; 600-byte payload and reads it back through OS_VFS. Leaves the file on EE0.
.setcpu "65C02"
.macpack longbranch
.include "kernel_api.inc"

REQ = $1800
PATH = $1810
BUFFER = $2000
SIZE = 600
fd = $80
active = $81
error = $82
ptr = $83

.segment "HEADER"
    .res 64, 0
.segment "CODE"
    STZ active
    LDX #path_end-path-1
@path:
    LDA path,X
    STA PATH,X
    DEX
    BPL @path
    JSR clear
    LDA #(VFS_OPEN_WRITE | VFS_OPEN_CREATE)
    STA REQ+VFS_REQ_FLAGS
    JSR open
    jcs fail
    ; A predictable pattern crossing page and transport packet boundaries.
    LDA #>BUFFER
    STA ptr+1
    STZ ptr
    LDY #0
@fill:
    TYA
    EOR ptr+1
    STA (ptr),Y
    INY
    BNE :+
    INC ptr+1
:
    CPY #<SIZE
    BNE @fill
    LDA ptr+1
    CMP #>(BUFFER+SIZE)
    BNE @fill
    JSR transfer
    LDX #VFS_OP_WRITE
    JSR call
    jcs fail
    JSR check_size
    jcs fail
    JSR close
    jcs fail
    ; Poison the buffer before READ, so stale data cannot make it pass.
    LDX #0
@poison:
    STZ BUFFER,X
    STZ BUFFER+$100,X
    STZ BUFFER+$200,X
    INX
    BNE @poison
    JSR clear
    LDA #VFS_OPEN_READ
    STA REQ+VFS_REQ_FLAGS
    JSR open
    BCS fail
    JSR transfer
    LDX #VFS_OP_READ
    JSR call
    BCS fail
    JSR check_size
    BCS fail
    LDA #>BUFFER
    STA ptr+1
    STZ ptr
    LDY #0
@verify:
    TYA
    EOR ptr+1
    CMP (ptr),Y
    BNE mismatch
    INY
    BNE :+
    INC ptr+1
:
    CPY #<SIZE
    BNE @verify
    LDA ptr+1
    CMP #>(BUFFER+SIZE)
    BNE @verify
    JSR transfer
    LDX #VFS_OP_READ
    JSR call
    BCS fail
    LDA REQ+VFS_REQ_DONE
    ORA REQ+VFS_REQ_DONE+1
    BNE mismatch
    JSR close
    BCS fail
    OS_PRINTLN pass
    RTS

mismatch:
    LDA #VFS_ERR_IO
fail:
    STA error
    LDA active
    BEQ @report
    JSR clear
    LDA fd
    STA REQ+VFS_REQ_FD
    LDX #VFS_OP_ABORT
    JSR call
@report:
    OS_PRINT fail_msg
    LDA error
    JSR ROM_PRINTHEX
    JSR ROM_PUTNL
    RTS

clear:
    LDX #VFS_REQ_SIZE-1
:
    STZ REQ,X
    DEX
    BPL :-
    RTS

open:
    LDA #<PATH
    STA REQ+VFS_REQ_PATH
    LDA #>PATH
    STA REQ+VFS_REQ_PATH+1
    LDX #VFS_OP_OPEN
    JSR call
    BCS @done
    LDA REQ+VFS_REQ_FD
    STA fd
    INC active
    CLC
@done:
    RTS

transfer:
    JSR clear
    LDA fd
    STA REQ+VFS_REQ_FD
    LDA #<BUFFER
    STA REQ+VFS_REQ_BUFFER
    LDA #>BUFFER
    STA REQ+VFS_REQ_BUFFER+1
    LDA #<SIZE
    STA REQ+VFS_REQ_COUNT
    LDA #>SIZE
    STA REQ+VFS_REQ_COUNT+1
    RTS

check_size:
    LDA REQ+VFS_REQ_DONE
    CMP #<SIZE
    BNE @bad
    LDA REQ+VFS_REQ_DONE+1
    CMP #>SIZE
    BNE @bad
    CLC
    RTS
@bad:
    LDA #VFS_ERR_IO
    SEC
    RTS

close:
    JSR clear
    LDA fd
    STA REQ+VFS_REQ_FD
    LDX #VFS_OP_CLOSE
    JSR call
    BCS @done
    STZ active
@done:
    RTS

call:
    LDA #<REQ
    LDY #>REQ
    JMP OS_VFS

.segment "RODATA"
.if .defined(VFS_RAM_TEST)
path: .asciiz "RAM:/VFSRAM"
path_end:
pass: .asciiz "VFSRAM PASS: 600 BYTES VERIFIED"
fail_msg: .asciiz "VFSRAM FAIL: "
.else
path: .asciiz "EE0:/VFSWR.BIN"
path_end:
pass: .asciiz "VFSWRITE PASS: 600 BYTES VERIFIED"
fail_msg: .asciiz "VFSWRITE FAIL: "
.endif
