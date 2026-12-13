module retail.auth.main;

import core.stdc.signal : signal, SIG_IGN;
import core.sys.posix.signal : SIGPIPE;
import std.process : environment;
import std.conv : to;
import std.exception : enforce;
import std.stdio;
import retail.database.account;
import retail.auth.realms : Discovery;
import retail.auth.session : login;
import retail.auth.state : checkDirectory, material;
import retail.clientversion : build;
import retail.net.socketio : deadlines, listenLocal;
import retail.net.tls : Context, Stream;

int main(string[] args)
{
    signal(SIGPIPE, SIG_IGN);
    try
    {
        const trace = environment.get("RETAIL_TRACE") == "1";
        if (args.length == 3 && args[1] == "--https")
        {
            import retail.auth.https : serveHTTPS;
            serveHTTPS(args[2], trace);
            return 0;
        }
        enforce(args.length == 4 || (args.length == 5 && args[4] == "--empty"),
                "usage: bnetserver port private-directory world-port [--empty]");
        string directory = args[2];
        checkDirectory(directory);
        const challengePort = environment.get("RETAIL_CHALLENGE_PORT", "0").to!ushort;
        auto token = material!32(directory, "login.token");
        auto tls = Context(directory);
        auto db = Settings.local().open();
        scope(exit) if (db) db.close();
        Discovery discovery;
        discovery.db = db;
        discovery.identity = readAccount(db);
        discovery.directory = directory;
        discovery.worldPort = args[3].to!ushort;
        discovery.emptyRoster = args.length == 5;
        auto listener = listenLocal(args[1].to!ushort);
        scope(exit) listener.close();
        writefln("%s local account service listening on %s", build, listener.localAddress);
        stdout.flush();
        while (true)
        {
            auto peer = listener.accept();
            scope(exit) peer.close();
            try
            {
                deadlines(peer);
                auto stream = Stream(tls, peer);
                if (trace) stderr.writeln("Account connection established over ", stream.protocol());
                login(stream, token, discovery, trace, challengePort);
                stream.finish();
            }
            catch (Exception)
            {
                if (trace) stderr.writeln("Account connection ended");
            }
        }
    }
    catch (Exception e) { stderr.writeln(e.msg); return 1; }
}
