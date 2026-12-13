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
import retail.world.core.spawner;
import retail.world.core.terrain : projectSpawn;
import retail.world.core.registry;
import std.algorithm : min, sort;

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
    private Handle observer;
    private ushort realm;
    private Handle[] objects;
    private Respawn[uint] dormant;
    private Position lastScan;
    private ulong revision;
    private uint sweep, simulatedTicks;
    private bool scanned;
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
    // Look up the current slot after any grow or swap of the active array.
    private Actor* keeper()
    {
        auto slot = keeperSpawn.guid(realm) in actorIndex;
        return slot ? &actors[*slot] : null;
    }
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
        realm = player.realm;
        if (!catalog.index) catalog.index = new SpawnIndex(catalog.placements, catalog.objects);
        clock.interval = step;
        registry = new Registry;
        observer = registry.add(Entity(PackedGuid(player.id, player.guidHigh), Kind.player, coordinates(player)));
        foreach (ref saved; player.respawns)
        {
            auto i = catalog.index.creature(saved.id);
            if (i == size_t.max || saved.readyAt <= now) continue;
            auto definition = &catalog.placements[i];
            if (definition.behavior != Behavior.hostile) continue;
            Respawn record = saved;
            record.readyAt = min(saved.readyAt, now + definition.respawnSeconds);
            dormant[saved.id] = record;
        }
        activate(coordinates(player));
        refresh();
    }

    private void logSpawn(string action, Entity item, long deadline = 0)
    {
        if (!catalog.trace) return;
        import std.stdio : stderr;
        stderr.writefln("Population %s kind=%s spawn=%s x=%.3f y=%.3f deadline=%s creatures=%s objects=%s",
            action, item.kind, item.guid.low, item.position[0], item.position[1], deadline,
            actors.length, objects.length);
    }

    private void activate(Position eye)
    {
        const generation = catalog.terrain ? catalog.terrain.revision : 0;
        if (scanned && revision == generation && separationSquared(eye,lastScan) < 4) return;
        scanned = true;
        lastScan = eye;
        revision = generation;
        auto nearby = catalog.index.nearby(eye);
        foreach (i; nearby.objects)
        {
            auto obj = &catalog.objects[i];
            auto guid = obj.guid(realm);
            if (registry.find(guid) != Handle.init ||
                separationSquared(eye,obj.position) > activationRadius^^2) continue;
            Position pos = obj.position;
            if (!projectSpawn(pos,catalog.terrain)) continue;
            auto item = Entity(guid,Kind.campfire,pos,null,false,obj);
            objects ~= registry.add(item);
            logSpawn("activate",item);
        }
        foreach (i; nearby.creatures)
        {
            auto spawn = &catalog.placements[i];
            auto guid = spawn.guid(realm);
            if (guid in actorIndex || separationSquared(eye,spawn.home) > activationRadius^^2) continue;
            if (catalog.terrain)
            {
                Spawn local = *spawn;
                if (!projectSpawn(local.home,catalog.terrain)) continue;
                // The brain projects each waypoint through Terrain.route when
                // starting the leg. Its destination tile can arrive later.
                spawn = [local].idup.ptr;
            }
            auto item = Entity(guid, Kind.creature, spawn.home, catalog.find(spawn.entry));
            auto actor = Actor(Handle.init, Brain(spawn, catalog.terrain), 0, spawn);
            if (actor.hostile)
            {
                auto maximum = cast(int)item.creature.health;
                actor.enemy = Enemy(maximum, 0, 0, Drop.init);
                if (auto saved = spawn.id in dormant)
                {
                    if (saved.readyAt > epoch)
                    {
                        auto seconds = cast(uint)(saved.readyAt - epoch);
                        actor.enemy = Enemy(maximum, seconds, saved.readyAt, saved.pending);
                        item.hidden = actor.enemy.phase == Phase.hidden;
                        if (!item.hidden)
                        {
                            item.position = saved.position;
                            if (!projectSpawn(item.position,catalog.terrain)) continue;
                        }
                    }
                    dormant.remove(spawn.id);
                }
            }
            actor.handle = registry.add(item);
            actorIndex[guid] = actors.length;
            actors ~= actor;
            logSpawn("activate",item,actor.enemy.readyAt);
        }
    }

    private Respawn death(const ref Actor actor) const
    {
        return Respawn(actor.spawn.id, actor.enemy.readyAt, actor.enemy.pending, registry.get(actor.handle).position);
    }

    private void retire(Position eye)
    {
        // Keep the live arrays dense. Registry handles carry generations, so
        // a reused slot can never satisfy a stale view or interaction.
        foreach_reverse (i; 0 .. objects.length)
        {
            auto item = registry.get(objects[i]);
            if (separationSquared(eye,item.position) <= retirementRadius^^2) continue;
            registry.remove(objects[i]);
            objects[i] = objects[$-1];
            objects.length--;
            logSpawn("retire",item);
        }
        foreach_reverse (i; 0 .. actors.length)
        {
            auto actor = &actors[i];
            if (actor.enemy.engaged || separationSquared(eye,actor.spawn.home) <= retirementRadius^^2) continue;
            auto item = registry.get(actor.handle);
            if (view.sees(item.guid) || combat.target == item.guid ||
                separationSquared(eye,item.position) <= retirementRadius^^2) continue;
            const deadline = actor.enemy.readyAt;
            if (deadline > epoch) dormant[actor.spawn.id] = death(*actor);
            registry.remove(actor.handle);
            actorIndex.remove(item.guid);
            if (i != actors.length-1)
            {
                actors[i] = actors[$-1];
                actorIndex[actors[i].spawn.guid(realm)] = i;
            }
            actors[$-1] = Actor.init;
            actors.length--;
            logSpawn("retire",item,deadline);
        }
        foreach (id; dormant.keys)
            if (dormant[id].readyAt <= epoch)
            {
                dormant.remove(id);
                scanned = false; // retry a home if its corpse had no floor
            }
    }

    immutable(Respawn)[] respawns() const
    {
        Respawn[] result;
        foreach (ref saved; dormant)
            if (saved.readyAt > epoch) result ~= saved;
        foreach (ref actor; actors)
            if (actor.enemy.readyAt) result ~= death(actor);
        // Keep checkpoint comparisons stable across retirement and slot reuse.
        result.sort!"a.id < b.id"();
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
        if (!actor.hostile || !actor.enemy.targetable ||
            !actor.brain.canSee(registry.get(actor.handle).position, registry.get(observer).position))
            return false;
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
    bool fireVisible() const { return view.sees(catalog.fire.guid(realm)); }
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

    private bool reachable(Position pos) const
    {
        const eye = registry.get(observer).position;
        return distanceSquared(eye,pos) <= 25 && (!catalog.terrain || catalog.terrain.visible(eye,pos));
    }

    Drop loot(PackedGuid guid) const
    {
        auto i = guid in actorIndex;
        if (!ready || !alive || !i || !view.sees(guid)) return Drop.init;
        auto actor = &actors[*i];
        if (actor.enemy.phase != Phase.corpse ||
            !reachable(registry.get(actor.handle).position))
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
        auto slot = keeperSpawn.guid(realm) in actorIndex;
        if (!slot) return false;
        const npc = registry.get(actors[*slot].handle);
        return alive && view.sees(npc.guid) &&
            reachable(npc.position);
    }

    void relocate(const Player player)
    {
        registry.move(observer, coordinates(player));
        activate(coordinates(player));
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
        if (now)
        {
            epoch = now;
            simulatedTicks = 0;
        }
        // Bound catch-up after a stall. Neither socket can starve the clock.
        clock.update(min(delta, 5 * step));
        while (clock.consume())
        {
            if (!ready) continue;
            // Offline simulations without an external clock still age remote deaths.
            if (!now && ++simulatedTicks == ticksPerSecond)
            {
                simulatedTicks = 0;
                ++epoch;
            }
            tick();
        }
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
        activate(eye);
        if (++sweep == ticksPerSecond)
        {
            sweep = 0;
            retire(eye);
        }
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
            if (!view.sees(item.guid)) continue;
            if (motion == Motion.started) sendLeg(actor, item);
            if (motion == Motion.blocked) changes.put(WorldEvent(Action.stop, item, ++actor.spline));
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

unittest
{
    // Crossing several cells must discard AI, retain loot and deadlines, and
    // restore one copy of each entity, even when the old slots are recycled.
    Player p;
    Catalog content;
    auto far = p;
    far.x -= 200;
    Spawn guard = spawns[1];
    guard.id = 42;
    guard.home = coordinates(far);
    Campfire other;
    other.id = 43;
    other.position = guard.home;
    content.placements = (spawns[] ~ guard).idup;
    content.objects = [Campfire.init,other].idup;
    auto enemy = raiderSpawn.guid(p.realm);
    p.x = raiderSpawn.home[0] - 3;
    p.z = raiderSpawn.home[2];
    auto scene = new Scene(p,content,1000);
    scene.loaded();
    assert(scene.actors.length == spawns.length && scene.objects.length == 1);
    assert(scene.attack(enemy));
    foreach (i; 0 .. 121) scene.advance(step,1000+i/20);
    assert(scene.loot(enemy).count == 2);
    auto saved = scene.respawns();
    assert(saved.length == 1 && saved[0].readyAt == 1026);
    scene.take();
    scene.relocate(far);
    foreach (i; 0 .. 20) scene.advance(step,1007);
    assert(scene.actors.length == 1 && scene.objects.length == 1);
    assert(!scene.keeper && !scene.fireVisible && !scene.inReach && !scene.attack(enemy));
    assert(scene.targetable(guard.guid(p.realm)) && scene.view.sees(other.guid(p.realm)));
    assert(scene.respawns() == saved && !scene.collect(enemy));
    scene.relocate(p);
    assert(scene.loot(enemy).count == 2 && scene.collect(enemy) && !scene.collect(enemy));
    scene.relocate(far);
    foreach (i; 0 .. 20) scene.advance(step,1009);
    far.respawns = scene.respawns();
    assert(far.respawns.length == 1 && !far.respawns[0].pending.count);
    scene = new Scene(far,content,1010);
    scene.loaded();
    assert(scene.respawns() == far.respawns);
    scene.relocate(p);
    assert(!scene.collect(enemy) && !scene.attack(enemy) && scene.targetable(enemy));
    scene.relocate(far);
    foreach (i; 0 .. 20) scene.advance(step,1011);
    scene.relocate(p);
    scene.advance(step,1022);
    assert(!scene.targetable(enemy));
    scene.relocate(far);
    foreach (i; 0 .. 20) scene.advance(step,1028);
    assert(!scene.respawns.length);
    scene.relocate(p);
    assert(scene.targetable(enemy) && scene.attack(enemy));
}

unittest
{
    // Loading a neighbor wakes a stationary observer's missing population.
    import retail.world.core.terrain : Terrain, TileData, TileId;
    Player p;
    p.x = -1; p.y = -2; p.z = 4;
    Spawn guard = spawns[1];
    guard.home = [2,-2,99,0];
    guard.behavior = Behavior.stationary;
    Catalog content;
    content.placements = [guard].idup;
    content.terrain = new Terrain;
    auto scene = new Scene(p,content);
    scene.loaded();
    assert(!scene.actors.length && !scene.take().length);
    auto tile = new TileData(TileId(32,31));
    tile.chunks[240].z[] = 4;
    content.terrain.tiles[tile.id] = tile;
    ++content.terrain.revision;
    scene.advance(step);
    auto events = scene.take();
    assert(events.length == 1 && events[0].entity.position[2] == 4);
    p.x = 57;
    scene.relocate(p);
    foreach (i; 0 .. 20) scene.advance(step);
    assert(scene.actors.length == 1); // retained outside activation range
    p.x = 70;
    scene.relocate(p);
    foreach (i; 0 .. 20) scene.advance(step);
    assert(!scene.actors.length);
}
