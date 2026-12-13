/// Recast tile builder and shared Detour query. ABI adapted from dmangos/navigation.d.
module retail.world.core.navigation;

version (LocalTerrain):
import retail.world.core.terrain;
import retail.world.core.registry : Position;
import std.exception : enforce;
import std.format : format;

private struct Config
{
    float cellSize = cast(float)(tileWidth/2000), slope = 50;
    int height = 7, climb = 2, radius = 2, piece = 200;
    float simplification = 0.8f;
    int minArea = 64, mergeArea = 256;
    float sample = 4, error = 0.3f;
    Vec lo, hi;
    int x, y;
}

private extern(C) nothrow @nogc
{
    int dmnav_build_tile(const(Config)* config, const(float)* verts, int nverts, const(int)* tris,
        const(ubyte)* areas, int ntris, ubyte** data, int* size);
    void dmnav_free(void* p);
    void* dmnav_mesh_create(const(float)* origin, float width, int tiles, int polys);
    void dmnav_mesh_free(void* mesh);
    int dmnav_mesh_add_tile(void* mesh, const(ubyte)* data, int size);
    void dmnav_mesh_remove_tile(void* mesh, int x, int y);
    void* dmnav_query_create(void* mesh, int maxNodes);
    void dmnav_query_free(void* query);
    int dmnav_find_path(void* query, const(float)* start, const(float)* end, const(float)* extents,
        ushort include, ushort exclude, float* points, int maxPoints, int* partial);
}

// World (x,y,z) becomes Recast (y,z,x), preserving triangle winding.
private struct Geometry
{
    Vec[] vertices;
    int[] indices;
    ubyte[] areas;

    void add(Vec a, Vec b, Vec c, bool ground)
    {
        foreach (p; [a,b,c])
        {
            indices ~= cast(int)vertices.length;
            Vec v = [p[1],p[2],p[0]];
            vertices ~= v;
        }
        areas ~= cast(ubyte)ground;
    }

    // Feed the adjacent terrain samples to Recast's padded raster. Without
    // this overlap erosion turns the edge of every tile into a cliff.
    void collect(TileData t, TileId target)
    {
        const dr = t.id.row-target.row, dc = t.id.col-target.col;
        foreach (i, ref chunk; t.chunks)
        {
            if ((dr && i/16 != (dr < 0 ? 15 : 0)) ||
                (dc && i%16 != (dc < 0 ? 15 : 0))) continue;
            const x = t.north - (i/16)*8*cell, y = t.west - (i%16)*8*cell;
            foreach (r; 0 .. 8) foreach (c; 0 .. 8)
            {
                if (chunk.holes & (1UL << (r*8+c))) continue;
                const j = r*17+c;
                const a = cast(float)(x-r*cell), b = cast(float)(y-c*cell);
                const d = cast(float)(x-(r+1)*cell), e = cast(float)(y-(c+1)*cell);
                Vec center = [(a+d)*0.5f,(b+e)*0.5f,chunk.z[j+9]];
                Vec[4] corners = [[a,b,chunk.z[j]],[d,b,chunk.z[j+17]],
                    [d,e,chunk.z[j+18]],[a,e,chunk.z[j+1]]];
                foreach (k; 0 .. 4) add(corners[k],corners[(k+1)%4],center,true);
            }
        }
        if (t.id != target) return;
        foreach (ref s; t.solids)
            foreach (ref f; s.faces) add(f.a,f.b,f.c,false);
        foreach (ref s; t.groups)
            foreach (ref f; s.faces) add(f.a,f.b,f.c,f.walkable);
    }
}

final class Navigation : Router
{
    private void* mesh, query;

    static ubyte[] build(TileData t, TileData[] border)
    {
        Geometry g;
        g.collect(t,t.id);
        foreach (other; border) g.collect(other,t.id);
        Config cfg;
        cfg.lo = [cast(float)(t.west-tileWidth),0,cast(float)(t.north-tileWidth)];
        cfg.hi = [cast(float)t.west,0,cast(float)t.north];
        cfg.x = 63-t.id.col;
        cfg.y = 63-t.id.row;
        ubyte* data;
        int length;
        const status = dmnav_build_tile(&cfg, g.vertices[0].ptr, cast(int)g.vertices.length,
            g.indices.ptr,g.areas.ptr,cast(int)g.areas.length,&data,&length);
        enforce(status == 0,format("Recast failed building terrain tile (%s)",status));
        scope(exit) dmnav_free(data);
        return data[0..length].dup;
    }

    void add(const(ubyte)[] data)
    {
        enforce(dmnav_mesh_add_tile(mesh,data.ptr,cast(int)data.length) == 0,
            "Detour rejected terrain tile");
    }

    void remove(TileId id)
    {
        dmnav_mesh_remove_tile(mesh,63-id.col,63-id.row);
    }

    this()
    {
        scope(failure) close();
        Vec origin = [cast(float)(-32*tileWidth), 0, cast(float)(-32*tileWidth)];
        mesh = dmnav_mesh_create(origin.ptr,cast(float)tileWidth,64*64,1<<20);
        enforce(mesh !is null, "Cannot create navigation mesh");
        query = dmnav_query_create(mesh,4096);
        enforce(query !is null,"Cannot allocate Detour query");
    }

    void close() nothrow @nogc
    {
        if (query) dmnav_query_free(query);
        if (mesh) dmnav_mesh_free(mesh);
        query = mesh = null;
    }

    ~this() { close(); }

    Position[] corners(Position from, Position to)
    {
        Vec a = [from[1],from[2],from[0]], b = [to[1],to[2],to[0]], extent = [1.5f,1.5f,1.5f];
        Vec[64] path;
        int partial;
        const count = dmnav_find_path(query,a.ptr,b.ptr,extent.ptr,1,0,path[0].ptr,path.length,&partial);
        if (partial || count < 2 || count >= path.length) return null;
        Position[] result;
        foreach (ref v; path[0..count])
        {
            Position p = [v[2],v[0],v[1],0];
            result ~= p;
        }
        return result;
    }
}
