/// GameUtilities v2 for one local account and one realm.
module retail.auth.realms;

import retail.database.account : Account;
import retail.mysql : MySqlConnection;
import retail.auth.protobuf : Fields, Proto;
import retail.clientversion;
import retail.crypto.random : secureRandom;
import retail.crypto.realm : Key, equalBytes;
import retail.net.socketio : deadlines, readExact, sendAll;
import std.base64 : Base64;
import std.exception : enforce;
import std.format : format;
import std.json : JSONValue, JSONType, parseJSON;
import std.path : buildPath;
import std.socket : Socket, AddressFamily, SocketType, UnixAddress;
import std.string : indexOf, startsWith;
import std.zlib : compress;
import std.bitmanip : nativeToLittleEndian;

private ubyte[] compressed(string json)
{
    auto plain = cast(const(ubyte)[])(json ~ '\0');
    return nativeToLittleEndian(cast(uint)plain.length)[] ~ cast(ubyte[])compress(plain);
}

private void result(ref Proto response, string name, scope const(ubyte)[] payload)
{
    Proto variant, attribute;
    variant.bytes(5, payload);
    attribute.text(1, name);
    attribute.bytes(2, variant.data);
    response.bytes(1, attribute.data);
}

private JSONValue info(const(ubyte)[] blob)
{
    auto str = cast(const(char)[])blob;
    auto colon = str.indexOf(':');
    enforce(colon >= 0 && str.length <= 4096, "invalid client information");
    if (str.length && str[$-1] == 0) str = str[0 .. $-1];
    return parseJSON(str[colon+1 .. $].idup, 8);
}

private Key parseSecret(const(ubyte)[] blob)
{
    auto data = info(blob)["info"];
    enforce(data["version"]["versionBuild"].integer == buildNumber, "wrong realm build");
    // The Wn64 logon alone does not identify the realm build variant.
    enforce(data["platformType"].integer == 0x57696E &&  // Win
            data["clientArch"].integer == 0x783634 &&    // x64
            data["type"].integer == titleId, "wrong realm build variant");
    auto secret = data["secret"];
    Key key;
    if (secret.type == JSONType.array)
    {
        enforce(secret.array.length == 32, "invalid client secret");
        foreach (i, ref part; secret.array)
        {
            enforce(part.integer >= 0 && part.integer < 256, "invalid client secret");
            key[i] = cast(ubyte)part.integer;
        }
    }
    else
    {
        auto bytes = Base64.decode(secret.str);
        enforce(bytes.length == 32, "invalid client secret");
        key[] = bytes[];
    }
    return key;
}

/// Retail appends a build- or routing-specific suffix to versioned command names.
string commandName(string raw)
{
    auto pos = raw.indexOf("_v1_");
    return pos < 0 ? raw : raw[0 .. pos+3];
}

struct Discovery
{
    Account identity;
    MySqlConnection db;
    string directory;
    ushort worldPort;
    bool emptyRoster;
    string event;
    private Key clientSecret, listTicket;
    private enum Phase { login, ticket, listed, joined }
    private Phase phase;

    Proto task(Fields request)
    {
        Fields[string] params;
        string command;
        foreach (ref f; request.all)
        {
            if (f.id != 1) continue;
            enforce(f.kind == 2, "invalid attribute");
            auto attr = Fields(f.data);
            string name = attr.text(1);
            if (name.startsWith("Command_"))
            {
                enforce(!command.length, "multiple commands");
                name = commandName(name);
                command = name;
            }
            enforce(name !in params, "duplicate attribute");
            params[name] = Fields(attr.bytes(2));
        }
        event = null;
        // Discovery is scoped to the logged-in TLS stream. Check the ticket if echoed.
        if (auto supplied = "Param_RealmListTicket" in params)
            enforce((phase == Phase.ticket || phase == Phase.listed)
                    && equalBytes(supplied.bytes(5), listTicket[]), "invalid realm list ticket");
        Proto response;
        switch (command)
        {
            case "Command_RealmListTicketRequest_v1":
                enforce("Param_Identity" in params && "Param_ClientInfo" in params, "missing account");
                auto requested = info(params["Param_Identity"].bytes(5));
                enforce(requested["gameAccountID"].integer == identity.game && requested["gameAccountRegion"].integer == 1,
                        "unknown game account");
                clientSecret = parseSecret(params["Param_ClientInfo"].bytes(5));
                event = "Issued local realm list ticket for " ~ build ~ " Win/x64/WoW";
                phase = Phase.ticket;
                listTicket = secureRandom!32;
                result(response, "Param_RealmListTicket", listTicket[]);
                break;
            case "Command_FetchBleepProxiesRequest_v1":
                enforce(phase == Phase.ticket || phase == Phase.listed);
                result(response, "Param_BleepProxyList", compressed(`JSONBleepProxyList:{"proxies":[]}`));
                break;
            case "Command_SuperDistrictListRequest_v1":
                enforce(phase == Phase.ticket || phase == Phase.listed);
                result(response, "Param_SuperDistrictList", compressed(`JSONSuperDistrictList:{"superDistricts":[]}`));
                break;
            case "Command_LastCharPlayedRequest_v1":
                enforce(phase == Phase.ticket || phase == Phase.listed);
                break; // fresh account
            case "Command_RealmListRequest_v1":
                enforce((phase == Phase.ticket || phase == Phase.listed)
                        && params[command].text(4) == subRegion, "invalid realm list request");
                auto realms = format(`JSONRealmListUpdates:{"updates":[{"wowRealmAddress":%s,"deleting":false,` ~
                    `"update":{"wowRealmAddress":%s,"cfgTimezonesID":1,"populationState":1,"cfgCategoriesID":1,` ~
                    `"version":{"versionMajor":12,"versionMinor":1,"versionRevision":%s,"versionBuild":%s},` ~
                    `"cfgRealmsID":1,"flags":0,"name":%s,"cfgConfigsID":1,"cfgLanguagesID":1,` ~
                    `"cfgContentSetID":0,"useBleepChance":0}}]}`, realmAddress, realmAddress, revisionNumber, buildNumber, JSONValue(identity.realm).toString());
                result(response, "Param_RealmList", compressed(realms));
                result(response, "Param_CharacterCountList", compressed(format(
                    `JSONRealmCharacterCountList:{"counts":[{"wowRealmAddress":%s,"count":%s}]}`,
                    realmAddress, emptyRoster ? 0 : identity.count)));
                event = "Sent Sandbox realm list";
                phase = Phase.listed;
                break;
            case "Command_RealmJoinRequest_v1":
                enforce(phase == Phase.listed && "Param_RealmAddress" in params
                        && params["Param_RealmAddress"].number(6) == realmAddress, "unknown realm");
                auto broker = new Socket(AddressFamily.UNIX, SocketType.STREAM);
                scope(exit) broker.close();
                deadlines(broker);
                broker.connect(new UnixAddress(buildPath(directory, "join.sock")));
                auto serverSecret = secureRandom!32;
                // Include the authenticated owner on the private handoff only.
                sendAll(broker, nativeToLittleEndian(identity.id)[] ~ nativeToLittleEndian(identity.game)[] ~
                    clientSecret[] ~ serverSecret[]);
                result(response, "Param_RealmJoinTicket", readExact(broker, 32));
                result(response, "Param_ServerAddresses", compressed(format(
                    `JSONRealmListServerIPAddresses:{"families":[{"family":1,"addresses":[{"ip":"127.0.0.1","port":%s}]}]}`,
                    worldPort)));
                result(response, "Param_JoinSecret", serverSecret[]);
                clientSecret[] = 0;
                event = "Issued local realm join ticket";
                phase = Phase.joined;
                break;
            default:
                throw new Exception("unknown game utility");
        }
        return response;
    }
}
