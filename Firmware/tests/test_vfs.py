"""OS_VFS native read access, device paths and XLOAD of VFS paths.

Works on every profile: a ROM built without VFS (0 at OS_VFS_ABI_BYTE) must
refuse all operations, and EXRAM ROMs still have to load SD:/ paths.
"""

import argparse
import binascii
import sys
import tempfile
from pathlib import Path

from test_p65 import Studio

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from p65_format import build_image

OS_VFS = 0xFFB4
OS_FCLOSE = 0xFF57
OS_FGETC = 0xFF5A
STUB, REQUEST, PATH, RESULT, BUFFER = 0x1800, 0x1A00, 0x1A20, 0x1900, 0x2000
OPEN, CLOSE, READ, WRITE, ABORT = 0, 1, 2, 3, 12
INVALID, VOLUME, MEDIA, BUSY, NOT_FOUND = 1, 2, 3, 4, 5
IO, UNSUPPORTED, BADF = 9, 10, 11


def le(value):
    return value.to_bytes(2, "little")


class Machine(Studio):
    def __init__(self, cli, rom, **kwargs):
        super().__init__(cli, rom, **kwargs)
        self.until_prompt(b"")

    def until_prompt(self, data):
        result = self.send(data, 1000000) if data else self.output(1000000)
        for _ in range(60):
            if result.endswith(b"> "):
                return result
            result += self.output(2000000)
        raise AssertionError(result)

    def shell(self, command, expected=b""):
        result = self.until_prompt((command + "\r").encode())
        assert expected in result, (command, result)
        return result

    def read(self, address, count):
        return bytes(self.command(f"read {address:x} {count}")["bytes"])

    def poke(self, address, data):
        self.command(f"write {address:x} {data.hex()}")

    def go(self, code):
        self.poke(STUB, code)
        self.shell(f"GO {STUB:04X}", b"Done.")

    def call(self, op, request=REQUEST, irq_off=False):
        """Call OS_VFS; returns (A, carry)."""
        self.go(bytes((0x78 if irq_off else 0x58,
                       0xA9, request & 255, 0xA0, request >> 8, 0xA2, op,
                       0x20, OS_VFS & 255, OS_VFS >> 8,
                       0x8D, RESULT & 255, RESULT >> 8,
                       0x08, 0x68, 0x8D, (RESULT + 1) & 255, RESULT >> 8,
                       0x58, 0x60)))
        a, p = self.read(RESULT, 2)
        assert bool(p & 4) == irq_off, "interrupt flag changed"
        return a, p & 1

    def request(self, fd=0, flags=0, path=0, buffer=0, count=0, done=0xEEEE, reserved=0):
        self.poke(REQUEST, bytes((fd, flags)) + le(path) + le(buffer) + le(count)
                  + le(done) + bytes(5) + bytes((reserved,)))

    def done(self):
        return int.from_bytes(self.read(REQUEST + 8, 2), "little")

    def open(self, name, flags=1, pointer=PATH):
        """Returns the descriptor, or -error."""
        if pointer == PATH:
            self.poke(PATH, name.encode("ascii") + b"\0")
        self.request(fd=0xEE, flags=flags, path=pointer)
        a, carry = self.call(OPEN)
        if carry:
            assert a, name
            assert self.read(REQUEST, 1) == b"\xee", "fd written on failure"
            return -a
        assert a == 0, name
        return self.read(REQUEST, 1)[0]

    def read_file(self, fd, count, buffer=BUFFER, **kwargs):
        """Returns (error or 0, bytes read)."""
        self.request(fd=fd, buffer=buffer, count=count)
        a, carry = self.call(READ, **kwargs)
        assert bool(a) == bool(carry), (a, carry)
        done = self.done()
        assert done <= count
        return a, self.read(buffer, done) if done else b""

    def close_fd(self, fd, op=CLOSE):
        self.request(fd=fd)
        return self.call(op)[0]

    def fgetc(self, fd):
        self.go(bytes((0xA2, fd, 0x20, OS_FGETC & 255, OS_FGETC >> 8,
                       0x8D, RESULT & 255, RESULT >> 8,
                       0x08, 0x68, 0x8D, (RESULT + 1) & 255, RESULT >> 8, 0x60)))
        a, p = self.read(RESULT, 2)
        return None if p & 1 else a

    def bank(self):
        return self.command("status").get("exram_bank")


def has_vfs(machine):
    return machine.read(OS_VFS + 3, 1) == b"\x01"


def check_disabled(machine):
    for op in (OPEN, CLOSE, READ, ABORT):
        machine.request()
        assert machine.call(op) == (UNSUPPORTED, 1)
    assert machine.fgetc(0x07) is None


def save(machine, name, data):
    if data:
        machine.poke(0x3000, data)
    machine.shell(f"SAVE {name} 3000 {len(data):04X} DATA", b"Saved.")


def test_ram(cli, rom, exram):
    machine = Machine(cli, rom, exram=exram, banks=8)
    try:
        payload = bytes((i * 11 + 3) & 255 for i in range(700))
        save(machine, "DATA", payload)

        for name in ("RAM:/DATA", "ram:/DATA", "Ram:/DATA", "DATA"):
            fd = machine.open(name)
            assert fd == 5, (name, fd)
            assert machine.close_fd(fd) == 0

        if exram:
            machine.shell("XBANK 5")
        bank = machine.bank()
        fd = machine.open("RAM:/DATA")
        assert machine.read_file(fd, 0) == (0, b"")
        assert machine.read_file(fd, 100) == (0, payload[:100])
        assert machine.fgetc(fd) == payload[100]
        assert machine.read_file(fd, 1000, irq_off=True) == (0, payload[101:])
        assert machine.read_file(fd, 10) == (0, b"")
        assert machine.fgetc(fd) is None
        assert machine.bank() == bank, "EXRAM bank not restored"

        # Buffers outside fixed RAM are refused before anything is read.
        for buffer, count in ((0x0100, 4), (0x7FF0, 32), (0x8000, 1), (0xC000, 0),
                              (0x2000, 0xF000), (0xFFFF, 2)):
            machine.request(fd=fd, buffer=buffer, count=count)
            assert machine.call(READ) == (INVALID, 1), (buffer, count)
            assert machine.done() == 0

        assert machine.close_fd(fd, ABORT) == 0
        assert machine.read_file(fd, 4) == (BADF, b"")
        assert machine.close_fd(fd) == BADF
        for fd in (0, 1, 2, 6, 255):
            assert machine.close_fd(fd) == BADF, fd
        for fd in (0, 6, 255):
            assert machine.read_file(fd, 4) == (BADF, b""), fd

        files = [machine.open("DATA") for _ in range(3)]
        assert files == [5, 4, 3], files
        assert machine.open("DATA") == -BUSY
        assert machine.close_fd(4) == 0
        assert machine.open("DATA") == 4
        for fd in files:
            assert machine.close_fd(fd) == 0

        # OS_FCLOSE releases VFS descriptors too.
        fd = machine.open("DATA")
        machine.go(bytes((0xA2, fd, 0x20, OS_FCLOSE & 255, OS_FCLOSE >> 8, 0x60)))
        assert machine.read_file(fd, 1) == (BADF, b"")
    finally:
        machine.close()


def test_paths(cli, rom, exram):
    machine = Machine(cli, rom, exram=exram)
    try:
        for name, error in (
            ("FD0:/X", VOLUME), ("IDE0:/X", VOLUME), ("fd0:/X", VOLUME),
            ("XX:/A", VOLUME), ("RAM:A", VOLUME), ("SD:X", VOLUME),
            ("", INVALID), ("RAM:/", INVALID), ("RAM:/TOOLONGNAME", INVALID),
            ("TOOLONGNAME", INVALID), ("RAM:/A.B", INVALID), ("RAM:/A/B", INVALID),
            ("SD:/" + "A" * 92, INVALID), ("RAM:/NOPE", NOT_FOUND),
            ("NOPE", NOT_FOUND),
        ):
            assert machine.open(name) == -error, (name, error)
        assert machine.open("X", pointer=0xC000) == -INVALID
        assert machine.open("X", pointer=0x0010) == -INVALID
        assert machine.open("X", flags=0) == -INVALID
        assert machine.open("X", flags=0x80) == -INVALID
        for flags in (2, 3, 7, 0x0E):
            assert machine.open("X", flags=flags) == -UNSUPPORTED, flags
        machine.request(reserved=1)
        assert machine.call(OPEN) == (INVALID, 1)
        for request in (0x0100, 0x7F00, 0xC000):
            assert machine.call(OPEN, request) == (INVALID, 1), request
        for op in (WRITE, 4, 11, 13, 255):
            machine.request(fd=3)
            assert machine.call(op) == (UNSUPPORTED, 1), op
    finally:
        machine.close()


def image(size, seed):
    payload = bytes(64) + bytes((i * seed + 1) & 255 for i in range(size))
    return build_image([payload], "DATA", 0, 0x8040)


def test_sd(cli, rom, work, exram):
    data = image(1500, 7)
    path = Path(work) / "data.p65"
    path.write_bytes(data)
    machine = Machine(cli, rom, sd=True, exram=exram)
    try:
        for name in ("/DATA.P65", "/SECOND.P65"):
            machine.command(f"sd-import-p65 {name} {path}")

        for name in ("SD:/MISSING.P65", "SD:/NODIR/DATA.P65"):
            assert machine.open(name) == -NOT_FOUND, name
        fd = machine.open("sd:/DATA.P65")
        assert fd == 5, fd
        assert machine.open("SD:/SECOND.P65") == -BUSY
        save(machine, "R", b"ram")
        ram = machine.open("RAM:/R")
        assert ram == 4, ram

        got = b""
        for count in (1, 127, 129, 700):
            error, chunk = machine.read_file(fd, count)
            assert error == 0 and len(chunk) == count, (error, len(chunk))
            got += chunk
        assert machine.fgetc(fd) == data[len(got)]
        got += data[len(got):len(got) + 1]
        assert machine.read_file(ram, 8) == (0, b"ram")
        error, chunk = machine.read_file(fd, 2000)
        assert error == 0 and got + chunk == data, (error, len(chunk))
        assert machine.read_file(fd, 1) == (0, b"")
        if exram:
            machine.shell("XLOAD SD:/DATA.P65", b"?")   # the session is busy
            assert machine.read_file(fd, 1) == (0, b"")
        assert machine.close_fd(fd) == 0
        assert machine.read_file(fd, 1) == (BADF, b"")
        assert machine.close_fd(ram) == 0

        # RESET releases the card.
        assert machine.open("SD:/DATA.P65") == 5
        machine.shell("RESET")
        fd = machine.open("SD:/SECOND.P65")
        assert fd == 5, fd
        assert machine.read_file(fd, 16) == (0, data[:16])
        assert machine.close_fd(fd, ABORT) == 0
        assert b"SECOND.P65" in machine.shell("SDDIR")
    finally:
        machine.close()


def test_no_card(cli, rom, exram):
    machine = Machine(cli, rom, exram=exram)
    try:
        assert machine.open("SD:/DATA.P65") == -VOLUME
        save(machine, "R", b"ok")
        fd = machine.open("R")
        assert machine.read_file(fd, 4) == (0, b"ok")
        assert machine.close_fd(fd) == 0
    finally:
        machine.close()


def test_xload(cli, rom, work, banks):
    data = image(300, 5)
    path = Path(work) / "x.p65"
    path.write_bytes(data)
    machine = Machine(cli, rom, sd=True, exram=bool(banks), banks=banks or 32)
    try:
        machine.shell("BASIC")
        machine.shell("BYE")
        for name in ("/X.P65",):
            machine.command(f"sd-import-p65 {name} {path}")
        for command in ("XLOAD SD:/X.P65", "xload sd:/x.p65", "XLOAD X.P65", "XLOAD /X.P65"):
            expected = b"EXRAM OK" if banks else b"?"
            result = machine.shell(command, expected)
            assert bool(banks) == (b"EXRAM OK" in result), (command, result)
        for command in ("XLOAD FD0:/X.P65", "XLOAD RAM:/X", "XLOAD IDE0:/X.P65",
                        "XLOAD SD:/MISSING.P65"):
            result = machine.shell(command, b"?")
            assert b"EXRAM OK" not in result, (command, result)
        if banks:
            machine.shell("XLOAD SD:/X.P65", b"EXRAM OK")
        assert b"X.P65" in machine.shell("SDDIR")
    finally:
        machine.close()


def test_app(cli, rom, work, examples):
    """VFSTEST must pass on the exact fixture and fail on a damaged card copy."""
    path = Path(examples).resolve() / "VFSTEST.P65"
    fixture = (path.parent / "VFSFIX.BIN").read_bytes()
    crc = binascii.crc_hqx(fixture, 0)
    damaged = fixture[:700] + bytes((fixture[700] ^ 1,)) + fixture[701:]
    for content, good in ((fixture, True), (damaged, False), (fixture[:-1], False),
                          (fixture + b"\0", False)):
        card = Path(work) / "fix.bin"
        card.write_bytes(content)
        machine = Machine(cli, rom, sd=True)
        try:
            machine.command(f"sd-import-p65 /VFSTEST.P65 {path}")
            machine.command(f"sd-import /VFSFIX.BIN {card}")
            machine.shell("XLOAD SD:/VFSTEST.P65", b"EXRAM OK")
            result = machine.shell("XRUN")
            line = f"SIZE {len(fixture):04X} CRC {crc:04X}".encode()
            assert result.count(line) == (2 if good else 1), result
            assert (b"VFSTEST PASS" if good else b"VFSTEST FAIL") in result, result
            assert (b"SD  BAD PASS 00" in result) == (not good), result
        finally:
            machine.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cli", required=True)
    parser.add_argument("--rom", required=True)
    parser.add_argument("--no-exram", action="store_true", help="standard (profile A) ROM")
    parser.add_argument("--examples", type=Path, help="built P65 examples (runs VFSTEST.P65)")
    args = parser.parse_args()
    exram = not args.no_exram

    probe = Machine(args.cli, args.rom, exram=exram)
    try:
        enabled = has_vfs(probe)
        if not enabled:
            check_disabled(probe)
    finally:
        probe.close()

    with tempfile.TemporaryDirectory() as work:
        if enabled:
            test_ram(args.cli, args.rom, exram)
            test_paths(args.cli, args.rom, exram)
            test_sd(args.cli, args.rom, work, False)
            if exram:
                test_sd(args.cli, args.rom, work, True)
            test_no_card(args.cli, args.rom, exram)
            if exram and args.examples:
                test_app(args.cli, args.rom, work, args.examples)
        if exram:
            for banks in (0, 8, 32):
                test_xload(args.cli, args.rom, work, banks)
    print(f"test_vfs: OK ({'VFS' if enabled else 'VFS disabled'})")
