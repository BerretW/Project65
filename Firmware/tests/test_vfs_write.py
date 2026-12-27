"""VFS SD CREATE/WRITE/CLOSE acceptance on the external BASIC kernel.

No SD write operation may fail silently or implicitly replace a file.
RAMDisk write remains a separate future backend.
"""
import argparse
from pathlib import Path
from test_vfs import Machine, BUFFER, WRITE, ABORT, INVALID, BADF, BUSY, UNSUPPORTED

CREATE = 2 | 4
REPLACE = CREATE | 8
EXISTS = 6
VOLUME = 2


def write(machine, fd, data, buffer=BUFFER, count=None):
    if data:
        machine.poke(buffer, data)
    machine.request(fd=fd, buffer=buffer, count=len(data) if count is None else count)
    error, carry = machine.call(WRITE)
    assert bool(error) == bool(carry), (error, carry)
    return error, machine.done()


def read_back(machine, path, expected):
    fd = machine.open(path)
    assert fd >= 3, fd
    error, data = machine.read_file(fd, len(expected) + 1)
    assert (error, data) == (0, expected), (error, len(data))
    assert machine.close_fd(fd) == 0


def test(cli, rom, examples=None):
    m = Machine(cli, rom, sd=True)
    try:
        # Distinguish invalid flags and valid but unsupported RAM writes.
        assert m.open("RAM:/A", CREATE) == -UNSUPPORTED
        assert m.open("SD:/A.BIN", 4) == -INVALID
        assert m.open("SD:/A.BIN", 2) == -UNSUPPORTED
        m.shell("XBANK 7", b"EXRAM OK")
        bank = m.bank()
        fd = m.open("SD:/VFSWR.BIN", CREATE)
        assert fd >= 3, fd
        assert m.open("SD:/SECOND.BIN", CREATE) == -BUSY
        assert m.read_file(fd, 1) == (BADF, b"")
        assert write(m, fd, b"") == (0, 0)
        assert write(m, fd, b"", buffer=0x7FFF, count=2) == (INVALID, 0)
        assert write(m, 0, b"x") == (BADF, 0)
        # Multiple calls, unaligned sizes, crossings of the 128-byte SD
        # transport block. Each WRITE reports the confirmed bytes.
        payload = bytes((i * 13 + 3) & 255 for i in range(1500))
        start = 0
        for count in (1, 127, 128, 129, 1115):
            data = payload[start:start+count]
            assert write(m, fd, data) == (0, count)
            start += count
        assert start == len(payload)
        assert m.bank() == bank
        assert m.close_fd(fd) == 0
        read_back(m, "SD:/VFSWR.BIN", payload)
        assert m.open("SD:/VFSWR.BIN", CREATE) == -EXISTS
        read_back(m, "SD:/VFSWR.BIN", payload)
        fd = m.open("SD:/VFSWR.BIN")
        assert fd >= 3
        assert write(m, fd, b"x") == (BADF, 0)
        assert m.close_fd(fd) == 0
        fd = m.open("SD:/VFSWR.BIN", REPLACE)
        assert fd >= 3, fd
        assert write(m, fd, b"replacement") == (0, 11)
        assert m.close_fd(fd) == 0
        read_back(m, "SD:/VFSWR.BIN", b"replacement")
        fd = m.open("SD:/VFSWR.BIN", REPLACE)
        assert fd >= 3 and m.close_fd(fd) == 0
        read_back(m, "SD:/VFSWR.BIN", b"")
        # ABORT must release a write descriptor; it is not transactional
        # and already-written content may remain on the card.
        fd = m.open("SD:/ABORT.BIN", CREATE)
        assert fd >= 3
        assert write(m, fd, b"prefix") == (0, 6)
        assert m.close_fd(fd, ABORT) == 0
        assert write(m, fd, b"unused") == (BADF, 0)
        fd = m.open("SD:/NEXT.BIN", CREATE)
        assert fd >= 3 and m.close_fd(fd) == 0
        assert m.bank() == bank
        # The emulator can force a short card write and a reset during
        # opcode 38. Never retry a failed block or report it as successful.
        for fault, confirmed in (("short", 127), ("reset", 0)):
            path = "SD:/" + fault.upper() + ".BIN"
            fd = m.open(path, CREATE)
            assert fd >= 3
            data = bytes(range(200))
            m.command(f"sd-fault {fault} 38")
            assert write(m, fd, data) == (9, confirmed)
            assert write(m, fd, b"x") == (9, 0)
            assert m.close_fd(fd, ABORT) == 0
            if fault == "short":
                read_back(m, path, data[:confirmed])
            assert m.bank() == bank
    finally:
        m.close()
    if examples is not None:
        m = Machine(cli, rom, sd=True)
        try:
            m.command(f"sd-import-p65 /VFSWRITE.P65 {examples / 'VFSWRITE.P65'}")
            m.shell("XLOAD SD:/VFSWRITE.P65", b"EXRAM OK")
            m.shell("XRUN VFSWRITE", b"VFSWRITE PASS: 600 BYTES VERIFIED")
            m.shell("XRUN VFSWRITE", b"VFSWRITE FAIL: $06")
        finally:
            m.close()
    m = Machine(cli, rom, sd=False)
    try:
        assert m.open("SD:/NO.BIN", CREATE) == -VOLUME
    finally:
        m.close()


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--cli", type=Path, required=True)
    p.add_argument("--rom", type=Path, required=True)
    p.add_argument("--examples", type=Path)
    args = p.parse_args()
    test(args.cli, args.rom, args.examples)
    print("VFS SD write acceptance passed.")
