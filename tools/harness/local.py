"""Fresh isolated account and realm processes. No client or trust store changes."""
import json
import os
import re
import select
import socket
import ssl
import subprocess
import tempfile
from contextlib import contextmanager
from pathlib import Path

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519, rsa
from datetime import datetime, timedelta, timezone
from ipaddress import ip_address

ROOT = Path(__file__).resolve().parents[2]


def load_build_profile(profile):
    """Only accept a single entry scoped to the variant checked by discovery."""
    with profile.open("rb") as stream:
        raw = stream.read(1025)
    if len(raw) > 1024:
        raise ValueError("Oversized build profile")
    try:
        record = json.loads(raw)
    except ValueError:
        raise ValueError("Invalid build profile JSON") from None
    if not isinstance(record, dict):
        raise ValueError("Expected one build profile")
    key = record.pop("key", None)
    signing = None
    if "signing_seed" in record:
        seed = record.pop("signing_seed")
        if not isinstance(seed, str) or not re.fullmatch(r"[a-fA-F0-9]{64}", seed):
            raise ValueError("Expected a 32-byte hexadecimal development signing seed")
        signing = ed25519.Ed25519PrivateKey.from_private_bytes(bytes.fromhex(seed))
    if record != {"version": "12.1.5.70961", "platform": "Win", "arch": "x64", "type": "WoW"}:
        raise ValueError("Expected 12.1.5.70961 Win/x64/WoW build profile")
    if not isinstance(key, str) or not re.fullmatch(r"[a-fA-F0-9]{32}", key):
        raise ValueError("Expected a 16-byte hexadecimal build key")
    return bytes.fromhex(key), signing


def provision(directory, probe_ca=None, build_profile=None):
    host = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "Retail sandbox")])
    now = datetime.now(timezone.utc)
    key = ec.generate_private_key(ec.SECP256R1())
    pem = serialization.Encoding.PEM
    issuer, signer = host, key
    names = [x509.IPAddress(ip_address("127.0.0.1"))]
    chain = b""
    if probe_ca is not None:
        # The isolated launcher supplies an empty directory visible only to its Wine prefix.
        host = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "realm.test")])
        names.append(x509.DNSName("realm.test"))
        issuer = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "Ephemeral loopback test")])
        signer = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        root = (x509.CertificateBuilder().subject_name(issuer).issuer_name(issuer)
                .public_key(signer.public_key()).serial_number(x509.random_serial_number())
                .not_valid_before(now - timedelta(minutes=1)).not_valid_after(now + timedelta(minutes=20))
                .add_extension(x509.SubjectKeyIdentifier.from_public_key(signer.public_key()), False)
                .add_extension(x509.BasicConstraints(ca=True, path_length=0), True)
                .add_extension(x509.KeyUsage(False, False, False, False, False, True, True, False, False), True)
                .sign(signer, hashes.SHA256()))
        chain = root.public_bytes(pem)
        with (probe_ca / "ca-certificates.crt").open("xb") as f:
            f.write(chain)
    cert = (x509.CertificateBuilder().subject_name(host).issuer_name(issuer)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(minutes=1)).not_valid_after(now + timedelta(days=1))
            .add_extension(x509.SubjectAlternativeName(names), False)
            .add_extension(x509.SubjectKeyIdentifier.from_public_key(key.public_key()), False)
            .add_extension(x509.AuthorityKeyIdentifier.from_issuer_public_key(signer.public_key()), False)
            .add_extension(x509.KeyUsage(True, False, True, False, False, False, False, False, False), True)
            .add_extension(x509.BasicConstraints(ca=False, path_length=None), True)
            .add_extension(x509.ExtendedKeyUsage([x509.ExtendedKeyUsageOID.SERVER_AUTH]), False)
            .sign(signer, hashes.SHA256()))
    # The world handshake signer is independent of both TLS and the build key.
    if build_profile is None:
        build_key, signing = os.urandom(16), None
    else:
        build_key, signing = load_build_profile(build_profile)
    if signing is None:
        signing = ed25519.Ed25519PrivateKey.generate()
    files = {
        "local.key": key.private_bytes(pem, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()),
        "local.crt": cert.public_bytes(pem) + chain,
        "signing.seed": signing.private_bytes_raw(),
        "signing.pub": signing.public_key().public_bytes_raw(),
        "sandbox.code": os.urandom(12),
        "login.token": os.urandom(32),
        "build.key": build_key,
    }
    for name, data in files.items():
        with os.fdopen(os.open(directory / name, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as f:
            f.write(data)


@contextmanager
def process(name, *args, challenge_port=0):
    with subprocess.Popen([ROOT / "bin" / name, *map(str, args)], stdout=subprocess.PIPE,
                          stdin=subprocess.DEVNULL, text=True,
                          env=dict(os.environ, RETAIL_CHALLENGE_PORT=str(challenge_port))) as proc:
        try:
            timeout = 20 if name == "worldserver" and os.getenv("RETAIL_TERRAIN_ROOT") else 5
            if not select.select([proc.stdout], [], [], timeout)[0]:
                raise TimeoutError(f"{name} did not start")
            line = proc.stdout.readline().strip()
            if " listening on 127.0.0.1:" not in line:
                raise RuntimeError(f"{name} failed to bind loopback")
            yield int(line.rsplit(":", 1)[1])
        finally:
            proc.terminate()
            proc.wait(timeout=4)


class Sandbox:
    def __init__(self, path, login, world, challenge_port):
        self.challenge_port = challenge_port
        self.login_port = login
        self.world_port = world
        self.passcode = (path / "sandbox.code").read_bytes().hex().upper()
        self.token = (path / "login.token").read_bytes()
        self.verify_key = (path / "signing.pub").read_bytes()
        self.build_key = (path / "build.key").read_bytes()
        self.tls = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        self.tls.minimum_version = ssl.TLSVersion.TLSv1_3
        self.tls.load_verify_locations(cafile=str(path / "local.crt"))

    def login(self):
        sock = socket.create_connection(("127.0.0.1", self.login_port), timeout=4)
        return self.tls.wrap_socket(sock, server_hostname="127.0.0.1")

    def world(self):
        return socket.create_connection(("127.0.0.1", self.world_port), timeout=4)


@contextmanager
def sandbox(empty=False, login_port=0, world_port=0, probe_ca=None, build_profile=None):
    options = ["--empty"] if empty else []
    with tempfile.TemporaryDirectory(prefix="retail-", dir="/dev/shm") as d:
        path = Path(d)
        provision(path, probe_ca, build_profile)
        with process("worldserver", world_port, path, *options) as world:
            with process("bnetserver", "--https", path) as port:
                with process("bnetserver", login_port, path, world, *options, challenge_port=port) as login:
                    yield Sandbox(path, login, world, port)
