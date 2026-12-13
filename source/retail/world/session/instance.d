/// One authenticated realm and its one-use loopback instance connection.
module retail.world.session.instance;

import core.time : seconds, MonoTime;
import std.bitmanip : littleEndianToNative, nativeToLittleEndian;
import std.datetime.systime : Clock;
import std.exception : enforce;
import retail.protocol.objects : createCampfire, resizeCampfire, outOfRange;
import retail.database.checkpoint : Checkpoints;
import retail.world.core.scene : Scene, Action, WorldEvent;
import retail.creatures : Catalog;
import retail.protocol.combat;
import retail.rewards : Progress, Drop, threshold, firstSlot, Bag, Stack, bagSize;
import retail.protocol.gear;
import retail.protocol.rewards;
import retail.world.core.registry : Kind;
import retail.protocol.keeper;
import retail.protocol.charscreen : readGuid;
import retail.protocol.fields.generator : PackedGuid;
import retail.protocol.movement : readMove, correction;
import retail.world.session.movement : Movement, Decision;
import std.socket;
import std.stdio : stderr;
import retail.bytes : ByteReader, ByteWriter;
import retail.clientversion : expansion, realmAddress;
import retail.crypto.random : secureRandom;
import retail.crypto.realm : SessionKey;
import retail.net.socketio : deadlines, listenLocal;
import retail.protocol.auth : Realm, continueSession;
import retail.protocol.charscreen : Player, spawn, readPlayerGuid, writeGuid, warriorSpec;
import retail.protocol.self : initialFields, createSelf, updateSelf;
import retail.protocol.fields.v70961 : SelfFields;
import retail.protocol.framing : Channel, Message;
import retail.world.session.opcodes;
import retail.world.session.selection : loadingScreen, selectionRequest;

private ubyte[] redirect(ulong route, ushort port)
{
    ByteWriter w;
    w.put(1u); // one endpoint
    w.put(17u); // first world attempt
    w.put!ubyte(1); // instance
    w.put(route);
    w.put(realmAddress);
    w.put(0u);
    w.putBytes([ubyte(1), 127, 0, 0, 1]); // IPv4
    w.put(port);
    w.putBytes([ubyte(0), 0, 0, 8, 0]); // lengths 0, 1 (empty C string), 0
    w.pad(8); // no proxy lifetime
    return w.release();
}

private ubyte[] featureStatus()
{
    ByteWriter w;
    w.put!ubyte(0);
    w.put(1u); // local realm
    w.put(1);
    w.pad(5 * 4); // no recruit program
    w.put(60u); // store poll interval
    w.put(0u);
    w.pad(22 * 4); // no quick join
    w.put!ubyte(128); // disable toasts
    w.pad(16); // balance and club timing
    w.pad(5); // no squelch, empty account and guild
    w.pad(6 * 4); // age restriction, content, modes, rules and season
    w.put!short(50); // max GUID lookups per request
    w.put!short(0);
    w.put(10u); // negative lookup cache
    w.put(0u); // PvP override
    foreach (value; [60, 10, 1, 1, 10, 1, 10]) w.put(value); // chat throttle budgets
    w.pad(12); // addon profiling thresholds
    w.pad(8); // 59 feature, optional field and length bits
    return w.release();
}

// This state belongs to one instance, never to the account or the next login.
private struct FieldSession
{
    SelfFields sent;
    private uint demoSteps;
    private uint menuId;
    Scene scene;
    ref Progress progress() { return scene.progress; }
    private PackedGuid opened, lootOwner;
    private PackedGuid[32] recentUses;
    private uint useSequence;
    private long nextFood;

    this(const Player player, bool demo, Catalog content)
    {
        scene = new Scene(player, content, Clock.currTime.toUnixTime());
        sent = initialFields(player);
        if (demo)
        {
            demoSteps = 2;
            sent.active.knownTitles.replace([2UL]);
            sent.active.dailyQuestsCompleted.replace([11525, 11523]);
        }
    }

    void publish(ref Channel world, const Player player, const ref SelfFields next, bool trace)
    {
        auto body = updateSelf(player, sent, next);
        if (!body.length) return;
        world.send(updateObject, body);
        sent = next;
        if (trace) stderr.writefln("Sent self VALUES body=%s health=%s xp=%s titleWords=%s dailyQuests=%s",
            body.length, sent.unit.health, sent.active.xp, sent.active.knownTitles.items.length,
            sent.active.dailyQuestsCompleted.items.length);
    }

    private void renderCombat(ref Channel world, const Player player, WorldEvent event, bool trace)
    {
        const self = PackedGuid(player.id, player.guidHigh);
        const enemy = event.entity.guid;
        const old = event.before;
        const now = event.after;
        const killed = old.enemyHP > 0 && !now.enemyHP;
        const gained = event.gained;
        if (killed && trace) stderr.writefln("Reward spawn=%s gained=%s level=%s xp=%s loot=%s",
            enemy.low, gained, progress.level, progress.xp, event.lootable);
        if (opened.low && (now.absent && lootOwner == enemy || !now.playerHP)) release(world);
        if (now.attacking && !old.attacking) world.send(attackStart, startMelee(self, enemy));
        if (now.engaged && !old.engaged) world.send(attackStart, startMelee(enemy, self));
        if (old.enemyHP > now.enemyHP)
            world.send(attackerState, meleeHit(self, enemy, old.enemyHP - now.enemyHP, !now.enemyHP));
        if (old.playerHP > now.playerHP)
            world.send(attackerState, meleeHit(enemy, self, old.playerHP - now.playerHP, !now.playerHP));

        if (killed || old.inCombat != now.inCombat || old.playerHP != now.playerHP)
        {
            demoSteps = 0; // combat takes ownership of health even in the optional field probe
            auto next = sent;
            setVitals(next.unit, now.playerHP, now.inCombat);
            next.unit.level = next.unit.effectiveLevel = progress.level;
            next.active.xp = progress.xp;
            next.active.nextLevelXP = threshold(progress.level);
            publish(world, player, next, false);
        }
        if (event.enemyVisible && (old.engaged != now.engaged || old.enemyHP != now.enemyHP))
        {
            auto delta = creatureVitals(player, enemy, old.enemyHP, old.engaged, now.enemyHP, now.engaged);
            if (delta.length) world.send(updateObject, delta);
        }
        if (killed)
        {
            if (gained) world.send(logXpGain, xpGain(enemy, gained));
            if (event.leveled) world.send(levelUpInfo, levelInfo(progress.level));
            if (event.lootable && event.enemyVisible) world.send(updateObject, lootFlag(player, enemy, true));
        }
        if (!now.attacking && old.attacking) world.send(attackStop, stopMelee(self, enemy, !now.playerHP));
        if (!now.engaged && old.engaged) world.send(attackStop, stopMelee(enemy, self, !now.enemyHP));
        if (trace) stderr.writefln("Combat spawn=%s phase=%s player=%s hp=%s attacking=%s engaged=%s inCombat=%s",
            enemy.low, now.phase, now.playerHP, now.enemyHP, now.attacking, now.engaged, now.inCombat);
    }

    void render(ref Channel world, const Player player, bool trace)
    {
        foreach (event; scene.take())
        {
            const item = event.entity;
            final switch (event.action)
            {
                case Action.combat:
                    renderCombat(world, player, event, trace);
                    break;
                case Action.show:
                    bool enemy = event.hostile;
                    auto body = item.kind == Kind.creature
                        ? createCreature(player, cast(uint)serverMs(), item.guid, item.position, *item.creature,
                            enemy ? event.after.enemyHP : item.creature.health, enemy && event.after.engaged,
                            event.lootable)
                        : createCampfire(player, item.position, scene.stoked && item.object.id == 2, *item.object);
                    world.send(updateObject, body);
                    if (trace) stderr.writefln("Visible %s CREATE body=%s x=%.3f y=%.3f z=%.3f spawn=%s",
                        item.kind, body.length, item.position[0], item.position[1], item.position[2], item.guid.low);
                    break;
                case Action.hide:
                    if (sent.unit.target == item.guid)
                    {
                        auto next = sent;
                        next.unit.target = PackedGuid.init;
                        publish(world, player, next, false);
                        if (trace) stderr.writeln("Cleared out-of-range target");
                    }
                    world.send(updateObject, outOfRange(player, item.guid));
                    if (trace) stderr.writefln("Hidden guid=%s", item.guid.low);
                    break;
                case Action.walk:
                case Action.stop:
                    world.send(monsterMove, monsterMovement(item.guid, event.spline,
                        item.position, event.destination, event.durationMs));
                    auto end = event.action == Action.stop ? item.position : event.destination;
                    if (trace) stderr.writefln("%s spawn=%s %s id=%s ms=%s x=%.3f y=%.3f z=%.3f to=(%.3f,%.3f,%.3f)",
                        item.creature.name, item.guid.low, event.action, event.spline, event.durationMs,
                        item.position[0], item.position[1], item.position[2],
                        end[0], end[1], end[2]);
                    break;
            }
        }
    }

    private void release(ref Channel world)
    {
        world.send(lootClosed, closeLoot(lootOwner, opened));
        opened = lootOwner = PackedGuid.init;
    }

    private void added(ref Channel world, const Player player, const ref Bag before)
    {
        foreach (i, stack; progress.bag.slots)
        {
            auto old = before.slots[i];
            if (stack == old) continue;
            world.send(updateObject, old.id ? updateStack(player, old, stack) : createItem(player, stack));
        }
        auto next = sent;
        projectBag(next, player, progress.bag);
        publish(world, player, next, false);
        foreach (i, stack; progress.bag.slots)
        {
            auto old = before.slots[i];
            if (stack == old) continue;
            world.send(itemPushResult, itemReceipt(player, stack, old.id ? -1 : cast(int)(firstSlot+i),
                stack.count - old.count, progress.bag.total(stack.entry)));
        }
    }

    private void useSupply(ref ByteReader r, ref Channel world, const Player player, bool trace)
    {
        auto use = readUse(r, player);
        const slot = Bag.index(use.slot);
        auto now = serverMs();
        const epoch = Clock.currTime.toUnixTime();
        int failure = 215; // unsupported or unavailable
        if (trace) stderr.writefln("Use request container=%s slot=%s spell=%s simple=%s remaining=%s",
            use.container, use.slot, use.spell, use.simple, r.remaining);
        if (use.simple && use.container == 255 && slot < bagSize && scene.alive && use.castId != PackedGuid.init)
        {
            auto stack = &progress.bag.slots[slot];
            auto spec = progress.bag.info(stack.entry);
            if (stack.id && itemGuid(player, *stack) == use.item && spec.healing > 0 &&
                use.spell == spec.spell && (spec.entry != 117 || !scene.inCombat))
            {
                import std.algorithm : canFind;
                const waiting = spec.entry == 118 ? progress.potionRemaining(epoch) != 0 : now < nextFood;
                if (waiting || recentUses[].canFind(use.castId)) failure = 91;
                else if (!scene.heal(spec.healing)) failure = 2;
                else
                {
                    use.spell = spec.spell;
                    auto old = *stack;
                    if (!--stack.count) *stack = Stack.init;
                    recentUses[useSequence % recentUses.length] = use.castId;
                    auto castId = PackedGuid(++useSequence, (47UL << 58) | (ulong(player.realm) << 42) | (ulong(use.spell) << 6));
                    if (spec.entry == 118) progress.potionReadyAt = epoch + 300;
                    else nextFood = now + 1000;
                    world.send(spellPrepare, prepareUse(use, castId));
                    world.send(spellGo, completeUse(player, use, castId, cast(uint)now));
                    render(world, player, trace);
                    if (stack.id) world.send(updateObject, updateStack(player, old, *stack));
                    else
                    {
                        auto next = sent;
                        projectBag(next, player, progress.bag);
                        publish(world, player, next, false);
                        world.send(updateObject, outOfRange(player, use.item, true));
                    }
                    if (trace) stderr.writefln("Consumed entry=%s remaining=%s hp=%s", spec.entry, stack.count, scene.health);
                    return;
                }
            }
        }
        world.send(castFailed, rejectUse(use, failure));
        if (trace) stderr.writefln("Use rejected reason=%s", failure);
    }

    void inventory(uint op, ref ByteReader r, ref Channel world, const Player player, bool trace)
    {
        const enemy = lootOwner;
        if (op == useItem) return useSupply(r, world, player, trace);
        if (op == swapItem || op == swapInvItem || op == autoEquip || op == autoEquipSlot || op == autoStoreBag)
        {
            auto staged = progress.bag;
            if (!scene.alive || !readInventory(op, r, player, staged))
            {
                world.send(inventoryError, inventoryFailure(3));
                return;
            }
            if (scene.inCombat && staged.slots[bagSize..$] != progress.bag.slots[bagSize..$])
            {
                world.send(inventoryError, inventoryFailure(61));
                return;
            }
            progress.bag = staged;
            auto stats = staged.stats;
            scene.equip(stats);
            auto next = sent;
            projectBag(next, player, staged);
            publish(world, player, next, false);
            if (trace) stderr.writefln("Inventory strength=%s armor=%s outgoing=%s incoming=%s",
                stats.strength, stats.armor, stats.outgoing, stats.incoming);
            return;
        }
        if (op == lootUnit)
        {
            auto target = readGuid(r);
            enforce(r.empty, "trailing loot target");
            if (opened.low) release(world);
            auto pending = scene.loot(target);
            if (!pending.count)
            {
                world.send(lootResponse, openLoot(target, PackedGuid.init, Drop.init));
                return;
            }
            const id = (littleEndianToNative!ulong(secureRandom!8) & 0xFF_FFFF_FFFFUL) | 1;
            opened = PackedGuid(id, (15UL << 58) | (ulong(player.realm) << 42));
            lootOwner = target;
            world.send(lootResponse, openLoot(target, opened, pending));
            if (trace) stderr.writefln("Loot opened spawn=%s entry=%s count=%s", target.low, pending.entry, pending.count);
            return;
        }
        if (op == lootRelease)
        {
            auto guid = readGuid(r);
            enforce(r.empty, "trailing loot release");
            if (opened.low && (guid == opened || guid == enemy)) release(world);
            return;
        }
        if (r.read!uint != 1) return; // exactly one item on this corpse
        auto guid = readGuid(r);
        auto index = r.read!ubyte;
        r.skip(1); // soft interaction
        enforce(r.empty, "trailing loot item data");
        if (!opened.low || guid != opened || index || !scene.loot(enemy).count) return;

        auto before = progress.bag;
        auto drop = scene.loot(enemy);
        if (!scene.collect(enemy))
        {
            release(world);
            world.send(inventoryError, inventoryFailure(51));
            if (trace) stderr.writeln("Loot refused, backpack full");
            return;
        }
        added(world, player, before);
        auto total = progress.bag.total(drop.entry);
        world.send(lootRemoved, removeLoot(enemy, opened));
        world.send(updateObject, lootFlag(player, enemy, false));
        release(world);
        if (trace) stderr.writefln("Loot claimed spawn=%s entry=%s count=%s total=%s", enemy.low, drop.entry, drop.count, total);
    }

    void selectTarget(ref ByteReader r, ref Channel world, const Player player, bool trace)
    {
        auto guid = readGuid(r);
        enforce(r.empty, "trailing target data");
        if (!scene.targetable(guid))
            guid = PackedGuid.init;
        auto next = sent;
        next.unit.target = guid;
        publish(world, player, next, false);
        if (trace) stderr.writefln("Target changed to %s guid=%s", scene.targetName(guid), guid.low);
    }

    void gossip(ref ByteReader r, ref Channel world, const Player player, bool hello, bool trace)
    {
        auto guid = readGuid(r);
        const valid = guid == keeperGuid(player) && scene.inReach;
        if (hello)
        {
            enforce(r.empty, "trailing gossip hello");
            if (!valid) scene.endTalk();
            if (valid)
            {
                scene.beginTalk();
                render(world, player, trace);
                world.send(gossipMessage, keeperMenu(player, ++menuId, scene.stoked, scene.catalog.menu));
                if (trace) stderr.writefln("Opened keeper menu id=%s", menuId);
                return;
            }
        }
        else
        {
            auto id = r.read!uint;
            auto choice = r.read!uint;
            auto length = r.read!ubyte;
            r.skip(length);
            enforce(r.empty, "trailing gossip selection");
            if (scene.menuOpen && valid && id == menuId && choice == fireOption && !length)
            {
                if (scene.fireVisible)
                    world.send(updateObject, resizeCampfire(player, !scene.stoked, scene.catalog.fire));
                scene.stoked = !scene.stoked;
                if (trace) stderr.writefln("Campfire stoked=%s", scene.stoked);
            }
            else if (scene.menuOpen && valid && id == menuId && choice == supplyOption && !length)
            {
                auto before = progress.bag;
                if (scene.inCombat) world.send(inventoryError, inventoryFailure(61));
                else if (progress.bag.restock(player.id))
                {
                    added(world, player, before);
                    if (trace) stderr.writeln("Keeper restocked supplies");
                }
                else if (before.needsSupplies) world.send(inventoryError, inventoryFailure(51));
            }
            scene.endTalk();
        }
        world.send(gossipComplete, [ubyte(0)]);
        if (trace) stderr.writeln("Closed keeper menu");
    }

    // Only the opt-in probe changes stats on movement. The client supplies
    // neither the values nor the collection contents.
    void onForward(ref Channel world, const Player player, bool trace)
    {
        if (!demoSteps) return;
        auto next = sent;
        if (demoSteps == 2)
        {
            next.unit.health = 60;
            next.active.xp = 100;
            next.active.knownTitles.replace([2UL, 1UL]);
            next.active.dailyQuestsCompleted.replace([11523]);
        }
        else
        {
            next = initialFields(player);
            projectBag(next, player, progress.bag);
            next.unit.target = sent.unit.target;
        }
        publish(world, player, next, trace);
        --demoSteps;
    }
}

private void sendInitial(ref Channel lobby, ref Channel world, const Player player, bool trace,
    const ref SelfFields fields, int potionMs)
{
    world.send(resumeComms, null);
    world.send(verifyWorld, spawn(player));
    auto now = Clock.currTime();
    ByteWriter w;
    writeGuid(w, player);
    w.put(now.toUnixTime());
    w.pad(20 * 8);
    lobby.send(accountDataTimes, w.data);
    lobby.send(worldFeatures, featureStatus());
    world.send(syncRequest, nativeToLittleEndian(1u)[]);
    w.clear();
    foreach (v; [player.x, player.y, player.z]) w.put(v);
    w.put(player.map);
    w.put(12);
    world.send(bindPoint, w.data);
    w.clear();
    w.put!ubyte(0);
    w.put(warriorSpec);
    w.put(1u);
    w.put(warriorSpec);
    w.pad(12); // empty talent, PvP talent and glyph lists
    world.send(talentData, w.data);
    w.clear();
    w.put!ubyte(128); // initial spell list
    w.put(1u);
    w.put(0u); // no favorites
    w.put(6603u); // Attack
    world.send(knownSpells, w.data);
    if (potionMs) world.send(spellHistory, potionHistory(player.bag.info(118).spell, potionMs));
    world.send(unlearnSpells, (ubyte[4]).init[]);
    world.send(setupCurrency, (ubyte[4]).init[]);
    auto packed = cast(uint)(((now.year % 100) & 31) << 24 | (now.month - 1) << 20 |
        (now.day - 1) << 14 | now.dayOfWeek << 11 | now.hour << 6 | now.minute);
    w.clear();
    w.put(packed);
    w.put(packed);
    w.put(1.0f / 60);
    w.pad(8);
    world.send(clockSpeed, w.data);
    world.send(worldInfo, (ubyte[11]).init[]);
    world.send(initialSetup, [expansion, ubyte(0)]);
    w.clear();
    writeGuid(w, player);
    world.send(setMover, w.data);
    auto ticks = cast(uint)serverMs();
    foreach (stack; player.bag.slots)
        if (stack.id) world.send(updateObject, createItem(player, stack));
    auto update = createSelf(player, ticks, fields);
    world.send(updateObject, update);
    if (trace) stderr.writefln("Sent self create update body=%s", update.length);
    w.clear();
    w.put(player.map);
    w.put(12); // Elwynn Forest
    w.pad(8);
    world.send(initStates, w.data);

}

private long serverMs()
{
    return MonoTime.currTime.ticks / (MonoTime.ticksPerSecond / 1000);
}

private bool dispatch(ref Channel connection, bool instance, const Player player, bool trace,
    ref FieldSession fields, ref Movement mover)
{
    Message msg;
    if (!connection.pollMessage(msg)) return true;
    if (trace) stderr.writefln("%s opcode %08X body=%s", instance ? "Instance" : "Realm", msg.opcode, msg.body.length);
    auto r = ByteReader(msg.body);
    switch (msg.opcode)
    {
        case loading:
            if (loadingScreen(r, player, trace)) fields.scene.loaded();
            return true;
        case syncResponse:
            enforce(r.read!uint == 1, "wrong clock sample");
            r.skip(4);
            enforce(r.empty, "trailing clock sample");
            if (trace) stderr.writeln("World clock acknowledged");
            return true;
        case requestPlayed:
            ubyte[9] result;
            result[8] = r.read!ubyte & 0x80;
            enforce(r.empty, "trailing played-time data");
            connection.send(playedTime, result[]);
            return true;
        case queueEnd:
        case moverReady:
            r.skip(4);
            enforce(r.empty, "trailing client ticks");
            if (trace && msg.opcode == moverReady) stderr.writeln("Active mover initialized");
            return true;
        case activeMover:
            readPlayerGuid(r, player);
            enforce(r.empty, "trailing mover data");
            if (trace) stderr.writeln("Client selected active mover");
            return true;
        case queryCreature:
            auto entry = r.read!uint;
            enforce(r.empty, "trailing creature query");
            connection.send(creatureResponse, creatureInfo(entry, fields.scene.catalog));
            if (trace) stderr.writefln("Answered creature query entry=%s", entry);
            return true;
        case autoEquip, autoEquipSlot, autoStoreBag, useItem:
        case lootUnit, lootItem, lootRelease, swapInvItem, swapItem:
            enforce(instance, "inventory on realm");
            fields.inventory(msg.opcode, r, connection, mover.accepted, trace);
            return true;
        case attackSwing:
            enforce(instance, "attack on realm");
            auto victim = readGuid(r);
            enforce(r.empty, "trailing attack data");
            if (!fields.scene.attack(victim))
            {
                connection.send(attackStop, stopMelee(PackedGuid(player.id, player.guidHigh),
                    victim, !fields.scene.alive));
                if (trace) stderr.writeln("Rejected melee target");
            }
            fields.render(connection, mover.accepted, trace);
            return true;
        case cancelAttack:
            enforce(instance && r.empty, "invalid attack stop");
            fields.scene.stopAttack();
            fields.render(connection, mover.accepted, trace);
            return true;
        case setSelection:
            enforce(instance, "selection on realm");
            fields.selectTarget(r, connection, mover.accepted, trace);
            return true;
        case closeInteraction:
            enforce(instance, "interaction on realm");
            auto source = readGuid(r);
            enforce(r.empty, "trailing close interaction data");
            if (source == keeperGuid(player)) fields.scene.endTalk();
            return true;
        case talkToGossip, gossipSelect:
            enforce(instance, "gossip on realm");
            fields.gossip(r, connection, mover.accepted, msg.opcode == talkToGossip, trace);
            return true;
        case teleportAck:
            enforce(instance, "correction acknowledgment on realm");
            readPlayerGuid(r, player);
            auto id = r.read!uint;
            auto time = r.read!uint;
            enforce(r.empty, "trailing correction acknowledgment");
            mover.acknowledge(id, time, serverMs());
            if (trace) stderr.writefln("Movement correction acknowledged id=%s", id);
            return true;
        case moveForward, moveBackward, moveStop, moveHeartbeat, moveLand, moveJump, moveFallReset:
        case strafeLeft, strafeRight, strafeStop, turnLeft, turnRight, turnStop:
        case pitchUp, pitchDown, pitchStop, moveFacing, movePitch, facingHeartbeat, moveWalk, moveRun:
            enforce(instance, "movement on realm");
            auto report = readMove(r, player);
            if (!fields.scene.alive) return true;
            const decision = mover.apply(msg.opcode, report, serverMs());
            auto pos = mover.accepted;
            if (trace) stderr.writefln("Movement %s op=%06X tick=%s x=%.3f y=%.3f z=%.3f facing=%.3f",
                decision, msg.opcode, report.tick, pos.x, pos.y, pos.z, pos.facing);
            if (decision == Decision.correct)
            {
                if (trace && mover.blocked)
                    stderr.writefln("Terrain rejected reason=%s x=%.3f y=%.3f z=%.3f id=%s",
                        mover.blocked, report.x, report.y, report.z, mover.correctionId);
                connection.send(moveTeleport, correction(pos, mover.correctionId));
            }
            if (decision == Decision.ignored) return true;
            fields.scene.relocate(pos);
            if (fields.opened.low && !fields.scene.loot(fields.lootOwner).count)
                fields.release(connection);
            if (fields.scene.menuOpen && !fields.scene.inReach)
            {
                fields.scene.endTalk();
                connection.send(gossipComplete, [ubyte(0)]);
                if (trace) stderr.writeln("Left keeper interaction range");
            }
            fields.render(connection, pos, trace);
            if (decision != Decision.accepted) return true;
            if (trace && msg.opcode == moveForward) stderr.writeln("Client started walking");
            if (msg.opcode == moveForward) fields.onForward(connection, pos, trace);
            if (trace && msg.opcode == moveStop) stderr.writeln("Client stopped moving");
            return true;
        case ping:
        case keepAlive:
        case logDisconnect:
        case realmRpc:
        case realmNameQuery:
        case dbQuery:
        case timeQuery:
            return selectionRequest(connection, msg.opcode, r, player, false);
        case playerLogin:
        case enumCharacters:
        case authSession:
        case authContinued:
        case encryptedAck:
            throw new Exception("unexpected login request in world");
        default:
            // The authenticated client requests many optional game services.
            // Frames are bounded and authenticated. Discard unused bodies.
            return true;
    }
}

void enterWorld(ref Channel lobby, ref Realm realm, const ref SessionKey session, const Player player, Catalog content, Checkpoints saves)
{
    auto ready = new SocketSet();
    Socket peer;
    ulong route;
    {
        auto listener = listenLocal(0);
        scope(exit) listener.close();
        auto port = (cast(InternetAddress)listener.localAddress).port;
        route = (cast(ulong)littleEndianToNative!uint(secureRandom!4) << 33) | (1UL << 32) | 1;
        lobby.send(connectTo, redirect(route, port));
        if (realm.trace) stderr.writeln("Sent instance endpoint");
        const deadline = MonoTime.currTime + 12.seconds;
        while (true)
        {
            ready.reset();
            ready.add(listener);
            const left = deadline - MonoTime.currTime;
            enforce(left > 0.seconds, "instance connection timed out");
            const count = Socket.select(ready, null, null, left);
            if (count < 0) continue;
            enforce(count, "instance connection timed out");
            break;
        }
        peer = listener.accept();
    }
    scope(exit) peer.close();
    deadlines(peer);
    Channel world;
    world.peer = peer;
    continueSession(world, realm, session, route);
    peer.setOption(SocketOptionLevel.SOCKET, SocketOption.RCVTIMEO, 90.seconds);
    import std.process : environment;
    auto fields = FieldSession(player, environment.get("RETAIL_FIELD_DEMO") == "1", content);
    auto mover = Movement(player, content.terrain);
    void checkpoint()
    {
        if (saves) saves.submit(mover.checkpoint, fields.scene.health, fields.scene.respawns(), fields.progress);
    }
    scope(exit) checkpoint();
    if (realm.trace) stderr.writefln("Loaded character guid=%s map=%s x=%.3f y=%.3f z=%.3f hp=%s",
        player.id, player.map, player.x, player.y, player.z, player.hp);
    lobby.startPolling();
    world.startPolling();
    sendInitial(lobby, world, player, realm.trace, fields.sent,
        fields.progress.potionRemaining(Clock.currTime.toUnixTime()));
    fields.render(world, player, realm.trace);
    if (realm.trace) stderr.writeln("Sent map, clock and active player on instance");
    auto writable = new SocketSet();
    auto last = MonoTime.currTime;
    auto lastInput = last;
    auto lastSave = last;
    while (true)
    {
        ready.reset();
        writable.reset();
        ready.add(lobby.peer);
        ready.add(world.peer);
        if (lobby.wantsWrite) writable.add(lobby.peer);
        if (world.wantsWrite) writable.add(world.peer);
        const count = Socket.select(ready, writable, null, fields.scene.untilNextTick);
        // On interruption (-1), still service the simulation and stream
        // completions. Only a positive result has valid readiness sets.
        auto now = MonoTime.currTime;
        if (content.terrain) content.terrain.update(mover.accepted.x,mover.accepted.y);
        fields.scene.advance(now - last, Clock.currTime.toUnixTime());
        last = now;
        fields.render(world, mover.accepted, realm.trace);
        if (count > 0)
        {
            if (writable.isSet(lobby.peer)) lobby.flush();
            if (writable.isSet(world.peer)) world.flush();
            if (ready.isSet(lobby.peer) || ready.isSet(world.peer)) lastInput = now;
            if (ready.isSet(lobby.peer) && !dispatch(lobby, false, player, realm.trace, fields, mover)) return;
            if (ready.isSet(world.peer) && !dispatch(world, true, player, realm.trace, fields, mover)) return;
        }
        import core.time : msecs;
        if (now - lastSave >= 500.msecs)
        {
            checkpoint();
            lastSave = now;
        }
        enforce(now - lastInput < 90.seconds, "world session timed out");
    }
}
