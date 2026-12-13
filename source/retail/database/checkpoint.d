/// A single writer per active session. Coalesce movement while SQL is busy.
module retail.database.checkpoint;

import retail.rewards : Progress, Bag;
import core.thread : Thread;
import core.sync.mutex : Mutex;
import core.sync.condition : Condition;
import retail.rewards : Respawn;
import retail.database.account : Settings;
import retail.mysql : MySqlConnection;
import retail.protocol.charscreen : Player;
import std.exception : enforce;
import std.stdio : stderr;

struct Snapshot
{
    ulong guid;
    int map;
    float x, y, z, facing;
    int hp;
    immutable(Respawn)[] respawns;
    Progress progress;
}

final class Checkpoints
{
    private Settings settings;
    private uint owner;
    private bool trace;
    private Thread writer;
    private Mutex mutex;
    private Condition changed;
    private Snapshot latest;
    private bool pending, closing;
    private Exception failure;

    this(Settings settings, uint owner, bool trace)
    {
        this.settings = settings;
        this.owner = owner;
        this.trace = trace;
        mutex = new Mutex;
        changed = new Condition(mutex);
        writer = new Thread(&run);
        writer.start();
    }

    void submit(const Player grounded, int hp, immutable(Respawn)[] respawns, Progress progress)
    {
        auto next = Snapshot(grounded.id, grounded.map, grounded.x, grounded.y,
            grounded.z, grounded.facing, hp, respawns, progress);
        synchronized (mutex)
        {
            if (failure) throw failure;
            if (next == latest) return;
            latest = next;
            pending = true;
            changed.notify();
        }
    }

    void finish()
    {
        synchronized (mutex)
        {
            closing = true;
            changed.notify();
        }
        writer.join();
        if (failure) throw failure;
    }

    private void run()
    {
        try
        {
            auto db = settings.open();
            scope(exit) db.close();
            Bag saved;
            immutable(Respawn)[] previous;
            bool initial = true;
            for (;;)
            {
                Snapshot next;
                synchronized (mutex)
                {
                    while (!pending && !closing) changed.wait();
                    if (!pending) break;
                    next = latest;
                    pending = false;
                }
                save(db, next, initial || saved != next.progress.bag, initial || previous != next.respawns);
                previous = next.respawns;
                saved = next.progress.bag;
                initial = false;
                if (trace) stderr.writefln("Saved character guid=%s map=%s x=%.3f y=%.3f z=%.3f hp=%s",
                    next.guid, next.map, next.x, next.y, next.z, next.hp);
            }
        }
        catch (Exception e)
        {
            synchronized (mutex) failure = e;
        }
    }

    private void save(MySqlConnection db, Snapshot s, bool writeBag, bool writeRespawns)
    {
        db.transaction({
            auto count = db.execute!("UPDATE retail_characters.characters SET map_id=?,x=?,y=?,z=?,facing=?,health=?,level=?,xp=?,potion_ready_at=?," ~
                "saved_at=UTC_TIMESTAMP(6) WHERE guid=? AND account_id=? AND realm_id=1 AND deleted_at IS NULL")
                (s.map, s.x, s.y, s.z, s.facing, s.hp, s.progress.level, s.progress.xp, s.progress.potionReadyAt, s.guid, owner);
            enforce(count == 1, "Character save lost ownership");
            if (writeBag)
            {
                db.execute!("DELETE FROM retail_characters.item_instance WHERE owner_guid=?")(s.guid);
                foreach (i, ref stack; s.progress.bag.slots)
                    if (stack.id)
                        db.execute!("INSERT INTO retail_characters.item_instance(instance_id,owner_guid,slot,entry,stack_count) " ~
                            "VALUES (?,?,?,?,?)")(stack.id, s.guid, Bag.position(i), stack.entry, stack.count);
            }
            if (writeRespawns)
            {
                db.execute!("DELETE FROM retail_characters.creature_respawn WHERE guid=?")(s.guid);
                foreach (ref death; s.respawns)
                    db.execute!("INSERT INTO retail_characters.creature_respawn(guid,spawn_id,ready_at,loot_entry,loot_count," ~
                        "corpse_x,corpse_y,corpse_z,corpse_facing) VALUES (?,?,?,?,?,?,?,?,?)")
                        (s.guid, death.id, death.readyAt, death.pending.entry, death.pending.count,
                         death.position[0], death.position[1], death.position[2], death.position[3]);
            }
        });
    }
}
