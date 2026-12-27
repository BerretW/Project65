"""Exercise the real-machine Studio2 CLI with an isolated synthetic ROM."""

import json
import subprocess
import sys
import tempfile
from pathlib import Path


def main(cli, profile):
    with tempfile.TemporaryDirectory() as directory:
        rom = bytearray([0xFF] * 16384)
        rom[0x100:0x120] = bytes.fromhex(
            "a9098d02c0a91f8d03c0a9418d00c0"
            "ad01c02908f0f9ad00c08d00028d00c0db"
        )
        rom[0x3FFC:0x3FFE] = bytes.fromhex("00c1")
        rom_path = Path(directory) / "test.bin"
        rom_path.write_bytes(rom)

        process = subprocess.Popen(
            [cli, "--machine-interactive", profile, str(rom_path), "--pico-slot", "15"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True,
        )

        def read():
            line = process.stdout.readline()
            assert line, process.stderr.read()
            return json.loads(line)

        def command(payload, ok=True):
            process.stdin.write(json.dumps(payload) + "\n")
            process.stdin.flush()
            result = read()
            assert result["ok"] is ok, result
            return result

        try:
            startup = read()
            assert startup["ok"] and startup["registers"]["pc"] == 0xC100, startup
            assert command({"command": "cpu.run", "steps": 1000})["reason"] == "limit"
            assert command({"command": "serial.read", "count": 10})["bytes"] == [65]
            command({"command": "serial.send", "bytes": [66, 256]}, ok=False)
            command({"command": "serial.send", "bytes": [66]})
            run = command({"command": "cpu.run", "steps": 10000})
            assert run["reason"] == "halted" and run["registers"]["halted"], run
            assert command({"command": "serial.read", "count": 10})["bytes"] == [66]
            assert command({"command": "memory.read", "address": 512, "count": 1})["values"] == [66]
            command({"command": "memory.write", "address": 512, "value": 7})
            assert command({"command": "memory.read", "address": 512, "count": 1})["values"] == [7]
            command({"command": "memory.write", "address": 0xC000, "value": 1}, ok=False)
            command({"command": "memory.read", "address": 65535, "count": 2}, ok=False)
            command({"command": "cpu.run", "steps": -1}, ok=False)
            command({"command": "cpu.run", "steps": 10000001}, ok=False)
            command({"command": "serial.read", "count": 65537}, ok=False)
            assert command({"command": "machine.reset"})["registers"]["pc"] == 0xC100
            command({"command": "quit"})
        finally:
            process.stdin.close()
            process.stdout.close()
            stderr = process.stderr.read()
            process.stderr.close()
            assert process.wait(timeout=10) == 0, stderr

        sd_rom = bytearray([0xFF] * 16384)
        sd_program = bytes.fromhex(
            "adffc08d0002"
            "a91b8df0c0a90a8df0c0a9208df0c0a9008df0c0"
            "a9048dfec0"
            "a9f08dffc0cdffc0d0fb"  # ordering fence before the cached read
            "adfec08d0102db"
        )
        sd_rom[0x100:0x100 + len(sd_program)] = sd_program
        sd_rom[0x3FFC:0x3FFE] = bytes.fromhex("00c1")
        rom_path.write_bytes(sd_rom)
        requests = "\n".join([
            json.dumps({"command": "cpu.run", "steps": 200}),
            json.dumps({"command": "memory.read", "address": 512, "count": 2}),
            json.dumps({"command": "quit"}),
        ]) + "\n"
        sd_process = subprocess.run(
            [cli, "--machine-interactive", profile, str(rom_path),
             "--pico-slot", "15", "--pga-sd-volatile"],
            input=requests, capture_output=True, text=True, timeout=10,
        )
        assert sd_process.returncode == 0, sd_process.stderr
        responses = [json.loads(line) for line in sd_process.stdout.splitlines()]
        assert responses[1]["reason"] == "halted", responses
        assert responses[2]["values"] == [166, 10], responses

        invalid = subprocess.run(
            [cli, "--machine-interactive", profile, str(rom_path), "--pico-slot", "2"],
            capture_output=True, text=True, timeout=10,
        )
        assert invalid.returncode != 0 and not json.loads(invalid.stderr)["ok"], invalid

        old = subprocess.run(
            [cli, "--interactive", profile],
            input='{"command":"machine.status"}\n{"command":"quit"}\n',
            capture_output=True, text=True, timeout=10,
        )
        old_results = [json.loads(line) for line in old.stdout.splitlines()]
        assert old.returncode == 0 and len(old_results) == 3, old
        assert all(result["ok"] for result in old_results), old
        assert old_results[0]["mode"] == "interactive"


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
