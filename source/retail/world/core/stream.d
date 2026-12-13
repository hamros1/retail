/// Stream installed map 0 geometry without running Recast on the world clock.
module retail.world.core.stream;

version (LocalTerrain):
import casc : Storage;
import core.thread : Thread;
import retail.world.core.navigation : Navigation;
import retail.world.core.terrain;
import retail.world.core.tile : Directory, readTile;
import std.exception : enforce;
import std.format : format;
import std.stdio : stderr;

enum camp = TileId(32,48);
private enum prefetch = 80;
private enum retain = 128;

private struct Result
{
    TileData tile;
    ubyte[] mesh;
}

final class WorldMap : Terrain
{
    private Storage storage;
    private Directory directory;
    private Navigation nav;
    private bool[TileId] pinned, failed;
    private bool logTiles;
    private TileId current = TileId(-1,-1);

    // One producer owns CASC until joined. It never mutates the live mesh,
    // map, or session. Only the world thread installs and removes tiles.
    private Thread worker;
    private TileId requested;
    private Result result;
    private Exception failure;

    this(string root, bool logTiles = false)
    {
        this.logTiles = logTiles;
        storage = new Storage(root);
        scope(failure) close();
        directory = Directory(storage.read(775971));
        enforce(directory.file(camp) == 778027 && directory.file(camp,true) == 778028,
            "Unexpected map 0 directory");
        nav = new Navigation;
        router = nav;
        require(camp,true);
    }

    override void close()
    {
        if (worker) worker.join();
        worker = null;
        if (nav) nav.close();
        if (storage) storage.close();
    }

    private bool available(TileId id) const
    {
        return directory.file(id) && directory.file(id,true);
    }

    private Result build(TileId id)
    {
        auto tile = readTile(storage,directory,id);
        TileData[] border;
        foreach (row; id.row-1 .. id.row+2)
            foreach (col; id.col-1 .. id.col+2)
            {
                auto other = TileId(col,row);
                if (other == id || !directory.file(other)) continue;
                // A partially installed neighbor must not disable this tile.
                try { border ~= readTile(storage,directory,other,true); }
                catch (Exception e)
                {
                    if (logTiles) stderr.writefln("Terrain missing border %s,%s %s",col,row,e.msg);
                }
            }
        return Result(tile,Navigation.build(tile,border));
    }

    private void install(Result ready)
    {
        const id = ready.tile.id;
        nav.add(ready.mesh);
        tiles[id] = ready.tile;
        ++revision;
        failed.remove(id);
        if (logTiles) stderr.writefln("Terrain ready tile=%s,%s solids=%s groups=%s resident=%s",
            id.col,id.row,ready.tile.solids.length,ready.tile.groups.length,tiles.length);
    }

    private void run()
    {
        try { result = build(requested); }
        catch (Exception e) { failure = e; }
    }

    private void complete()
    {
        worker.join();
        worker = null;
        scope(exit) { result = Result.init; failure = null; }
        try
        {
            if (failure) throw failure;
            install(result);
        }
        catch (Exception e)
        {
            failed[requested] = true;
            stderr.writefln("Terrain unavailable tile=%s,%s %s",requested.col,requested.row,e.msg);
        }
    }

    // Only startup and login may wait for a tile. A world movement packet
    // cannot perform I/O or publish an unvalidated location.
    private void require(TileId id, bool pin)
    {
        enforce(available(id),format("Missing terrain tile %s,%s",id.col,id.row));
        if (id !in tiles)
        {
            if (worker) complete();
            if (id !in tiles) install(build(id));
        }
        if (pin) pinned[id] = true;
    }

    override void prepare(float x, float y, bool pin)
    {
        require(tileAt(x,y),pin);
        // Prefetch starts with the instance clock, after the socket handoff.
    }

    override void update(float x, float y)
    {
        const center = tileAt(x,y);
        if (center !in tiles) return;
        if (current != center)
        {
            current = center;
            if (logTiles) stderr.writefln("Terrain observer tile=%s,%s x=%.3f y=%.3f",
                center.col,center.row,x,y);
        }
        if (worker && !worker.isRunning) complete();
        TileId[] cold;
        foreach (id, tile; tiles)
            if (id !in pinned && id.distance(x,y) > retain) cold ~= id;
        foreach (id; cold)
        {
            nav.remove(id);
            tiles.remove(id);
            ++revision;
            if (logTiles) stderr.writefln("Terrain evicted tile=%s,%s resident=%s",id.col,id.row,tiles.length);
        }
        if (worker) return;
        double best = prefetch;
        TileId next = TileId(-1,-1);
        foreach (row; center.row-1 .. center.row+2)
            foreach (col; center.col-1 .. center.col+2)
            {
                auto id = TileId(col,row);
                if (id in tiles || id in failed || !available(id)) continue;
                const d = id.distance(x,y);
                if (d >= best) continue;
                best = d;
                next = id;
            }
        if (!next.valid) return;
        requested = next;
        if (logTiles) stderr.writefln("Terrain prefetch tile=%s,%s distance=%.1f",next.col,next.row,best);
        worker = new Thread(&run);
        worker.start();
    }
}
