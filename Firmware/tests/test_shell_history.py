"""One-entry ANSI Up history for the modular AppartusOS shell."""
import argparse
from pathlib import Path

from test_p65 import Studio


def test(cli, rom, exram):
    m = Studio(cli, rom, exram=exram)
    try:
        assert m.output(1000000).endswith(b"> ")
        def send(s):
            return m.send(s, 1000000)

        assert send(b"\x1b[A\r").endswith(b"> ")
        assert b"AppartusOS" in send(b"VER\r")
        # Empty lines do not replace history; Up only echoes.
        assert send(b"\r").endswith(b"> ")
        assert send(b"\x1b[A") == b"VER"
        assert b"AppartusOS" in send(b"\r")
        # SS3 mode, replacement of an existing line, editable recall.
        assert b"VER" in send(b"JUNK\x1bOA")
        assert b"AppartusOS" in send(b"\x7fR\r")
        # An overlong command must not replace the last accepted line.
        assert b"?LINE TOO LONG" in send(b"Z" * 64 + b"\r")
        assert b"AppartusOS" in send(b"\x1b[A\r")
        # Standalone Escape retains the usual line cancellation.
        assert send(b"WRONG\x1b").endswith(b"> ")
        assert b"AppartusOS" in send(b"\x1b[A\r")
        # An unsupported multi-byte ANSI sequence is not injected as text.
        assert b"AppartusOS" in send(b"VER\x1b[3~\r")
        if exram:
            assert b"EXRAM OK" in send(b"XBANK 7\r")
            assert send(b"\x1b[A") == b"XBANK 7"
            assert b"EXRAM OK" in send(b"\x08" + b"6\r")
            assert m.command("status")["exram_bank"] == 6
            assert b"EXRAM OK" in send(b"\x1b[A\r")
            assert m.command("status")["exram_bank"] == 6
    finally:
        m.close()


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--cli", type=Path, required=True)
    p.add_argument("--rom", type=Path, required=True)
    a = p.parse_args()
    for exram in (True, False):
        test(a.cli, a.rom, exram)
    print("SHELL HISTORY PASS")
