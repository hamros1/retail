module retail.world.session.selection;

import std.bitmanip : nativeToLittleEndian;
import std.exception : enforce;
import std.stdio : stderr;
import retail.bytes : ByteReader, ByteWriter;
import std.datetime.systime : Clock;
import retail.protocol.charscreen : Player, roster, readLogin, readPlayerGuid;
import retail.protocol.framing : Channel;
import retail.clientversion : realmAddress;
import retail.protocol.initial : writeRealmName;
import retail.world.session.opcodes;

// The sandbox has no DB2 overrides. Report each requested record as unavailable.
private void replyToQueries(ref Channel channel, ref ByteReader r)
{
    auto table = r.read!uint;
    uint count = r.read!ubyte << 5;
    count |= r.read!ubyte >> 3;
    enforce(count <= 512 && r.remaining == count * 4, "invalid bulk query");
    auto now = cast(uint)Clock.currTime.toUnixTime();
    ByteWriter w;
    foreach (i; 0 .. count)
    {
        w.clear();
        w.put(table);
        w.put(r.read!uint);
        w.put(now);
        w.put!ubyte(3 << 5); // Invalid status, three bits then padding
        w.put(0u);
        channel.send(dbReply, w.data);
    }
}

void loadingScreen(ref ByteReader r, const Player player, bool trace)
{
    auto map = r.read!int;
    auto showing = r.read!ubyte;
    enforce(r.empty && (map == player.map || map == -1), "invalid loading notification");
    if (trace) stderr.writefln("Loading screen %s map=%s", showing & 128 ? "shown" : "hidden", map);
}

/// Shared by authenticated sessions and the isolated post-login test build.
bool selectionRequest(ref Channel channel, uint opcode, ref ByteReader r, const Player player, bool empty)
{
    switch (opcode)
    {
        case guildChallenge:
            enforce(r.empty, "unexpected guild query data");
            return true;
        case accountCharacters:
            enforce(r.remaining == 5, "invalid account character query");
            return true;
        case gameTimeLeft:
        case recruitInfo:
            enforce(r.remaining == 4, "invalid service parameter");
            return true;
        case engineSurvey:
            // Discard hardware telemetry without inspecting or storing it.
            return true;
        case warbandGroups:
            // Client-only character grouping is not persisted in the sandbox.
            return true;
        case reorder:
            // Nine bits of count. There is only one possible ordering.
            auto count = (r.read!ubyte << 1) | (r.read!ubyte >> 7);
            enforce(count <= (empty ? 0 : 1), "invalid character order");
            if (count)
            {
                readPlayerGuid(r, player);
                r.skip(1);
            }
            enforce(r.empty, "trailing character order");
            return true;
        case enumCharacters:
            enforce(r.empty, "unexpected roster payload");
            channel.send(characterList, roster(player, empty));
            // TrinityCore follows normal enumeration with the warband scene collection.
            ubyte[10] scenes;
            scenes[4] = 7; // WarbandScene, no unlocked entries
            channel.send(accountCollection, scenes[]);
            return true;
        case ping:
            auto serial = r.read!uint;
            r.skip(4);
            enforce(r.empty, "trailing ping data");
            channel.send(pong, nativeToLittleEndian(serial)[]);
            return true;
        case dbQuery:
            replyToQueries(channel, r);
            return true;
        case realmRpc:
        {
            // No external services. Correlate a local error to this call only.
            auto method = r.readBytes(20);
            auto size = r.read!uint;
            enforce(size == r.remaining, "invalid realm RPC size");
            ByteWriter result;
            result.put(0xBC7u); // ERROR_RPC_NOT_IMPLEMENTED
            result.putBytes(method);
            result.put(0u);
            channel.send(realmRpcResponse, result.data);
            return true;
        }
        case realmNameQuery:
        {
            auto address = r.read!uint;
            enforce(r.empty, "unexpected realm lookup payload");
            ByteWriter result;
            result.put(address);
            result.put!ubyte(address == realmAddress ? 0 : 1);
            if (address == realmAddress) writeRealmName(result);
            channel.send(realmNameResult, result.data);
            return true;
        }
        case timeQuery:
            enforce(r.empty, "unexpected clock request");
            channel.send(serverTime, nativeToLittleEndian(Clock.currTime.toUnixTime())[]);
            return true;
        case undeleteQuery:
            enforce(r.empty, "unexpected undelete query");
            channel.send(undeleteStatus, (ubyte[9]).init[]); // no cooldown
            return true;
        case contractQuery:
            enforce(r.empty, "unexpected contract query");
            channel.send(contractStatus, [ubyte(0)]); // no local contract prompt
            return true;
        case fetchBleepProxies:
            // No external proxy service in the sandbox.
            enforce(r.empty, "unexpected proxy request");
            return true;
        case catalogFetch:
        case purchaseUpdates:
        case productList:
        case purchaseList:
            enforce(r.empty, "unexpected store query payload");
            return true;
        case tokenQuery:
        case quickJoinAutoAccept:
            r.skip(1);
            enforce(r.empty, "invalid preference or token query");
            return true;
        case excludedChatSources:
            // No chat service on the selection screen.
            return true;
        case keepAlive:
            enforce(r.empty, "unexpected keepalive payload");
            return true;
        case logDisconnect:
            r.skip(4);
            enforce(r.empty, "trailing disconnect data");
            return false;
        default:
            throw new Exception("unsupported opcode");
    }
}

bool selectCharacter(ref Channel channel, bool empty, bool trace, const Player player)
{
    bool enumerated;
    while (true)
    {
        auto msg = channel.receive();
        if (trace) stderr.writefln("Authenticated world opcode %08X body=%s", msg.opcode, msg.body.length);
        auto reader = ByteReader(msg.body);
        if (msg.opcode == loading && enumerated && !empty)
        {
            loadingScreen(reader, player, trace);
            continue;
        }
        if (msg.opcode == playerLogin)
        {
            enforce(enumerated && !empty, "character unavailable");
            readLogin(reader, player);
            if (trace) stderr.writeln("Selected sandbox character");
            return true;
        }
        if (!selectionRequest(channel, msg.opcode, reader, player, empty))
            return false;
        if (msg.opcode == enumCharacters) enumerated = true;
        if (trace && msg.opcode == enumCharacters) stderr.writeln("Sent encrypted roster");
    }
}
