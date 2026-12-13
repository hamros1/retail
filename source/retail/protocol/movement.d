/// 70961 on-foot movement reports and same-map corrections.
module retail.protocol.movement;

import retail.bytes : ByteReader, ByteWriter;
import retail.protocol.charscreen : Player, readPlayerGuid, writeGuid;
import std.exception : enforce;
import std.math : isFinite;

// Shared by the advertised movement rates and the server's speed budget.
enum walkSpeed = 2.5f, runSpeed = 7f, backSpeed = 4.5f;

struct MoveReport
{
    uint tick;
    float x, y, z, facing;
    bool falling;
}

private float coordinate(ref ByteReader r)
{
    auto v = r.read!float;
    enforce(isFinite(v), "non-finite movement value");
    return v;
}

MoveReport readMove(ref ByteReader r, const Player player)
{
    readPlayerGuid(r, player);
    MoveReport m;
    r.skip(8); // client flags never grant speed or movement abilities
    m.tick = r.read!uint;
    m.x = coordinate(r);
    m.y = coordinate(r);
    m.z = coordinate(r);
    m.facing = coordinate(r);
    coordinate(r); // pitch
    coordinate(r); // step elevation
    enforce(r.read!uint == 0, "unexpected movement force removal");
    r.skip(4); // move index
    coordinate(r); // gravity modifier
    auto flags = r.read!ubyte;
    auto extra = r.read!ubyte;
    // Only fall data, height-change failure and remote clock flags are legal
    // for a player without transport, spline, inertia, flight or driving.
    enforce(!(flags & ~0x2c) && !extra, "unsupported movement extension");
    if (flags & 0x20)
    {
        m.falling = true;
        r.skip(4); // elapsed fall time
        coordinate(r); // vertical velocity
        if (r.read!ubyte & 0x80)
            foreach (i; 0 .. 3) coordinate(r); // horizontal direction and speed
    }
    enforce(r.empty, "trailing movement data");
    return m;
}

ubyte[] correction(const Player accepted, uint sequence)
{
    ByteWriter w;
    writeGuid(w, accepted);
    w.put(sequence);
    foreach (v; [accepted.x, accepted.y, accepted.z, accepted.facing]) w.put(v);
    w.put!ubyte(0); // no transport, vehicle or preload
    return w.release();
}

unittest
{
    import std.exception : assertThrown;
    Player p;
    ByteWriter w;
    writeGuid(w, p);
    w.pad(8);
    w.put(123u);
    foreach (v; [p.x, p.y, p.z, p.facing]) w.put(v);
    w.pad(20);
    w.putBytes([ubyte(0x20), 0]); // fall
    w.pad(8);
    w.put!ubyte(128); // with direction
    w.pad(12);
    auto bytes = w.release();
    auto r = ByteReader(bytes);
    auto report = readMove(r, p);
    assert(report.tick == 123 && report.falling && report.x == p.x && r.empty);
    foreach (length; 0 .. bytes.length)
    {
        r = ByteReader(bytes[0 .. length]);
        assertThrown!Exception(readMove(r, p));
    }
    r = ByteReader(bytes ~ ubyte(0));
    assertThrown!Exception(readMove(r, p));
    bytes[17 .. 21] = 0xff; // non-finite X
    r = ByteReader(bytes);
    assertThrown!Exception(readMove(r, p));
}
