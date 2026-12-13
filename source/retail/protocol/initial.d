/// Character-screen initialization for a single local realm.
module retail.protocol.initial;

import retail.bytes : ByteWriter;
import retail.clientversion : expansion, realmAddress, realmName;
import retail.protocol.framing : Channel;
import retail.world.session.opcodes;
import std.bitmanip : nativeToLittleEndian;
import std.datetime.systime : Clock;

void writeRealmName(ref ByteWriter w, string label = realmName)
{
    // Local, external, then two eight-bit lengths packed MSB first.
    const n = label.length;
    assert(n < 256);
    w.putBytes([cast(ubyte)(0x80 | (n >> 2)), cast(ubyte)(((n & 3) << 6) | (n >> 2)), cast(ubyte)((n & 3) << 6)]);
    foreach (i; 0 .. 2) w.putBytes(cast(const(ubyte)[]) label);
}

ubyte[] success(long now, string label = realmName)
{
    ByteWriter w;
    w.put(0u); // OK
    w.put!ubyte(0x80); // success present, no queue
    w.put(realmAddress);
    w.put(1u); // one virtual realm
    w.put(0u); // rested time
    w.put(expansion);
    w.put(expansion);
    w.put(0u); // PC kick timeout
    w.put(1u); // one available race
    w.put(0u); // no templates
    w.put(0u); // currency
    w.pad(13); // game time billing fields and flags
    w.put(now);
    w.put(realmAddress);
    writeRealmName(w, label);
    w.put!ubyte(1); // human
    w.put(1u);
    w.putBytes([ubyte(1), 0, 0, 0]); // warrior, no expansion requirements
    w.put!ubyte(0); // no optional account fields
    return w.release();
}

private ubyte[] features()
{
    ByteWriter w;
    // 26 flags (including kiosk and competitive), 11-bit alert length,
    // 5 flags, then byte alignment. The hidden realm alert is one NUL.
    w.putBytes([ubyte(0), 0, 0, 0, 0x08, 0]);
    w.put(0u); // store price polling interval
    w.put(0u); // kiosk session duration in minutes
    w.put(0L); // redeem balance
    w.put(1); // character limit
    w.pad(16); // copy regions, boosts, minimum expansion
    w.put!int(expansion);
    w.pad(32); // content set, disabled modes, rules, available modes and season
    w.put!short(50);
    w.put!short(0);
    w.put(10u); // lookup cache seconds
    w.pad(12); // events and queues
    w.put!ubyte(0);
    return w.release();
}

void initialize(ref Channel channel, string label = realmName)
{
    auto now = Clock.currTime.toUnixTime();
    channel.send(authResponse, success(now, label));
    // Three 7-bit lengths, then the three names.
    channel.send(timeZones, [ubyte(6), ubyte(12), ubyte(24)] ~ cast(const(ubyte)[])"UTCUTCUTC");
    channel.send(glueFeatures, features());
    channel.send(cacheVersion, nativeToLittleEndian(0u)[]);
    ByteWriter w;
    w.put(realmAddress);
    w.put(0u);
    channel.send(availableHotfixes, w.data);
    w.clear();
    w.put!ushort(0); // empty GUID for account-wide data
    w.put(now);
    w.pad(20 * 8);
    channel.send(accountDataTimes, w.data);
    ubyte[32] tutorials;
    channel.send(tutorialFlags, tutorials[]);
    channel.send(connectionStatus, [ubyte(0x40)]); // connected, notifications enabled
}
