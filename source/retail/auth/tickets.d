/// One pending join per sandbox account. A fresh join supersedes the last one.
module retail.auth.tickets;

import core.time : MonoTime, seconds;
import retail.crypto.random : secureRandom;
import retail.crypto.realm : Key, WorldKeys, Secrets, equalBytes, verifyProof;
import retail.net.socketio : readExact, sendAll;
import std.socket : Socket;

final class InvalidJoinTicket : Exception
{
    this() { super("invalid or expired ticket"); }
}

struct Tickets
{
    private Key pending;
    private Secrets secrets;
    private MonoTime expires;
    private bool issued;
    uint accountId, gameId;

    Key issue(const ref Secrets sharedKeys, MonoTime now = MonoTime.currTime)
    {
        pending = secureRandom!32;
        secrets = sharedKeys;
        expires = now + 30.seconds;
        issued = true;
        return pending;
    }

    /// The issuer uses a private Unix socket. TCP clients never reach this path.
    void registerJoin(Socket issuer)
    {
        import retail.bytes : ByteReader;
        auto owner = ByteReader(readExact(issuer, 8));
        auto account = owner.read!uint;
        auto game = owner.read!uint;
        Secrets sharedKeys = readExact(issuer, 64)[0 .. 64];
        accountId = account;
        gameId = game;
        auto ticket = issue(sharedKeys);
        sendAll(issuer, ticket[]);
    }

    private bool valid(scope const(ubyte)[] ticket, MonoTime now)
    {
        return issued && now < expires && equalBytes(ticket, pending[]);
    }

    WorldKeys redeem(scope const(ubyte)[] ticket, scope const(ubyte)[] proof,
               const ref ubyte[16] localBuildKey, scope const(ubyte)[] client, scope const(ubyte)[] server)
    {
        if (!valid(ticket, MonoTime.currTime)) throw new InvalidJoinTicket();
        auto key = verifyProof(proof, secrets, localBuildKey, client, server);
        issued = false;
        secrets[] = 0;
        pending[] = 0;
        return key;
    }
}

unittest
{
    auto now = MonoTime.currTime;
    Tickets tickets;
    Secrets keys;
    auto first = tickets.issue(keys, now);
    assert(tickets.valid(first[], now + 29.seconds));
    assert(!tickets.valid(first[], now + 30.seconds));
    auto second = tickets.issue(keys, now);
    assert(!tickets.valid(first[], now) && tickets.valid(second[], now));
}
