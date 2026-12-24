"""Exercise the AppartusOS compile-time ROM feature profiles."""

import argparse
import json
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
PROFILE = ROOT / "emulators" / "Studio2" / "boards" / "BigBoard-V11-2-1" / "machine.json"


class Machine:
    def __init__(self, cli, rom):
        self.process = subprocess.Popen(
            [
                str(cli), "--machine-interactive", str(PROFILE), str(rom),
                "--pico-slot", "15",
            ],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
        )
        self.read()

    def read(self):
        line = self.process.stdout.readline()
        if not line:
            raise RuntimeError("Studio2 exited unexpectedly")
        result = json.loads(line)
        if not result["ok"]:
            raise RuntimeError(result["error"])
        return result

    def command(self, name, **fields):
        self.process.stdin.write(json.dumps({"command": name, **fields}) + "\n")
        self.process.stdin.flush()
        return self.read()

    def run(self, steps=500000):
        self.command("cpu.run", steps=steps)

    def send(self, text):
        self.command("serial.send", bytes=list(text.encode("ascii")))

    def output(self):
        return bytes(self.command("serial.read", count=65536)["bytes"]).decode("ascii")

    def close(self):
        if self.process.poll() is None:
            self.command("quit")
        self.process.stdin.close()
        self.process.stdout.close()
        if self.process.wait(timeout=10) != 0:
            raise RuntimeError("Studio2 failed")


def check_basic_command_disabled(cli, rom, command):
    machine = Machine(cli, rom)
    try:
        machine.run()
        machine.output()
        machine.send("BASIC\r")
        machine.run()
        machine.output()
        machine.send(command + "\r")
        machine.run()
        output = machine.output()
        assert "?SYNTAX ERROR" in output, output
    finally:
        machine.close()


def check_pack_disabled(cli, rom):
    machine = Machine(cli, rom)
    try:
        machine.run()
        machine.output()
        machine.send("PACK\r")
        machine.run()
        output = machine.output()
        assert "?Cmd: PACK" in output, output
        machine.send("HELP\r")
        machine.run()
        assert "PACK" not in machine.output()
    finally:
        machine.close()


def check_vfs_stubs(cli, rom):
    machine = Machine(cli, rom)
    try:
        machine.run()
        machine.output()
        program = bytes.fromhex(
            "a900 a231 2054ff 8d0032 08 68 8d0132 "
            "a203 2057ff 08 68 8d0232 "
            "a203 205aff 08 68 8d0332 "
            "a941 a203 205dff 08 68 8d0432 60"
        )
        for offset, value in enumerate(program):
            machine.command("memory.write", address=0x3000 + offset, value=value)
        machine.send(f"SAVE VFSCHK 3000 {len(program):04X}\rRUN VFSCHK\r")
        machine.run(2000000)
        assert "Done." in machine.output()
        values = machine.command("memory.read", address=0x3200, count=5)["values"]
        assert values[0] == 0xFF, values
        assert all(value & 1 for value in values[1:]), values
    finally:
        machine.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--default-rom", type=Path, required=True)
    parser.add_argument("--auto-off-rom", type=Path, required=True)
    parser.add_argument("--pack-off-rom", type=Path, required=True)
    parser.add_argument("--vfs-off-rom", type=Path, required=True)
    args = parser.parse_args()

    check_basic_command_disabled(args.cli, args.default_rom, "RENUM")
    check_basic_command_disabled(args.cli, args.auto_off_rom, "AUTO")
    check_pack_disabled(args.cli, args.pack_off_rom)
    check_vfs_stubs(args.cli, args.vfs_off_rom)
    print("AppartusOS feature profile checks passed")


if __name__ == "__main__":
    main()
