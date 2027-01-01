; kernel_api.inc - AppartusOS public kernel API
;
; Include this file in your 65C02 assembly programs to access
; all OS services through the fixed ROM jump table.
;
; Usage example:
;   .include "kernel_api.inc"
;
;   ; Print a string (A=lo, X=hi, null-terminated)
;   LDA #<my_string
;   LDX #>my_string
;   JSR OS_PUTS
;
;   ; Save a file to RAMDisk
;   LDA #<filename       ; os_ptr = filename string
;   STA OS_ZP_OSPTR
;   LDA #>filename
;   STA OS_ZP_OSPTR+1
;   LDA #<$4000          ; rd_src = source address
;   STA OS_ZP_RDSRC
;   LDA #>$4000
;   STA OS_ZP_RDSRC+1
;   LDA #<$0100          ; rd_size_lo/hi = 256 bytes
;   STA OS_ZP_SIZELO
;   LDA #>$0100
;   STA OS_ZP_SIZEHI
;   LDA #<$4000          ; load address (where program runs)
;   STA OS_ZP_ARG0
;   LDA #>$4000
;   STA OS_ZP_ARG1
;   LDA #RDF_RUN         ; 0 for a data file
;   STA OS_ZP_RDTMP
;   JSR OS_RD_SAVE
;   ; C=0 saved; C=1 refused and the disk is unchanged
;
; ============================================================
; Part 1 – Base ROM jump table (from jumptable.inc65)
; ============================================================

ROM_RST       = $FF00   ; Restart (jump to main/bootloader)
ROM_INTEN     = $FF03   ; Enable IRQ (CLI)
ROM_INTDI     = $FF06   ; Disable IRQ (SEI)
ROM_PUTC      = $FF09   ; Print char in A
ROM_PUTS      = $FF0C   ; Print null-terminated string (A=lo, X=hi)
ROM_GETC      = $FF0F   ; Blocking receive → A
ROM_SCAN      = $FF12   ; Non-blocking receive → A (0 = nothing)
ROM_PUTNL     = $FF15   ; Send CR+LF
ROM_PRINTNL   = $FF18   ; Print string + CR+LF (A=lo, X=hi)
ROM_PRINTLN   = $FF18   ; Alias for println
ROM_PRTBYTE   = $FF1B   ; Print A as 2 hex digits
ROM_PRINTHEX  = $FF1E   ; Print A as '$' + 2 hex digits
ROM_INSCAN    = $FF21   ; Scan ACIA input (non-blocking) → A
ROM_GETINP    = $FF24   ; Wait for ACIA input → A
ROM_DELAY     = $FF27   ; Software delay (A = count)
ROM_ACIA_INIT = $FF2A   ; Init ACIA (19200 8N1)
ROM_IRQ_INIT  = $FF2D   ; Disable VIA IRQ sources
ROM_NMI_INIT  = $FF30   ; Compatibility no-op (V11 has no VIA NMI source)
ROM_INIT_VEC  = $FF33   ; Set IRQ/NMI vectors to default ISR

; ============================================================
; Part 2 – AppartusOS extended jump table ($FF36+)
; ============================================================
;
; Changes in AppartusOS 2.1 (all addresses are unchanged):
;   OS_RD_SAVE  also replaces an existing file; checks everything first
;   OS_RD_RUN   refuses data files and targets outside $1800-$5FFF
;               (EXRAM card: $1800-$7EEF legacy, $1800-$7E6F AP3)
;   OS_RD_CPY   handles overlapping blocks, keeps the size, clobbers X as well
;   PICO_*      return C=1 when no PicoVGA card answers
;
; EXRAM builds with a card store file data in banks owned by
; BANK_OWNER_RAMDISK. The addresses and arguments below are unchanged; RDE_STOR
; is then a page number, not an address. OS_RD_INIT releases all those banks and
; OS_RD_FREE prints six hex digits. The selected bank is restored.

OS_SHELL      = $FF36   ; Enter OS shell (does not return)
OS_RD_INIT    = $FF39   ; Format/initialise RAMDisk
OS_RD_LIST    = $FF3C   ; Print directory listing to ACIA
OS_RD_FIND    = $FF3F   ; Find file (os_ptr→name) → rd_idx; C=0 found; clobbers A, X, Y
OS_RD_SAVE    = $FF42   ; Create or replace a file (see ZP args below); C=1 refused
OS_RD_DEL     = $FF45   ; Delete file (rd_idx = entry index); C=1 missing or open
OS_RD_RUN     = $FF48   ; Copy+run program (rd_idx = entry index); C=1 not started
OS_RD_FREE    = $FF4B   ; Print free space to ACIA
OS_RD_CPY     = $FF4E   ; Copy rd_size_hi:lo bytes rd_src→rd_dst; may overlap

; ============================================================
; Part 2b – VFS / file-descriptor API ($FF51+)
; ============================================================
; Devices: CON  NULL  VIA  PICO (write-only PicoVGA)
; Pre-opened: FD 0 = stdin (CON), FD 1 = stdout (CON), FD 2 = stderr (CON)
; User FDs:   FD 3..5  (opened by OS_FOPEN, closed by OS_FCLOSE)
;
; Calling convention:
;   OS_FIO_INIT               — call once at boot (done by main_appartus.c)
;   OS_FOPEN  A=lo, X=hi      — open by name; Out: A=fd (3-5), C=1 error
;   OS_FCLOSE X=fd            — close; FDs 0-2 protected
;   OS_FGETC  X=fd            — Out: A=byte, C=0 ok; C=1 EOF/error
;   OS_FPUTC  A=byte, X=fd    — Out: C=0 ok; C=1 error (files are read-only)
;
; Example — dump file HELLO to console:
;   LDA #<str_hello           ; "HELLO",0
;   LDX #>str_hello
;   JSR OS_FOPEN              ; A=fd, C=0 if found
;   BCS not_found
;   TAX
; loop: JSR OS_FGETC          ; X=fd
;   BCS done                  ; EOF
;   JSR ROM_PUTC
;   BRA loop
; done: JSR OS_FCLOSE

OS_FIO_INIT   = $FF51   ; Init FD table, open FD 0/1/2 as CON
OS_FOPEN      = $FF54   ; Open file/device (A=name_lo, X=name_hi) → A=fd
OS_FCLOSE     = $FF57   ; Close fd (X=fd)
OS_FGETC      = $FF5A   ; Read byte (X=fd) → A; C=1 EOF
OS_FPUTC      = $FF5D   ; Write byte (A=byte, X=fd) → C=1 error

; PicoVGA calls return C=0, or C=1 without writing when no card answers its API
; ID register. They preserve X and Y and do not provide write pacing.
PICO_PUTC     = $FF60   ; A=character/control code
PICO_CLEAR    = $FF63   ; Clear screen, preserve control bits; modifies A
PICO_COLOR    = $FF66   ; A=foreground + 16*background
PICO_CURSOR   = $FF69   ; X=column 0-39, Y=row 0-24

; Atomically read the 16-bit 100 Hz tick counter. Wraps after 65536 ticks.
; A=low, X=high; Y and interrupt state preserved.
OS_TICK_READ  = $FF6C

; Submit one PicoVGA A5/A6 SD command. A=opcode, X=payload length (0..130),
; OS_ZP_OSPTR points to the payload. On success C=0, A=0; the terminal result
; remains available until the caller sends ACK (opcode 0). On error C=1:
; A=1 device unavailable, 2 invalid argument, 3 wrong state, 4 timeout,
; 5 SD operation error, 6 rejected packet. For error 5, read bank 5 and
; diagnostic metadata before ACK. Timeout does not cancel the operation.
; Clobbers A, X, Y and the selected response bank; not reentrant.
; Registers are not fenced for the caller: before reading a response, order the
; accesses with the $C0FF fence (hardware/picovga/PGA2350-SD.md). The fence
; acknowledges writes and the response cache, not completion of SD I/O.
OS_SD_COMMAND = $FF6F

; Error codes of OS_SD_OPEN and OS_SD_IO in A: 1 no SD card interface, 2 bad
; argument, 3 busy or owned by someone else, 4 timeout, 5 failed, 6 rejected.
; Exclusive, non-reentrant read session. OS_SD_OPEN: A=34 (file) or 43
; (directory), X=path length, OS_ZP_OSPTR=absolute path; C=0 on success.
; OS_SD_IO: A=0 reads up to 128 file bytes, returning C=0, X=count and
; OS_ZP_OSPTR=buffer (X=0 at EOF); A=1 closes the session. C=1 means error.
; Buffer contents are valid until the next SD call. These routines own and
; unmount only a card that was idle and unowned on entry. They clobber A, X,
; Y and the selected response bank. If a timeout leaves an operation busy,
; wait until it finishes and call OS_SD_IO with A=1 to attempt cleanup;
; cleanup may return C=1 even when it successfully releases the card.
OS_SD_OPEN    = $FF72
OS_SD_IO      = $FF75

; P65 EXRAM build only. Select/call require A < detected bank count; C=1 invalid.
; BANK_CALL takes OS_ZP_OSPTR = target ($8000-$BFFF); target returns with RTS.
OS_EXRAM_SELECT = $FF78
OS_EXRAM_BANK   = $FF7B  ; A = software mirror (not a hardware read)
OS_BANK_CALL    = $FF7E
OS_EXRAM_READ   = $FF81  ; X=bank, OS_ZP_OSPTR=address; returns A=byte
OS_EXRAM_WRITE  = $FF84  ; X=bank, OS_ZP_OSPTR=address, A=byte
OS_EXRAM_INFO   = $FF87  ; C=1 probe passed; A=8 or 32 banks (0 on failure), X=$40

; Bank ownership (EXRAM build only). C=0 success, C=1 refused and nothing changes.
; Owners are $01-$04 and $10-$FF. Banks must be below the detected count.
; Not for interrupt handlers. See docs/p65/EXRAM_KERNEL_API.md.
OS_BANK_ALLOC   = $FF8A  ; A=owner → A=highest free bank; clobbers X, Y
OS_BANK_FREE    = $FF8D  ; X=bank, A=owner; keeps A, X, Y
OS_BANK_CLAIM   = $FF90  ; X=bank, A=owner; keeps A, X; clobbers Y
OS_BANK_COUNT   = $FF93  ; A=owner or 0 (free) → A=banks; clobbers X, Y

; Block copy (EXRAM build only). A=owner of the destination bank, X=source bank,
; Y=destination bank, OS_ZP_RDSRC/RDDST=offsets $0000-$3FFF inside the bank (not
; $8000 addresses), OS_ZP_SIZELO/HI=length $0000-$4000. Each offset + length
; must be <= $4000. The source may belong to anyone; ranges in one bank may
; overlap. C=0, A=0 copied; C=1, A=BANK_ERR_* and nothing changes.
; Clobbers A, X, Y and, on success, OS_ZP_RDSRC, RDDST and SIZELO/HI. The
; selected bank is kept. Not reentrant; not for interrupt handlers.
OS_BANK_COPY    = $FF96

; RAMDisk maintenance for RDPACK.P65 (EXRAM build with P65_ENABLE_PACK).
; A = RD_MAINT_*. C=0 success; C=1 refused and nothing changes. On older ROMs
; this address holds other code: call only if the byte at OS_RD_MAINT is $4C
; (JMP). An EXRAM ROM without PACK returns C=1 and A unchanged.
;   CHECK   validates the header, the bank map, the bank owners and that no
;           file is open; A = banks in use, else A = RD_MAINT_ERR_*.
;   BANK    X = logical bank -> A = physical bank; C=1: not in use. Keeps X.
;   COMMIT  checks as CHECK, then lowers the free page (RDH_FREE) to the end
;           of the last file and releases the banks behind it; A = banks in
;           use. A damaged entry keeps the free page: compare it afterwards.
; The storage pages of the disk are logical: page p is page p AND 63 of logical
; bank p / 64. Change RDE_STOR only after CHECK, and data only with
; OS_BANK_COPY (owner BANK_OWNER_RAMDISK). CHECK and COMMIT clobber X, Y,
; OS_ZP_RDPTR, RDSRC and SIZELO/HI. The selected bank is kept.
OS_RD_MAINT          = $FFB1
RD_MAINT_CHECK       = 0
RD_MAINT_BANK        = 1
RD_MAINT_COMMIT      = 2
RD_MAINT_ERR_NONE    = 0  ; no service, or no EXRAM RAMDisk
RD_MAINT_ERR_CORRUPT = 1
RD_MAINT_ERR_BUSY    = 2  ; a RAMDisk file is open

; VFS native read access and optional SD WRITE (docs/p65/VFS_ABI.md).
; SD WRITE (CREATE or CREATE|TRUNCATE) is supported by the external BASIC
; kernel only. Other ROMs return VFS_ERR_UNSUPPORTED. Present when the byte at
; OS_VFS is $4C (JMP) and the byte at OS_VFS_ABI_BYTE is VFS_ABI_VERSION; a
; ROM built without VFS has 0 there and returns VFS_ERR_UNSUPPORTED.
; X=VFS_OP_*, A/Y=low/high address of a VFS_REQ_SIZE request. The request and
; the path must start in $0200-$7EFF; a READ buffer must lie wholly in
; $0200-$7FFF. C=0, A=0 on success; C=1, A=VFS_ERR_*. Clobbers A, X, Y and OS
; zero page; keeps the interrupt flag and the selected EXRAM bank. Not
; reentrant; not for interrupt handlers. OS_FCLOSE and OS_FIO_INIT also
; release VFS descriptors, and OS_FGETC reads them (on an SD descriptor it
; clobbers os_ptr).
OS_VFS            = $FFB4
OS_VFS_ABI_BYTE   = $FFB7
VFS_ABI_VERSION   = 1

VFS_OP_OPEN       = 0
VFS_OP_CLOSE      = 1
VFS_OP_READ       = 2
VFS_OP_WRITE      = 3
VFS_OP_SEEK       = 4     ; read descriptor, absolute unsigned byte offset
VFS_OP_OPENDIR    = 5
VFS_OP_READDIR    = 6
VFS_OP_STAT       = 7     ; path, flags=0, dirent buffer/count; done=102
VFS_OP_DELETE     = 8     ; file path, flags=0; no descriptor allocated
VFS_OP_RENAME     = 9     ; path + buffer (second path), count includes NUL, flags=0
VFS_DIRENT_SIZE   = 102
VFS_DIRENT_ATTR   = 0
VFS_DIRENT_LEN    = 1
VFS_DIRENT_BYTES  = 2
VFS_DIRENT_NAME   = 6
VFS_ATTR_DIR      = 1
VFS_ATTR_READONLY = 2
VFS_OP_ABORT      = 12
; External BASIC kernel: module-only register/unregister. A/Y points to a
; 10-byte record in the current bank ($8040-$BFF6): interface, unit, name[8]
; (uppercase ASCII A-Z/0-9, NUL padded; exact 8 characters permitted).
VFS_OP_REGISTER   = 13
VFS_OP_UNREGISTER = 14
VFS_OP_WORKSPACE  = 15    ; A/Y -> volatile fixed RAM, provider only
VFS_OP_MKDIR      = 16    ; path, flags=0; create one directory
VFS_OP_RMDIR      = 17    ; path, flags=0; remove empty directory
VFS_WORKSPACE_SIZE = 522  ; 10-byte block request + 512-byte sector
VFS_REG_SIZE      = 10
VFS_REG_IFACE     = 0
VFS_REG_UNIT      = 1
VFS_REG_NAME      = 2
VFS_REQ_UNIT      = 14    ; kernel-supplied ONLY in provider scratch requests
OS_VFS_PROVIDER_SIG = $FFC8 ; "VFSP",1 (check all 5 bytes) in capable ROMs
VFS_PROVIDER_ABI  = 1

; Optional deferred IRQ API ("IRQD",1). Expansion IRQ2..6 only.
; BIND: A=low I/O port ($C030..$C07F or $C0A0..$C0FF), X=line,
; Y=AND mask clearing the device-local IRQ enable in a readable register.
; Must bind before enabling IRQ. C=1 means invalid or already owned.
; UNBIND: X=line; masks source and releases ownership. TAKE: X=line,
; C=0/A=0 or 1 (coalesced event, cleared on read); C=1 if not owned.
; ISR masks the source; driver handles results, then re-arms if needed.
OS_IRQ_SIG        = $FFCD
OS_IRQ_BIND       = $FFD2
OS_IRQ_UNBIND     = $FFD5
OS_IRQ_TAKE       = $FFD8
IRQ_ABI_VERSION   = 1
; Optional copied ACK code ("IRQA",1), IRQ2..6. A/Y=pointer to exactly 32
; bytes in the current EXRAM bank, X=line. IRQD TAKE/UNBIND work for both modes.
; Called from IRQ or unload with A=0 ACK / A=1 quiesce, Y=line.
; Position independent, bounded, RTS, C=0 success/C=1 failure. No CLI,
; bank changes, OS calls, shared ZP or state outside assigned device registers.
; The IRQ ISR preserves foreground registers and banks. C=1 or a persistent
; source quarantines CPU IRQ; IRQ ON explicitly retries from the shell.
OS_IRQ_ACK_SIG    = $FFDB
OS_IRQ_BIND_ACK   = $FFE0
OS_IRQ_FAULT      = $FFE3 ; A=0 no fault, A=1..8 IRQ0..7 (read-only)
IRQ_ACK_ABI_VERSION = 1
IRQ_ACK_CODE_SIZE = 32
; Optional external shell bridge ("SHLL",1); check all five signature bytes.
; EXEC: A/Y points to a NUL-terminated uppercase line (max 63 bytes).
; Returns C=0 when dispatched (command prints its own result), C=1 if invalid
; or nested. Always restores caller's bank; XBANK is monitor-only.
; GETLINE: A/Y points to a fixed RAM buffer of 64 bytes, returns Y=length,
; C=1 overflow. Existing console history/echo/ESC behavior.
; Reserved shell workspace $1000-$17FF on this profile only.
OS_SHELL_SIG      = $FFE6
OS_SHELL_EXEC     = $FFEB
OS_SHELL_GETLINE  = $FFEE
; Versioned module control gateway: X=operation. LOAD_PATH: A/Y points
; to fixed-RAM VFS path, A=module ID on success, C=1, A=P65_ERR_* on failure;
; Y=VFS error (0 for image error), X=retained descriptor if cleanup failed.
; RUN_ID: A=module ID, C=1 refused. Both restore caller's selected bank.
; Unknown operation returns C=1 and A=MOD_ERR_ENTRY.
OS_MOD_CONTROL     = $FFF1
MOD_CTL_LOAD_PATH  = 0
MOD_CTL_RUN_ID     = 1
; Exclusive shell workspace. ENTER/LEAVE use current module ID, no arguments.
; Claim before touching $1000-$17FF or calling shell EXEC/GETLINE; release
; before returning. RESET clears the claim, as does return from XRUN.
MOD_CTL_SHELL_ENTER = 2
MOD_CTL_SHELL_LEAVE = 3
MOD_CTL_BANK_OWNER  = 4 ; A=physical bank, returns A=owner or C=1 invalid
MOD_CTL_STORAGE_QUERY = 7 ; A=1 native SPI Flash, older ROM rejects
MOD_CTL_BOOT_QUERY  = 6 ; shell owner only: A=1 during reset boot, else 0
MOD_CTL_IRQ_CLEAR   = 8 ; shell owner only: clear the IRQ fault and CLI
MOD_CTL_HEADER      = 9 ; A=module ID; A/Y -> copy of its header (volatile)
MOD_CTL_RD_REPLY    = 5 ; A=opaque error token returned in X by OS_RD_*, prints message
SHELL_ABI_VERSION = 1
SHELL_WORKSPACE   = $1000

VFS_PROVIDER_MIN  = $60   ; available general filesystem interface IDs
VFS_PROVIDER_MAX  = $7F

VFS_OPEN_READ     = $01
VFS_OPEN_WRITE    = $02
VFS_OPEN_CREATE   = $04
VFS_OPEN_TRUNCATE = $08

VFS_REQ_FD        = 0     ; OPEN returns it; input to READ, CLOSE and ABORT
VFS_REQ_FLAGS     = 1     ; OPEN only: VFS_OPEN_READ
VFS_REQ_PATH      = 2     ; word, OPEN: NUL-terminated path
VFS_REQ_BUFFER    = 4     ; word, READ/WRITE: buffer in fixed RAM
VFS_REQ_COUNT     = 6     ; word, READ/WRITE: bytes wanted
VFS_REQ_DONE      = 8     ; word, output: confirmed bytes transferred
VFS_REQ_OFFSET    = 10    ; dword, SEEK absolute position
VFS_REQ_RESERVED  = 15    ; must be 0
VFS_REQ_SIZE      = 16
VFS_PATH_MAX      = 95    ; bytes without the NUL, device prefix included

VFS_ERR_INVALID     = 1   ; request, path, mode or range
VFS_ERR_VOLUME      = 2   ; unknown volume, or no SD card interface
VFS_ERR_MEDIA       = 3
VFS_ERR_BUSY        = 4   ; SD session in use, or no free descriptor
VFS_ERR_NOT_FOUND   = 5
VFS_ERR_EXISTS      = 6
VFS_ERR_READ_ONLY  = 7
VFS_ERR_FULL       = 8
VFS_ERR_IO          = 9
VFS_ERR_UNSUPPORTED = 10
VFS_ERR_BADF        = 11
VFS_ERR_CORRUPT     = 12

; Native SD write stream, present only when OS_SD_WRITE_ABI = 1 and
; OS_SD_CREATE contains JMP. The existing SD transport remains exclusive.
; CREATE: OS_ZP_OSPTR = fixed-RAM absolute path, X = length. C=1/A=8
; means the file exists and the caller must choose REPLACE or CANCEL.
; Keep the path unchanged until REPLACE/CANCEL. Other errors clean up.
; PUTC: A=byte, preserves X/Y, buffers bytes and latches failures.
; FINISH flushes, syncs and closes; C=1 means failure. CANCEL closes a
; mounted session without writing (after CREATE returned A=8).
; Only call while owning the session. Not reentrant or interrupt-safe.
OS_SD_WRITE_ABI = $FFB8
SD_WRITE_ABI_VERSION = 1
OS_SD_CREATE = $FFB9
OS_SD_REPLACE = $FFBC
OS_SD_PUTC = $FFBF
OS_SD_FINISH = $FFC2
OS_SD_CANCEL = $FFC5

BANK_ERR_OWNER  = 1      ; A is not a valid owner
BANK_ERR_BANK   = 2      ; source or destination bank not detected
BANK_ERR_ACCESS = 3      ; destination bank is free or has another owner
BANK_ERR_RANGE  = 4      ; offset + length leaves the 16 KiB bank

BANK_OWNER_KERNEL  = $01
BANK_OWNER_P65     = $02  ; foreground scratch, freed when XRUN returns
BANK_OWNER_BASIC   = $03  ; reserved for BankBASIC
BANK_OWNER_RAMDISK = $04
BANK_OWNER_APP     = $10  ; first of $10-$FF, free for applications

; Resident modules (EXRAM build only). See docs/p65/P65_APPLICATION_ABI.md and
; docs/p65/P65_MODULE_GUIDE.md.
P65_KERNEL_ABI     = 3
MOD_SLOTS          = 8    ; module IDs are 1-8
MOD_OWNER          = $08  ; module ID n owns its banks as $08+n-1
P65_TYPE_APP       = 1
P65_TYPE_DRIVER    = 2
P65_TYPE_LIBRARY   = 3
P65_TYPE_BASIC_EXT = 4    ; AppartusBASIC keywords, not run by XRUN
P65_TYPE_SERVICE   = 5

; JSR OS_MOD_CALL / .byte module (0 = current), logical bank / .addr target
; A, X, Y and flags pass to the target and back; OS_ZP_OSPTR is clobbered.
; Nests. A refused call returns C=1, A=MOD_ERR_*. Not for interrupt handlers.
OS_MOD_CALL        = $FF99
; X=module (0 = current), A=logical bank -> A=physical, X=owner; keeps Y.
OS_MOD_BANK        = $FF9C
; A/X=source table (flags, open, read, close) -> A=module ID, C=1 A=P65_ERR_*.
OS_P65_LOAD        = $FF9F
OS_MOD_CURRENT     = $FFA2  ; A=running module ID, 0 = none
; A=interface ID, Y=minimum version -> C=0, X=module ID, A=version of the one
; resident provider; C=1, A=MOD_ERR_IFACE. Clobbers Y, OS_ZP_OSPTR.
OS_IFACE_FIND      = $FFA5
; JSR OS_IFACE_CALL / .byte interface ID, minimum version
; Like OS_MOD_CALL, with the provider resolved anew on every call. A missing
; provider returns C=1, A=MOD_ERR_IFACE; X and Y unchanged.
OS_IFACE_CALL      = $FFA8
; X=module ID: run its shutdown and remove it. C=0 done; C=1, A=MOD_ERR_*.
OS_MOD_UNLOAD      = $FFAB

; BASIC extensions, ABI 1 (removed in V12; the numbers stay reserved).
; A BASIC_EXT module starts its code area at $8040 with the ABI version and
; its keyword list ("NAME",0 ...,0); the header entry handles every event.
BASIC_EXT_ABI      = 1
BASIC_EXT_CMD      = 0    ; X = keyword index, Y = 1 direct line, 0 running
BASIC_EXT_PROMPT   = 1    ; X = 1 if the last line was stored; return A = max
BASIC_EXT_LINE     = 2    ; X/Y = input buffer; return Y = new length
BASIC_EXT_ERR_SYNTAX = 0  ; handler return C=1, A = error
BASIC_EXT_ERR_RANGE  = 1
BASIC_EXT_ERR_FULL   = 2
BASIC_EXT_ERR_UNDEF  = 3
; Program text: lines [number lo][hi][text][0] from BASIC_PROGRAM, then a line
; with number 0. Change it only after BX_EDIT; change text only with BX_STORE.
BASIC_PROGRAM      = $2000
; Interpreter services for a running handler: X = BX_*, A/Y = argument.
; C=0 success; C=1 refused. Clobbers X; A/Y are results.
OS_BASIC_EXT       = $FFAE
BX_PEEK            = 0    ; A = next non-blank character of the statement
BX_SKIP            = 1    ; step over it; A = the next non-blank
BX_NUMBER          = 2    ; decimal, $hex or 0b number -> A/Y; C=1 none
BX_EXPR            = 3    ; numeric expression -> A/Y
BX_HOOK            = 4    ; A = 1: line hook on for this module, 0: off
BX_EDIT            = 5    ; direct line only; A/Y = free program bytes
BX_STORE           = 6    ; direct line only; store "number text" from A/Y
BX_PRINT           = 7    ; PRINT items using the PicoVGA text console
BX_COUNT           = 8

; Optional terminal service exported by SHELL.P65 via OS_IFACE_CALL.
; X = operation, A/Y = parameters. C=1, A=TERM_ERR_* or MOD_ERR_*.
; A/X/Y and OS_ZP_OSPTR are volatile. No calls from IRQ.
IFACE_TERMINAL      = $21
TERM_VERSION        = 1
TERM_INIT           = 0  ; reset rendition/show cursor; A=80,Y=24 (default geometry)
TERM_CLEAR          = 1  ; erase screen and home
TERM_GOTOXY         = 2  ; A=column 0..79, Y=row 0..23
TERM_COLOR          = 3  ; A=foreground 0..7, Y=background 0..7 (ANSI order)
TERM_ATTR           = 4  ; A=SGR 0,1,7,22,27
TERM_CURSOR         = 5  ; A=0 hide,1 show
TERM_PUTS           = 6  ; A/Y=NUL-terminated printable ASCII in fixed app RAM
TERM_GETKEY         = 7  ; blocking: A=ASCII or TERM_KEY_*, Y=0 (no modifiers)
TERM_GETSIZE        = 8  ; A=80,Y=24 defaults, not a terminal probe
TERM_SCROLL         = 9  ; A=lines 1..24, Y=0 up,1 down
TERM_RESET          = 10 ; default rendition, visible cursor
TERM_PUTC           = 11 ; A=raw byte
TERM_ERASE_LINE     = 12 ; clear whole line, keep cursor
TERM_VGA_VIEW       = 13 ; optional: A=0 serial only,1 left 40 columns,2 right 40
                        ; C=1 unsupported/no card; serial stays active
TERM_ERR_INVALID    = 1
TERM_ERR_SEQUENCE   = 2
TERM_KEY_UP         = $80
TERM_KEY_DOWN       = $81
TERM_KEY_RIGHT      = $82
TERM_KEY_LEFT       = $83
TERM_KEY_HOME       = $84
TERM_KEY_END        = $85
TERM_KEY_INSERT     = $86
TERM_KEY_DELETE     = $87
TERM_KEY_PAGEUP     = $88
TERM_KEY_PAGEDOWN   = $89
TERM_KEY_F1         = $90
TERM_KEY_F12        = $9B

; Optional PicoVGA text graphics interface, version 1.
; X = operation, A/Y = parameters. C=1 refused/unavailable.
IFACE_PICOVGA       = $20
VGA_CLEAR           = 0
VGA_COLOR           = 1   ; A = packed foreground + 16*background, 0..7 each
VGA_FOREGROUND      = 2   ; A = foreground 0..7, keep background
VGA_LOCATE          = 3   ; A = column 0..39, Y = row 0..24
VGA_PUTC            = 4   ; A = character
VGA_PRESENT         = 5   ; C=0 when the device is available

; Block device interface, version 1 (IDs $10-$1F; $10 = floppy drive 0).
; X = function, A/Y = request address. C=0, A=0 done; C=1, A = BLK_ERR_*.
; Request and buffer must be in fixed RAM $0200-$7FFF.
IFACE_FLOPPY       = $10
BLK_INFO           = 0    ; buffer: sector size .word, sectors .dword, flags, 0
BLK_READ           = 1
BLK_WRITE          = 2
BLK_STATUS         = 3    ; sets request status byte
BLK_RESET          = 4    ; reset and recalibrate
BLK_REQ_UNIT       = 0
BLK_REQ_STATUS     = 1
BLK_REQ_LBA        = 2    ; .dword
BLK_REQ_COUNT      = 6
BLK_REQ_BUFFER     = 7    ; .word
BLK_REQ_FLAGS      = 9
BLK_REQ_SIZE       = 10
BLK_F_KEEP         = $01  ; flags: keep the motor on for a following request
BLK_ST_READY       = $01
BLK_ST_MEDIA       = $02
BLK_ST_WP          = $04
BLK_INFO_RO        = $01
BLK_INFO_REMOVABLE = $02
BLK_ERR_REQUEST    = 1    ; bad function, count or address
BLK_ERR_UNSUPPORTED = 2
BLK_ERR_NO_MEDIA   = 3
BLK_ERR_TIMEOUT    = 4
BLK_ERR_READ       = 5    ; CRC or missing sector
BLK_ERR_RANGE      = 6
BLK_ERR_PROTECTED  = 7
BLK_ERR_ABSENT     = 8    ; no such unit
BLK_ERR_WRITE      = 9    ; write failed (media may be partially modified)

; Floppy-specific control (separate interface; block ABI $10 stays at v1).
; X=FDC_CTL_DIAG: print read-only physical/media diagnostics to console.
; X=FDC_CTL_FORMAT: A=explicit native profile (0..3), prompts for Y before
; any write. FAT12 must be unloaded; Y is read from the serial console.
; C=0 success/cancel; C=1 A=BLK_ERR_*; on failure disk may be incomplete.
IFACE_FDC_CONTROL = $11
FDC_CTL_DIAG      = 0
FDC_CTL_FORMAT    = 1
FDC_FMT_1440      = 0
FDC_FMT_360       = 1
FDC_FMT_720       = 2
FDC_FMT_1200      = 3

MOD_ERR_ID         = $F0  ; no such module
MOD_ERR_BANK       = $F1  ; logical bank outside the module
MOD_ERR_ENTRY      = $F2  ; target outside $8000-$BFFF
MOD_ERR_IFACE      = $F3  ; no provider for the interface and version
MOD_ERR_INUSE      = $F4  ; module is on the call chain
MOD_ERR_DEPEND     = $F5  ; another module requires it
MOD_ERR_SHUTDOWN   = $F6  ; its shutdown refused
MOD_ERR_BUSY       = $F7  ; called from init, shutdown or a loader source

P65_SOURCE_PADDED  = $80  ; flags: ignore bytes past the declared size
P65_ERR_IMAGE      = 1    ; invalid image, hardware or source error
P65_ERR_LEGACY     = 2    ; version 1 image
P65_ERR_SLOTS      = 3    ; all slots used
P65_ERR_BANKS      = 4    ; not enough free banks
P65_ERR_CONFLICT   = 5    ; an exported interface is already provided
P65_ERR_DEPEND     = 6    ; a required interface is missing
P65_ERR_INIT       = 7    ; init returned C=1
P65_ERR_BUSY       = 8    ; loading or shutting down a module already

; ============================================================
; Part 3 – OS zero page variable addresses
; (read/write these to pass arguments to OS routines)
; ============================================================

OS_ZP_ARG0    = $40     ; Byte arg 0 (e.g. load_addr lo for SAVE)
OS_ZP_ARG1    = $41     ; Byte arg 1 (e.g. load_addr hi for SAVE)
OS_ZP_OSPTR   = $42     ; 2-byte pointer: filename for FIND/SAVE ($42 lo, $43 hi)
OS_ZP_RDPTR   = $44     ; 2-byte RAMDisk entry pointer ($44 lo, $45 hi)
OS_ZP_RDIDX   = $46     ; Dir entry index (0-15) for DEL/RUN
OS_ZP_RDTMP   = $47     ; SAVE: RDF_RUN for a program, 0 for data
OS_ZP_RDSRC   = $49     ; 2-byte copy source ($49 lo, $4A hi)
OS_ZP_RDDST   = $4B     ; 2-byte copy dest ($4B lo, $4C hi)
OS_ZP_SIZELO  = $4D     ; Copy/file size lo
OS_ZP_SIZEHI  = $4E     ; Copy/file size hi
; VFS layer ZP (read-only for user programs — managed by OS_FOPEN/FGETC)
OS_ZP_FDTMP   = $4F     ; Scratch fd during OS_FOPEN
OS_ZP_FIOPTR  = $50     ; 2-byte FD table entry pointer ($50 lo, $51 hi)
OS_ZP_IOBUF   = $52     ; 2-byte computed read address  ($52 lo, $53 hi)

; ============================================================
; Part 4 – RAMDisk layout constants
; ============================================================

; Standard firmware: header and directory at $6000-$610F, file data behind them.
; EXRAM builds keep header and directory at $7EF0-$7FFF instead; file data is in
; EXRAM banks or, without a card, at $6000-$7EEF. Applications that must run on
; both use OS_RD_FIND (rd_ptr) instead of these addresses.
; AP3 (external BASIC): suffix bytes live in a 128-byte side table at $7E70,
; eight columns of 16 bytes (one byte per slot in each column). Internal data
; ends at $7E6F. The first eight bytes and all directory offsets are unchanged.
; Names use FAT-safe ASCII, case-insensitive: 1..12 base + optional . + 1..3 ext.
RD_START      = $6000   ; RAMDisk start
RD_HDR        = $6000   ; Header (16 bytes)
RD_DIR        = $6010   ; Directory (16 × 16 bytes = 256 bytes)
RD_DATA       = $6110   ; File data area start (7920 bytes)
RD_END        = $7FFF   ; RAMDisk end
RD_EXRAM_HDR  = $7EF0   ; EXRAM builds: header
RD_EXRAM_DIR  = $7F00   ; EXRAM builds: directory

; Header field offsets, both layouts
RDH_COUNT     = 4       ; number of files
RDH_FREE      = 5       ; end of the file data (word): address or EXRAM page

RD_MAX_FILES  = 16      ; Maximum number of files
RD_NAME_LEN   = 8       ; Legacy name length / inline bytes in all layouts
RD_NAME_AP3_MAX = 16    ; Full name with dot, not including NUL
RD_EXRAM_SUFFIX = $7E70 ; AP3 only; suffix char n (0..7), slot i: base+16*n+i

; Directory entry field offsets (relative to entry base address)
RDE_NAME      = 0       ; Filename (8 bytes, null-padded)
RDE_LOAD_LO   = 8       ; Load/run address lo
RDE_LOAD_HI   = 9       ; Load/run address hi
RDE_SIZE_LO   = 10      ; File size lo
RDE_SIZE_HI   = 11      ; File size hi
RDE_FLAGS     = 12      ; Flags (see below)
RDE_STOR_LO   = 13      ; Storage address lo (EXRAM disk: page number lo)
RDE_STOR_HI   = 14      ; Storage address hi (EXRAM disk: page number hi)

; Flag bits for RDE_FLAGS
RDF_VALID     = $01     ; Entry is in use
RDF_RUN       = $02     ; Entry is an executable program
RDF_EMPTY     = $04     ; Valid empty VFS file reserves one unit

; ============================================================
; Part 5 – Hardware I/O addresses (for direct access)
; ============================================================

ACIA_BASE     = $C000
ACIA_DATA     = $C000
ACIA_STATUS   = $C001
ACIA_COMMAND  = $C002
ACIA_CONTROL  = $C003

VIA_BASE      = $C010   ; IC16 – JP8 parallel port / IRQ1
IRQ_STATUS    = $C020   ; IRQ encoder/latch status
PICO_BASE     = $C0F0   ; PicoVGA on ISA CS15

PICO_DATA     = PICO_BASE
PICO_ADDR_LO  = PICO_BASE + 1
PICO_ADDR_HI  = PICO_BASE + 2
PICO_MEMORY   = PICO_BASE + 3
PICO_X        = PICO_BASE + 4
PICO_Y        = PICO_BASE + 5
PICO_REG_COLOR = PICO_BASE + 6
PICO_CONTROL  = PICO_BASE + 7

; ============================================================
; Part 6 – Convenience macros
; ============================================================

; OS_PRINT str_label - print a null-terminated string in RODATA
.macro OS_PRINT lbl
    LDA #<lbl
    LDX #>lbl
    JSR ROM_PUTS
.endmacro

; OS_PRINTLN str_label - print string + CRLF
.macro OS_PRINTLN lbl
    LDA #<lbl
    LDX #>lbl
    JSR ROM_PRINTNL
.endmacro

; OS_CALL addr - JSR to a fixed ROM address
.macro OS_CALL addr
    JSR addr
.endmacro
