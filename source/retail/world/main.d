module retail.world.main;

import core.stdc.signal : signal, SIG_IGN;
import core.sys.posix.signal : SIGPIPE;
import std.conv : to;
import std.exception : enforce;
import std.path : buildPath;
import std.process : environment;
import std.socket;
import std.stdio;
import retail.auth.state : checkDirectory, material;
import retail.clientversion : build;
import retail.net.socketio : deadlines, listenLocal;
import retail.protocol.auth : handshake, Realm;
import retail.protocol.framing : Channel;
import retail.protocol.initial : initialize;
import retail.world.session.selection : selectCharacter;
import retail.world.session.instance : enterWorld;
import retail.database.account;
import retail.database.checkpoint;
import retail.database.world;
import retail.database.characters;
import retail.protocol.charscreen : Player;

private void announce(Socket listener, string label)
{
    writefln("%s %s listening on %s", build, label, listener.localAddress);
    stdout.flush();
}

private void serve(Socket listener, string directory, bool empty)
{
    auto settings = Settings.local();
    auto db = settings.open();
    scope(exit) if (db) db.close();
    auto content = loadCatalog(db);
    import retail.world.core.spawner : SpawnIndex;
    content.index = new SpawnIndex(content.placements, content.objects);
    content.trace = environment.get("RETAIL_TRACE") == "1";
    scope(exit) if (content.terrain) content.terrain.close();
    version (LocalTerrain)
    {
        import retail.world.core.stream : WorldMap, camp;
        auto root = environment.get("RETAIL_TERRAIN_ROOT");
        if (root.length)
        {
            auto terrain = new WorldMap(root,content.trace);
            content.terrain = terrain;
            stderr.writefln("Terrain map=0 tile=32,48 chunks=256 solids=%s groups=%s navmesh=ready",
                terrain.tiles[camp].solids.length, terrain.tiles[camp].groups.length);
        }
    }
    if (db) readAccount(db);
    Realm realm;
    realm.emptyRoster = empty;
    realm.trace = environment.get("RETAIL_TRACE") == "1";
    Socket issuer;
    if (directory.length)
    {
        checkDirectory(directory);
        realm.signingSeed = material!32(directory, "signing.seed");
        realm.localBuildKey = material!16(directory, "build.key");
        issuer = new Socket(AddressFamily.UNIX, SocketType.STREAM);
        issuer.bind(new UnixAddress(buildPath(directory, "join.sock")));
        issuer.listen(2);
    }
    scope(exit) if (issuer !is null) issuer.close();
    announce(listener, issuer is null ? "challenge only" : "local realm");
    auto ready = new SocketSet();
    while (true)
    {
        ready.reset();
        ready.add(listener);
        if (issuer !is null) ready.add(issuer);
        // D returns -1 when a runtime signal interrupts select. Rebuild the
        // sets and wait again. Actual socket errors throw SocketOSException.
        if (Socket.select(ready, null, null) < 0) continue;
        bool issuing = issuer !is null && ready.isSet(issuer);
        auto peer = (issuing ? issuer : listener).accept();
        scope(exit) peer.close();
        try
        {
            deadlines(peer);
            if (issuing)
            {
                realm.tickets.registerJoin(peer);
                continue;
            }
            Channel channel;
            channel.peer = peer;
            auto session = handshake(channel, realm);
            scope(exit) session[] = 0;
            // Character selection can be idle between client keepalives.
            import core.time : seconds;
            peer.setOption(SocketOptionLevel.SOCKET, SocketOption.RCVTIMEO, 90.seconds);
            auto account = readAccount(db);
            enforce(account.id == realm.tickets.accountId && account.game == realm.tickets.gameId,
                "Realm ticket owner changed");
            initialize(channel, account.realm);
            Player player;
            player.realmLabel = account.realm;
            auto roster = new Characters(db, account, realm.emptyRoster, content.supplies);
            if (selectCharacter(channel, roster, realm.trace, player))
            {
                if (content.terrain)
                {
                    import retail.world.core.terrain : groundPlayer;
                    groundPlayer(player, content.terrain);
                }
                auto saves = db ? new Checkpoints(settings, account.game, realm.trace) : null;
                scope(exit) if (saves) saves.finish();
                enterWorld(channel, realm, session, player, content, saves);
            }
        }
        catch (Exception e) { stderr.writeln(e.msg); }
    }
}

int main(string[] args)
{
    signal(SIGPIPE, SIG_IGN);
    try
    {
        enforce(args.length <= 4 && (args.length < 4 || args[3] == "--empty"),
                "usage: worldserver [port [private-directory [--empty]]]");
        auto port = args.length >= 2 ? args[1].to!ushort : cast(ushort)18085;
        auto listener = listenLocal(port);
        scope(exit) listener.close();
        version (Fixture)
        {
            import retail.world.session.fixture : runFixture;
            ubyte[32] key;
            enforce(stdin.rawRead(key[]).length == key.length, "fixture needs a fresh test key");
            announce(listener, "encrypted fixture");
            auto peer = listener.accept();
            scope(exit) peer.close();
            deadlines(peer);
            runFixture(peer, key);
        }
        else serve(listener, args.length > 2 ? args[2] : null, args.length == 4);
        return 0;
    }
    catch (Exception e) { stderr.writeln(e.msg); return 1; }
}
