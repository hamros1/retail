"""Headless sandbox client. No Blizzard credentials or connections."""
import hashlib
import hmac
import json
import os
import struct
import zlib
from dataclasses import dataclass

import nacl.bindings as sodium
from wire import challenge, pack, receive, unpack

CONNECTION, AUTH, UTIL = 0x65446991, 0xC02F8216, 0x5DBB51C2
ADDRESS = 0x01010001


def varint(n):
    return bytes([n]) if n < 128 else bytes([128 | (n & 127)]) + varint(n >> 7)


def field(tag, value):
    if isinstance(value, int):
        return varint(tag << 3) + varint(value)
    if isinstance(value, str):
        value = value.encode()
    return varint(tag << 3 | 2) + varint(len(value)) + value


def decode(raw):
    pos = 0

    def take(size):
        nonlocal pos
        pos += size
        if pos > len(raw):
            raise ValueError("truncated message")
        return raw[pos-size:pos]

    def integer():
        n = 0
        for shift in range(0, 64, 7):
            b = take(1)[0]
            n |= (b & 127) << shift
            if b < 128:
                return n
        raise ValueError("overlong integer")

    while pos < len(raw):
        tag = integer()
        read = {0: integer, 2: lambda: take(integer()), 5: lambda: int.from_bytes(take(4), "little")}
        yield tag >> 3, read[tag & 7]()


def fields(raw):
    return dict(decode(raw))


def response(sock):
    n, = struct.unpack(">H", receive(sock, 2))
    header = fields(receive(sock, n))
    return header, receive(sock, header.get(5, 0))


def rpc(sock, service, method, serial, body):
    hdr = field(1, 0) + field(2, method) + field(3, serial) + field(5, len(body)) + struct.pack("<BI", 93, service)
    sock.sendall(struct.pack(">H", len(hdr)) + hdr + body)
    header, data = response(sock)
    assert header[1] == 254 and header[3] == serial
    if header.get(6, 0):
        raise PermissionError("sandbox denied RPC")
    return data


def connect(sock):
    reply = fields(rpc(sock, CONNECTION, 1, 1, field(3, 1)))
    assert reply[7] == 1 and reply[9]


def logon(sock, token, build=70961):
    msg = (field(1, 0x576F57) + field(2, "Wn64") + field(3, "enUS") +
           field(4, build) + field(10, field(1, token)))
    rpc(sock, AUTH, 1, 2, msg)
    header, body = response(sock)
    assert header[11] == 0x9DA8116B and header[2] == 1 and fields(body)[1] == 0
    record = fields(fields(body)[2])
    assert record[1] == 1 and fields(record[2])[1] == 1 and len(record[5]) == 64


def task(sock, serial, command, value="", **params):
    params["Command_" + command + "_v1"] = value
    def attribute(name, value):
        kind = {str: 4, bytes: 5, int: 6}[type(value)]
        return field(1, field(1, name) + field(2, field(kind, value)))
    request = b"".join(attribute(k, v) for k, v in params.items())
    data = rpc(sock, UTIL, 1, serial, request)
    return {fields(attr)[1].decode(): fields(fields(attr)[2])[5] for _, attr in decode(data)}


def inflate(data, expected):
    size, = struct.unpack_from("<I", data)
    plain = zlib.decompress(data[4:])
    label, body = plain.split(b":", 1)
    assert len(plain) == size and label.decode() == expected and body[-1] == 0
    return json.loads(body[:-1])


@dataclass
class Join:
    ticket: bytes
    secrets: bytes
    count: int


def client_info(secret):
    return {"info": {"version": {"versionBuild": 70961}, "secret": list(secret),
                     "platformType": 5728622, "clientArch": 7878196, "type": 5730135}}


def discover(app):
    with app.login() as sock:
        connect(sock)
        logon(sock, app.token)
        region = fields(fields(rpc(sock, UTIL, 2, 3, field(1, "Command_RealmListRequest_v1")))[1])[4]
        assert region == b"1-1-0"
        secret = os.urandom(32)
        info = client_info(secret)
        ticket = task(sock, 4, "RealmListTicketRequest",
                      Param_Identity=b'JSONRealmListTicketIdentity:{"gameAccountID":1,"gameAccountRegion":1}',
                      Param_ClientInfo=b"JSONRealmListTicketClientInformation:" + json.dumps(info).encode())
        assert len(ticket["Param_RealmListTicket"]) == 32
        realms = task(sock, 5, "RealmListRequest", region.decode(), **ticket)
        entry = inflate(realms["Param_RealmList"], "JSONRealmListUpdates")["updates"][0]["update"]
        assert entry["name"] == "Sandbox"
        assert entry["version"] == {"versionMajor": 12, "versionMinor": 1,
                                    "versionRevision": 5, "versionBuild": 70961}
        counts = inflate(realms["Param_CharacterCountList"], "JSONRealmCharacterCountList")
        assert counts["counts"][0]["wowRealmAddress"] == entry["wowRealmAddress"] == ADDRESS
        joined = task(sock, 6, "RealmJoinRequest", Param_RealmAddress=entry["wowRealmAddress"])
        endpoints = inflate(joined["Param_ServerAddresses"], "JSONRealmListServerIPAddresses")
        assert endpoints["families"][0]["addresses"] == [{"ip": "127.0.0.1", "port": app.world_port}]
        return Join(joined["Param_RealmJoinTicket"], secret + joined["Param_JoinSecret"],
                    counts["counts"][0]["count"])


def digest(data):
    return hashlib.sha512(data).digest()


def mac(key, data):
    return hmac.digest(key, data, "sha512")


def request(sock, app, join, realm=1, bad_proof=False):
    return realm_keys(sock, app, join, realm, bad_proof)[0]


def realm_keys(sock, app, join, realm=1, bad_proof=False):
    server = challenge(sock)[32:64]
    local = os.urandom(32)
    proof = mac(digest(join.secrets + app.build_key), local + server + bytes.fromhex(
        "de3a2a8e6b895266889d7e7a771d5d1f4ed90c239bcd0edcd2e8043a6864c7b0"))[:24]
    msg = struct.pack("<QIII32s24sBI", 0, 1, 1, realm, local, bytes(24) if bad_proof else proof, 0,
                      len(join.ticket)) + join.ticket
    sock.sendall(pack(0x440001, msg))
    seed = mac(digest(join.secrets), server + local + bytes.fromhex(
        "e81e8b5927621eaa861518eac0bf668c6dbf8393bcaa80525b1edc23a012b750"))
    session = digest(digest(seed[:32]) + bytes(64) + digest(seed[32:]))[:40]
    return packet_key(session, local, server), session


def packet_key(session, local, server):
    return mac(session, local + server + bytes.fromhex(
        "71c9ed5aa70e4dff4c36a65a3e468a4a5da148c830474adef60d6cbe6fe45573"))[:32]


def verify_mode(sock, key, public):
    opcode, data = unpack(sock)
    assert opcode == 0x4C0004 and data[:4] == bytes(4) and data[68:] == b"\x80"
    r, s = data[4:36], data[36:68]
    message = mac(key, b"\x01" + bytes.fromhex(
        "66be2979eff2d5b56153f65f45ae81cb32ec94ec75b35f446a63436717204434"))
    dom = b"SigEd25519 no Ed25519 collisions\x00\x10" + bytes.fromhex("a71fb69bc97cdd96e9bbb821398d5ad4")
    h = sodium.crypto_core_ed25519_scalar_reduce(digest(dom + r + public + message))
    assert int.from_bytes(s, "little") < 2**252 + 27742317777372353535851937790883648493
    if sodium.crypto_scalarmult_ed25519_base_noclamp(s) != sodium.crypto_core_ed25519_add(
            r, sodium.crypto_scalarmult_ed25519_noclamp(h, public)):
        raise ValueError("invalid local signature")


def select(app, join=None):
    if join is None:
        join = discover(app)
    with app.world() as sock:
        key = request(sock, app, join)
        verify_mode(sock, key, app.verify_key)
        sock.sendall(pack(0x440005, b"") + pack(0x430014, b"", key, 2))
        expected = [0x450001, 0x450123, 0x450064, 0x49000E, 0x490001, 0x4501B5, 0x450268, 0x4502B1, 0x450018]
        frames = [unpack(sock, key, i) for i in range(2, 11)]
        assert [code for code, _ in frames] == expected
        auth, zones, glue, cache, hotfix, times, tutorials, connected, roster = [data for _, data in frames]
        assert auth[:13] == struct.pack("<IBII", 0, 128, ADDRESS, 1)
        assert auth[17:19] == bytes([11, 11]) and auth[56:63] == struct.pack("<I", ADDRESS) + b"\x81\xc1\xc0"
        assert auth[63:77] == b"SandboxSandbox"
        assert zones == b"\x06\x0c\x18UTCUTCUTC" and cache == bytes(4)
        # 70961 packs the 11-bit alert length between 26 and 5 feature flags.
        bits = int.from_bytes(glue[:6], "big")
        alert_length = (bits >> 11) & 0x7ff
        assert bits >> 22 == 0 and bits & 0x7ff == 0
        assert alert_length == 1 and glue[98:] == bytes(alert_length)
        price_poll, kiosk_minutes, balance, limit = struct.unpack_from("<IIqi", glue, 6)
        assert (price_poll, kiosk_minutes, balance, limit) == (0, 0, 0, 1)
        assert struct.unpack_from("<5i", glue, 26) == (0, 0, 0, 0, 11)
        assert struct.unpack_from("<hhI", glue, 78) == (50, 0, 10)
        assert hotfix == struct.pack("<II", ADDRESS, 0)
        assert len(times) == 170 and times[2:10] == auth[48:56] and times[10:] == bytes(160)
        assert tutorials == bytes(32) and connected == b"\x40"
        assert struct.unpack_from("<BBI", roster) == (128, 0, join.count)
        if join.count:
            assert len(roster) == 646 and roster[30:35] == bytes.fromhex("01a0010408")
            assert roster[50] == 1
            # After the realm queue, the next field is the six-bit name length.
            name_bits, offline = struct.unpack_from("BB", roster, 611)
            assert name_bits & 3 == 0 and offline == 0
            name_end = 613 + (name_bits >> 2)
            assert roster[613:name_end] == b"Test" and roster[name_end:634] == bytes(17)
            assert roster[634:] == struct.pack("<BIBIBB", 1, 1, 1, 0, 0xe0, 0x90)
        else:
            assert roster == b"\x80" + bytes(29)
        assert unpack(sock, key, 11) == (0x450360, struct.pack("<IBIB", 0, 7, 0, 0))
        # Optional store queries advance only the client sequence counter.
        sock.sendall(pack(0x4300EA, b"", key, 3) + pack(0x4300E9, b"", key, 4))
        sock.sendall(pack(0x440006, struct.pack("<II", 117, 30), key, 5))
        assert unpack(sock, key, 12) == (0x4C0009, struct.pack("<I", 117))
        sock.sendall(pack(0x440007, bytes(4), key, 6))
        assert sock.recv(1) == b""
        return join
