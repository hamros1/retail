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
                         "37f41d682a84f5e8d2cdf1c1f3454abb1f4c2734bcb4d37c1e29e5cd2aea71ee")
        self.assertEqual(values[:6], bytes([3, 3, 204, 205, 255, 1]))
        unit = values[18:18 + 879]
        self.assertEqual(unit[93:96], bytes([1, 1, 1]))
        self.assertEqual(struct.unpack_from("<q", unit, 103), (100,))
        self.assertEqual(struct.unpack_from("<ff", unit, 442), (10.0, 10.0))
        player = values[18 + len(unit):-5616]
        self.assertEqual(len(player), 13400)
        self.assertEqual(player[58:12316], bytes(175 * 70 + 8))
        self.assertEqual(struct.unpack_from("<II", player, 12761), (ADDRESS, 1446))
        self.assertEqual(player[-8:], b"\0\0\x10\0Test")
        self.assertEqual(struct.unpack_from("<i", values, -5616 + 238), (400,))
        self.assertEqual(frames[-3][1], self.guid)
        self.check_landmarks(sock, key)
        sock.sendall(pack(0x41005c, struct.pack("<II", 1, 24), key, 2)
                     + pack(0x41005b, self.guid, key, 3)
                     + pack(0x430024, bytes(5), key, 4))
        for peer, k, seq, response in [(sock, key, 5, self.after_spawns), (self.realm, self.realm_key, 5, 15)]:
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

        self.check_landmarks(sock, key)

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
                opcode, body = unpack(sock, key, self.after_spawns + i)
                self.assertEqual(opcode, 0x5c0000)
                if i == 0:
                    check_values(body, 60, 100, struct.pack("<Q", 1), struct.pack("<i", 11523))
                else:
                    check_values(body, 100, 0, b"", b"")
        sock.sendall(pack(0x440006, struct.pack("<II", 73, 1), key, 8))
        self.assertEqual(unpack(sock, key, self.after_spawns + 2), (0x4c0009, struct.pack("<I", 73)))

    def check_landmarks(self, sock, key):
        opcode, update = unpack(sock, key, 16)
        self.assertEqual(opcode, 0x5c0000)
        self.assertEqual(update[:11], struct.pack("<HIBI", 0, 1, 128, len(update)-11))
        self.assertEqual(update[11:21], bytes.fromhex("01 01a7028024ac042c 08"))
        self.assertEqual(update[21:28], bytes.fromhex("810c00") + bytes(4))
        self.assertEqual(update[28:44], struct.pack("<4f", -8944.95, -130.493, 82.546, 0))
        self.assertEqual(update[44:57], bytes(13))
        self.assertEqual(update[57:66], struct.pack("<I5B", 117, 0, 3, 206, 255, 1))
        self.assertEqual(update[66:78], struct.pack("<iIf", 176274, 0, 1.83))
        self.assertEqual(update[78:], struct.pack("<I48xf4x3B37x", 396, 1, 1, 8, 100))

        self.keeper = bytes.fromhex("01af0340e86e030420")
        opcode, update = unpack(sock, key, 17)
        self.assertEqual(opcode, 0x5c0000)
        self.assertEqual(update[:11], struct.pack("<HIBI", 0, 1, 128, len(update)-11))
        self.assertEqual(update[11:29], b"\x01" + self.keeper + bytes.fromhex("05 840000") + bytes(4))
        self.assertEqual(update[29:38], self.keeper)
        self.assertEqual(update[50:66], struct.pack("<4f", -8946.45, -134.093, 82.49, 2.71))
        self.assertEqual(update[201:222], struct.pack("<I5BiIf", 554, 0, 3, 204, 255, 1, 900001, 0, 1))
        unit = update[222:]
        self.assertEqual(len(unit), 537)
        self.assertEqual(struct.unpack_from("<iI", unit), (1985, 1))
        self.assertEqual(struct.unpack_from("<q", unit, 101), (100,))

        self.guards = [bytes.fromhex(f"01af{low:02x}80e86e030420") for low in (4, 5)]
        self.scout = bytes.fromhex("01af06c0e86e030420")
        self.raider = bytes.fromhex("01af0740e96e030420")
        self.flanks = [bytes.fromhex(f"01af{n:02x}40e96e030420") for n in range(8, 12)]
        others = [
            (self.guards[0], 900002, 3167, 160, -8941.9, -127.8),
            (self.guards[1], 900002, 3167, 160, -8942, -138.1),
            (self.scout, 900003, 1859, 85, -8947, -125.6),
            (self.raider, 900005, 3258, 40, -8935.95, -132.493),
            (self.flanks[0], 900005, 3258, 40, -8939.95, -142.493),
            (self.flanks[1], 900005, 3258, 40, -8939.95, -122.493),
            (self.flanks[2], 900005, 3258, 40, -8929.95, -142.493),
            (self.flanks[3], 900005, 3258, 40, -8929.95, -122.493),
        ]
        for seq, (guid, entry, display, hp, x, y) in enumerate(others, 18):
            opcode, update = unpack(sock, key, seq)
            self.assertEqual(opcode, 0x5c0000)
            self.assertEqual(len(update), 759)
            self.assertEqual(update[12:21], guid)
            self.assertEqual(update[29:38], guid)
            self.assertEqual(update[50:58], struct.pack("<ff", x, y))
            self.assertEqual(update[210:214], struct.pack("<I", entry))
            self.assertEqual(update[222:230], struct.pack("<iI", display, 0))
            self.assertEqual(struct.unpack_from("<q", update, 323), (hp,))
        self.after_spawns = 18 + len(others)

    def test_authoritative_position_and_correction(self):
        sock, key = self.open_instance()
        verify_mode(sock, key, self.app.verify_key)
        sock.sendall(pack(0x440005, b""))
        for seq in range(2, 16):
            unpack(sock, key, seq)
        self.check_landmarks(sock, key)

        def movement(seq, op, tick, x):
            pos = struct.pack("<4f", x, -132.493, 83.5312, 0.5)
            sock.sendall(pack(op, self.guid + struct.pack("<QI", 1, tick) + pos + bytes(22), key, seq))
            return pos

        accepted = movement(2, 0x410000, 10, -8949.5)
        movement(3, 0x41002e, 9, -8949.2)  # stale
        movement(4, 0x41002e, 900000, -8849.5)  # client clock cannot buy distance
        self.assertEqual(unpack(sock, key, self.after_spawns), (0x5e0034, self.guid + struct.pack("<I", 1) + accepted + b"\0"))
        movement(5, 0x410002, 900001, -8949.1)  # ignored until ack
        sock.sendall(pack(0x410016, self.guid + struct.pack("<II", 1, 100), key, 6))
        movement(7, 0x41002e, 110, -8550)
        self.assertEqual(unpack(sock, key, self.after_spawns + 1), (0x5e0034, self.guid + struct.pack("<I", 2) + accepted + b"\0"))
        sock.sendall(pack(0x410016, self.guid + struct.pack("<II", 1, 120), key, 8))
        self.assertEqual(sock.recv(1), b"")

    def test_keeper_target_and_fire(self):
        sock, key = self.open_instance()
        verify_mode(sock, key, self.app.verify_key)
        sock.sendall(pack(0x440005, b""))
        for seq in range(2, 16):
            unpack(sock, key, seq)
        self.check_landmarks(sock, key)
        outgoing, incoming = 2, self.after_spawns

        def send(op, data):
            nonlocal outgoing
            sock.sendall(pack(op, data, key, outgoing))
            outgoing += 1

        def receive(op):
            nonlocal incoming
            actual, data = unpack(sock, key, incoming)
            incoming += 1
            self.assertEqual(actual, op)
            return data

        def values(guid, data):
            block = b"\0" + guid + struct.pack("<I", len(data)) + data
            self.assertEqual(receive(0x5c0000), struct.pack("<HIBI", 0, 1, 128, len(block)) + block)

        send(0x3d0142, struct.pack("<I", 900001))
        info = receive(0x490006)
        self.assertEqual(info[:5], struct.pack("<IB", 900001, 128))
        self.assertEqual(info[20:34], b"Rowan Ashford\0")
        self.assertTrue(info.endswith(b"Camp Keeper\0"))
        send(0x3d0142, struct.pack("<I", 42))
        self.assertEqual(receive(0x490006), struct.pack("<IB", 42, 0))

        for entry, name, title, display in [(900002, b"Valley Watch", b"Camp Guard", 3167),
                                            (900003, b"Ellis Reed", b"Trail Scout", 1859)]:
            send(0x3d0142, struct.pack("<I", entry))
            info = receive(0x490006)
            self.assertEqual(info[:5], struct.pack("<IB", entry, 128))
            self.assertTrue(info[20:].startswith(name + b"\0"))
            self.assertEqual(struct.unpack_from("<i", info, 55 + len(name)), (display,))
            self.assertTrue(info.endswith(title + b"\0"))
        for other in [*self.guards, self.scout]:
            send(0x3e0027, other)
            self.assertEqual(receive(0x650017), b"\0")

        for target in [self.keeper, *self.guards, self.scout, bytes(2)]:
            send(0x3e00ca, target)
            values(self.guid, bytes.fromhex("010003 20000000 01 00400001") + target)

        def menu(number, label):
            send(0x3e0027, self.keeper)
            body = receive(0x650018)
            self.assertEqual(body[:29], self.keeper + struct.pack("<5I", number, 0, 0, 3, 0))
            self.assertIn(label, body)
            self.assertIn(b"gear and supplies", body)
            self.assertTrue(body.endswith(b"Goodbye.\0"))

        def choose(number, action=1, scale=None):
            send(0x3e0029, self.keeper + struct.pack("<IIB", number, action, 0))
            if scale is not None:
                values(bytes.fromhex("01a7028024ac042c"), bytes.fromhex("000003 01000000 90")
                       + struct.pack("<f", scale))
            self.assertEqual(receive(0x650017), b"\0")

        send(0x3e0027, self.guid)
        self.assertEqual(receive(0x650017), b"\0")
        choose(1)  # no open menu
        menu(1, b"Could you stoke the fire?")
        choose(1, scale=2.85)
        choose(1)  # replay
        menu(2, b"Let the fire die down.")
        send(0x3e0028, self.keeper)
        choose(2)  # closed by client
        menu(3, b"Let the fire die down.")
        choose(2)  # stale menu
        menu(4, b"Let the fire die down.")
        choose(4, action=2)
        menu(5, b"Let the fire die down.")
        choose(5, scale=1.83)
        menu(6, b"Could you stoke the fire?")
        # A small backward step crosses the five-yard boundary.
        send(0x410001, self.guid + struct.pack("<QI4f", 2, 1, -8951.35, -132.493, 83.53, 0) + bytes(22))
        self.assertEqual(receive(0x650017), b"\0")
        choose(6)
        send(0x3e0027, self.keeper)
        self.assertEqual(receive(0x650017), b"\0")

    def test_idle_patrol_and_mid_walk_gossip(self):
        import select
        import time

        sock, key = self.open_instance()
        verify_mode(sock, key, self.app.verify_key)
        sock.sendall(pack(0x440005, b""))
        for seq in range(2, 16):
            unpack(sock, key, seq)
        self.check_landmarks(sock, key)
        # One complete loading notification, followed by a partial encrypted
        # body. The clock must keep running while the rest is outstanding.
        request = pack(0x3e0027, self.keeper, key, 3)
        sock.sendall(pack(0x430024, bytes(5), key, 2) + request[:18])
        opcode, leg = unpack(sock, key, self.after_spawns)
        self.assertEqual(opcode, 0x5e0002)
        self.assertEqual(leg[:13], self.keeper + struct.pack("<I", 1))
        self.assertEqual(leg[13:39], struct.pack("<9xI7xB5s", 1850, 255, b"\0\1\0\0\0"))
        self.assertEqual(leg[39:], struct.pack("<3fB3f", -8947.25, -129.62, 82.65, 0,
                                               -8946.45, -134.093, 82.49))
        time.sleep(0.25)
        sock.sendall(request[18:])
        opcode, stop = unpack(sock, key, self.after_spawns + 1)
        self.assertEqual(opcode, 0x5e0002)
        self.assertEqual(stop[:-12], self.keeper + struct.pack("<I20xB5xB", 2, 255, 16))
        self.assertTrue(-134.093 < struct.unpack_from("<f", stop, len(stop)-8)[0] < -129.62)
        self.assertEqual(unpack(sock, key, self.after_spawns + 2)[0], 0x650018)
        self.assertFalse(select.select([sock], [], [], 2.1)[0])
        sock.sendall(pack(0x3e0028, self.keeper, key, 4))
        opcode, resume = unpack(sock, key, self.after_spawns + 3)
        self.assertEqual(opcode, 0x5e0002)
        self.assertEqual(resume[-12:], stop[-12:])
        self.assertEqual(resume[39:51], leg[39:51])
        self.assertTrue(0 < struct.unpack_from("<I", resume, 22)[0] < 1850)

    def test_melee(self):
        import time

        sock, key = self.open_instance()
        verify_mode(sock, key, self.app.verify_key)
        sock.sendall(pack(0x440005, b""))
        frames = [unpack(sock, key, seq) for seq in range(2, 16)]
        self.assertEqual(frames[5][1], struct.pack("<BIII", 128, 1, 0, 6603))
        self.check_landmarks(sock, key)
        outgoing, incoming = 2, self.after_spawns

        def send(op, data):
            nonlocal outgoing
            sock.sendall(pack(op, data, key, outgoing))
            outgoing += 1

        def receive(op):
            nonlocal incoming
            while True:
                actual, data = unpack(sock, key, incoming)
                incoming += 1
                if actual != 0x5e0002:  # unrelated patrols
                    self.assertEqual(actual, op)
                    return data

        def swing(attacker, victim, amount):
            body = receive(0x4b002c)
            self.assertEqual(body[:5], struct.pack("<BI", 0, len(body) - 5))
            expected = (struct.pack("<I", 2) + attacker + victim
                        + struct.pack("<iiiBifiB", amount, amount, -1, 1, 1, amount, amount, 1)
                        + bytes(8 + 25) + struct.pack("<I12xfB", 3, 1, 0))
            self.assertEqual(body[5:], expected)

        def values(guid, mask, payload):
            data = struct.pack("<BBBIB", int(guid == self.guid), 0, 3, 32, 2) + struct.pack(">I", mask) + payload
            block = b"\0" + guid + struct.pack("<I", len(data)) + data
            self.assertEqual(receive(0x5c0000), struct.pack("<HIBI", 0, 1, 128, len(block)) + block)

        send(0x430024, bytes(5))
        for invalid in [self.guid, self.keeper, self.guards[0], self.scout]:
            send(0x3d011d, invalid)
            self.assertEqual(receive(0x4b0018), self.guid + invalid + b"\0")
        send(0x3d011d, self.raider)
        self.assertEqual(receive(0x4b0017), self.guid + self.raider)
        # Repeated start while out of reach cannot cause another start or hit.
        send(0x3d011d, self.raider)
        send(0x410000, self.guid + struct.pack("<QI4f", 1, 1, -8949.95, -132.493, 82.63, 0) + bytes(22))
        time.sleep(1.4)
        send(0x410002, self.guid + struct.pack("<QI4f", 0, 1401, -8939.95, -132.493, 82.4, 0) + bytes(22))
        self.assertEqual(receive(0x4b0017), self.raider + self.guid)
        swing(self.guid, self.raider, 10)
        values(self.guid, 0x10001, struct.pack("<I", 0x80008))
        values(self.raider, 0x10041, struct.pack("<qI", 30, 0x80000))
        send(0x3d011e, b"")
        self.assertEqual(receive(0x4b0018), self.guid + self.raider + b"\0")
        swing(self.raider, self.guid, 16)
        values(self.guid, 0x41, struct.pack("<q", 84))
