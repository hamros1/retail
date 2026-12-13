module retail.world.session.selection;

import std.bitmanip : nativeToLittleEndian;
import std.exception : enforce;
import std.stdio : stderr;
import retail.bytes : ByteReader, ByteWriter;
import std.datetime.systime : Clock;
import retail.protocol.charscreen : Player, roster, readLogin, readPlayerGuid, readGuid, writeGuid;
import retail.protocol.fields.v70961 : Customization;
import retail.database.characters : Characters;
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

bool loadingScreen(ref ByteReader r, const Player player, bool trace)
{
    auto map = r.read!int;
    auto showing = r.read!ubyte;
    enforce(r.empty && (map == player.map || map == -1), "invalid loading notification");
    if (trace) stderr.writefln("Loading screen %s map=%s", showing & 128 ? "shown" : "hidden", map);
    return map == player.map && !(showing & 128);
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
            channel.send(characterList, roster(empty ? null : [player]));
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
            if (address == realmAddress) writeRealmName(result, player.realmLabel);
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

private void create(ref Channel channel, ref ByteReader reader, Characters characters)
{
    auto flags = reader.read!ubyte;
    auto extra = reader.read!ubyte;
    auto race = reader.read!ubyte;
    auto classId = reader.read!ubyte;
    Player p;
    p.sex = reader.read!ubyte;
    auto count = reader.read!uint;
    auto season = reader.read!int;
    p.label = (cast(const(char)[])reader.readBytes(flags >> 2)).idup;
    uint result = 26;
    // A standard human warrior, no template, trial boost or seasonal rules.
    if (!(flags & 3) && !(extra & 0x40) && race == 1 && classId == 1 && p.sex <= 1 &&
        !season && count <= 250 && reader.remaining == count * 8)
    {
        Customization[] choices;
        bool[uint] used;
        foreach (i; 0 .. count)
        {
            auto choice = Customization(reader.read!uint, reader.read!uint);
            enforce(choice.optionID !in used, "Duplicate customization");
            used[choice.optionID] = true;
            choices ~= choice;
        }
        p.choices = choices.idup;
        result = characters.create(p);
    }
    ByteWriter response;
    response.put(result);
    if (result == 24) writeGuid(response, p);
    else response.pad(2);
    channel.send(createResult, response.data);
}

bool selectCharacter(ref Channel channel, Characters characters, bool trace, ref Player player)
{
    bool enumerated;
    Player[] players;
    while (true)
    {
        auto msg = channel.receive();
        if (trace) stderr.writefln("Authenticated world opcode %08X body=%s", msg.opcode, msg.body.length);
        auto reader = ByteReader(msg.body);
        switch (msg.opcode)
        {
            case enumCharacters:
                enforce(reader.empty, "unexpected roster payload");
                players = characters.list();
                channel.send(characterList, roster(players, characters.writable));
                ubyte[10] scenes;
                scenes[4] = 7;
                channel.send(accountCollection, scenes[]);
                enumerated = true;
                if (trace) stderr.writeln("Sent encrypted roster");
                break;
            case checkName:
                auto sequence = reader.read!uint;
                auto label = (cast(const(char)[])reader.readBytes(reader.read!ubyte >> 2)).idup;
                enforce(enumerated && reader.empty, "Invalid name check");
                ByteWriter result;
                result.put(sequence);
                result.put(characters.check(label));
                channel.send(checkNameResult, result.data);
                break;
            case createCharacter:
                enforce(enumerated, "Unexpected character creation");
                create(channel, reader, characters);
                break;
            case deleteCharacter:
                auto guid = readGuid(reader);
                enforce(enumerated && reader.empty, "Invalid deletion request");
                uint code = characters.retire(guid) ? 67 : 68;
                channel.send(deleteResult, nativeToLittleEndian(code)[]);
                break;
            case loading:
                enforce(enumerated && players.length, "character unavailable");
                loadingScreen(reader, player, trace);
                break;
            case playerLogin:
                enforce(enumerated && players.length, "character unavailable");
                auto copy = reader;
                auto selected = readGuid(copy);
                // Recheck ownership and deletion at selection, even with a stale roster.
                foreach (candidate; characters.list())
                {
                    if (candidate.id != selected.low) continue;
                    readLogin(reader, candidate);
                    player = candidate;
                    if (trace) stderr.writeln("Selected sandbox character");
                    return true;
                }
                throw new Exception("unknown player");
            case reorder:
                auto count = (reader.read!ubyte << 1) | (reader.read!ubyte >> 7);
                enforce(count <= players.length, "invalid character order");
                foreach (i; 0 .. count)
                {
                    auto id = readGuid(reader);
                    bool found;
                    foreach (ref p; players) if (p.id == id.low && p.guidHigh == id.high) found = true;
                    enforce(found, "unknown player");
                    reader.skip(1);
                }
                enforce(reader.empty, "trailing character order");
                break;
            default:
                if (!selectionRequest(channel, msg.opcode, reader, player, !players.length))
                    return false;
        }
    }
}
