module retail.protocol.charscreen;

import retail.rewards : Bag;
import retail.protocol.fields.v70961 : Customization;
import retail.protocol.fields.generator : PackedGuid, writeCreate;
import std.exception : enforce;
import std.math : isFinite;
import retail.clientversion : realmAddress;
import retail.bytes : ByteReader, ByteWriter;

enum warriorSpec = 1446u; // initial (unspecialized) warrior

struct Player
{
    ulong id = 1;
    ushort realm = 1;
    int map = 0;
    float x = -8949.95f, y = -132.493f, z = 83.5312f, facing = 0f;
    string label = "Test";
    ubyte sex, level = 1;
    int xp, hp = 100;
    immutable(Customization)[] choices;
    long potionReadyAt;
    import retail.rewards : Respawn;
    Bag bag;
    immutable(Respawn)[] respawns;
    string realmLabel = "Sandbox";
    ulong guidHigh() const { return (2UL << 58) | (cast(ulong) realm << 42); }
}

void writeGuid(ref ByteWriter w, const Player player)
{
    auto guid = PackedGuid(player.id, player.guidHigh);
    writeCreate(w, guid);
}

ubyte[] roster(const(Player)[] players, bool unlock = false)
{
    ByteWriter w;

    // Success, nine clear flags and six padding bits.
    w.putBytes([cast(ubyte)0x80, 0]);
    if (!players.length && !unlock)
    {
        w.pad(7 * 4);
        return w.release();
    }
    w.put(cast(uint)players.length);
    w.put(0u); // no region-wide characters
    int highest;
    foreach (ref player; players) if (player.level > highest) highest = player.level;
    w.put(highest);
    w.put(1u); // one race unlock
    w.pad(3 * 4); // appearances, race limits, warbands

    foreach (index, ref player; players)
    {
        writeGuid(w, player);
        w.put((realmAddress & 0xFFFF0000u) | player.realm); // region 1, battlegroup 1
        w.put(cast(ushort)index);
        w.putBytes([cast(ubyte)1, player.sex, 1]); // race, sex, class
        w.put!ushort(warriorSpec);
        w.put(cast(uint)player.choices.length);
        w.put(player.level);
        w.put(player.map);
        w.put(12); // zone
        w.put(player.x);
        w.put(player.y);
        w.put(player.z);
        w.pad(8 + 2); // club member and empty packed guild GUID
        w.pad(4 * 4 + 1 + 3 * 4); // flags, login restriction and pet
        foreach (slot; 0 .. 19u)
        {
            auto i = Bag.index(slot);
            if (i >= player.bag.slots.length || !player.bag.slots[i].id)
            {
                w.pad(23);
                continue;
            }
            auto visual = player.bag.info(player.bag.slots[i].entry);
            w.put(visual.entry);
            w.put(0u);
            w.put(cast(ubyte)visual.subclass);
            w.put(cast(ubyte)visual.inventoryType);
            w.put(visual.display);
            w.pad(8);
            w.put(cast(ubyte)visual.sheathe);
        }
        w.pad(4 + 8 + 8 + 4); // save version, creation, last play, login version
        w.pad(5 * 4 + 2 * 4); // tabard and professions
        w.pad(3 * 4); // season, selection screen and realm queue

        // Six name-length bits, first login false, no additional realm info,
        // realm offline false, then padding. 70961 has no surname field.
        foreach (ref choice; player.choices) writeCreate(w, choice);
        auto name = player.label;
        enforce(name.length < 64);
        w.putBytes([cast(ubyte)(name.length << 2), 0]);
        w.putBytes(cast(const(ubyte)[]) name);
        w.pad(1 + 4 * 4); // boost/RPE bits, restrictions, mail counts, no-RPE reason
    }
    w.put!ubyte(1); // human
    w.put(1u); // one available class
    w.put!ubyte(1); // warrior
    w.put(0u); // no achievement needed
    w.putBytes([ubyte(0xe0), 0x90]); // class and race availability
    return w.release();
}

PackedGuid readGuid(ref ByteReader r)
{
    ushort mask = r.read!ushort;
    ulong[2] guid;
    foreach (i; 0 .. 16)
        if (mask & (1 << i))
            guid[i / 8] |= cast(ulong) r.read!ubyte << (8 * (i % 8));
    return PackedGuid(guid[0], guid[1]);
}

void readPlayerGuid(ref ByteReader r, const Player player)
{
    enforce(readGuid(r) == PackedGuid(player.id, player.guidHigh), "unknown player");
}

void readLogin(ref ByteReader r, const Player player)
{
    readPlayerGuid(r, player);
    enforce(isFinite(r.read!float), "invalid view distance");
    r.skip(1); // returning player experience bit, then alignment
    enforce(r.empty, "trailing bytes");
}

ubyte[] spawn(const Player player)
{
    ByteWriter w;
    w.put(player.map);
    foreach (value; [player.x, player.y, player.z, player.facing])
        w.put(value);
    w.put(0u); // login reason
    return w.release();
}

unittest
{
    import std.exception : assertThrown;
    Player player;
    auto login = ByteReader([0x01, 0xa0, 1, 4, 8, 0, 0, 0xfa, 0x43, 0]);
    readLogin(login, player);
    auto truncated = ByteReader([0x01, 0xa0, 1]);
    assertThrown(readLogin(truncated, player));
    assert(spawn(player).length == 24);
}
