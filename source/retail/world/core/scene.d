/// A single Northshire instance. All simulation time comes from the caller.
module retail.world.core.scene;

import core.time : Duration, msecs;
import retail.events : EventQueue;
import retail.timer : IntervalTimer;
import retail.protocol.charscreen : Player;
import retail.protocol.fields.generator : PackedGuid;
import retail.creatures;
import retail.rewards : GearStats, Respawn, Drop, Progress;
import retail.world.core.brain;
import retail.world.core.combat;
import retail.protocol.objects : fireGuid;
import retail.world.core.registry;
import std.algorithm : min;

private enum stepMs = 1000 / ticksPerSecond;
enum step = stepMs.msecs;
enum Action { show, hide, walk, stop, combat }
struct WorldEvent
{
    Action action;
    Entity entity;
    uint spline, durationMs;
    Position destination;
    Fight before, after;
    bool enemyVisible, hostile, lootable, leveled;
    int gained;
}

private Position coordinates(const Player p)
{
    return [p.x, p.y, p.z, p.facing];
}

final class Scene
{
    private Registry registry;
    private Handle observer, fire;
    private PlayerCombat combat;
    private long epoch;
    Progress progress;
    private struct Actor
    {
        Handle handle;
        Brain brain;
        uint spline;
        immutable(Spawn)* spawn;
        Enemy enemy;
        bool hostile() const { return spawn.behavior == Behavior.hostile; }
    }
    private Actor[] actors;
    Catalog catalog;
    private Actor* keeper;
    private size_t[PackedGuid] actorIndex;
    private View view;
    private EventQueue!WorldEvent changes;
    private IntervalTimer clock;
    private bool ready, talking;
    this(const Player player, Catalog content = Catalog.init, long now = 0)
    {
        catalog = content;
        epoch = now;
        combat = PlayerCombat(player.hp, player.bag.stats);
        progress = Progress(player.level, player.xp, player.bag, player.potionReadyAt);
        actors = new Actor[catalog.placements.length];
        clock.interval = step;
        registry = new Registry;
        observer = registry.add(Entity(PackedGuid(player.id, player.guidHigh), Kind.player, coordinates(player)));
        fire = registry.add(Entity(fireGuid(player, catalog.fire), Kind.campfire, catalog.fire.position));
        foreach (i, ref spawn; catalog.placements)
        {
            auto guid = spawn.guid(player.realm);
            auto h = registry.add(Entity(guid, Kind.creature, spawn.home, catalog.find(spawn.entry)));
            actors[i] = Actor(h, Brain(&spawn), 0, &spawn);
            actorIndex[guid] = i;
            if (spawn.id == keeperSpawn.id) keeper = &actors[i];
            if (actors[i].hostile)
            {
                auto maximum = cast(int)registry.get(h).creature.health;
                actors[i].enemy = Enemy(maximum, 0, 0, Drop.init);
                foreach (ref saved; player.respawns)
                {
                    if (saved.id != spawn.id || saved.readyAt <= now) continue;
                    auto seconds = cast(uint)min(saved.readyAt - now, cast(long)spawn.respawnSeconds);
                    actors[i].enemy = Enemy(maximum, seconds, now + seconds, saved.pending);
                    if (actors[i].enemy.phase == Phase.hidden) registry.setHidden(h, true);
                    else registry.move(h, saved.position);
                    break;
                }
            }
        }
        refresh();
    }

    immutable(Respawn)[] respawns() const
    {
        Respawn[] result;
        foreach (ref actor; actors)
            if (actor.enemy.readyAt)
                result ~= Respawn(actor.spawn.id, actor.enemy.readyAt, actor.enemy.pending, registry.get(actor.handle).position);
        return result.idup;
    }

    void loaded() { ready = true; }
    void equip(GearStats stats) { combat.gear = stats; }
    bool alive() const { return combat.hp > 0; }
    int health() const { return combat.hp; }
    bool inCombat() const { return combat.opponents != 0; }

    private void publishHealth(int previous)
    {
        if (previous == health) return;
        auto event = WorldEvent(Action.combat, registry.get(observer));
        event.before = Fight(previous, 0, false, false, false, inCombat);
        event.after = Fight(health, 0, false, false, false, inCombat);
        changes.put(event);
    }

    bool heal(int amount)
    {
        auto old = health;
        if (!ready || !combat.heal(amount)) return false;
        publishHealth(old);
        return true;
    }

    bool attack(PackedGuid guid)
    {
        auto i = guid in actorIndex;
        if (!ready || !alive || !i || !view.sees(guid)) return false;
        auto actor = &actors[*i];
        if (!actor.hostile || !actor.enemy.targetable) return false;
        if (combat.target == guid) return true;
        stopAttack();
        auto before = actor.enemy.snapshot(combat, guid);
        combat.target = guid;
        publishCombat(*actor, before);
        return true;
    }

    void stopAttack()
    {
        auto guid = combat.target;
        if (!guid.low) return;
        auto actor = &actors[actorIndex[guid]];
        auto before = actor.enemy.snapshot(combat, guid);
        combat.target = PackedGuid.init;
        publishCombat(*actor, before);
    }

    private void publishCombat(ref Actor actor, Fight before)
    {
        auto item = registry.get(actor.handle);
        auto after = actor.enemy.snapshot(combat, item.guid);
        if (before == after) return;
        WorldEvent event = WorldEvent(Action.combat, item);
        if (before.enemyHP > 0 && !after.enemyHP)
        {
            import std.random : uniform;
            const level = progress.level;
            event.gained = progress.killed(actor.spawn.reward, uniform(0u, 100u), actor.enemy.pending);
            event.leveled = level != progress.level;
        }
        event.before = before;
        event.after = after;
        event.hostile = true;
        event.lootable = actor.enemy.pending.count != 0;
        event.enemyVisible = view.sees(item.guid);
        changes.put(event);
        if (before.absent != after.absent)
        {
            registry.setHidden(actor.handle, after.absent);
            refresh();
        }
    }

    WorldEvent[] take() { return changes.take(); }
    Duration untilNextTick() const { return step - clock.elapsed; }
    bool fireVisible() const { return view.sees(registry.get(fire).guid); }
    bool menuOpen() const { return talking; }
    bool stoked;

    bool targetable(PackedGuid guid) const
    {
        const h = registry.find(guid);
        return h == observer || (guid in actorIndex && view.sees(guid));
    }

    string targetName(PackedGuid guid) const
    {
        if (guid == PackedGuid.init) return "none";
        if (auto i = guid in actorIndex) return registry.get(actors[*i].handle).creature.name;
        return "self";
    }

    Drop loot(PackedGuid guid) const
    {
        auto i = guid in actorIndex;
        if (!ready || !alive || !i || !view.sees(guid)) return Drop.init;
        auto actor = &actors[*i];
        if (actor.enemy.phase != Phase.corpse ||
            distanceSquared(registry.get(observer).position, registry.get(actor.handle).position) > 25)
            return Drop.init;
        return actor.enemy.pending;
    }

    bool collect(PackedGuid guid)
    {
        if (!loot(guid).count) return false;
        return progress.take(registry.get(observer).guid.low, actors[actorIndex[guid]].enemy.pending);
    }

    bool inReach() const
    {
        const npc = registry.get(keeper.handle);
        return alive && view.sees(npc.guid) &&
            distanceSquared(registry.get(observer).position, npc.position) <= 25;
    }

    void relocate(const Player player)
    {
        registry.move(observer, coordinates(player));
        refresh();
    }

    void beginTalk()
    {
        assert(inReach);
        talking = true;
        if (keeper.brain.remaining)
            changes.put(WorldEvent(Action.stop, registry.get(keeper.handle), ++keeper.spline));
        keeper.brain.pause();
    }

    void endTalk() { talking = false; }

    private void sendLeg(ref Actor actor, Entity item)
    {
        changes.put(WorldEvent(Action.walk, item, ++actor.spline,
            actor.brain.remaining * stepMs, actor.brain.destination));
    }

    private void refresh()
    {
        view.refresh(registry, observer,
            (guid) { changes.put(WorldEvent(Action.hide, Entity(guid))); },
            (item)
            {
                auto event = WorldEvent(Action.show, item);
                if (auto i = item.guid in actorIndex)
                {
                    auto actor = &actors[*i];
                    event.hostile = actor.hostile;
                    event.after = actor.enemy.snapshot(combat, item.guid);
                    event.lootable = actor.enemy.pending.count != 0;
                }
                changes.put(event);
                // A returning observer gets the current position and the
                // remainder of a leg, even after a long time out of range.
                if (item.kind == Kind.creature)
                {
                    auto actor = &actors[actorIndex[item.guid]];
                    if (actor.brain.remaining) sendLeg(*actor, item);
                }
            });
    }

    void advance(Duration delta, long now = 0)
    {
        if (now) epoch = now;
        // Bound catch-up after a stall. Neither socket can starve the clock.
        clock.update(min(delta, 5 * step));
        while (clock.consume())
            if (ready) tick();
    }

    private void updateEnemy(ref Actor actor, Position eye, bool disengage = false)
    {
        auto item = registry.get(actor.handle);
        const before = actor.enemy.snapshot(combat, item.guid);
        auto maximum = cast(int)item.creature.health;
        const remaining = actor.brain.remaining;
        const goal = actor.brain.destination;
        if (disengage)
            actor.enemy.evade(combat, item.guid, actor.brain, item.position, *actor.spawn, maximum);
        else
            actor.enemy.tick(combat, registry.get(observer).guid, item.guid, actor.brain, item.position, eye,
                *actor.spawn, maximum, progress.level - item.creature.level, view.sees(item.guid), epoch);
        registry.move(actor.handle, item.position);
        if (view.sees(item.guid))
        {
            if (actor.brain.remaining && (!remaining || goal != actor.brain.destination))
                sendLeg(actor, item);
            else if (remaining > 1 && !actor.brain.remaining)
                changes.put(WorldEvent(Action.stop, item, ++actor.spline));
        }
        publishCombat(actor, before);
    }

    private void tick()
    {
        const eye = registry.get(observer).position;
        const hp = health;
        combat.advance();
        publishHealth(hp);
        foreach (ref actor; actors)
        {
            if (!actor.hostile) continue;
            updateEnemy(actor, eye);
            if (hp && !alive)
            {
                stopAttack();
                foreach (ref other; actors)
                    if (other.enemy.engaged) updateEnemy(other, eye, true);
                break;
            }
        }
        foreach (ref actor; actors)
        {
            if (actor.hostile || (talking && &actor == keeper)) continue;
            auto item = registry.get(actor.handle);
            const motion = actor.brain.tick(item.position, eye);
            if (motion == Motion.idle) continue;
            registry.move(actor.handle, item.position);
            if (motion == Motion.started && view.sees(item.guid)) sendLeg(actor, item);
        }
        refresh();
    }
}

unittest
{
    Player p;
    auto route = [keeperSpawn.home] ~ keeperSpawn.waypoints;
    auto rowan = keeperSpawn.guid(p.realm);
    auto scene = new Scene(p);
    auto events = scene.take();
    assert(events.length == 1 + spawns.length && events[0].entity.kind == Kind.campfire &&
        events[1].entity.guid == rowan);
    assert(scene.targetable(rowan) && scene.inReach);
    scene.loaded();
    scene.advance(49.msecs);
    assert(scene.untilNextTick == 1.msecs);
    scene.advance(1.msecs);
    foreach (i; 0 .. 39) scene.advance(step);
    events = scene.take();
    assert(events.length == 1 && events[0].action == Action.walk);
    foreach (i; 0 .. 10) scene.advance(step);
    scene.beginTalk();
    auto paused = scene.registry.get(scene.keeper.handle).position;
    assert(paused[1] > route[0][1] && paused[1] < route[1][1]);
    assert(scene.take()[0].action == Action.stop);
    foreach (i; 0 .. 150) scene.advance(step);
    events = scene.take();
    assert(events.length && scene.registry.get(scene.keeper.handle).position == paused);
    foreach (e; events) assert(e.entity.creature.entry == scoutEntry);
    scene.endTalk();
    foreach (i; 0 .. 20) scene.advance(step);
    events = scene.take();
    assert(events.length && events[$-1].action == Action.walk &&
        distanceSquared(events[$-1].entity.position, paused) == 0 && events[$-1].destination == route[1]);

    auto far = p;
    far.x -= 100;
    scene.relocate(far);
    assert(!scene.inReach && !scene.fireVisible && !scene.targetable(rowan));
    events = scene.take();
    assert(events.length == 1 + spawns.length);
    foreach (e; events) assert(e.action == Action.hide);
    foreach (i; 0 .. 5) scene.advance(step);
    assert(!scene.take().length);
    scene.relocate(p);
    events = scene.take();
    assert(events.length >= 2 + spawns.length && events[1].entity.position != paused &&
        events[2].action == Action.walk && events[2].entity.position == events[1].entity.position);
    uint legs;
    foreach (i; 0 .. 400)
    {
        scene.advance(step);
        foreach (event; scene.take())
        {
            if (event.entity.guid != rowan) continue;
            assert(event.action == Action.walk && event.destination == route[(legs + 2) % route.length]);
            ++legs;
        }
    }
    assert(legs >= 3);
}

unittest
{
    Player p;
    auto scene = new Scene(p);
    auto initial = scene.take();
    auto first = initial[2].entity;
    auto second = initial[3].entity;
    assert(first.creature is second.creature && first.guid != second.guid);
    assert(scene.targetable(first.guid) && scene.targetable(second.guid));
    auto fake = first.guid;
    fake.low += 100;
    assert(!scene.targetable(fake));

    // Approach just one guard while the loading screen is still up.
    p.x = first.position[0] - 5;
    p.y = first.position[1];
    p.z = first.position[2];
    scene.relocate(p);
    scene.advance(step);
    assert(!scene.take().length);
    scene.loaded();
    scene.advance(step);
    auto legs = scene.take();
    assert(legs.length == 1 && legs[0].entity.guid == first.guid && legs[0].spline == 1);
    auto far = p;
    far.x -= 100;
    scene.relocate(far);
    scene.take();
    assert(!scene.targetable(first.guid) && !scene.targetable(second.guid));
    foreach (i; 0 .. 5) scene.advance(step);
    assert(!scene.take().length);
    scene.relocate(p);
    auto events = scene.take();
    uint resumes;
    foreach (i, event; events)
    {
        if (event.action != Action.walk) continue;
        ++resumes;
        assert(i && events[i-1].action == Action.show && events[i-1].entity == event.entity);
        assert(event.entity.guid == first.guid && event.spline == 2);
        assert(event.durationMs == legs[0].durationMs - 5 * stepMs);
    }
    assert(resumes == 1);
}

unittest
{
    Player p;
    auto scene = new Scene(p);
    auto enemy = raiderSpawn.guid(p.realm);
    scene.take();
    assert(!scene.attack(enemy)); // map still loading
    scene.loaded();
    assert(!scene.attack(keeperSpawn.guid(p.realm)));
    auto nearby = p;
    nearby.x = raiderSpawn.home[0] - 3;
    nearby.z = raiderSpawn.home[2];
    scene.relocate(nearby);
    assert(scene.attack(enemy));
    foreach (i; 0 .. 121) scene.advance(step);
    assert(scene.actors[scene.actorIndex[enemy]].enemy.hp == 0 && !scene.attack(enemy) && scene.loot(enemy).count);
    scene.take();

    // A returning observer sees a corpse, then no object, then one live spawn.
    auto far = p;
    far.x -= 100;
    scene.relocate(far);
    scene.take();
    assert(!scene.targetable(enemy));
    scene.relocate(p);
    bool corpseSeen;
    foreach (event; scene.take())
        if (event.action == Action.show && event.entity.guid == enemy)
            corpseSeen = event.after.enemyHP == 0;
    assert(corpseSeen && !scene.loot(enemy).count);
    foreach (i; 0 .. 300) scene.advance(step);
    assert(!scene.targetable(enemy) && !scene.attack(enemy));
    uint hides;
    foreach (event; scene.take())
        if (event.action == Action.hide && event.entity.guid == enemy) ++hides;
    assert(hides == 1);
    scene.relocate(far);
    scene.relocate(p);
    foreach (event; scene.take()) assert(event.entity.guid != enemy);
    foreach (i; 0 .. 100) scene.advance(step);
    uint shows;
    foreach (event; scene.take())
        if (event.action == Action.show && event.entity.guid == enemy)
        {
            assert(event.after.enemyHP == event.entity.creature.health);
            ++shows;
        }
    assert(shows == 1 && scene.attack(enemy));
    scene.relocate(far);
    scene.advance(step);
    assert(!scene.combat.target.low && !scene.attack(enemy));
}

unittest
{
    // One observer, two opponents. The player's swing delay survives changing
    // targets. Each enemy owns a separate threat list, attack and respawn.
    Player p;
    p.x = -8939.65f;
    p.y = -127.99f;
    p.z = 82.4f;
    auto scene = new Scene(p);
    auto a = raiderSpawn.guid(p.realm);
    auto b = spawns[6].guid(p.realm);
    auto left = &scene.actors[scene.actorIndex[a]].enemy;
    auto right = &scene.actors[scene.actorIndex[b]].enemy;
    auto observer = scene.registry.get(scene.observer).guid;
    scene.equip(GearStats(2,8,4));
    scene.loaded();
    foreach (i; 0 .. 20) scene.advance(step, 1000);
    assert(left.engaged && right.engaged && scene.combat.opponents == 2);
    assert(scene.attack(a));
    scene.advance(step, 1001);
    assert(left.hp == 20 && right.hp == 40 && left.threat.get(observer) == 21);
    assert(scene.attack(b));
    foreach (i; 0 .. 39) scene.advance(step, 1002);
    assert(left.hp == 20 && right.hp == 40 && scene.health == 76);
    scene.advance(step, 1003);
    assert(right.hp == 20 && right.threat.get(observer) == 21);
    foreach (i; 0 .. 40) scene.advance(step, 1005);
    assert(scene.inCombat && scene.combat.opponents == 1 && scene.loot(b).count == 2);
    assert(!scene.attack(b) && scene.attack(a));
    foreach (i; 0 .. 40) scene.advance(step, 1007);
    assert(!scene.inCombat && scene.loot(a).count == 2 && scene.progress.level == 2);
    const deaths = scene.respawns();
    assert(deaths.length == 2 && deaths[0].readyAt == 1027 && deaths[1].readyAt == 1025);
    assert(scene.collect(a) && !scene.collect(a) && scene.loot(b).count == 2);
    assert(deaths[0].pending.count == 2); // checkpoint snapshot can't alias mutable state
    foreach (i; 0 .. 260) scene.advance(step);
    assert(left.phase == Phase.corpse && right.phase == Phase.hidden && !scene.collect(b));
    foreach (i; 0 .. 100) scene.advance(step);
    assert(left.phase == Phase.hidden && right.phase == Phase.idle);
    foreach (i; 0 .. 100) scene.advance(step);
    assert(!scene.respawns.length && !scene.inCombat && left.hp == 40 && right.hp == 40);
    assert(scene.attack(a));
    scene.advance(step);
    assert(left.engaged && !right.engaged);
}

unittest
{
    Player p;
    auto scene = new Scene(p);
    auto guid = raiderSpawn.guid(p.realm);
    auto actor = &scene.actors[scene.actorIndex[guid]];
    scene.loaded();
    scene.take();
    auto near = p;
    near.x += 7;
    scene.relocate(near);
    assert(scene.attack(guid));
    scene.advance(step);
    assert(actor.enemy.phase == Phase.pursuit && actor.brain.remaining);
    foreach (i; 0 .. 20) scene.advance(step);
    assert(actor.enemy.hp == 30 && actor.enemy.phase == Phase.melee);
    assert(distanceSquared(scene.registry.get(actor.handle).position, raiderSpawn.home) > 4);
    scene.relocate(p);
    scene.advance(step);
    assert(actor.enemy.phase == Phase.evade && actor.enemy.hp == 40 && !scene.inCombat);
    assert(!scene.attack(guid) && !scene.combat.target.low);
    foreach (i; 0 .. 30) scene.advance(step);
    assert(actor.enemy.phase == Phase.idle && scene.registry.get(actor.handle).position == raiderSpawn.home);
    assert(!scene.progress.xp && !scene.respawns.length);
    // Let a new pull finish the player. Evade clears all active attackers.
    scene.relocate(near);
    foreach (i; 0 .. 281) scene.advance(step);
    assert(!scene.alive && !scene.inCombat && !scene.heal(30) && !scene.attack(guid));
    foreach (i; 0 .. 150) scene.advance(step);
    assert(scene.health == 100 && !scene.inCombat && actor.enemy.phase == Phase.idle);
}

unittest
{
    // An unusually slow client can finish loading after the corpse expired.
    Player p;
    auto guid = raiderSpawn.guid(p.realm);
    p.respawns = [Respawn(7, 120, Drop(2589,2,1000), raiderSpawn.home)].idup;
    auto scene = new Scene(p, Catalog.init, 105);
    scene.take();
    scene.loaded();
    scene.advance(step, 130);
    assert(!scene.targetable(guid));
    scene.advance(step, 130);
    assert(scene.targetable(guid) && !scene.respawns.length && !scene.progress.xp);
}
