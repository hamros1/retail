/// One authenticated realm and its one-use loopback instance connection.
module retail.world.session.instance;

import core.time : seconds, MonoTime;
import std.bitmanip : littleEndianToNative, nativeToLittleEndian;
import std.datetime.systime : Clock;
import std.exception : enforce;
import std.math : isFinite;
import std.socket;
import std.stdio : stderr;
import retail.bytes : ByteReader, ByteWriter;
import retail.clientversion : expansion, realmAddress;
import retail.crypto.random : secureRandom;
import retail.crypto.realm : SessionKey;
import retail.net.socketio : deadlines, listenLocal;
import retail.protocol.auth : Realm, continueSession;
import retail.protocol.charscreen : Player, spawn, readPlayerGuid, writeGuid, warriorSpec;
import retail.protocol.self : initialFields, createSelf, updateSelf;
import retail.protocol.fields.v70961 : SelfFields;
import retail.protocol.framing : Channel;
import retail.world.session.opcodes;
import retail.world.session.selection : loadingScreen, selectionRequest;

private ubyte[] redirect(ulong route, ushort port)
{
    ByteWriter w;
    w.put(1u); // one endpoint
    w.put(17u); // first world attempt
    w.put!ubyte(1); // instance
    w.put(route);
    w.put(realmAddress);
    w.put(0u);
    w.putBytes([ubyte(1), 127, 0, 0, 1]); // IPv4
    w.put(port);
    w.putBytes([ubyte(0), 0, 0, 8, 0]); // lengths 0, 1 (empty C string), 0
    w.pad(8); // no proxy lifetime
    return w.release();
}

private ubyte[] featureStatus()
{
    ByteWriter w;
    w.put!ubyte(0);
    w.put(1u); // local realm
    w.put(1);
    w.pad(5 * 4); // no recruit program
    w.put(60u); // store poll interval
    w.put(0u);
    w.pad(22 * 4); // no quick join
    w.put!ubyte(128); // disable toasts
    w.pad(16); // balance and club timing
    w.pad(5); // no squelch, empty account and guild
    w.pad(6 * 4); // age restriction, content, modes, rules and season
    w.put!short(50); // max GUID lookups per request
    w.put!short(0);
    w.put(10u); // negative lookup cache
    w.put(0u); // PvP override
    foreach (value; [60, 10, 1, 1, 10, 1, 10]) w.put(value); // chat throttle budgets
    w.pad(12); // addon profiling thresholds
    w.pad(8); // 59 feature, optional field and length bits
    return w.release();
}

// This state belongs to one instance, never to the account or the next login.
private struct FieldSession
{
    SelfFields sent;
    private uint demoSteps;

    this(bool demo)
    {
        sent = initialFields();
        if (demo)
        {
            demoSteps = 2;
            sent.active.knownTitles.replace([2UL]);
            sent.active.dailyQuestsCompleted.replace([11525, 11523]);
        }
    }

    void publish(ref Channel world, const Player player, const ref SelfFields next, bool trace)
    {
        auto body = updateSelf(player, sent, next);
        if (!body.length) return;
        world.send(updateObject, body);
        sent = next;
        if (trace) stderr.writefln("Sent self VALUES body=%s health=%s xp=%s titleWords=%s dailyQuests=%s",
            body.length, sent.unit.health, sent.active.xp, sent.active.knownTitles.items.length,
            sent.active.dailyQuestsCompleted.items.length);
    }

    // Only the opt-in probe changes stats on movement. The client supplies
    // neither the values nor the collection contents.
    void onForward(ref Channel world, const Player player, bool trace)
    {
        if (!demoSteps) return;
        auto next = sent;
        if (demoSteps == 2)
        {
            next.unit.health = 60;
            next.active.xp = 100;
            next.active.knownTitles.replace([2UL, 1UL]);
            next.active.dailyQuestsCompleted.replace([11523]);
        }
        else
        {
            next = initialFields();
        }
        publish(world, player, next, trace);
        --demoSteps;
    }
}

private void sendInitial(ref Channel lobby, ref Channel world, const Player player, bool trace,
    const ref SelfFields fields)
{
    world.send(resumeComms, null);
    world.send(verifyWorld, spawn(player));
    auto now = Clock.currTime();
    ByteWriter w;
    writeGuid(w, player);
    w.put(now.toUnixTime());
    w.pad(20 * 8);
    lobby.send(accountDataTimes, w.data);
    lobby.send(worldFeatures, featureStatus());
    world.send(syncRequest, nativeToLittleEndian(1u)[]);
    w.clear();
    foreach (v; [player.x, player.y, player.z]) w.put(v);
    w.put(player.map);
    w.put(12);
    world.send(bindPoint, w.data);
    w.clear();
    w.put!ubyte(0);
    w.put(warriorSpec);
    w.put(1u);
    w.put(warriorSpec);
    w.pad(12); // empty talent, PvP talent and glyph lists
    world.send(talentData, w.data);
    ubyte[9] spells;
    spells[0] = 128; // initial login, no learned spells or favorites
    world.send(knownSpells, spells[]);
    world.send(unlearnSpells, (ubyte[4]).init[]);
    world.send(setupCurrency, (ubyte[4]).init[]);
    auto packed = cast(uint)(((now.year % 100) & 31) << 24 | (now.month - 1) << 20 |
        (now.day - 1) << 14 | now.dayOfWeek << 11 | now.hour << 6 | now.minute);
    w.clear();
    w.put(packed);
    w.put(packed);
    w.put(1.0f / 60);
    w.pad(8);
    world.send(clockSpeed, w.data);
    world.send(worldInfo, (ubyte[11]).init[]);
    world.send(initialSetup, [expansion, ubyte(0)]);
    w.clear();
    writeGuid(w, player);
    world.send(setMover, w.data);
    auto ticks = cast(uint)(MonoTime.currTime.ticks / (MonoTime.ticksPerSecond / 1000));
    auto update = createSelf(player, ticks, fields);
    world.send(updateObject, update);
    if (trace) stderr.writefln("Sent self create update body=%s", update.length);
    w.clear();
    w.put(player.map);
    w.put(12); // Elwynn Forest
    w.pad(8);
    world.send(initStates, w.data);
}

private bool dispatch(ref Channel connection, bool instance, const Player player, bool trace, ref FieldSession fields)
{
    auto msg = connection.receive();
    if (trace) stderr.writefln("%s opcode %08X body=%s", instance ? "Instance" : "Realm", msg.opcode, msg.body.length);
    auto r = ByteReader(msg.body);
    switch (msg.opcode)
    {
        case loading:
            loadingScreen(r, player, trace);
            return true;
        case syncResponse:
            enforce(r.read!uint == 1, "wrong clock sample");
            r.skip(4);
            enforce(r.empty, "trailing clock sample");
            if (trace) stderr.writeln("World clock acknowledged");
            return true;
        case requestPlayed:
            ubyte[9] result;
            result[8] = r.read!ubyte & 0x80;
            enforce(r.empty, "trailing played-time data");
            connection.send(playedTime, result[]);
            return true;
        case queueEnd:
        case moverReady:
            r.skip(4);
            enforce(r.empty, "trailing client ticks");
            if (trace && msg.opcode == moverReady) stderr.writeln("Active mover initialized");
            return true;
        case activeMover:
            readPlayerGuid(r, player);
            enforce(r.empty, "trailing mover data");
            if (trace) stderr.writeln("Client selected active mover");
            return true;
        case moveForward:
        case moveStop:
        case moveHeartbeat:
        case moveLand:
            // Observe the movement header only. Never commit client positions.
            enforce(instance, "movement on realm");
            readPlayerGuid(r, player);
            enforce(r.remaining >= 50, "truncated movement");
            r.skip(12); // movement flags and client tick
            foreach (i; 0 .. 4) enforce(isFinite(r.read!float), "invalid position");
            if (trace && msg.opcode == moveForward) stderr.writeln("Client started walking");
            if (msg.opcode == moveForward) fields.onForward(connection, player, trace);
            if (trace && msg.opcode == moveStop) stderr.writeln("Client stopped moving");
            return true;
        case ping:
        case keepAlive:
        case logDisconnect:
        case realmRpc:
        case realmNameQuery:
        case dbQuery:
        case timeQuery:
            return selectionRequest(connection, msg.opcode, r, player, false);
        case playerLogin:
        case enumCharacters:
        case authSession:
        case authContinued:
        case encryptedAck:
            throw new Exception("unexpected login request in world");
        default:
            // The authenticated client requests many optional game services.
            // Frames are bounded and authenticated. Discard unused bodies.
            return true;
    }
}

void enterWorld(ref Channel lobby, ref Realm realm, const ref SessionKey session, const Player player)
{
    auto ready = new SocketSet();
    Socket peer;
    ulong route;
    {
        auto listener = listenLocal(0);
        scope(exit) listener.close();
        auto port = (cast(InternetAddress)listener.localAddress).port;
        route = (cast(ulong)littleEndianToNative!uint(secureRandom!4) << 33) | (1UL << 32) | 1;
        lobby.send(connectTo, redirect(route, port));
        if (realm.trace) stderr.writeln("Sent instance endpoint");
        ready.add(listener);
        enforce(Socket.select(ready, null, null, 12.seconds) > 0, "instance connection timed out");
        peer = listener.accept();
    }
    scope(exit) peer.close();
    deadlines(peer);
    Channel world;
    world.peer = peer;
    continueSession(world, realm, session, route);
    peer.setOption(SocketOptionLevel.SOCKET, SocketOption.RCVTIMEO, 90.seconds);
    import std.process : environment;
    auto fields = FieldSession(environment.get("RETAIL_FIELD_DEMO") == "1");
    sendInitial(lobby, world, player, realm.trace, fields.sent);
    if (realm.trace) stderr.writeln("Sent map, clock and active player on instance");
    while (true)
    {
        ready.reset();
        ready.add(lobby.peer);
        ready.add(world.peer);
        enforce(Socket.select(ready, null, null, 90.seconds) > 0, "world session timed out");
        if (ready.isSet(lobby.peer) && !dispatch(lobby, false, player, realm.trace, fields)) return;
        if (ready.isSet(world.peer) && !dispatch(world, true, player, realm.trace, fields)) return;
    }
}
