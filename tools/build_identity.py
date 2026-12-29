"""Git provenance for ROM and P65 builds (no ABI or header changes)."""
import argparse
from dataclasses import dataclass
from pathlib import Path
import hashlib
import re
import struct
import subprocess

from p65_format import BANK_SIZE, _crc32_image, parse_image

ROOT = Path(__file__).resolve().parents[1]
FOOTER_MAGIC = b"P65B"
FOOTER_SIZE = 48


@dataclass(frozen=True)
class BuildIdentity:
    commit: str = "UNKNOWN"
    dirty: bool = True

    @property
    def label(self):
        return self.commit + (" DIRTY" if self.dirty and self.commit != "UNKNOWN" else "")


def git_identity(root=ROOT):
    try:
        def git(*args):
            return subprocess.check_output(["git", "-C", str(root), *args],
                                           stderr=subprocess.DEVNULL, text=True).strip()
        commit = git("rev-parse", "HEAD").upper()
        if not re.fullmatch(r"[0-9A-F]{40}", commit):
            return BuildIdentity()
        dirty = bool(git("status", "--porcelain", "--untracked-files=normal"))
        return BuildIdentity(commit, dirty)
    except (OSError, subprocess.SubprocessError):
        return BuildIdentity()


def stamp_image(image, identity):
    """Append optional CRC-covered provenance without allocating another bank."""
    header = parse_image(image)
    if not re.fullmatch(r"[0-9A-F]{40}", identity.commit):
        return image
    if header.bank_count * BANK_SIZE - len(image) < FOOTER_SIZE:
        return image
    footer = FOOTER_MAGIC + identity.commit.encode("ascii") + (b"D" if identity.dirty else b"C") + b"\0"*3
    result = bytearray(image + footer)
    struct.pack_into("<I", result, 8, len(result))
    struct.pack_into("<I", result, 0x10, _crc32_image(result))
    parse_image(result)
    return bytes(result)


def image_identity(image):
    header = parse_image(image)
    last_bank_size = (header.image_size - 1) % BANK_SIZE + 1
    if last_bank_size < FOOTER_SIZE or header.image_size < 64 + FOOTER_SIZE:
        return None
    footer = image[-FOOTER_SIZE:]
    if not re.fullmatch(rb"P65B[0-9A-F]{40}[CD]\x00{3}", footer):
        return None
    return BuildIdentity(footer[4:44].decode("ascii"), footer[44] == ord("D"))


def describe_image(image):
    header = parse_image(image)
    identity = image_identity(image)
    return (f"{header.name} CRC32={header.image_crc32:08X} "
            f"BYTES={header.image_size} BUILD={identity.label if identity else 'UNKNOWN'} "
            f"SHA256={hashlib.sha256(image).hexdigest()}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rom-include", type=Path)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--profile", default="ENV", type=str.upper, choices=["A","B","C","D","E","F","R","ENV"])
    parser.add_argument("--mhz", default="4", choices=["2","4","8"])
    parser.add_argument("--inspect", type=Path)
    args = parser.parse_args()
    if args.inspect:
        print(describe_image(args.inspect.read_bytes()))
        return
    if not args.rom_include or not args.manifest:
        parser.error("provide --rom-include and --manifest, or --inspect")
    identity = git_identity()
    label = f"ROM {args.profile} {args.mhz}MHz GIT {identity.label}"
    args.rom_include.write_text(f'    .asciiz "{label}"\n', encoding="ascii")
    args.manifest.write_text(f"GIT_COMMIT={identity.commit}\nGIT_DIRTY={'YES' if identity.dirty else 'NO'}\n", encoding="ascii")


if __name__ == "__main__":
    main()
