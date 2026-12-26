# P65 application ABI, version 1

`XRUN` checks loader validity and hardware before using the entry bank and
address from the P65 header. The entry is invoked as a subroutine from fixed
ROM. Initialize registers and working data yourself; do not rely on their
initial contents. End with a balanced `RTS`; the ROM restores the caller's
bank, restores the interrupt mask, clears decimal mode and returns to the
shell. Do not retain addresses of temporary kernel state. The program stays
loaded after `RTS`; returning through `OS_SHELL` or `RESET` unloads it.
The flags at `RTS` are not reported: the shell's `EXRAM OK` only means that
the program was started and returned, so print your own result.

The loader reserves the image's banks (0 to n-1) as
[bank owner](EXRAM_KERNEL_API.md#bank-ownership) `$02`. `XRUN` refuses and
unloads a program that no longer owns all of them. Before using further
banks, get them from `OS_BANK_ALLOC` with an owner `$10-$FF` and free them
before you return. Banks claimed as `$02` are released when the program is
unloaded.

For cross-bank calls, set `OS_ZP_OSPTR` to a logical `$8000–$BFFF` target,
put the bank (less than the detected count) in A and `JSR OS_BANK_CALL`. The
target returns with `RTS`.
The original bank is saved on the hardware stack, so nested calls work
without a global return address. Each pending bank call uses seven bytes
including the caller's `JSR`; budget additional stack for application calls
and system IRQ. The call clobbers A/X/Y and flags; C reports an invalid bank
or target. Do not use the registers as return values. For values shared
between banks, use application-owned fixed RAM.

The ordinary [kernel ABI](../../Firmware/src/kernel_api.inc) otherwise remains
unchanged. Use `$80–$FF` for private zero page and `$1800–$5DFF` for
application working data (overlaps BASIC program storage). The hardware
stack lives in page 1. Do not use `$5E00–$5FFF`, OS BSS or the RAMDisk as
scratch memory. EXRAM firmware with a card also leaves `$5E00–$7EEF` unused by
the RAMDisk, but an application that relies on it will not run on a machine
without that firmware and card.

The EXRAM hardware bit describes a requirement for writable expansion
memory, not a mandatory encoding for the P65 format. Images without it can
be prepared for a future cartridge, but this firmware only runs RAM-backed
images. Only run code from a trusted source; the image CRC detects corruption,
not authorship. Native programs are not sandboxed.
