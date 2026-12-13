module retail.protocol.auth;

import std.bitmanip : nativeToLittleEndian;
import std.exception : enforce;
import std.stdio : stderr;
import retail.bytes : ByteReader;
import retail.clientversion : realmAddress;
import retail.crypto.random : fillSecureRandom;
import retail.crypto.realm : Key, SessionKey, WorldKeys, verifyContinuation, confirmation, InvalidSessionProof;
import retail.net.socketio : readExact, sendAll;
import retail.auth.tickets : Tickets, InvalidJoinTicket;
import retail.protocol.framing;
import retail.world.session.opcodes;

struct Realm
{
    Tickets tickets;
    Key signingSeed;
    ubyte[16] localBuildKey;
    bool emptyRoster;
    bool trace;
}

private enum AuthFailure : uint { denied = 3, invalidTicket = 0x8000012E }

private void reject(ref Channel channel, AuthFailure reason)
{
    ubyte[5] body; // no success data or queue information
    body[0 .. 4] = nativeToLittleEndian(cast(uint)reason)[];
    channel.send(authResponse, body[]);
}

private ubyte[65] greet(ref Channel channel)
{
    sendAll(channel.peer, cast(const(ubyte)[]) serverHello);
    enforce(readExact(channel.peer, clientHello.length) == cast(const(ubyte)[]) clientHello,
            "wrong world greeting");
    ubyte[65] challenge;
    fillSecureRandom(challenge[0 .. 64]);
    challenge[64] = 1;
    channel.send(authChallenge, challenge[]);

    return challenge;
}

SessionKey handshake(ref Channel channel, ref Realm realm)
{
    auto challenge = greet(channel);
    auto msg = channel.receive();
    enforce(msg.opcode == authSession, "expected CMSG_AUTH_SESSION");
    auto r = ByteReader(msg.body);
    r.skip(8); // DOS response, unused on loopback
    const region = r.read!uint;
    const group = r.read!uint;
    const id = r.read!uint;
    enforce(region == (realmAddress >> 24) && group == ((realmAddress >> 16) & 255)
            && id == (realmAddress & 65535), "wrong realm");
    const client = r.readBytes(32);
    const proof = r.readBytes(24);
    enforce(r.read!ubyte == 0, "expected IPv4");
    auto size = r.read!uint;
    enforce(size == 32 && size == r.remaining, "invalid realm ticket length");
    if (realm.trace)
        stderr.writefln("World handshake SMSG_AUTH_CHALLENGE 0x%06X body=%s CMSG_AUTH_SESSION 0x%06X body=%s ticket=%s",
                        authChallenge, challenge.length, msg.opcode, msg.body.length, size);
    WorldKeys keys;
    try
    {
        keys = realm.tickets.redeem(r.readBytes(size), proof, realm.localBuildKey,
                                   client, challenge[32 .. 64]);
    }
    catch (InvalidJoinTicket e)
    {
        reject(channel, AuthFailure.invalidTicket);
        throw e;
    }
    catch (InvalidSessionProof e)
    {
        reject(channel, AuthFailure.denied);
        throw e;
    }

    if (realm.trace) stderr.writeln("Verified world session proof");
    negotiate(channel, realm, keys.packet);
    return keys.session;
}

void continueSession(ref Channel channel, ref Realm realm, const ref SessionKey session, ulong route)
{
    auto challenge = greet(channel);
    auto msg = channel.receive();
    enforce(msg.opcode == authContinued && msg.body.length == 80, "invalid instance request");
    auto r = ByteReader(msg.body);
    r.skip(8);
    auto client = r.readBytes(32);
    auto proof = r.readBytes(24);
    enforce(r.read!ulong == route && r.read!uint == realmAddress && r.read!uint == 0,
            "instance route mismatch");
    auto key = verifyContinuation(session, route, proof, client, challenge[32 .. 64]);
    if (realm.trace) stderr.writeln("Verified instance session proof");
    negotiate(channel, realm, key);
    if (realm.trace) stderr.writeln("Instance encryption acknowledged");
}

private void negotiate(ref Channel channel, ref Realm realm, const ref Key key)
{
    ubyte[69] request; // region group 0, signature, encryption enabled
    request[4 .. 68] = confirmation(key, realm.signingSeed)[];
    request[68] = 0x80;
    channel.send(enterEncryptedMode, request[]);
    if (realm.trace) stderr.writeln("Sent signed encryption request");
    auto ack = channel.receive();
    if (realm.trace && (ack.opcode != encryptedAck || ack.body.length != 0))
        stderr.writefln("Unexpected encryption reply opcode=0x%06X body=%s", ack.opcode, ack.body.length);
    enforce(ack.opcode == encryptedAck && ack.body.length == 0, "invalid encryption ack");
    if (realm.trace) stderr.writeln("Received encryption acknowledgment");
    channel.enable(key); // keep both sequence numbers at 2
}
