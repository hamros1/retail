"""Test client framing. Independent of the D implementation."""
import struct

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

SERVER = b"WORLD OF WARCRAFT CONNECTION - SERVER TO CLIENT - V2\n"
CLIENT = b"WORLD OF WARCRAFT CONNECTION - CLIENT TO SERVER - V2\n"


def receive(sock, size):
    result = b""
    while len(result) < size:
        chunk = sock.recv(size - len(result))
        if not chunk:
            raise EOFError("unexpected disconnect")
        result += chunk
    return result


def pack(opcode, body, key=None, sequence=0):
    data = struct.pack("<I", opcode) + body
    tag = bytes(12)
    if key:
        nonce = struct.pack("<Q", sequence) + b"CLNT"
        enc = Cipher(algorithms.AES(key), modes.GCM(nonce)).encryptor()
        data = enc.update(data) + enc.finalize()
        tag = enc.tag[:12]
    return struct.pack("<I", len(data)) + tag + data


def unpack(sock, key=None, sequence=0):
    size, tag = struct.unpack("<I12s", receive(sock, 16))
    assert 4 <= size <= 65536
    payload = receive(sock, size)
    if key:
        nonce = struct.pack("<Q", sequence) + b"SRVR"
        dec = Cipher(algorithms.AES(key), modes.GCM(nonce, tag, min_tag_length=12)).decryptor()
        payload = dec.update(payload) + dec.finalize()
    else:
        assert tag == bytes(12)
    return int.from_bytes(payload[:4], "little"), payload[4:]


def challenge(sock):
    assert receive(sock, len(SERVER)) == SERVER
    sock.sendall(CLIENT[:3])
    sock.sendall(CLIENT[3:])
    opcode, data = unpack(sock)
    assert opcode == 0x4C0000 and len(data) == 65 and data[-1] == 1
    return data


