"""Loopback login from a fresh realm ticket through the second TCP stream."""
import hashlib
import os
import socket
import struct
import unittest

from client import ADDRESS, discover, mac, packet_key, realm_keys, verify_mode
from local import sandbox
from wire import challenge, pack, unpack


class InstanceTest(unittest.TestCase):
    def select_player(self, empty=False, wrong_player=False):
        self.app = self.enterContext(sandbox(empty=empty))
        join = discover(self.app)
        self.realm = self.enterContext(self.app.world())
        key, self.session = realm_keys(self.realm, self.app, join)
        self.realm_key = key
        verify_mode(self.realm, key, self.app.verify_key)
        self.realm.sendall(pack(0x440005, b"") + pack(0x430014, b"", key, 2))
        frames = [unpack(self.realm, key, i) for i in range(2, 12)]
        self.assertEqual(frames[-2][0], 0x450018)
        self.guid = bytes.fromhex("01a0010408")
        if not empty:
            self.assertEqual(frames[-2][1][30:35], self.guid)
        guid = bytes.fromhex("01a0020408") if wrong_player else self.guid
        seq = 3
        if not empty:
            self.realm.sendall(pack(0x430024, struct.pack("<iB", 0, 128), key, seq))
            seq += 1
        self.realm.sendall(pack(0x430016, guid + struct.pack("<fB", 500, 0), key, seq))

    def open_instance(self, bad_proof=False, wrong_route=False):
        self.select_player()
        opcode, endpoint = unpack(self.realm, self.realm_key, 12)
        self.assertEqual(opcode, 0x4C0008)
        count, serial, kind, route, address, extra, family, ip, port = struct.unpack_from(
            "<IIBQIIB4sH", endpoint)
        self.assertEqual((count, serial, kind, address, extra, family, ip),
                         (1, 17, 1, ADDRESS, 0, 1, socket.inet_aton("127.0.0.1")))
        self.assertEqual(endpoint[32:], bytes.fromhex("0000000800") + bytes(8))
        sock = self.enterContext(socket.create_connection(("127.0.0.1", port), timeout=3))
        server = challenge(sock)[32:64]
        local = os.urandom(32)
        if wrong_route:
            route ^= 1 << 50
        proof = mac(self.session, struct.pack("<Q", route) + local + server + bytes.fromhex(
            "565c619c483a521f615d0549b29a39bf4b97b01bf96cded6801dab2602a99b9d"))[:24]
        sock.sendall(pack(0x440003, struct.pack("<Q32s24sQII", 0, local, bytes(24) if bad_proof
                                               else proof, route, ADDRESS, 0)))
        return sock, packet_key(self.session, local, server)

    def test_denies_wrong_character(self):
        self.select_player(wrong_player=True)
        self.assertEqual(self.realm.recv(1), b"")

    def test_denies_empty_roster(self):
        self.select_player(empty=True)
        self.assertEqual(self.realm.recv(1), b"")

    def test_denies_invalid_proof(self):
        sock, _ = self.open_instance(bad_proof=True)
        self.assertEqual(sock.recv(1), b"")

    def test_denies_other_route(self):
        sock, _ = self.open_instance(wrong_route=True)
        self.assertEqual(sock.recv(1), b"")

    def test_world_entry(self):
        sock, key = self.open_instance()
        self.assertNotEqual(key, self.realm_key)
        verify_mode(sock, key, self.app.verify_key)
        sock.sendall(pack(0x440005, b""))
        times, data = unpack(self.realm, self.realm_key, 13)
        self.assertEqual((times, data[:5], len(data)), (0x4501b5, self.guid, 173))
        self.assertEqual(unpack(self.realm, self.realm_key, 14)[0], 0x450063)
        expected = [0x4c0006, 0x45002f, 0x5e0000, 0x450011, 0x45007a, 0x670019, 0x67001c, 0x450007,
                    0x4501b8, 0x450046, 0x450014, 0x5e0003, 0x5c0000, 0x4501f0]
        frames = [unpack(sock, key, i) for i in range(2, 2 + len(expected))]
        self.assertEqual([op for op, _ in frames], expected)
        self.assertEqual(frames[1][1], struct.pack("<i4fI", 0, -8949.95, -132.493, 83.5312, 0, 0))
        update = frames[-2][1]
        self.assertEqual(update[:11], struct.pack("<HIBI", 0, 1, 128, len(update)-11))
        self.assertEqual(update[11:18], b"\x02" + self.guid + b"\x07")
        self.assertEqual(update[25:30], self.guid)
        self.assertEqual(update[42:58], frames[1][1][4:20])
        # One standing active player. No transport, spline or movement forces.
        value_pos = 30 + 8 + 4 + 16 + 16 + 4 + 2 + 36 + 8 + 68 + 2
        size, = struct.unpack_from("<I", update, value_pos)
        values = update[value_pos + 4:]
        self.assertEqual(size, len(values))
        # Capture-independent baseline for the entire 70961 self projection.
        self.assertEqual(len(values), 19913)
        self.assertEqual(hashlib.sha256(values).hexdigest(),
                         "90a939be615ac627bef26cbd13a4b8b68dd9cc9c2ff8ed9846a189214c2ea345")
        self.assertEqual(values[:6], bytes([3, 3, 204, 205, 255, 1]))
        unit = values[18:18 + 879]
        self.assertEqual(unit[93:96], bytes([1, 1, 1]))
        self.assertEqual(struct.unpack_from("<q", unit, 103), (100,))
        player = values[18 + len(unit):-5616]
        self.assertEqual(len(player), 13400)
        self.assertEqual(player[58:12316], bytes(175 * 70 + 8))
        self.assertEqual(struct.unpack_from("<II", player, 12761), (ADDRESS, 1446))
        self.assertEqual(player[-8:], b"\0\0\x10\0Test")
        self.assertEqual(struct.unpack_from("<i", values, -5616 + 238), (400,))
        self.assertEqual(frames[-3][1], self.guid)
        sock.sendall(pack(0x41005c, struct.pack("<II", 1, 24), key, 2)
                     + pack(0x41005b, self.guid, key, 3)
                     + pack(0x430024, bytes(5), key, 4))
        for peer, k, seq, response in [(sock, key, 5, 16), (self.realm, self.realm_key, 5, 15)]:
            peer.sendall(pack(0x440006, struct.pack("<II", 23, 10), k, seq))
            self.assertEqual(unpack(peer, k, response), (0x4c0009, struct.pack("<I", 23)))

    def test_dynamic_fields_and_incremental_updates(self):
        from unittest.mock import patch

        with patch.dict(os.environ, RETAIL_FIELD_DEMO="1"):
            sock, key = self.open_instance()
        verify_mode(sock, key, self.app.verify_key)
        sock.sendall(pack(0x440005, b""))
        frames = [unpack(sock, key, i) for i in range(2, 16)]
        self.assertEqual(frames[-2][0], 0x5C0000)
        create = frames[-2][1]
        self.assertEqual(len(create), 20127)
        active = create[-5632:]
        self.assertEqual(struct.unpack_from("<I", active, 214), (1,))
        self.assertEqual(struct.unpack_from("<I", active, 5215), (2,))
        self.assertEqual(active[-18:], struct.pack("<QiiH", 2, 11525, 11523, 0))

        def bits(*parts):
            text = "".join(format(value, f"0{width}b") for value, width in parts)
            return int(text.ljust((len(text) + 7) // 8 * 8, "0"), 2).to_bytes((len(text) + 7) // 8, "big")

        def check_values(body, health, xp, titles, quests):
            # One dirty unit word, two dirty active-player words. Only the
            # second title word and the shifted quest ID need new payloads.
            header = struct.pack("<BBBI", 1, 0, 3, 0xa0)
            unit = bits((2, 8), (0x41, 32)) + struct.pack("<q", health)
            active_mask = [(3, 13), (0x881, 32), (0x10000001, 32)]
            title_mask = [(2, 32), (2, 2)] if titles else [(0, 32)]
            quest_mask = [(1, 32), (1, 1)] if quests else [(0, 32)]
            delta = header + unit + bits(*active_mask, *title_mask) + bits(*quest_mask)
            delta += titles + quests + struct.pack("<i", xp)
            block = b"\0" + self.guid + struct.pack("<I", len(delta)) + delta
            self.assertEqual(body, struct.pack("<HIBI", 0, 1, 128, len(block)) + block)

        movement = self.guid + struct.pack("<QI4f", 1, 10, -8949, -132, 83, 0) + bytes(22)
        for i in range(3):
            sock.sendall(pack(0x410000, movement, key, 2 + i * 2)
                         + pack(0x410002, movement, key, 3 + i * 2))
            if i < 2:
                opcode, body = unpack(sock, key, 16 + i)
                self.assertEqual(opcode, 0x5c0000)
                if i == 0:
                    check_values(body, 60, 100, struct.pack("<Q", 1), struct.pack("<i", 11523))
                else:
                    check_values(body, 100, 0, b"", b"")
        sock.sendall(pack(0x440006, struct.pack("<II", 73, 1), key, 8))
        self.assertEqual(unpack(sock, key, 18), (0x4c0009, struct.pack("<I", 73)))
