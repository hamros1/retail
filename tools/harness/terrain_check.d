/// Optional read-only check against the installed 70961 build.
module terrain_check;

import retail.creatures : Catalog;
import retail.world.core.stream : WorldMap, camp;
import retail.world.core.terrain;
import retail.world.core.registry : Position;
import retail.world.core.brain : Brain, Motion;
import retail.world.session.movement : Movement, Decision;
import retail.world.session.opcodes : moveForward, moveStop;
import retail.protocol.movement : MoveReport;
import retail.protocol.charscreen : Player;
import std.math : abs;
import std.stdio : writefln, writeln;

void main(string[] args)
{
    auto t = new WorldMap(args[1],true);
    scope(exit) t.close();
    Catalog catalog;
    catalog.terrain = t;
    Player p;
    groundPlayer(p,t);
    assert(abs(p.z-82.631f) < 0.01f);
    assert(abs(t.height(-8942.537f,-132.493f)-82.332f) < 0.01f);
    writefln("Tile 32,48 loaded %s solids. Ground at spawn %.3f.", t.tiles[camp].solids.length,p.z);

    p.x = -8957.25f;
    p.y = -121;
    groundPlayer(p,t);
    Position a = [p.x,p.y,p.z,0], b = [p.x,-117,t.height(p.x,-117),0];
    assert(t.obstacle(a,b) == 189795 && !t.visible(a,b));
    auto mover = Movement(p,t);
    assert(mover.apply(moveForward, MoveReport(1,p.x,p.y,p.z,0),0) == Decision.accepted);
    // Both endpoints are safe and four yards fits in the speed allowance.
    assert(mover.apply(moveStop, MoveReport(601,b[0],b[1],b[2],0),600) == Decision.correct);
    assert(mover.blocked == Block.object && mover.checkpoint.y == p.y);
    auto brain = Brain(&catalog.placements[0],t);
    auto start = a;
    assert(brain.steer(a,b,4.5f));
    uint turns;
    while (brain.remaining)
    {
        const previous = a;
        auto motion = brain.tick(a,b);
        if (motion == Motion.started) ++turns;
        assert(t.trace(previous,a) == Block.none);
        assert(a[2] == t.height(a[0],a[1]));
        if (a[1] > -119.5f && a[1] < -119f) assert(a[0] < -8959.15f);
    }
    assert(turns >= 2 && a[0] == b[0] && a[1] == b[1]);
    writefln("Fence blocked player and sight. Creature took %s turns around it.",turns);
    a = start;

    a[0] = b[0] = -8961;
    a[2] = t.height(a[0],a[1]);
    b[2] = t.height(b[0],b[1]);
    assert(t.visible(a,b) && brain.steer(a,b,4.5f));
    while (brain.remaining)
    {
        brain.tick(a,b);
        assert(a[2] == t.height(a[0],a[1]));
    }
    writeln("The same route past the fence end is clear and follows the slope.");

    Position hall = [-8905,-161,82,0], corridor = [-8907,-151,82,0];
    hall[2] = t.floorAt(hall[0],hall[1],hall[2]);
    corridor[2] = t.floorAt(corridor[0],corridor[1],corridor[2]);
    assert(abs(hall[2]-81.94f) < 0.02f && hall[2] > t.height(hall[0],hall[1])+1.5f);
    assert(t.trace(hall,corridor) == Block.none);
    auto walker = hall;
    assert(brain.steer(walker,corridor,2.5f));
    while (brain.remaining)
    {
        brain.tick(walker,corridor);
        assert(abs(walker[2]-81.94f) < 0.02f);
    }
    Position across = [-8917,-151,82,0];
    assert(t.obstacle(corridor,across) == 107074 && !t.visible(corridor,across));
    assert(t.trace(corridor,across) == Block.object);
    writefln("Abbey floor %.3f, terrain %.3f. Corridor clear, wall blocked.",
        hall[2], t.height(hall[0],hall[1]));

    // Recast must connect the meshes across both axes. Test the Detour query
    // directly as well as a creature detouring around a prop on the seam.
    import core.thread : Thread;
    import core.time : msecs;
    import std.math : isNaN;
    void waitFor(TileId target, float x, float y)
    {
        foreach (i; 0 .. 1200)
        {
            t.update(x,y);
            if (target in t.tiles) return;
            Thread.sleep(25.msecs);
        }
        assert(false, "terrain prefetch timed out");
    }
    const south = TileId(32,49);
    Position northEnd = [-9056.666f,-169,0,0], southEnd = [-9076.666f,-169,0,0];
    northEnd[2] = t.height(northEnd[0],northEnd[1]);
    assert(isNaN(t.height(southEnd[0],southEnd[1])));
    waitFor(south,northEnd[0],northEnd[1]);
    southEnd[2] = t.height(southEnd[0],southEnd[1]);
    assert(t.trace(northEnd,southEnd) == Block.object);
    assert(t.router.corners(northEnd,southEnd).length > 2);
    assert(t.router.corners(southEnd,northEnd).length > 2);
    auto pos = northEnd;
    assert(brain.steer(pos,southEnd,4.5f));
    turns = 0;
    while (brain.remaining)
    {
        auto previous = pos;
        if (brain.tick(pos,southEnd) == Motion.started) ++turns;
        assert(t.trace(previous,pos) == Block.none);
    }
    assert(turns && tileAt(pos[0],pos[1]) == south);
    t.update(pos[0],pos[1]);
    writefln("Detour crossed into tile 32,49 around a blocked segment with %s turns.",turns);

    t.update(-8950,-192); // inside the retention margin
    assert(south in t.tiles);
    t.update(-8905,-161);
    assert(south !in t.tiles && t.tiles.length == 1);
    assert(!t.router.corners(northEnd,southEnd).length);
    assert(isNaN(t.height(southEnd[0],southEnd[1])));
    waitFor(south,northEnd[0],northEnd[1]);
    assert(t.router.corners(northEnd,southEnd).length > 2);
    t.update(-8905,-161);
    p.x = southEnd[0];
    p.y = southEnd[1];
    p.z = southEnd[2];
    groundPlayer(p,t);
    assert(south in t.tiles && p.z == southEnd[2]);
    writeln("Eviction, reload, saved position and reconnected navigation passed.");

    t.update(-8905,-161); // move more than 128 yards from the southern tile
    waitFor(TileId(31,48),-8949.95f,-5);
    Position west = [-8949.95f,-5,t.height(-8949.95f,-5),0];
    Position east = [-8949.95f,5,t.height(-8949.95f,5),0];
    assert(t.tiles.length == 2 && south !in t.tiles);
    assert(t.router.corners(west,east).length && t.router.corners(east,west).length);
    assert(t.trace(west,east) == Block.none);
    writeln("Cross-column navigation passed in both directions.");
}
