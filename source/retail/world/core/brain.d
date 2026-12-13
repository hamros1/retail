/// Per-spawn movement decisions and interpolation in simulation ticks.
module retail.world.core.brain;

import retail.creatures : Spawn, Behavior;
import retail.world.core.registry : Position, distanceSquared;
import retail.protocol.movement : walkSpeed;
import std.math : atan2, ceil, cos, sin, sqrt, PI;
import std.random : Xorshift, uniform;

enum ticksPerSecond = 20;
enum Motion { idle, started, moved }

struct Brain
{
    private immutable(Spawn)* spawn;
    private uint wait, travel, elapsed;
    private size_t waypoint;
    private Position origin, goal;
    private bool greeted;
    private Xorshift random;

    this(immutable(Spawn)* spawn)
    {
        this.spawn = spawn;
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

    // Reuse the same spline, facing and tick interpolation for an AI leg.
    void steer(ref Position pos, Position destination, float speed)
    {
        goal = destination;
        elapsed = 0;
        travel = cast(uint)ceil(sqrt(distanceSquared(pos, goal)) * ticksPerSecond / speed);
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
            steer(pos, goal, walkSpeed);
            return Motion.started;
        }
        ++elapsed;
        foreach (axis; 0 .. 3)
            pos[axis] = origin[axis] + (goal[axis] - origin[axis]) * elapsed / travel;
        if (elapsed == travel) arrived();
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
