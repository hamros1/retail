/// Bindless connection v1, authentication v2 and game utilities v2, over TLS.
module retail.auth.session;

import retail.database.account : Account, readAccount, recordLogin;
import retail.auth.account : accountService, accountResponse;
import retail.auth.protobuf : Fields, Proto;
import retail.auth.realms : Discovery, commandName;
import retail.clientversion;
import retail.crypto.random : secureRandom;
import retail.crypto.realm : Key, equalBytes;
import retail.net.tls : Stream;
import std.bitmanip : bigEndianToNative, nativeToBigEndian;
import std.digest.hmac : hmac;
import std.digest.sha : SHA256;
import std.digest : toHexString;
import std.datetime.systime : Clock;
import std.exception : enforce;
import std.stdio : stderr;
import std.format : format;

private enum connection = 0x65446991u, authentication = 0xC02F8216u,
             listener = 0x9DA8116Bu, utilities = 0x5DBB51C2u;

private void send(ref Stream stream, string ciid, uint token, Proto body, uint status = 0, uint notify = 0, uint event = 1)
{
    Proto header;
    header.number(1, notify ? 0 : 0xFE);
    if (notify)
    {
        header.number(2, event);
        header.fixed(11, notify);
    }
    header.number(3, token);
    header.number(5, body.data.length);
    if (status) header.number(6, status);
    header.text(13, ciid);
    auto prefix = nativeToBigEndian(cast(ushort)header.data.length);
    stream.send(prefix[] ~ header.data ~ body.data);
}

private Proto connectResponse(out string ciid)
{
    Proto response, server, client;
    auto now = Clock.currTime;
    auto label = secureRandom!4;
    auto id = bigEndianToNative!uint(label);
    auto epoch = cast(uint)now.toUnixTime;
    server.number(1, 1);
    server.number(2, epoch);
    client.number(1, id);
    client.number(2, epoch);
    ciid = format("%08X%08X-%08X%08X", 1, epoch, id, epoch);
    response.bytes(1, server.data);
    response.bytes(2, client.data);
    response.number(6, now.toUnixTime * 1000 + now.fracSecs.total!"msecs");
    response.number(7, 1);
    response.text(9, ciid);
    return response;
}

private Proto logonComplete(Account identity)
{
    Proto account, record, notification;
    account.number(1, identity.game);
    account.number(2, titleId);
    account.number(3, 1);
    record.number(1, identity.id);
    record.bytes(2, account.data);
    record.bytes(5, secureRandom!64[]);
    notification.number(1, 0);
    notification.bytes(2, record.data);
    return notification;
}

void login(ref Stream stream, const ref Key token, Discovery discovery, bool trace, ushort challengePort)
{
    enum Phase { connect, logon, verify, account }
    uint authService;
    string expected;
    Phase phase;
    string ciid;
    // A ten-minute realm picker polls utilities every few seconds. Keep the
    // short pre-login bound even when allowing a longer authenticated session.
    for (uint i = 0; i < (phase == Phase.account ? 256 : 64); ++i)
    {
        auto n = bigEndianToNative!ushort(stream.read(2)[0 .. 2]);
        enforce(n > 0 && n <= 1024, "invalid header size");
        auto header = Fields(stream.read(n));
        auto serial = header.number(3);
        auto size = header.number(5, false);
        enforce(size <= 16384, "RPC request too large");
        auto payload = stream.read(size);
        try
        {
            enforce(header.number(1) == 0, "expected bindless request");
            auto service = header.fixed(11);
            auto method = header.number(2) & 0x3FFFFFFF;
            if (trace) stderr.writefln("RPC %08X method %s during %s", service, method, phase);
            auto request = Fields(payload);
            if (phase == Phase.connect)
            {
                enforce((service == connection || service == 0x2782094B) && method == 1
                        && request.number(3) == 1, "expected connect");
                auto response = connectResponse(ciid);
                send(stream, ciid, serial, response);
                if (trace) stderr.writeln("Connect accepted");
                phase = Phase.logon;
            }
            else if ((service == connection || service == 0x2782094B) && method == 5)
                continue; // one-way keepalive
            else if ((service == connection || service == 0x2782094B) && method == 7)
                return; // RequestDisconnect is one-way
            else if (phase == Phase.logon || phase == Phase.verify)
            {
                if (phase == Phase.logon)
                {
                    enforce((service == authentication || service == 0x9750E1F1) && method == 1,
                            "expected logon");
                    enforce(request.number(1) == titleId && request.text(2) == "Wn64"
                            && request.number(4) == buildNumber, "invalid client");
                    if (trace) stderr.writeln("Logon matched target build and platform");
                    authService = service;
                    auto options = Fields(request.bytes(10, false));
                    auto cached = options.bytes(1, false);
                    if (cached.length == 0)
                    {
                        enforce(challengePort, "no local challenge service");
                        string nonce = secureRandom!16.toHexString.idup;
                        string url = format("https://realm.test:%s/local/%s", challengePort, nonce);
                        expected = hmac!SHA256(cast(const(ubyte)[])nonce, token[]).toHexString.idup;
                        Proto challenge;
                        challenge.text(2, "web_auth_url");
                        challenge.text(3, url);
                        send(stream, ciid, serial, Proto.init);
                        send(stream, ciid, 0, challenge, 0, service == authentication ? listener : 0xECB8B826u, 4);
                        if (trace) stderr.writeln("Local challenge sent");
                        phase = Phase.verify;
                        continue;
                    }
                    enforce(equalBytes(token[], cached), "invalid sandbox login");
                }
                else
                {
                    enforce(service == authService && method == 2, "expected VerifyAuthToken");
                    enforce(equalBytes(cast(const(ubyte)[])expected, request.bytes(1)), "invalid challenge proof");
                    expected = null;
                }
                discovery.identity = readAccount(discovery.db);
                recordLogin(discovery.db, discovery.identity);
                send(stream, ciid, serial, Proto.init);
                send(stream, ciid, 0, logonComplete(discovery.identity), 0, service == authentication ? listener : 0xECB8B826u);
                if (trace) stderr.writeln("Local account authenticated");
                phase = Phase.account;
            }
            else if (service == accountService)
                send(stream, ciid, serial, accountResponse(method, request, discovery.identity));
            else
            {
                enforce(service == utilities || service == 0x0FD547D8, "expected game utilities");
                if (method == 1)
                {
                    auto response = discovery.task(request);
                    send(stream, ciid, serial, response);
                    if (trace && discovery.event.length) stderr.writeln(discovery.event);
                }
                else
                {
                    enforce(method == 2 && commandName(request.text(1)) == "Command_RealmListRequest_v1",
                            "unknown game utility method");
                    Proto value, response;
                    value.text(4, subRegion);
                    response.bytes(1, value.data);
                    send(stream, ciid, serial, response);
                }
            }
        }
        catch (Exception)
        {
            if (trace) stderr.writeln("Rejected RPC during ", phase);
            // No echo of the payload, credentials, or parser diagnostics.
            send(stream, ciid, serial, Proto.init, 3);
            return;
        }
    }
}
