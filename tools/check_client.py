"""Read-only check for the Windows Retail install used by the local experiment."""
import argparse
import csv
import mmap
from pathlib import Path

TARGET = "12.1.5.70961"


def check_client(path: Path) -> Path:
    path = path.expanduser().resolve()
    if path.name.lower() == "wow.exe":
        path = path.parent
    root = path.parent if path.name == "_retail_" else path
    info = root / ".build.info"
    if not info.is_file():
        raise ValueError(f"No {info}. Supply the game root or its _retail_ directory.")
    with info.open(encoding="utf-8-sig", newline="") as stream:
        rows = csv.reader(stream, delimiter="|")
        names = [name.split("!", 1)[0] for name in next(rows, [])]
        builds = [r.get("Version") for r in (dict(zip(names, row)) for row in rows)
                  if r.get("Product") == "wow" and r.get("Active") == "1"]
    if builds != [TARGET]:
        raise ValueError(f"Expected one active Retail build {TARGET}, found {builds!r}")
    exe = root / "_retail_" / "Wow.exe"
    if not exe.is_file() or exe.stat().st_size == 0:
        raise ValueError(f"Missing or empty {exe}")
    # While patching, the selected build and the actual executable can differ.
    # Check the Windows version string read-only, without starting the game.
    with exe.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data:
        version = f"ProductVersion\0Version {TARGET}\0".encode("utf-16le")
        if data[:2] != b"MZ" or data.find(version) == -1:
            raise ValueError(f"Wow.exe does not report product version {TARGET}")
    if not any((root / "Data" / "data").glob("data.[0-9][0-9][0-9]")):
        raise ValueError(f"Missing CASC data archives in {root / 'Data/data'}")
    return root


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("client", type=Path)
    args = parser.parse_args()
    try:
        root = check_client(args.client)
    except (ValueError, OSError, csv.Error) as error:
        parser.exit(1, f"{error}\n")
    print(f"Retail {TARGET} metadata, executable and CASC archive present at {root}")
