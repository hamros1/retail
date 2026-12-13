/// Per-spawn movement decisions and interpolation in simulation ticks.
module retail.world.core.brain;

import retail.creatures : Spawn, Behavior;
import retail.world.core.registry : Position, distanceSquared;
import retail.protocol.movement : walkSpeed;
import retail.world.core.terrain : Terrain, Block;
import std.math : atan2, ceil, cos, isFinite, sin, sqrt, PI;
import std.random : Xorshift, uniform;

enum ticksPerSecond = 20;
enum Motion { idle, started, moved, blocked }

struct Brain
{
    private immutable(Spawn)* spawn;
    private uint wait, travel, elapsed;
    private size_t waypoint;
    private Position origin, goal;
    private bool greeted;
    private Xorshift random;

    private Terrain terrain;
    private Position[] pending, trail;
    private float pace;
    private bool returning;
    Position objective() const { return pending.length ? pending[$-1] : goal; }
    this(immutable(Spawn)* spawn, Terrain terrain = null)
    {
        this.spawn = spawn;
        this.terrain = terrain;
        final switch (spawn.behavior)
        {
            case Behavior.patrol: wait = 2 * ticksPerSecond; break;
            case Behavior.hostile:
            case Behavior.stationary:
            case Behavior.sentry: break;
            case Behavior.wander:
                random.seed(spawn.id);
                wait = 7 * ticksPerSecond;
                break;
        }
    }

    uint remaining() const { return travel - elapsed; }
    Position destination() const { return goal; }

    void pause()
    {
        travel = elapsed = 0;
        pending = null;
        wait = ticksPerSecond;
    }

    private bool chooseGoal(const Position observer)
    {
        final switch (spawn.behavior)
        {
            case Behavior.patrol:
                goal = waypoint < spawn.waypoints.length ? spawn.waypoints[waypoint] : spawn.home;
                return true;
            case Behavior.hostile:
            case Behavior.stationary: return false;
            case Behavior.sentry:
                // Greet once per visit. Measure from the post so the guard
                // cannot be led away, and allow a margin before resetting.
                const d = sqrt(distanceSquared(spawn.home, observer));
                if (greeted)
                {
                    if (d < spawn.radius + 2) return false;
                    greeted = false;
                    goal = spawn.home;
                    return true;
                }
                if (d > spawn.radius || d <= 2) return false;
                greeted = true;
                goal = spawn.home;
                foreach (i; 0 .. 2) goal[i] += (observer[i] - goal[i]) * (1 - 2 / d);
                return true;
            case Behavior.wander:
                const angle = uniform(0f, cast(float)(2 * PI), random);
                const radius = uniform(0.5f, 1f, random) * spawn.radius;
                goal = spawn.home;
                goal[0] += radius * cos(angle);
                goal[1] += radius * sin(angle);
                return true;
        }
    }

    private void arrived()
    {
        travel = elapsed = 0;
        final switch (spawn.behavior)
        {
            case Behavior.patrol:
                waypoint = (waypoint + 1) % (spawn.waypoints.length + 1);
                wait = (waypoint ? 2 : 4) * ticksPerSecond;
                break;
            case Behavior.hostile:
            case Behavior.stationary:
            case Behavior.sentry: break;
            case Behavior.wander: wait = uniform(2u, 5u, random) * ticksPerSecond; break;
        }
    }

    bool canSee(Position pos, Position eye) const
    {
        return !terrain || terrain.visible(pos,eye);
    }

    // Reuse the same spline, facing and tick interpolation for an AI leg.
    bool steer(ref Position pos, Position destination, float speed)
    {
        Position[] legs;
        if (terrain)
        {
            legs = terrain.route(pos, destination);
            if (!legs.length) return false;
            if (spawn.behavior == Behavior.hostile)
            {
                if (!terrain.router && terrain.trace(legs[$-1],spawn.home) != Block.none) return false;
                // Bound the emergency return trail even during a long chase.
                if (trail.length + legs.length > 256 && distanceSquared(pos,spawn.home) > 0.0001f)
                    return false;
                foreach (ref p; legs)
                    if (distanceSquared(p,spawn.home) > spawn.leash*spawn.leash) return false;
            }
        }
        returning = false;
        pace = speed;
        pending = legs.length ? legs[1..$] : null;
        start(pos, legs.length ? legs[0] : destination);
        return true;
    }

    void goHome(ref Position pos)
    {
        pause();
        returning = true;
        pace = 7;
        Position home = spawn.home;
        auto legs = terrain ? terrain.route(pos,home) : [home];
        // An interrupted leg may end outside a searchable polygon. Retrace
        // the validated turns instead of teleporting through an obstacle.
        if (!legs.length)
        {
            import std.algorithm : reverse;
            legs = trail.reverse;
        }
        trail = null;
        if (!legs.length) return;
        pending = legs[1..$];
        start(pos,legs[0]);
    }

    private void start(ref Position pos, Position destination)
    {
        if (terrain && terrain.router && !returning && spawn.behavior == Behavior.hostile)
        {
            if (distanceSquared(pos,spawn.home) < 0.0001f) trail = null;
            if (!trail.length || distanceSquared(pos,trail[$-1]) > 0.0001f)
                trail ~= pos;
        }
        goal = destination;
        elapsed = 0;
        travel = cast(uint)ceil(sqrt(distanceSquared(pos, goal)) * ticksPerSecond / pace);
        auto facing = atan2(goal[1] - pos[1], goal[0] - pos[0]);
        pos[3] = cast(float)(facing < 0 ? facing + 2 * PI : facing);
        origin = pos;
    }

    Motion tick(ref Position pos, const Position observer)
    {
        if (!travel)
        {
            if ((wait && --wait) || !chooseGoal(observer)) return Motion.idle;
            const distance = sqrt(distanceSquared(pos, goal));
            if (distance < 0.01f)
            {
                arrived();
                return Motion.idle;
            }
            if (!steer(pos, goal, walkSpeed))
            {
                arrived();
                wait = ticksPerSecond;
                return Motion.idle;
            }
            return Motion.started;
        }
        ++elapsed;
        Position next = pos;
        foreach (axis; 0 .. 3)
            next[axis] = origin[axis] + (goal[axis] - origin[axis]) * elapsed / travel;
        if (terrain)
        {
            next[2] = terrain.floorAt(next[0], next[1], pos[2]);
            // An unpinned tile can disappear between planning and this tick.
            if (!isFinite(next[2]))
            {
                pause();
                return Motion.blocked;
            }
            // A replan can pass behind an obstacle even when both endpoints
            // have a direct route home. Keep the last safe turn-back point.
            if (!terrain.router && spawn.behavior == Behavior.hostile && goal != spawn.home &&
                terrain.trace(next, spawn.home) != Block.none)
            {
                pause();
                return Motion.blocked;
            }
        }
        pos = next;
        if (elapsed == travel)
        {
            if (pending.length)
            {
                auto p = pending[0];
                pending = pending[1..$];
                start(pos,p);
                return Motion.started;
            }
            arrived();
        }
        return Motion.moved;
    }
}

unittest
{
    import retail.creatures : spawns;
    // A visit triggers one approach, even if the player crosses the
    // approach threshold repeatedly. Return and rearm at the outer edge.
    auto guard = &spawns[1];
    auto brain = Brain(guard);
    Position pos = guard.home;
    Position eye = pos;
    eye[0] += 6;
    assert(brain.tick(pos, eye) == Motion.started);
    assert(brain.remaining == 32);
    foreach (i; 0 .. 32) assert(brain.tick(pos, eye) == Motion.moved);
    assert(distanceSquared(pos, eye) == 4);
    eye[0] += 1;
    assert(brain.tick(pos, eye) == Motion.idle);
    eye[0] -= 2;
    assert(brain.tick(pos, eye) == Motion.idle);
    eye[0] += 3;
    assert(brain.tick(pos, eye) == Motion.started);
    assert(brain.destination == guard.home);
    foreach (i; 0 .. 32) brain.tick(pos, eye);
    assert(distanceSquared(pos, guard.home) == 0);
    eye[0] -= 3;
    assert(brain.tick(pos, eye) == Motion.started);
}

unittest
{
    import retail.creatures : spawns;
    auto scout = &spawns[3];
    auto brain = Brain(scout);
    Position pos = scout.home;
    uint starts;
    foreach (i; 0 .. 5000)
    {
        if (brain.tick(pos, scout.home) == Motion.started)
        {
            assert(brain.remaining > 0);
            ++starts;
        }
        // Allow one float rounding step at this world coordinate.
        assert(distanceSquared(pos, scout.home) <= (scout.radius + 0.001f) ^^ 2);
    }
    assert(starts > 40);
}

unittest
{
    import retail.world.core.terrain : Solid, Triangle;
    import retail.world.core.terrain : TileData, TileId;
    auto t = new Terrain;
    auto tile = new TileData(TileId(32,32));
    t.tiles[tile.id] = tile;
    tile.chunks[0].z[] = 0;
    Solid obstruction;
    obstruction.id = 1;
    obstruction.add(Triangle([-5,-5.5f,0],[-5,-4.5f,0],[-5,-5,3]));
    tile.solids ~= obstruction;
    immutable Spawn enemy = Spawn(7,1,[-8,-5,0,0],Behavior.hostile,null,8);
    auto brain = Brain(&enemy,t);
    Position pos = [-2,-1,0,0], goal = [-2,-9,0,0];
    assert(brain.steer(pos,goal,4.5f));
    Motion motion;
    while (brain.remaining) motion = brain.tick(pos,goal);
    assert(motion == Motion.blocked && pos[1] > -5);
    assert(brain.steer(pos,enemy.home,7));
    while (brain.remaining) brain.tick(pos,goal);
    assert(distanceSquared(pos,enemy.home) < 0.0001f);
}

unittest
{
    import retail.world.core.terrain : TileData, TileId;
    auto t = new Terrain;
    auto tile = new TileData(TileId(32,32));
    t.tiles[tile.id] = tile;
    tile.chunks[0].z[] = 0;
    immutable Spawn patrol = Spawn(3,1,[-2,-1,0,0],Behavior.patrol,null,0);
    auto brain = Brain(&patrol,t);
    Position pos = patrol.home, goal = [-2,-3,0,0];
    assert(brain.steer(pos,goal,2.5f));
    const before = pos;
    t.tiles.remove(tile.id);
    assert(brain.tick(pos,goal) == Motion.blocked);
    assert(pos == before && !brain.remaining);
}
