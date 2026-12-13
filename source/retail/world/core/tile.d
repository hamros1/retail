/// Read map 0 geometry directly from the installed client. Keep physics data in memory only.
module retail.world.core.tile;

import binaryio : Bytes, number, span;
import retail.world.core.terrain;
import std.exception : enforce;
import std.math : isFinite, abs, sin, cos, PI;

private struct Blocks
{
    Bytes remaining;

    bool take(out string tag, out Bytes body)
    {
        if (!remaining.length) return false;
        tag = cast(string)span(remaining,0,4).idup;
        body = span(remaining,8,number(remaining,4));
        remaining = remaining[8 + body.length .. $];
        return true;
    }
}

private float scalar(Bytes data, size_t offset)
{
    auto value = number!float(data,offset);
    enforce(isFinite(value) && abs(value) < 50000, "Invalid map coordinate");
    return value;
}

private void readChunk(ref Chunk chunk, Bytes data)
{
    const base = scalar(data,112);
    if (number(data,0) & 0x10000) chunk.holes = number!ulong(data,20);
    else
    {
        const mask = number!ushort(data,60);
        foreach (i; 0 .. 64)
            if (mask & (1u << (i/16*4 + i%8/2))) chunk.holes |= 1UL << i;
    }
    auto blocks = Blocks(span(data,128,data.length-128));
    string tag;
    Bytes b;
    while (blocks.take(tag,b))
        if (tag == "TVCM")
        {
            enforce(b.length == 145*4, "Invalid MCVT height count");
            foreach (i, ref z; chunk.z) z = base + scalar(b,i*4);
            return;
        }
    throw new Exception("Missing terrain vertices");
}

void readHeights(TileData terrain, Bytes data)
{
    auto blocks = Blocks(data);
    bool[256] seen;
    uint count;
    string tag;
    Bytes b;
    while (blocks.take(tag,b))
    {
        if (tag != "KNCM") continue;
        const col = number(b,4), row = number(b,8);
        enforce(row < 16 && col < 16, "Invalid MCNK coordinates");
        const i = row*16 + col;
        enforce(!seen[i] && abs(terrain.north-row*cell*8-scalar(b,104)) < 0.01 &&
            abs(terrain.west-col*cell*8-scalar(b,108)) < 0.01, "Unexpected terrain tile");
        readChunk(terrain.chunks[i],b);
        seen[i] = true;
        ++count;
    }
    enforce(count == 256,"Incomplete terrain tile");
}

private Triangle[] collision(Bytes data)
{
    enforce(span(data,0,4) == cast(Bytes)"MD21", "Expected MD21");
    auto b = span(data,8,number(data,4));
    enforce(span(b,0,4) == cast(Bytes)"MD20", "Missing MD20 header");
    const count = number(b,216), vertices = number(b,224);
    enforce(count % 3 == 0 && count <= 300000 && vertices <= 65536,"Invalid collision counts");
    if (!count) return null;
    auto indices = span(b,number(b,220),count*2);
    auto points = span(b,number(b,228),vertices*12);
    Vec at(size_t i)
    {
        const p = number!ushort(indices,i*2)*12;
        return [scalar(points,p),scalar(points,p+4),scalar(points,p+8)];
    }
    auto faces = new Triangle[count/3];
    foreach (i, ref f; faces) f = Triangle(at(3*i),at(3*i+1),at(3*i+2));
    return faces;
}

private Solid place(uint id, const(Triangle)[] faces, Bytes record, bool building = false)
{
    const scale = building && !(number!ushort(record,56) & 4) ? 1f :
        number!ushort(record,building ? 62 : 32)/1024f;
    enforce(scale > 0 && scale <= 64, "Invalid placement scale");
    const origin = tileWidth*32;
    const x = origin-scalar(record,16), y = origin-scalar(record,8);
    const z = scalar(record,12);
    const pitch = scalar(record,20)*PI/180, yaw = (scalar(record,24)-90)*PI/180;
    const roll = scalar(record,28)*PI/180;
    const cp = cos(pitch), sp = sin(pitch), cy = cos(yaw), sy = sin(yaw);
    const cr = cos(roll), sr = sin(roll);
    Vec transform(Vec v)
    {
        // M2 to placement axes (x,z,-y), then Rz, Rx, Ry. World north
        // and west run opposite to the two placement coordinates.
        const u = cr*v[0]-sr*v[2], t = sr*v[0]+cr*v[2];
        const w = sp*t-cp*v[1];
        return [cast(float)(x-scale*(cy*w-sy*u)),cast(float)(y-scale*(cy*u+sy*w)),
            cast(float)(z+scale*(cp*t+sp*v[1]))];
    }
    Solid obj;
    obj.id = id;
    foreach (ref f; faces) obj.add(Triangle(transform(f.a),transform(f.b),transform(f.c)));
    return obj;
}

private Bytes block(Bytes data, string wanted)
{
    auto blocks = Blocks(data);
    string tag;
    Bytes b;
    while (blocks.take(tag,b)) if (tag == wanted) return b;
    throw new Exception("Missing WMO block " ~ wanted);
}

private Triangle[] groupCollision(Bytes data, Bytes names)
{
    auto group = block(data,"PGOM");
    auto flags = number(group,8);
    auto name = number(group,0);
    if ((flags & (0x80 | 0x4000000)) ||
        (name < names.length && names.length-name >= 10 &&
         names[name..name+10] == cast(Bytes)"antiportal")) return null;
    auto chunks = span(group,68,group.length-68);
    auto materials = block(chunks,"YPOM");
    auto indices = block(chunks,"IVOM");
    auto points = block(chunks,"TVOM");
    enforce(materials.length % 2 == 0 && indices.length == materials.length*3 &&
        points.length % 12 == 0 && points.length <= 65536*12, "Invalid WMO collision data");
    Vec vertex(size_t index)
    {
        const p = number!ushort(indices,index)*12;
        return [scalar(points,p),scalar(points,p+4),scalar(points,p+8)];
    }
    Triangle[] faces;
    for (size_t i; i < materials.length; i += 2)
    {
        // Explicit collision or visible non-detail geometry (dmangos WmoGroup).
        const f = materials[i];
        if ((f & 8) || (f & 0x24) == 0x20)
            faces ~= Triangle(vertex(i*3),vertex(i*3+2),vertex(i*3+4));
    }
    return faces;
}

// Map 0's MAID entries point to the installed build's root and object
// ADTs. Do not infer neighboring FileDataIDs from the camp numbers.
struct Directory
{
    private Bytes entries;

    this(Bytes wdt)
    {
        entries = block(wdt,"DIAM");
        enforce(entries.length == 64*64*32, "Invalid map 0 tile directory");
    }

    uint file(TileId id, bool objects = false) const
    {
        if (!id.valid) return 0;
        return number(entries,(id.row*64+id.col)*32 + (objects ? 4 : 0));
    }
}

version (LocalTerrain)
{
    import casc : Storage;
    private void loadBuildings(TileData t, Storage storage, Bytes records)
    {
        enforce(records.length % 64 == 0, "Invalid MODF size");
        for (size_t i=0; i < records.length; i+=64)
        {
            auto record = records[i..i+64];
            enforce(number!ushort(record,56) & 8, "Expected MODF file ID");
            const id = number(record,0);
            auto root = storage.read(id);
            const groups = number(block(root,"DHOM"),4);
            auto names = block(root,"NGOM");
            auto ids = block(root,"DIFG");
            enforce(groups && groups <= ids.length/4 && groups <= 4096, "Invalid WMO group count");
            // Only the first set of GFIDs holds full-detail groups.
            foreach (j; 0 .. groups)
            {
                auto faces = groupCollision(storage.read(number(ids,j*4)),names);
                if (faces.length) t.addGroup(place(id,faces,record,true));
            }
        }
    }

    TileData readTile(Storage storage, const ref Directory directory, TileId id, bool heightsOnly = false)
    {
        auto terrain = new TileData(id);
        readHeights(terrain,storage.read(directory.file(id)));
        if (heightsOnly) return terrain;
        auto blocks = Blocks(storage.read(directory.file(id,true)));
        Triangle[][uint] models;
        string tag;
        Bytes b;
        while (blocks.take(tag,b))
        {
            if (tag == "FDOM") loadBuildings(terrain,storage,b);
            if (tag != "FDDM") continue;
            enforce(b.length % 36 == 0, "Invalid MDDF size");
            for (size_t i; i < b.length; i += 36)
            {
                auto record = b[i..i+36];
                const model = number(record,0);
                enforce(number!ushort(record,34) & 0x40, "Expected MDDF file ID");
                if (model !in models) models[model] = collision(storage.read(model));
                if (models[model].length) terrain.solids ~= place(model,models[model],record);
            }
        }
        return terrain;
    }
}

unittest
{
    import binaryio : put;
    import std.exception : assertThrown;
    auto b = new ubyte[128+8+145*4];
    put(b,112,12f);
    b[128..132] = cast(Bytes)"TVCM";
    put(b,132,145u*4);
    put(b,136,3f);
    put(b,60,ushort(1));
    Chunk chunk;
    readChunk(chunk,b);
    assert(chunk.z[0] == 15 && chunk.z[1] == 12 && chunk.holes == 0x303);
    put(b,0,0x10000u);
    put(b,20,1UL << 63);
    readChunk(chunk,b);
    assert(chunk.holes == 1UL << 63);
    assertThrown!Exception(readChunk(chunk,b[0..$-1]));
    put(b,136,float.nan);
    assertThrown!Exception(readChunk(chunk,b));
    assertThrown!Exception(readHeights(new TileData(TileId(32,32)),null));
    assertThrown!Exception(collision(b));
}

unittest
{
    import binaryio : put;
    import std.exception : assertThrown;
    ubyte[] pack(string tag, ubyte[] body)
    {
        auto b = new ubyte[8+body.length];
        b[0..4] = cast(Bytes)tag;
        put(b,4,cast(uint)body.length);
        b[8..$] = body;
        return b;
    }
    auto indices = new ubyte[18];
    auto vertices = new ubyte[36];
    put(vertices,12,1f);
    put(vertices,28,1f);
    foreach (i; 0 .. 9) put(indices,i*2,cast(ushort)(i%3));
    auto header = new ubyte[68];
    auto bytes()
    {
        return pack("PGOM",header ~ pack("YPOM",[8,0,0x20,0,0x24,0]) ~
            pack("IVOM",indices) ~ pack("TVOM",vertices));
    }
    auto faces = groupCollision(bytes(),null);
    assert(faces.length == 2 && faces[0].walkable());
    assert(!groupCollision(bytes(),cast(Bytes)"antiportal\0").length);
    put(indices,0,ushort(3));
    assertThrown!Exception(groupCollision(bytes(),null));
}

unittest
{
    import binaryio : put;
    import std.exception : assertThrown;
    auto data = new ubyte[8+64*64*32];
    data[0..4] = cast(Bytes)"DIAM";
    put(data,4,64u*64*32);
    put(data,8+(48*64+32)*32,778027u);
    put(data,12+(48*64+32)*32,778028u);
    auto dir = Directory(data);
    assert(dir.file(TileId(32,48)) == 778027 && dir.file(TileId(32,48),true) == 778028);
    assert(!dir.file(TileId(48,32)) && !dir.file(TileId(-1,49)));
    assertThrown!Exception(Directory(data[0..$-1]));
}
