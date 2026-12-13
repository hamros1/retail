#!/usr/bin/env python3
"""Manage only retail's private socket-only MariaDB instance."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
HOME = Path(os.environ.get("RETAIL_DATA", Path.home() / ".local/share/retail-sandbox/mariadb")).resolve()
BASE = Path(os.environ.get("RETAIL_MARIADB", "/usr"))
if "RETAIL_MARIADB" not in os.environ and not (BASE / "sbin/mariadbd").exists():
    BASE = Path.home() / "dmangos-server/mariadb/usr"
SOCKET = HOME / "server.sock"
CLIENT = BASE / "bin/mariadb"


def sql(statement, *, bootstrap=False):
    opts = ["--no-defaults"] if bootstrap else [f"--defaults-file={HOME / 'admin.cnf'}"]
    return subprocess.run([CLIENT, *opts, "--protocol=socket", f"--socket={SOCKET}",
                           "--user=root", "--batch", "--skip-column-names"],
                          input=statement, text=True, stdout=subprocess.PIPE, check=True).stdout.strip()


def ready():
    return SOCKET.is_socket() and sql("SELECT 1") == "1"


def migrate():
    for group in ("auth", "characters", "world"):
        name = "retail_" + group
        sql(f"""CREATE DATABASE IF NOT EXISTS {name} CHARACTER SET utf8mb4;
            CREATE TABLE IF NOT EXISTS {name}.schema_version (
              version VARCHAR(100) PRIMARY KEY, digest CHAR(64) NOT NULL,
              applied TIMESTAMP DEFAULT CURRENT_TIMESTAMP) ENGINE=InnoDB;""")
        for path in sorted((ROOT / "sql" / group).glob("*.sql")):
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            key = path.stem
            assert key.replace("-", "").replace("_", "").isalnum()
            prior = sql(f"SELECT digest FROM {name}.schema_version WHERE version='{key}'")
            if prior and prior != digest:
                raise RuntimeError(f"Applied migration changed: {path}")
            if not prior:
                sql(f"USE {name};\n" + path.read_text() +
                    f"\nINSERT INTO schema_version(version,digest) VALUES ('{key}','{digest}');")
                print("Applied", name, key, flush=True)
    password = (HOME / "password").read_text().strip()
    if len(password) != 64 or not password.isalnum():
        raise ValueError("Invalid local service password file")
    sql(f"""CREATE USER IF NOT EXISTS retail@localhost IDENTIFIED BY '{password}';
        GRANT SELECT ON retail_auth.* TO retail@localhost;
        GRANT UPDATE(last_login,login_count) ON retail_auth.battlenet_accounts TO retail@localhost;
        GRANT SELECT, INSERT, UPDATE ON retail_characters.characters TO retail@localhost;
        GRANT SELECT, INSERT ON retail_characters.character_customizations TO retail@localhost;
        GRANT SELECT, INSERT, UPDATE, DELETE ON retail_characters.creature_respawn TO retail@localhost;
        GRANT SELECT, INSERT, UPDATE, DELETE ON retail_characters.item_instance TO retail@localhost;
        GRANT SELECT ON retail_world.* TO retail@localhost;""")


def start():
    if not BASE.is_absolute() or not (BASE / "sbin/mariadbd").is_file():
        raise RuntimeError("Set RETAIL_MARIADB to the MariaDB installation prefix")
    if SOCKET.exists():
        try:
            if ready():
                migrate()
                return
        except subprocess.CalledProcessError:
            # Never launch a second daemon against a running data directory.
            pid = HOME / "server.pid"
            if pid.is_file() and (Path("/proc") / pid.read_text().strip()).exists():
                raise
    data = HOME / "data"
    new = not (data / "mysql").exists()
    if new:
        if (HOME / "admin.cnf").exists():
            raise RuntimeError("Missing data in existing database directory")
        subprocess.run([BASE / "bin/mariadb-install-db", "--no-defaults",
                        f"--basedir={BASE}", f"--datadir={data}", "--skip-test-db",
                        "--auth-root-authentication-method=normal"], check=True, stdout=subprocess.DEVNULL)
    with (HOME / "server.log").open("a") as log:
        proc = subprocess.Popen([BASE / "sbin/mariadbd", "--no-defaults", f"--basedir={BASE}",
                                 f"--datadir={data}", f"--socket={SOCKET}", "--skip-networking",
                                 f"--pid-file={HOME / 'server.pid'}", "--innodb-buffer-pool-size=32M",
                                 "--skip-name-resolve", "--local-infile=0"], stdin=subprocess.DEVNULL,
                                start_new_session=True, stdout=log, stderr=log)
    for _ in range(150):
        if proc.poll() is not None:
            raise RuntimeError(f"MariaDB exited, see {HOME / 'server.log'}")
        if SOCKET.is_socket():
            try:
                if sql("SELECT 1", bootstrap=new) == "1":
                    break
            except subprocess.CalledProcessError:
                pass
        time.sleep(.1)
    else:
        raise TimeoutError("MariaDB startup timed out")
    if new:
        admin = secrets.token_hex(32)
        (HOME / "admin.cnf").write_text(f"[client]\npassword={admin}\n")
        (HOME / "password").write_text(secrets.token_hex(32))
        sql(f"ALTER USER root@localhost IDENTIFIED BY '{admin}'", bootstrap=True)
    migrate()


def import_items(client):
    entries = sql("SELECT entry FROM retail_world.item_template").splitlines()
    subprocess.run([ROOT / "tools/db2/build.sh"], check=True, cwd=ROOT)
    items = json.loads(subprocess.check_output([ROOT / "bin/item-catalog", client, *entries], text=True))
    if sorted(str(row["entry"]) for row in items) != sorted(entries):
        raise ValueError("Incomplete item catalog")
    statements = ["START TRANSACTION"]
    for row in items:
        name = row["name"].encode("utf-8").hex()
        fields = ", ".join(f"{key}={int(row[key])}" for key in
                           ("stack_limit", "class_id", "subclass_id", "inventory_type", "icon_id",
                            "appearance_id", "display_id", "sheathe", "use_spell"))
        statements.append(f"UPDATE retail_world.item_template SET {fields}, build=70961, "
                          f"name=CONVERT(UNHEX('{name}') USING utf8mb4) WHERE entry={int(row['entry'])}")
    sql(";\n".join([*statements, "COMMIT;"]))
    print(f"Imported {len(items)} item templates from build 70961")


def main():
    os.umask(0o077)
    HOME.mkdir(mode=0o700, parents=True, exist_ok=True)
    if HOME.stat().st_uid != os.getuid() or HOME.stat().st_mode & 0o077:
        raise PermissionError("Expected owner-only database directory")
    args = sys.argv[1:]
    with (HOME / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if args == ["start"]:
            start()
            print("Retail MariaDB ready at", SOCKET)
        elif args == ["stop"]:
            if ready():
                sql("SHUTDOWN")
                for _ in range(150):
                    if not (HOME / "server.pid").exists():
                        break
                    time.sleep(.1)
                else:
                    raise TimeoutError("MariaDB shutdown timed out")
        elif args[:1] == ["import-items"] and len(args) <= 2:
            import_items(args[1] if len(args) == 2 else Path.home() / "Games/WoW-12.1.5.70961")
        elif args == ["sql"]:
            print(sql(sys.stdin.read()))
        elif len(args) > 1 and args[0] == "run":
            if not ready():
                raise RuntimeError("Run tools/database.py start first")
            os.environ["RETAIL_DB_SOCKET"] = str(SOCKET)
            os.environ["RETAIL_DB_PASSWORD_FILE"] = str(HOME / "password")
            library = BASE / "lib/x86_64-linux-gnu/libmariadb.so.3"
            if library.is_file():
                os.environ["RETAIL_DB_LIBRARY"] = str(library)
            os.execvp(args[1], args[1:])
        else:
            raise SystemExit("usage: tools/database.py start | stop | import-items [client] | sql < file | run command ...")


if __name__ == "__main__":
    main()
