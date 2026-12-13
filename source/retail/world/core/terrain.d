/// Map coordinates, per-tile geometry and continuous queries over resident tiles.
module retail.world.core.terrain;

import retail.world.core.registry : Position, distanceSquared;
import std.algorithm : min, max;
import std.math : abs, ceil, floor, isFinite, sqrt;

enum cell = 100.0 / 24;
enum tileWidth = 128 * cell;

struct Chunk
{
    // Alternating rows of 9 corner heights and 8 center heights.
    float[145] z;
    ulong holes;

    float height(double row, double col) const
    {
        const r = cast(uint)row, c = cast(uint)col;
        if (holes & (1UL << (r * 8 + c))) return float.nan;
        const i = r * 17 + c;
        const x = col - c, y = row - r;
        // The center vertex splits a square into four planes. Barycentric
        // weights for the edge and the center sum to one on each plane.
        const center = 2 * z[i + 9];
        if (y <= x && y <= 1-x)
            return cast(float)((1-x-y)*z[i] + (x-y)*z[i+1] + y*center);
        if (y >= x && y >= 1-x)
            return cast(float)((y-x)*z[i+17] + (x+y-1)*z[i+18] + (1-y)*center);
        if (x < 0.5)
            return cast(float)((1-x-y)*z[i] + (y-x)*z[i+17] + x*center);
        return cast(float)((x-y)*z[i+1] + (x+y-1)*z[i+18] + (1-x)*center);
    }
}

alias Vec = float[3];
private Vec sub(Vec a, Vec b) { a[] -= b[]; return a; }
private float dot(Vec a, Vec b) { return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]; }
private Vec cross(Vec a, Vec b)
{
    return [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]];
}

struct Triangle
{
    Vec a, b, c;

    bool walkable() const
    {
        const n = cross(sub(b,a),sub(c,a));
        return n[2] > 0 && n[2]*n[2] >= 0.41f*dot(n,n);
    }

    float surface(float x, float y) const
    {
        const u = sub(b,a), v = sub(c,a);
        const area = u[0]*v[1] - u[1]*v[0];
        if (area <= 0.000001f || !walkable()) return float.nan;
        const dx = x-a[0], dy = y-a[1];
        const s = (dx*v[1]-dy*v[0])/area, t = (dy*u[0]-dx*u[1])/area;
        if (s < -0.00001f || t < -0.00001f || s+t > 1.00001f) return float.nan;
        return a[2] + s*u[2] + t*v[2];
    }

    // Continuous separating-axis test. Clip the interval of possible contact
    // times against the triangle normal, box axes and nine edge cross products.
    bool hits(Vec start, Vec end, Vec half) const
    {
        const velocity = sub(end, start);
        const p = sub(a,start), q = sub(b,start), r = sub(c,start);
        float enter = 0, leave = 1;
        bool overlap(Vec axis)
        {
            const extent = abs(axis[0])*half[0]+abs(axis[1])*half[1]+abs(axis[2])*half[2];
            const x = dot(axis,p), y = dot(axis,q), z = dot(axis,r);
            const lo = min(x,y,z) - extent, hi = max(x,y,z) + extent;
            const speed = dot(axis,velocity);
            if (abs(speed) < 1e-8) return lo <= 0 && hi >= 0;
            enter = max(enter, (speed > 0 ? lo : hi) / speed);
            leave = min(leave, (speed > 0 ? hi : lo) / speed);
            // A point ray can enter and leave at exactly the same instant.
            // Allow one float rounding step when projections use different axes.
            return enter <= leave + float.epsilon;
        }
        const ab = sub(b,a), ac = sub(c,a);
        if (!overlap(cross(ab, ac))) return false;
        foreach (axis; 0 .. 3)
        {
            Vec unit = 0;
            unit[axis] = 1;
            if (!overlap(unit) || !overlap(cross(unit,ab)) ||
                !overlap(cross(unit,ac)) || !overlap(cross(unit,sub(c,b)))) return false;
        }
        return true;
    }
}

struct Solid
{
    uint id;
    Triangle[] faces;
    Vec lo = float.max, hi = -float.max;

    void add(Triangle face)
    {
        foreach (i; 0 .. 3)
        {
            lo[i] = min(lo[i],face.a[i],face.b[i],face.c[i]);
            hi[i] = max(hi[i],face.a[i],face.b[i],face.c[i]);
        }
        faces ~= face;
    }

    bool hits(Vec a, Vec b, Vec half) const
    {
        foreach (i; 0 .. 3)
            if (max(a[i],b[i])+half[i] < lo[i] || min(a[i],b[i])-half[i] > hi[i]) return false;
        foreach (ref face; faces) if (face.hits(a,b,half)) return true;
        return false;
    }
}

enum Block { none, ground, slope, object }

interface Router
{
    Position[] corners(Position from, Position to);
}

// ADT filenames use column first. Increasing world X and Y decrease
// row and column respectively. Each tile owns its north and west edges.
struct TileId
{
    int col, row;
    bool valid() const { return col >= 0 && col < 64 && row >= 0 && row < 64; }
    double north() const { return (32-row)*tileWidth; }
    double west() const { return (32-col)*tileWidth; }
    double distance(float x, float y) const
    {
        return max(0.0, x-north, north-tileWidth-x, y-west, west-tileWidth-y);
    }
}

TileId tileAt(float x, float y)
{
    if (!isFinite(x) || !isFinite(y) || abs(x) > 17100 || abs(y) > 17100)
        return TileId(-1,-1);
    return TileId(32+cast(int)floor(-double(y)/tileWidth),
                  32+cast(int)floor(-double(x)/tileWidth));
}

final class TileData
{
    TileId id;
    this(TileId id) { this.id = id; }
    double north() const { return id.north; }
    double west() const { return id.west; }
    Chunk[256] chunks;
    Solid[] solids, groups;

    // WMO groups can span an entire building. Index only nearby triangles.
    private struct Face { uint id; Triangle triangle; }
    private Face[][ulong] bins;
    private static int bin(float v) { return cast(int)floor(v/8); }
    private static ulong key(int x,int y) { return (ulong(cast(uint)x)<<32) | cast(uint)y; }

    void addGroup(Solid group)
    {
        foreach (ref f; group.faces)
        {
            const x0 = bin(min(f.a[0],f.b[0],f.c[0])), x1 = bin(max(f.a[0],f.b[0],f.c[0]));
            const y0 = bin(min(f.a[1],f.b[1],f.c[1])), y1 = bin(max(f.a[1],f.b[1],f.c[1]));
            enforce(x1-x0 <= 128 && y1-y0 <= 128, "Oversized WMO triangle");
            foreach (x; x0 .. x1+1)
                foreach (y; y0 .. y1+1) bins[key(x,y)] ~= Face(group.id,f);
        }
        groups ~= group;
    }

    float floorAt(float x, float y, float reference) const
    {
        float z = height(x,y);
        if (!isFinite(reference) || !(x <= north && y <= west &&
            x > north-tileWidth && y > west-tileWidth)) return z;
        if (auto faces = key(bin(x),bin(y)) in bins)
            foreach (ref f; *faces)
            {
                auto h = f.triangle.surface(x,y);
                if (h <= reference+0.5f && (!isFinite(z) || h > z)) z = h;
            }
        return z;
    }

    float height(float x, float y) const
    {
        const row = (north - x) / cell, col = (west - y) / cell;
        if (!(row >= 0 && col >= 0 && row < 128 && col < 128)) return float.nan;
        const r = cast(uint)row / 8, c = cast(uint)col / 8;
        return chunks[r * 16 + c].height(row - r*8, col - c*8);
    }

    // Ignore ankle-height clutter and leave space above the head. For a
    // sight ray, sweep a point at chest height instead of the walking box.
    uint obstacle(Position from, Position to, bool sight = false) const
    {
        Vec half = sight ? [0f,0f,0f] : [0.18f,0.18f,0.68f];
        Vec a = [from[0],from[1],from[2]+1.1f], b = [to[0],to[1],to[2]+1.1f];
        foreach (ref obj; solids) if (obj.hits(a,b,half)) return obj.id;
        foreach (x; bin(min(a[0],b[0])-half[0]) .. bin(max(a[0],b[0])+half[0])+1)
            foreach (y; bin(min(a[1],b[1])-half[1]) .. bin(max(a[1],b[1])+half[1])+1)
                if (auto faces = key(x,y) in bins)
                    foreach (ref f; *faces)
                        if (f.triangle.hits(a,b,half)) return f.id;
        return 0;
    }

}

class Terrain
{
    TileData[TileId] tiles;
    Router router;
    ulong revision;

    // Fixed geometry fixtures need no streaming. The installed map prepares
    // the login position and follows the last accepted player.
    void prepare(float x, float y, bool pin) {}
    void update(float x, float y) {}
    void close() {}

    float height(float x, float y) const
    {
        auto tile = tileAt(x,y) in tiles;
        return tile ? (*tile).height(x,y) : float.nan;
    }

    float floorAt(float x, float y, float reference) const
    {
        auto tile = tileAt(x,y) in tiles;
        return tile ? (*tile).floorAt(x,y,reference) : float.nan;
    }

    // Detour may snap the ends onto nearby polygons. Check the connections
    // to the exact world points as well as every intermediate leg.
    Position[] route(Position from, Position to)
    {
        to[2] = floorAt(to[0],to[1],to[2]);
        if (!isFinite(to[2])) return null;
        if (trace(from,to) == Block.none) return [to];
        if (!router) return null;
        auto points = router.corners(from,to);
        if (!points.length) return null;
        Position[] legs;
        foreach (p; points)
        {
            p[2] = floorAt(p[0],p[1],p[2]);
            if (!isFinite(p[2])) return null;
            if (distanceSquared(from,p) < 0.0001f) continue;
            if (trace(from,p) != Block.none) return null;
            legs ~= p;
            from = p;
        }
        if (trace(from,to) != Block.none) return null;
        if (!legs.length || distanceSquared(from,to) >= 0.0001f) legs ~= to;
        else legs[$-1] = to;
        return legs;
    }

    uint obstacle(Position from, Position to, bool sight = false) const
    {
        // Test both sides even before the body's center crosses a seam.
        foreach (id, tile; tiles)
        {
            if (max(from[0],to[0])+0.18 < id.north-tileWidth ||
                min(from[0],to[0])-0.18 > id.north ||
                max(from[1],to[1])+0.18 < id.west-tileWidth ||
                min(from[1],to[1])-0.18 > id.west) continue;
            const hit = tile.obstacle(from,to,sight);
            if (hit) return hit;
        }
        return 0;
    }

    bool visible(Position from, Position to) const
    {
        if (tileAt(from[0],from[1]) !in tiles || tileAt(to[0],to[1]) !in tiles) return false;
        if (obstacle(from,to,true)) return false;
        const steps = samples(from,to);
        foreach (i; 1 .. steps)
        {
            const p = along(from,to,i,steps);
            if (tileAt(p[0],p[1]) !in tiles || height(p[0],p[1]) > p[2]+1.1f) return false;
        }
        return true;
    }

    private static uint samples(Position a, Position b)
    {
        const length = max(abs(a[0]-b[0]), abs(a[1]-b[1]));
        return max(1u,cast(uint)ceil(length*4));
    }

    private static Position along(Position a, Position b, uint i, uint n)
    {
        foreach (j; 0 .. 3) a[j] += (b[j]-a[j])*i/n;
        return a;
    }

    // Follow terrain while walking. A jump uses the reported vertical chord
    // until landing. Every ground report is compared with the same surface.
    Block trace(Position from, Position to, bool airborne = false) const
    {
        if (tileAt(from[0],from[1]) !in tiles) return Block.ground;
        const steps = samples(from,to);
        const stride = sqrt((to[0]-from[0])^^2 + (to[1]-from[1])^^2) / steps;
        Position prev = from;
        foreach (i; 1 .. steps+1)
        {
            auto p = i == steps ? to : along(from,to,i,steps);
            const z = floorAt(p[0],p[1],airborne ? p[2] : prev[2]);
            if (!isFinite(z) || (airborne && p[2] < z-0.18f)) return Block.ground;
            if (!airborne)
            {
                const grade = stride*1.25f + 0.01f;
                if (abs(z-prev[2]) > grade &&
                    (abs(z-prev[2]) > 0.45f || (z == height(p[0],p[1]) &&
                     prev[2] == height(prev[0],prev[1])))) return Block.slope;
                if (i == steps && abs(z-to[2]) > 0.35f) return Block.ground;
                p[2] = z;
            }
            if (obstacle(prev,p)) return Block.object;
            prev = p;
        }
        return Block.none;
    }
}

import retail.protocol.charscreen : Player;
import std.exception : enforce;

/// Spawn activation never performs disk I/O. Missing floors are retried
/// after the next tile arrival or observer movement.
bool projectSpawn(ref Position p, Terrain terrain)
{
    if (!terrain) return true;
    p[2] = terrain.floorAt(p[0],p[1],p[2]);
    return isFinite(p[2]) && !terrain.obstacle(p,p);
}

void groundPlayer(ref Player p, Terrain terrain)
{
    if (p.map != 0) throw new Exception("No terrain for character map");
    terrain.prepare(p.x,p.y,false);
    const floor = terrain.floorAt(p.x,p.y,p.z);
    Position pos = [p.x,p.y,floor,p.facing];
    enforce(isFinite(floor) && !terrain.obstacle(pos,pos), "Invalid saved ground position");
    p.z = floor;
}

unittest
{
    import std.math : isNaN;
    import retail.world.core.terrain : TileData, TileId;
    auto t = new Terrain;
    auto tile = new TileData(TileId(32,32));
    t.tiles[tile.id] = tile;
    tile.chunks[0].z[] = 0;
    tile.chunks[0].z[9] = 8;
    auto z = (double r, double c) => t.height(cast(float)(-r*cell), cast(float)(-c*cell));
    assert(abs(z(0.5,0.5)-8) < 0.0001);
    assert(abs(z(0.25,0.5)-4) < 0.0001 && abs(z(0.75,0.5)-4) < 0.0001);
    assert(abs(z(0.5,0.25)-4) < 0.0001 && abs(z(0.5,0.75)-4) < 0.0001);
    assert(t.trace([0,0,0,0],[-4,-4,0,0]) == Block.slope);
    tile.chunks[0].holes = 2;
    assert(isNaN(z(0,1.25)) && isNaN(z(-1,0)) && isNaN(z(1,129)));
    assert(t.trace([0,-4,0,0],[0,-9,0,0]) == Block.ground);
}

unittest
{
    import retail.world.core.terrain : TileData, TileId;
    auto t = new Terrain;
    auto tile = new TileData(TileId(32,32));
    t.tiles[tile.id] = tile;
    tile.chunks[0].z[] = 0;
    Solid wall;
    wall.id = 42;
    wall.add(Triangle([-3,-2,0],[-3,-6,0],[-3,-4,3]));
    tile.solids ~= wall;
    Position a = [-1,-4,0,0], b = [-7,-4,0,0];
    assert(t.obstacle(a,b) == 42 && t.obstacle(b,a) == 42);
    assert(t.trace(a,b) == Block.object && !t.visible(a,b));
    b[0] = -2.9f;
    assert(t.visible(a,b) && t.trace(a,b) == Block.object); // shoulder
    a[1] = b[1] = -1;
    assert(t.trace(a,b) == Block.none);
    a[1] = b[1] = -4;
    a[2] = b[2] = 3.1f;
    assert(t.trace(a,b,true) == Block.none);
}

unittest
{
    import retail.world.core.terrain : TileData, TileId;
    auto t = new Terrain;
    auto tile = new TileData(TileId(32,32));
    t.tiles[tile.id] = tile;
    tile.chunks[0].z[] = 0;
    Solid room;
    room.id = 1;
    room.add(Triangle([-12,-12,3],[0,-12,3],[0,0,3]));
    room.add(Triangle([-12,-12,3],[0,0,3],[-12,0,3]));
    room.add(Triangle([-8,-10,3],[-8,-2,3],[-8,-6,7]));
    tile.addGroup(room);
    assert(t.floorAt(-6,-6,0) == 0 && t.floorAt(-6,-6,3) == 3);
    Position a = [-10,-6,3,0], b = [-4,-6,3,0];
    assert(t.trace(a,b) == Block.object && !t.visible(a,b));
    a[2] = b[2] = 0;
    assert(t.trace(a,b) == Block.none && t.visible(a,b));
    b[2] = 3;
    assert(t.trace(a,b) == Block.ground);
    assert(t.trace(a,b,true) == Block.object);
}

unittest
{
    // Reject a navigation query that snaps its endpoints across a wall.
    class Snapped : Router
    {
        Position[] corners(Position a, Position b) { return [b,b]; }
    }
    import retail.world.core.terrain : TileData, TileId;
    auto t = new Terrain;
    auto tile = new TileData(TileId(32,32));
    t.tiles[tile.id] = tile;
    tile.chunks[0].z[] = 0;
    t.router = new Snapped;
    Solid wall;
    wall.id = 2;
    wall.add(Triangle([-3,-2,0],[-3,-6,0],[-3,-4,3]));
    tile.solids ~= wall;
    assert(!t.route([-1,-4,0,0],[-7,-4,0,0]).length);
}

unittest
{
    // At zero the lower right tile owns the shared corner.
    assert(tileAt(0,0) == TileId(32,32));
    assert(tileAt(0.01f,0.01f) == TileId(31,31));
    assert(tileAt(-9066.666f,-191) == TileId(32,48));
    assert(tileAt(-9066.667f,-191) == TileId(32,49));
    assert(!tileAt(float.nan,0).valid && !tileAt(-18000,0).valid);

    auto map = new Terrain;
    auto south = new TileData(TileId(32,32));
    map.tiles[south.id] = south;
    south.chunks[0].z[] = 4;
    Position a = [-1,-2,4,0], b = [1,-2,4,0];
    assert(map.trace(a,b) == Block.ground && !map.visible(a,b));
    Position near = [-0.01f,-2,4,0], far = [0.01f,-2,4,0];
    assert(!map.visible(near,far) && !map.visible(far,near));
    assert(map.trace(far,near) == Block.ground);
    auto north = new TileData(TileId(32,31));
    map.tiles[north.id] = north;
    north.chunks[240].z[] = 4;
    assert(map.trace(a,b) == Block.none && map.trace(b,a) == Block.none);
    assert(map.height(0,-2) == 4 && map.visible(a,b));
    Solid wall;
    wall.id = 42;
    wall.add(Triangle([0.1f,-4,4],[0.1f,0,4],[0.1f,-2,7]));
    north.solids ~= wall;
    assert(map.trace(a,b) == Block.object && !map.visible(b,a) && !map.visible(a,b));
    b[0] = -0.02f;
    assert(map.trace(a,b) == Block.object); // shoulder crosses before center
}
