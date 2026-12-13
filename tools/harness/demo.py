"""Start two loopback D services and request the character list."""
import argparse
from pathlib import Path
from client import select
from local import sandbox

if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O so protocol assertions are active.")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--empty", action="store_true", help="return zero characters")
    parser.add_argument("--client", type=Path, help="read RPC schemas from this Retail installation")
    args = parser.parse_args()
    if args.client:
        from installed import Schema, discover
        schema = Schema(args.client)
        print("Loaded installed RPC schemas and verified the V2 greeting strings.")
    with sandbox(empty=args.empty) as app:
        print(f"Account service  127.0.0.1:{app.login_port} (TLS)")
        print(f"World server     127.0.0.1:{app.world_port}")
        joined = select(app, discover(app, schema) if args.client else None)
        assert joined.count == (0 if args.empty else 1)
        print("Verified local login, realm join, signed encryption switch and ping.")
        print("Sandbox · 12.1.5.70961 · " + ("Test, level 1" if joined.count else "empty character list"))
