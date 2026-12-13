"""Integration checks using a fresh private MariaDB data directory."""
import os
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from client import discover, realm_keys, verify_mode
from local import sandbox
import test_instance
from wire import pack, unpack

DB = Path(__file__).resolve().parents[1] / "database.py"


def sql(query):
    return subprocess.check_output([DB, "sql"], text=True, input=query).strip()


def select(app, count):
    join = discover(app)
    assert join.count == count
    sock = app.world()
    key, _ = realm_keys(sock, app, join)
    verify_mode(sock, key, app.verify_key)
    sock.sendall(pack(0x440005, b"") + pack(0x430014, b"", key, 2))
    frames = [unpack(sock, key, seq) for seq in range(2, 12)]
    roster = frames[-2][1]
    assert struct.unpack_from("<I", roster, 2)[0] == count
    return sock, key, roster


def characters():
    with sandbox() as app:
        sock, key, roster = select(app, 1)
        with sock:
            assert b"Test" in roster
            create = struct.pack("<5BIi", 4 << 2, 0, 1, 1, 1, 1, 0) + b"Fern" + struct.pack("<II", 12, 14)
            sock.sendall(pack(0x430071, struct.pack("<IB", 1, 16) + b"Fern", key, 3))
            assert unpack(sock, key, 12) == (0x45001b, struct.pack("<II", 1, 0))
            sock.sendall(pack(0x430070, create, key, 4))
            op, result = unpack(sock, key, 13)
            assert op == 0x4501ab and struct.unpack_from("<I", result)[0] == 24
            guid = result[4:]
            sock.sendall(pack(0x430070, create, key, 5))
            assert unpack(sock, key, 14) == (0x4501ab, struct.pack("<IH", 27, 0))
    with sandbox() as app:
        sock, key, roster = select(app, 2)
        with sock:
            assert b"Test" in roster and b"Fern" in roster and struct.pack("<II", 12, 14) in roster
            sock.sendall(pack(0x4300cb, guid, key, 3))
            assert unpack(sock, key, 12) == (0x4501ac, struct.pack("<I", 67))
            sock.sendall(pack(0x430016, guid + struct.pack("<fB", 500, 0), key, 4))
            assert not sock.recv(1)
    assert sql("SELECT COUNT(*) FROM retail_characters.characters WHERE deleted_at IS NOT NULL") == "1"


def entry(expected_x, move=False):
    test = test_instance.InstanceTest()
    try:
        sock, key = test.open_instance()
        verify_mode(sock, key, test.app.verify_key)
        sock.sendall(pack(0x440005, b""))
        frames = [unpack(sock, key, seq) for seq in range(2, 16)]
        assert frames[1][1][4:8] == struct.pack("<f", expected_x)
        # SQL health and XP reach the self projection, including after a restart.
        update = frames[-2][1]
        value_pos = 30 + 8 + 4 + 16 + 16 + 4 + 2 + 36 + 8 + 68 + 2 + 4
        assert struct.unpack_from("<q", update, value_pos + 18 + 103)[0] == 77
        if not move:
            assert struct.unpack_from("<i", update, -5616 + 234)[0] == 123
        # World data comes from SQL, including spawn placement and query names.
        objects = [unpack(sock, key, seq)[1] for seq in range(16, 26)]
        assert objects[4][50:54] == struct.pack("<f", -8946.5)
        sock.sendall(pack(0x3d0142, struct.pack("<I", 900003), key, 2))
        assert b"Database Scout\0" in unpack(sock, key, 26)[1]
        if move:
            def report(seq, x):
                body = test.guid + struct.pack("<QI4f", 1, seq, x, -132.493, 83.53, 0.4) + bytes(22)
                sock.sendall(pack(0x410000, body, key, seq))
            report(3, -8949)
            report(4, -8000)  # correction must not be persisted as a successful move
            assert unpack(sock, key, 27)[0] == 0x5c0000  # field demo
            assert unpack(sock, key, 28)[0] == 0x5e0034
            for _ in range(40):
                if sql("SELECT x FROM retail_characters.characters WHERE guid=1") == "-8949":
                    break
                time.sleep(.05)
            else:
                raise AssertionError("checkpoint timed out")
    finally:
        test.doCleanups()


def rewards():
    """Restore two corpses, reject stale tokens and merge two independent drops."""
    enemy = bytes.fromhex("01af0740e96e030420")
    second = bytes.fromhex("01af0940e96e030420")
    sql("""UPDATE retail_characters.characters SET x=-8939, z=82.25 WHERE guid=1;
        UPDATE retail_world.creature SET x=-8939, y=-126.5 WHERE id=9;
        UPDATE retail_world.creature_template SET health=10 WHERE entry=900005;
        UPDATE retail_world.creature_loot_template SET kill_xp=350 WHERE entry=900005;""")

    def wait_row(query, expected):
        for _ in range(60):
            actual = sql(query)
            if actual == expected:
                return
            time.sleep(.05)
        raise AssertionError((expected, actual))

    for visit in range(3):
        test = test_instance.InstanceTest()
        try:
            sock, key = test.open_instance()
            verify_mode(sock, key, test.app.verify_key)
            sock.sendall(pack(0x440005, b""))
            outgoing, incoming = 2, 2

            def send(op, data):
                nonlocal outgoing
                sock.sendall(pack(op, data, key, outgoing))
                outgoing += 1

            def until(op):
                nonlocal incoming
                for _ in range(50):
                    actual, body = unpack(sock, key, incoming)
                    incoming += 1
                    if actual == op:
                        return body
                raise AssertionError(f"missing opcode {op:x}")

            if visit == 2:
                item = until(0x5c0000)
                guid = bytes.fromhex("03a00101040c")
                assert item[11:18] == b"\x01" + guid
                assert guid in until(0x5c0000)  # restored self references the same item
                assert sql("SELECT level,xp FROM retail_characters.characters WHERE guid=1") == "2\t423"
                break

            initial = [until(0x5c0000) for _ in range(11)]
            update = initial[6]
            assert update[12:21] == enemy
            send(0x430024, bytes(5))
            if visit == 0:
                send(0x3d011d, enemy)
                assert until(0x45018f) == enemy + struct.pack("<iBif", 350, 0, 350, 1)
                assert until(0x450193)[:4] == struct.pack("<I", 2)
                wait_row("SELECT level,xp,loot_entry,loot_count FROM retail_characters.characters "
                         "JOIN retail_characters.creature_respawn USING(guid) WHERE guid=1", "2\t73\t2589\t2")
                send(0x3d011d, second)
                assert until(0x45018f) == second + struct.pack("<iBif", 350, 0, 350, 1)
                wait_row("SELECT GROUP_CONCAT(CONCAT(spawn_id,'=',loot_count) ORDER BY spawn_id) "
                         "FROM retail_characters.creature_respawn WHERE guid=1", "7=2,9=2")
                corpse_y = float(sql("SELECT corpse_y FROM retail_characters.creature_respawn WHERE spawn_id=9"))
                assert -132.493 < corpse_y < -126.5
                # An already rolled corpse keeps its original item.
                sql("UPDATE retail_world.creature_loot_template SET item_id=117, chance=0 WHERE entry=900005")
                continue

            assert struct.unpack_from("<I", update, 214)[0] == 4  # lootable after reconnect
            assert initial[8][12:21] == second and struct.unpack_from("<I", initial[8], 214)[0] == 4
            assert abs(struct.unpack_from("<f", initial[8], 54)[0] - corpse_y) < .001
            send(0x3d00cb, second)
            stale = until(0x4500be)[len(second):-30]
            send(0x3d00cb, enemy)
            assert until(0x4500c4) == stale + second
            response = until(0x4500be)
            assert response.startswith(enemy) and response.endswith(struct.pack("<I2xI2xB", 2, 2589, 128))
            token = response[len(enemy):-30]
            assert token and token != enemy
            claim = struct.pack("<I", 1) + token + bytes(2)
            send(0x3d00cd, struct.pack("<I", 1) + enemy + bytes(2))  # wrong object
            send(0x3d00cd, struct.pack("<I", 1) + stale + bytes(2))  # another corpse
            send(0x3d00cd, claim[:-2] + b"\x01\x00")  # unknown index
            send(0x440006, struct.pack("<II", 73, 1))
            # Reaching the ping before any inventory messages proves both rejections.
            while True:
                op, data = unpack(sock, key, incoming)
                incoming += 1
                if op == 0x5e0002:  # unrelated patrols
                    continue
                assert (op, data) == (0x4c0009, struct.pack("<I", 73)), (hex(op), len(data))
                break
            send(0x3d00cd, claim)
            send(0x3d00cd, claim)  # duplicate
            assert until(0x4500bf) == enemy + token + b"\x00"
            assert until(0x4500c4) == token + enemy
            wait_row("SELECT GROUP_CONCAT(CONCAT(spawn_id,'=',loot_count) ORDER BY spawn_id) "
                     "FROM retail_characters.creature_respawn WHERE guid=1", "7=0,9=2")
            send(0x3d00cb, second)
            fresh = until(0x4500be)[len(second):-30]
            assert fresh not in (stale, token)
            send(0x3d00cd, struct.pack("<I", 1) + fresh + bytes(2))
            assert until(0x4500bf) == second + fresh + bytes(1)
            assert until(0x4500c4) == fresh + second
            send(0x400007, bytes([128, 255, 35, 255, 37, 37, 35]))
            wait_row("SELECT instance_id,slot,entry,stack_count,loot_count FROM retail_characters.item_instance s "
                     "JOIN retail_characters.creature_respawn r ON r.guid=s.owner_guid WHERE owner_guid=1 AND r.spawn_id=9",
                     "257\t37\t2589\t4\t0")
        finally:
            test.doCleanups()
    print("Two kills, XP carry, corpse positions, reconnect, independent loot, stale tokens and stack restore passed")


def equipment():
    """Continue the isolated character with cloth in slot 37, near Rowan."""
    sql("""UPDATE retail_characters.characters SET x=-8949.95,z=82.63,health=35 WHERE guid=1;
        UPDATE retail_characters.creature_respawn SET ready_at=0 WHERE guid=1;""")
    keeper = bytes.fromhex("01af0340e86e030420")
    potion = bytes.fromhex("03a00401040c")
    for visit in range(2):
        test = test_instance.InstanceTest()
        try:
            sock, key = test.open_instance()
            verify_mode(sock, key, test.app.verify_key)
            sock.sendall(pack(0x440005, b""))
            outgoing, incoming = 2, 2

            def send(op, data):
                nonlocal outgoing
                sock.sendall(pack(op, data, key, outgoing))
                outgoing += 1

            def until(op):
                nonlocal incoming
                for _ in range(50):
                    actual, body = unpack(sock, key, incoming)
                    incoming += 1
                    if actual == op:
                        return body
                raise AssertionError(f"missing opcode {op:x}")

            def drink(guid, cast):
                # Empty targets, no crafting/movement and no optional data.
                body = bytes([255, 38]) + guid + bytes([1, 0, cast]) + bytes(13)
                send(0x3d0170, body + struct.pack("<I", 439) + bytes(8+12+8+2+13+1))

            if visit:
                body = until(0x67001a)
                count, spell, item, category, ms, shared = struct.unpack_from("<6I", body)
                assert (count, spell, item, category) == (1, 439, 118, 30)
                assert 0 < ms == shared <= 300000
                until(0x4501f0)
                send(0x430024, bytes(5))
                drink(potion, 4)
                assert struct.unpack_from("<i", until(0x67004a), -14)[0] == 91
                break

            until(0x4501f0)
            send(0x430024, bytes(5))
            send(0x3e0027, keeper)
            menu = until(0x650018)
            assert b"gear and supplies" in menu
            send(0x3e0029, keeper + struct.pack("<IIB", 1, 3, 0))
            until(0x650017)
            # Cloth retains slot 37. The potion must be in slot 38.
            send(0x400007, bytes([0, 4, 35]))  # wrong slot for the main hand
            assert struct.unpack_from("<I", until(0x680005))[0] == 3
            for slot in (35, 36):
                send(0x400004, bytes([0, 255, slot]))
                assert struct.unpack_from("<I", until(0x5c0000), 24)[0] == 0xe0
            drink(bytes.fromhex("03a00101040c"), 1)  # mismatched stack
            assert struct.unpack_from("<i", until(0x67004a), -14)[0] == 215
            drink(potion, 2)
            until(0x67002b)
            until(0x67002c)
            drink(potion, 2)
            assert struct.unpack_from("<i", until(0x67004a), -14)[0] == 91
            for _ in range(50):
                saved = sql("""SELECT health, potion_ready_at > UNIX_TIMESTAMP(),
                    (SELECT GROUP_CONCAT(CONCAT(slot,'=',entry,'x',stack_count) ORDER BY slot)
                     FROM retail_characters.item_instance WHERE owner_guid=1)
                    FROM retail_characters.characters WHERE guid=1""")
                if saved == "65\t1\t4=2656x1,15=25x1,37=2589x4,38=118x1,39=117x2":
                    break
                time.sleep(.05)
            else:
                raise AssertionError(saved)
        finally:
            test.doCleanups()
    print("Supplies, equipment, consumables, replay and cooldown persistence passed")


def run():
    characters()
    sql("""UPDATE retail_world.creature_template SET name='Database Scout' WHERE entry=900003;
        UPDATE retail_world.creature SET x=-8946.5 WHERE id=6;
        INSERT INTO retail_auth.battlenet_accounts(id,email,battletag) VALUES (2,'other@example.invalid','Other');
        INSERT INTO retail_auth.accounts(id,battlenet_id,game_name) VALUES (2,2,'Other');
        INSERT INTO retail_characters.characters(guid,account_id,realm_id,name) VALUES (42,2,1,'Hidden');""")
    with sandbox() as app:
        sock, key, roster = select(app, 1)
        with sock:
            assert b"Hidden" not in roster and b"Fern" not in roster
            other = bytes.fromhex("01a02a0408")
            sock.sendall(pack(0x4300cb, other, key, 3))
            assert unpack(sock, key, 12) == (0x4501ac, struct.pack("<I", 68))
            sock.sendall(pack(0x430016, other + struct.pack("<fB", 500, 0), key, 4))
            assert not sock.recv(1)
    sql("UPDATE retail_characters.characters SET health=77,xp=123 WHERE guid=1")
    # This corpse is outside the login area's active cells. Saving movement
    # and reconnecting must never erase its unclaimed drop or reset its clock.
    assert sql("SELECT COUNT(*) FROM retail_world.creature WHERE map_id=0") == "19"
    assert sql("SELECT COUNT(*) FROM retail_world.gameobject WHERE map_id=0") == "4"
    sql("""INSERT INTO retail_characters.creature_respawn
        (guid,spawn_id,ready_at,loot_entry,loot_count,corpse_x,corpse_y,corpse_z,corpse_facing)
        VALUES (1,20,UNIX_TIMESTAMP()+45,2589,2,-9131,51,79,0)""")
    remote = "SELECT ready_at,loot_entry,loot_count,corpse_x FROM retail_characters.creature_respawn WHERE guid=1 AND spawn_id=20"
    saved = sql(remote)
    os.environ["RETAIL_FIELD_DEMO"] = "1"
    entry(-8949.95, True)
    del os.environ["RETAIL_FIELD_DEMO"]
    subprocess.run([DB, "stop"], check=True)
    subprocess.run([DB, "start"], check=True)
    entry(-8949)
    assert sql(remote) == saved
    sql("DELETE FROM retail_characters.creature_respawn WHERE guid=1 AND spawn_id=20")
    print("Remote corpse, loot and respawn deadline survived movement and restart")
    assert sql("SELECT login_count FROM retail_auth.battlenet_accounts WHERE id=1") == "5"
    assert sql("SELECT name FROM retail_world.creature_template WHERE entry=900003") == "Database Scout"
    rewards()
    equipment()
    print("MariaDB restart, account, roster, ownership, movement and world content passed")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        with tempfile.TemporaryDirectory(prefix="retail-db-") as temp:
            os.environ["RETAIL_DATA"] = temp
            os.environ.pop("RETAIL_FIELD_DEMO", None)
            subprocess.run([DB, "start"], check=True)
            try:
                subprocess.run([DB, "run", sys.executable, __file__, "--isolated", temp], check=True)
            finally:
                subprocess.run([DB, "stop"], check=True)
    elif (len(sys.argv) == 3 and sys.argv[1] == "--isolated" and
          Path(sys.argv[2]).name.startswith("retail-db-") and os.environ.get("RETAIL_DATA") == sys.argv[2]
          and os.environ.get("RETAIL_DB_SOCKET") == str(Path(sys.argv[2]) / "server.sock")):
        run()
    else:
        raise SystemExit("Run database_check.py without arguments")
