/// Combat simulation. A player owns one swing clock, each spawn owns its AI.
module retail.world.core.combat;

import retail.world.core.brain : Brain, Motion, ticksPerSecond;
import retail.world.core.registry : Position, distanceSquared;
import retail.protocol.fields.generator : PackedGuid;
import retail.creatures : Spawn;
import retail.rewards : Drop, GearStats;
import std.algorithm : min, max;
import std.math : sqrt;

enum meleeReach = 5f;
enum playerMaxHealth = 100;
private enum swing = 2 * ticksPerSecond;
private enum hiddenTicks = 5 * ticksPerSecond;

// Adapted from dmangos/world/creatures/ai.d.
enum float minAggroRadius = 5, maxAggroRadius = 45;

/**
 * The aggro radius of a creature whose detection range is `detection` yards against a target `levelDiff` levels
 * above it (below: negative): a yard less a level above, a yard more a level below, between 5 and 45 yards (or
 * the detection range itself, where that is wider).
 */
float aggroRadius(float detection, int levelDiff) pure nothrow @nogc @safe
{
    const most = detection > maxAggroRadius ? detection : maxAggroRadius;
    const radius = detection - levelDiff;
    return radius < minAggroRadius ? minAggroRadius : radius > most ? most : radius;
}

unittest
{
    assert(aggroRadius(20, 0) == 20 && aggroRadius(20, 3) == 17 && aggroRadius(20, -3) == 23);
    assert(aggroRadius(20, 20) == 5 && aggroRadius(20, -25) == 45 && aggroRadius(20, -40) == 45);
    assert(aggroRadius(18, -40) == 45, "the cap, not 25 levels' worth");
    assert(aggroRadius(80, -10) == 80, "a wider range of its own is kept");
}

enum Phase { idle, pursuit, melee, evade, corpse, hidden }

struct Fight
{
    int playerHP, enemyHP;
    bool attacking, engaged, absent, inCombat;
    Phase phase;
}

struct PlayerCombat
{
    int hp = playerMaxHealth;
    GearStats gear;
    PackedGuid target;
    uint opponents;
    private uint playerWait, revival, recovery;

    this(int hp, GearStats gear)
    {
        this.hp = hp;
        this.gear = gear;
        if (hp < playerMaxHealth) recovery = 4 * ticksPerSecond;
    }

    bool heal(int amount)
    {
        if (amount <= 0 || !hp || hp >= playerMaxHealth) return false;
        hp += min(amount, playerMaxHealth - hp);
        return true;
    }

    void advance()
    {
        if (playerWait) --playerWait;
        if (!hp)
        {
            if (revival && !--revival) hp = playerMaxHealth;
            return;
        }
        if (opponents || hp == playerMaxHealth) return;
        if (recovery && !--recovery)
        {
            heal(10);
            recovery = ticksPerSecond;
        }
    }
}

/// Aggro starts with a small proximity score and increases with damage.
/// Only the local player can enter the list in a private scene.
struct Threat
{
    private uint[PackedGuid] scores;
    PackedGuid target;

    void add(PackedGuid who, uint amount)
    {
        scores[who] += amount;
        if (!target.low || scores[who] > scores[target]) target = who;
    }

    uint get(PackedGuid who) const { return scores.get(who, 0); }
    void clear() { scores = null; target = PackedGuid.init; }
}

struct Enemy
{
    int hp;
    Phase phase;
    Threat threat;
    Drop pending;
    long readyAt;
    private uint swingWait, remaining, repath;
    private bool protectedSpawn;

    this(int maximum, uint seconds, long deadline, Drop loot)
    {
        hp = maximum;
        if (seconds)
        {
            hp = 0;
            readyAt = deadline;
            remaining = seconds * ticksPerSecond;
            phase = remaining > hiddenTicks ? Phase.corpse : Phase.hidden;
            if (phase == Phase.corpse) pending = loot;
        }
    }

    bool engaged() const { return phase == Phase.pursuit || phase == Phase.melee; }
    bool targetable() const { return hp > 0 && phase != Phase.evade; }

    Fight snapshot(const ref PlayerCombat player, PackedGuid guid) const
    {
        return Fight(player.hp, hp, player.target == guid, engaged, phase == Phase.hidden,
            player.opponents != 0, phase);
    }

    private void leave(ref PlayerCombat player, PackedGuid guid)
    {
        if (player.target == guid) player.target = PackedGuid.init;
        if (engaged)
        {
            assert(player.opponents);
            --player.opponents;
            player.recovery = 4 * ticksPerSecond;
        }
        threat.clear();
        repath = swingWait = 0;
    }

    void evade(ref PlayerCombat player, PackedGuid guid, ref Brain brain, ref Position pos,
        const ref Spawn spawn, int maximum)
    {
        leave(player, guid);
        brain.pause();
        hp = maximum;
        phase = Phase.evade;
        protectedSpawn = true;
        if (distanceSquared(pos, spawn.home) > 0.01f) brain.goHome(pos);
        else { pos = spawn.home; phase = Phase.idle; }
    }

    void tick(ref PlayerCombat player, PackedGuid self, PackedGuid guid, ref Brain brain,
        ref Position pos, const Position eye, const ref Spawn spawn, int maximum, int levelDiff,
        bool visible, long now)
    {
        if (remaining)
        {
            // Loading screens and long stalls pause simulation ticks. Keep the
            // persisted deadline authoritative. Even after a long pause, hide
            // the old corpse before creating the live unit at its home.
            if (now && now >= readyAt)
                remaining = phase == Phase.corpse ? 2 : 1;
            else if (now && now + 5 >= readyAt && remaining > hiddenTicks)
                remaining = hiddenTicks + 1;
            if (!--remaining)
            {
                pos = spawn.home;
                phase = Phase.idle;
                hp = maximum;
                readyAt = 0;
                protectedSpawn = true;
            }
            else if (phase == Phase.corpse && remaining <= hiddenTicks)
            {
                phase = Phase.hidden;
                pending = Drop.init;
            }
            return;
        }
        if (phase == Phase.evade)
        {
            brain.tick(pos, eye);
            if (!brain.remaining)
            {
                pos = spawn.home;
                phase = Phase.idle;
            }
            return;
        }

        const radius = min(aggroRadius(spawn.radius, levelDiff), spawn.leash - 0.5f);
        const outside = distanceSquared(eye, spawn.home) > spawn.leash * spawn.leash;
        if (!player.hp || outside || !visible)
        {
            if (engaged) evade(player, guid, brain, pos, spawn, maximum);
            if (!visible && player.target == guid) player.target = PackedGuid.init;
            if (!player.hp) protectedSpawn = true;
            else if (outside) protectedSpawn = false;
            return;
        }
        if (brain.remaining && brain.tick(pos, eye) == Motion.blocked)
        {
            evade(player, guid, brain, pos, spawn, maximum);
            return;
        }
        const sight = brain.canSee(pos,eye);
        const range = distanceSquared(pos, eye);
        if (range > radius * radius || player.target == guid) protectedSpawn = false;
        if (swingWait) --swingWait;
        if (!engaged)
        {
            if (protectedSpawn || !sight || range > radius * radius) return;
            threat.add(self, 1);
            ++player.opponents;
            phase = Phase.pursuit;
            swingWait = swing;
        }
        if (threat.target != self) return;
        if (repath) --repath;
        // Approach to three yards. Replan at most four times per second.
        if (!sight || range > 3.5f ^^ 2)
        {
            if (!repath)
            {
                Position goal = eye;
                if (sight)
                {
                    float scale = 3f / sqrt(range);
                    foreach (i; 0 .. 3) goal[i] += (pos[i] - eye[i]) * scale;
                }
                if (!brain.remaining || distanceSquared(goal, brain.objective) > 0.5f ^^ 2)
                {
                    if (!brain.steer(pos, goal, 4.5f))
                    {
                        evade(player, guid, brain, pos, spawn, maximum);
                        return;
                    }
                }
                repath = ticksPerSecond / 4;
            }
        }
        else if (brain.remaining) brain.pause();

        if (!sight || range > meleeReach * meleeReach)
        {
            phase = Phase.pursuit;
            return;
        }
        phase = Phase.melee;
        if (player.target == guid && !player.playerWait)
        {
            const hit = min(hp, player.gear.outgoing);
            hp -= hit;
            threat.add(self, hit);
            player.playerWait = swing;
            if (!hp)
            {
                leave(player, guid);
                brain.pause();
                phase = Phase.corpse;
                remaining = spawn.respawnSeconds * ticksPerSecond;
                readyAt = now + spawn.respawnSeconds;
                return;
            }
        }
        if (!swingWait)
        {
            player.hp = max(0, player.hp - player.gear.incoming);
            swingWait = swing;
            if (!player.hp) player.revival = 5 * ticksPerSecond;
        }
    }
}

unittest
{
    Threat threat;
    auto first = PackedGuid(1,2), second = PackedGuid(2,2);
    threat.add(first, 1);
    threat.add(second, 1);
    assert(threat.target == first);
    threat.add(second, 10);
    assert(threat.target == second && threat.get(second) == 11);
    threat.clear();
    assert(!threat.target.low && !threat.get(second));
    PlayerCombat player;
    assert(!player.heal(1));
    player.hp = 80;
    assert(player.heal(30) && player.hp == 100);
    player.hp = 0;
    assert(!player.heal(30));
}
