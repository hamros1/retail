/// Per-instance position authority. Client time orders reports only.
module retail.world.session.movement;

import retail.protocol.charscreen : Player;
import retail.protocol.movement : MoveReport, walkSpeed, runSpeed, backSpeed;
import retail.world.session.opcodes;
import std.algorithm : min;
import std.math : abs, sqrt, PI;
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

    this(Player spawn) { position = grounded = spawn; }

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
        if (remaining < 0 || height < 0 || aboveJump || abs(m.x) > 17066 || abs(m.y) > 17066 ||
            abs(m.z) > 10000 || abs(m.facing) > 2 * PI + 0.001)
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
        position.z = m.z;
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
