/// Per-instance position authority. Client time orders reports only.
module retail.world.session.movement;

import retail.protocol.charscreen : Player;
import retail.protocol.movement : MoveReport, walkSpeed, runSpeed, backSpeed;
import retail.world.session.opcodes;
import std.algorithm : min;
import std.math : abs, sqrt, PI, isFinite;
import retail.world.core.terrain : Terrain, Block;
import retail.world.core.registry : Position;
import std.exception : enforce;

enum Decision { accepted, correct, ignored }

struct Movement
{
    private Player position, grounded;
    private uint tick, sequence;
    private bool sampled, pending, walking, strafing, airborne;
    private int direction;
    private long lastMs;
    private double takeoffSpeed = 0;
    // A small rolling allowance absorbs network jitter. It cannot be
    // collected repeatedly by splitting the same trip into more packets.
    private enum slack = 1.5;
    private double horizontal = slack, vertical = slack;

    private Terrain terrain;
    Block blocked;

    this(Player spawn, Terrain terrain = null)
    {
        position = grounded = spawn;
        this.terrain = terrain;
    }

    private Block validate(uint opcode, const MoveReport m, ref float z) const
    {
        const floor = terrain.floorAt(m.x,m.y,m.z);
        if (!isFinite(floor)) return Block.ground;
        const onFoot = opcode == moveLand || (!airborne && (!m.falling || opcode == moveJump));
        if (onFoot)
        {
            if (abs(floor - z) > 0.35f) return Block.ground;
            z = floor;
        }
        Position from = [position.x,position.y,position.z,position.facing];
        Position to = [m.x,m.y,z,m.facing];
        return terrain.trace(from,to,airborne || !onFoot);
    }

    @property Player checkpoint() const { return grounded; }
    @property Player accepted() const { return position; }
    @property uint correctionId() const { return sequence; }

    void acknowledge(uint id, uint moveTime, long nowMs)
    {
        enforce(pending && id == sequence, "unexpected movement correction acknowledgment");
        pending = false;
        tick = moveTime;
        sampled = true;
        lastMs = nowMs;
        direction = 0;
        strafing = airborne = false;
    }

    private double speed() const
    {
        if (airborne) return takeoffSpeed;
        if (!direction && !strafing) return 0;
        if (walking) return walkSpeed;
        return direction < 0 ? backSpeed : runSpeed;
    }

    Decision apply(uint opcode, const MoveReport m, long nowMs)
    {
        if (pending) return Decision.ignored;
        // Signed modular difference allows wraparound and simultaneous events.
        if (sampled && cast(int)(m.tick - tick) < 0) return Decision.ignored;
        const seconds = sampled ? min(2000L, nowMs - lastMs) / 1000.0 : 0;
        const dx = double(m.x) - position.x;
        const dy = double(m.y) - position.y;
        const distance = sqrt(dx * dx + dy * dy);
        const dz = double(m.z) - position.z;
        // Integrate the previous input until the event. Starting a run
        // cannot turn time spent standing still into travel credit.
        const remaining = horizontal + speed * seconds - distance;
        // A fall report cannot grant unlimited height. A jump has a bounded
        // rise and retains its launch speed even after a key is released.
        const rising = airborne && dz > 0;
        const height = vertical + distance + (airborne ? (rising ? 8 : 61) * seconds : 0) - abs(dz);
        const aboveJump = airborne && m.z > grounded.z + 2.2;
        const invalid = remaining < 0 || height < 0 || aboveJump || abs(m.x) > 17066 ||
            abs(m.y) > 17066 || abs(m.z) > 10000 || abs(m.facing) > 2 * PI + 0.001;
        float z = m.z;
        blocked = terrain && !invalid ? validate(opcode,m,z) : Block.none;
        if (invalid || blocked != Block.none)
        {
            // A correction to a point in mid-air can trigger a loop of
            // land packets. Return to the last accepted ground position.
            position = grounded;
            pending = true;
            ++sequence;
            return Decision.correct;
        }
        horizontal = min(slack, remaining);
        vertical = min(slack, height);
        position.x = m.x;
        position.y = m.y;
        position.z = z;
        position.facing = m.facing;
        tick = m.tick;
        lastMs = nowMs;
        sampled = true;
        if (opcode == moveLand)
            airborne = false;
        else if (!airborne && (m.falling || opcode == moveJump))
        {
            takeoffSpeed = speed;
            if (opcode == moveJump) grounded = position;
            airborne = true;
        }
        if (!airborne) grounded = position;
        switch (opcode)
        {
            case moveForward: direction = 1; break;
            case moveBackward: direction = -1; break;
            case moveStop: direction = 0; break;
            case strafeLeft:
            case strafeRight: strafing = true; break;
            case strafeStop: strafing = false; break;
            case moveWalk: walking = true; break;
            case moveRun: walking = false; break;
            default: break;
        }
        return Decision.accepted;
    }
}

unittest
{
    import std.exception : assertThrown;
    auto spawn = Player();
    spawn.x = spawn.y = spawn.z = 0;
    auto mover = Movement(spawn);
    alias ok = Decision.accepted;
    MoveReport report = MoveReport(uint.max - 100, 0, 0, 0, 0);
    assert(mover.apply(moveForward, report, 10) == ok);
    report.tick = 399; // wrapped in flight
    report.x = 3.5f;
    assert(mover.apply(moveHeartbeat, report, 510) == ok);
    report.x = 4.5f;
    assert(mover.apply(moveHeartbeat, report, 510) == ok);
    report.x = 5.5f;
    assert(mover.apply(moveHeartbeat, report, 510) == Decision.correct);
    assert(mover.accepted.x == 4.5f);
    assertThrown!Exception(mover.acknowledge(0, 400, 520));
    mover.acknowledge(1, 400, 520);
    report.tick = 500;
    assert(mover.apply(moveForward, report, 10000) == Decision.correct); // no idle credit
}

unittest
{
    // Releasing forward in mid-jump still carries the mover until landing.
    Player spawn;
    spawn.x = spawn.y = spawn.z = 0;
    auto mover = Movement(spawn);
    auto run = MoveReport(1, 0, 0, 0, 0);
    alias ok = Decision.accepted;
    assert(mover.apply(moveForward, run, 0) == ok);
    assert(mover.apply(moveJump, MoveReport(2, 0.7f, 0, 0, 0, true), 100) == ok);
    assert(mover.apply(moveStop, MoveReport(3, 2.8f, 0, 1.5f, 0, true), 400) == ok);
    assert(mover.apply(moveHeartbeat, MoveReport(4, 6.3f, 0, 0.1f, 0, true), 900) == ok);
    assert(mover.apply(moveLand, MoveReport(5, 6.5f, 0, 0, 0, true), 930) == ok);
    assert(mover.apply(moveJump, MoveReport(6, 6.5f, 0, 0, 0, true), 1000) == ok);
    assert(mover.apply(moveHeartbeat, MoveReport(7, 6.5f, 0, 1.6f, 0, true), 1400) == ok);
    assert(mover.apply(moveHeartbeat, MoveReport(8, 6.5f, 0, 3, 0, true), 1900) == Decision.correct);
    assert(mover.accepted.z == 0 && mover.accepted.x == 6.5f);
}

unittest
{
    import retail.world.core.terrain : TileData, TileId;
    auto t = new Terrain;
    auto tile = new TileData(TileId(32,32));
    t.tiles[tile.id] = tile;
    tile.chunks[0].z[] = 1;
    Player p;
    p.x = p.y = -4;
    p.z = 1;
    auto mover = Movement(p,t);
    auto m = MoveReport(1,-4,-4,1.1f,0);
    assert(mover.apply(moveForward,m,0) == Decision.accepted && mover.accepted.z == 1);
    m.z = 2;
    assert(mover.apply(moveStop,m,100) == Decision.correct && mover.blocked == Block.ground);
    mover.acknowledge(1,2,200);
    m = MoveReport(3,-4,-4,1,0,true);
    assert(mover.apply(moveJump,m,250) == Decision.accepted);
    m.tick++;
    m.z = 2.4f;
    assert(mover.apply(moveHeartbeat,m,550) == Decision.accepted);
    assert(mover.checkpoint.z == 1);
    m.z = 1.8f;
    assert(mover.apply(moveLand,m,700) == Decision.correct && mover.accepted.z == 1);
    mover.acknowledge(2,5,750);
    m = MoveReport(6,-4,-4,1,0,true);
    assert(mover.apply(moveJump,m,800) == Decision.accepted);
    m.tick++;
    m.z = 0.6f;
    assert(mover.apply(moveHeartbeat,m,1000) == Decision.correct && mover.blocked == Block.ground);
}
