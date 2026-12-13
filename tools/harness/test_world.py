"""Independent client for the D server and its single-session encrypted fixture."""
import os
import socket
import struct
import subprocess
import unittest
from contextlib import contextmanager
from pathlib import Path

from wire import challenge, pack, unpack

ROOT = Path(__file__).resolve().parents[2]
# Player 1 on realm 1. Bits 0, 13 and 15 select the nonzero GUID bytes.
LOGIN = bytes.fromhex("01 a0 01 04 08") + struct.pack("<fB", 500, 0)


@contextmanager
def launch(key=None):
    binary = ROOT / "bin" / ("fixture" if key else "worldserver")
    with subprocess.Popen([binary, "0"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE) as proc:
        try:
            if key:
                proc.stdin.write(key)
                proc.stdin.flush()
            address = proc.stdout.readline().decode().strip().split()[-1]
            host, port = address.split(":")
            assert host == "127.0.0.1"
            with socket.create_connection((host, int(port)), timeout=3) as sock:
                yield sock, proc
        finally:
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=4)


class WorldTest(unittest.TestCase):
    def test_challenge_and_ticket_boundary(self):
        with launch() as (sock, proc):
            first = challenge(sock)
            ticket = b"synthetic-only".ljust(32, b"!")
            data = struct.pack("<QIII32s24sBI", 0, 1, 1, 1, bytes(32), bytes(24), 0, len(ticket))
            frame = pack(0x440001, data + ticket)
            sock.sendall(frame[:7])
            sock.sendall(frame[7:])
            self.assertEqual(unpack(sock), (0x450001, struct.pack("<IB", 0x8000012E, 0)))
            self.assertEqual(sock.recv(1), b"")
            log = proc.stderr.readline()
            self.assertIn(b"invalid or expired ticket", log)
            self.assertNotIn(ticket, log)
            with socket.create_connection(sock.getpeername(), timeout=3) as other:
                self.assertNotEqual(first, challenge(other))

    def test_reject_71423_auth_opcode(self):
        with launch() as (sock, proc):
            challenge(sock)
            body = struct.pack("<QIII32s24sBI", 0, 1, 1, 1, bytes(32), bytes(24), 0, 32) + bytes(32)
            self.assertEqual(len(body), 113)
            sock.sendall(pack(0x460001, body))
            self.assertEqual(sock.recv(1), b"")
            self.assertIn(b"expected CMSG_AUTH_SESSION", proc.stderr.readline())

    def test_reject_bad_frames(self):
        for size in (3, 0xffffffff):
            with self.subTest(size=size), launch() as (sock, proc):
                challenge(sock)
                sock.sendall(struct.pack("<I12x", size))
                self.assertEqual(sock.recv(1), b"")
                self.assertIn(b"invalid packet length", proc.stderr.readline())

    def test_selection_queries(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            # Store and preference requests have no response. Replies must
            # retain their own sequence across ignored requests and DB batches.
            batch = struct.pack("<I", 7) + struct.pack(">H", 2 << 3) + struct.pack("<II", 12, 34)
            requests = [(0x4300EA, b""), (0x430132, b"\x80"), (0x2A0036, b""),
                        (0x43010F, b""), (0x430123, b""), (0x430176, b""),
                        (0x4300CA, b""), (0x430010, batch), (0x4301A1, b""), (0x430014, b"")]
            sock.sendall(b"".join(pack(op, body, key, i) for i, (op, body) in enumerate(requests)))
            self.assertEqual(unpack(sock, key, 0), (0x450276, bytes(9)))
            self.assertEqual(unpack(sock, key, 1), (0x450325, bytes(1)))
            opcode, clock = unpack(sock, key, 2)
            self.assertEqual((opcode, len(clock)), (0x4501BF, 8))
            for i, record in enumerate((12, 34), 3):
                opcode, body = unpack(sock, key, i)
                self.assertEqual(opcode, 0x490000)
                table, row, timestamp, status, size = struct.unpack("<IIIBI", body)
                self.assertEqual((table, row, status, size), (7, record, 3 << 5, 0))
                self.assertGreater(timestamp, 0)
            self.assertEqual(unpack(sock, key, 5)[0], 0x450018)
            self.assertEqual(unpack(sock, key, 6), (0x450360, struct.pack("<IBIB", 0, 7, 0, 0)))

    def test_realm_rpc_reports_local_error(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            method = struct.pack("<QQI", 3, 5, 7)
            missing = struct.pack("<I", 0xBC7) + method + bytes(4)
            sock.sendall(pack(0x430124, method + struct.pack("<I", 3) + b"abc", key))
            self.assertEqual(unpack(sock, key), (0x4502AF, missing))
            sock.sendall(pack(0x430124, method + struct.pack("<I", 1), key, 1))
            self.assertEqual(sock.recv(1), b"")
            self.assertIn(b"invalid realm RPC size", proc.stderr.read())

    def test_realm_lookup(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            address = struct.pack("<I", 0x01010001)
            sock.sendall(pack(0x4300B5, address, key))
            self.assertEqual(unpack(sock, key), (0x490005, address + bytes.fromhex("0081c1c0") + b"SandboxSandbox"))
            sock.sendall(pack(0x4300B5, bytes(4), key, 1))
            self.assertEqual(unpack(sock, key, 1), (0x490005, bytes(4) + b"\x01"))

    def test_invalid_query_count(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            sock.sendall(pack(0x430010, bytes(4) + struct.pack(">H", 1 << 3), key))
            self.assertEqual(sock.recv(1), b"")
            self.assertIn(b"invalid bulk query", proc.stderr.read())

    def test_selection_spawn_and_ping(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            sock.sendall(pack(0x430014, b"", key))
            opcode, body = unpack(sock, key)
            self.assertEqual(opcode, 0x450018)
            self.assertEqual(len(body), 646)
            self.assertEqual(body[:30], struct.pack("<BB7I", 128, 0, 1, 0, 1, 1, 0, 0, 0))
            self.assertEqual(body[30:35], LOGIN[:5])
            self.assertEqual(body[51:71], struct.pack("<ii3f", 0, 12, -8949.95, -132.493, 83.5312))
            self.assertEqual(body[611:634], b"\x10\x00Test" + bytes(17))
            sock.sendall(pack(0x430016, body[30:35] + LOGIN[5:], key, 1))
            self.assertEqual(unpack(sock, key, 1)[0], 0x450360)
            opcode, body = unpack(sock, key, 2)
            self.assertEqual(opcode, 0x45002F)
            self.assertEqual(body, struct.pack("<i4fI", 0, -8949.95, -132.493, 83.5312, 0, 0))
            self.assertEqual(unpack(sock, key, 3), (0x5E0000, struct.pack("<I", 1)))
            sock.sendall(pack(0x41005C, struct.pack("<II", 1, 42), key, 2)
                         + pack(0x440006, struct.pack("<II", 77, 12), key, 3))
            self.assertEqual(unpack(sock, key, 4), (0x4C0009, struct.pack("<I", 77)))
            sock.sendall(pack(0x440007, bytes(4), key, 4))
            self.assertEqual(proc.wait(timeout=3), 0)
            self.assertIn(b"clock acknowledged", proc.stdout.read())

    def test_reject_71423_login_opcode(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            sock.sendall(pack(0x440016, LOGIN, key))
            self.assertEqual(sock.recv(1), b"")
            self.assertEqual(proc.wait(timeout=3), 1)
            self.assertIn(b"unsupported opcode", proc.stderr.read())

    def test_reject_replay(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            data = pack(0x440006, bytes(8), key)
            sock.sendall(data + data)
            self.assertEqual(unpack(sock, key), (0x4C0009, bytes(4)))
            self.assertEqual(sock.recv(1), b"")
            self.assertEqual(proc.wait(timeout=3), 1)
            self.assertIn(b"packet authentication failed", proc.stderr.read())

    def test_reject_tampering(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            frame = bytearray(pack(0x430016, LOGIN, key))
            frame[4] ^= 1
            sock.sendall(frame)
            self.assertEqual(sock.recv(1), b"")
            self.assertEqual(proc.wait(timeout=3), 1)
            self.assertIn(b"packet authentication failed", proc.stderr.read())

    def test_reject_other_player(self):
        key = os.urandom(32)
        with launch(key) as (sock, proc):
            sock.sendall(pack(0x430016, LOGIN[:2] + b"\x02" + LOGIN[3:], key))
            self.assertEqual(sock.recv(1), b"")
            self.assertEqual(proc.wait(timeout=3), 1)
            self.assertIn(b"unknown player", proc.stderr.read())


if __name__ == "__main__":
    unittest.main()
