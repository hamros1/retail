/// Character ownership is always derived from the logged-in game account.
module retail.database.characters;

import retail.mysql : MySqlConnection, DatabaseException;
import retail.protocol.charscreen : Player;
import retail.protocol.fields.v70961 : Customization;
import retail.protocol.fields.generator : PackedGuid;
import retail.database.account : Account;
import retail.rewards : Stack, Bag, Drop, Respawn, inventorySize, Supply;
import std.exception : enforce;
import std.math : abs;
import std.ascii : isAlpha;

final class Characters
{
    private MySqlConnection db;
    private Account owner;
    private bool empty;
    private immutable(Supply)[] supplies;

    this(MySqlConnection db, Account owner, bool empty, immutable(Supply)[] supplies)
    {
        this.db = db;
        this.owner = owner;
        this.empty = empty;
        this.supplies = supplies;
    }

    bool writable() const { return db !is null && !empty; }

    Player[] list()
    {
        if (empty) return null;
        if (!db) return [Player.init];
        Player[] result;
        foreach (row; db.query!("SELECT c.guid,c.name,c.sex,c.level,c.xp,c.health,c.map_id,c.x,c.y,c.z,c.facing," ~
            "c.race,c.class_id,c.potion_ready_at FROM retail_characters.characters c " ~
            "WHERE c.account_id=? AND c.realm_id=1 AND c.deleted_at IS NULL ORDER BY c.guid LIMIT 13")
            (owner.game))
        {
            Player p;
            p.bag.supplies = supplies;
            p.realmLabel = owner.realm;
            p.id = row.get!ulong(0);
            p.label = row.get!string(1);
            p.sex = row.get!ubyte(2);
            p.level = row.get!ubyte(3);
            p.xp = row.get!int(4);
            p.hp = row.get!int(5);
            if (!p.hp) p.hp = 100; // revive on a fresh world entry
            p.map = row.get!int(6);
            p.x = row.get!float(7);
            p.y = row.get!float(8);
            p.z = row.get!float(9);
            p.facing = row.get!float(10);
            enforce(p.id && validName(p.label) && p.map == 0 && row.get!int(11) == 1 && row.get!int(12) == 1,
                "Invalid or unsupported character");
            enforce(abs(p.x) < 17066 && abs(p.y) < 17066 && abs(p.z) < 10000 && abs(p.facing) < 6.285,
                "Invalid character position");
            p.choices = db.queryAs!(Customization, "SELECT option_id,choice_id FROM retail_characters.character_customizations " ~
                "WHERE guid=? ORDER BY option_id LIMIT 251")(p.id).idup;
            enforce(p.choices.length <= 250, "Too many customizations");
            p.potionReadyAt = row.get!long(13);
            Respawn[] deaths;
            foreach (r; db.query!("SELECT r.spawn_id,r.ready_at,r.loot_entry,r.loot_count,COALESCE(i.stack_limit,0)," ~
                "COALESCE(r.corpse_x,s.x),COALESCE(r.corpse_y,s.y),COALESCE(r.corpse_z,s.z),COALESCE(r.corpse_facing,s.facing) " ~
                "FROM retail_characters.creature_respawn r JOIN retail_world.creature s ON s.id=r.spawn_id " ~
                "LEFT JOIN retail_world.item_template i ON i.entry=r.loot_entry WHERE r.guid=? AND r.ready_at>UNIX_TIMESTAMP()")(p.id))
            {
                auto drop = Drop(r.get!uint(2),r.get!uint(3),r.get!uint(4));
                enforce(!drop.count || drop.limit, "Missing loot template");
                auto record = Respawn(r.get!uint(0),r.get!long(1),drop);
                foreach (i; 0 .. 4)
                {
                    record.position[i] = r.get!float(5 + i);
                    enforce(abs(record.position[i]) < 17066, "Invalid corpse position");
                }
                deaths ~= record;
            }
            p.respawns = deaths.idup;
            foreach (item; db.query!("SELECT s.slot,s.instance_id,s.entry,s.stack_count,COALESCE(i.stack_limit,0) " ~
                "FROM retail_characters.item_instance s LEFT JOIN retail_world.item_template i ON i.entry=s.entry " ~
                "WHERE s.owner_guid=?")(p.id))
            {
                auto slot = item.get!uint(0);
                auto stack = Stack(item.get!ulong(1), item.get!uint(2), item.get!uint(3));
                enforce(p.bag.fits(slot, stack) && stack.id >> 8 == p.id && (stack.id & 255) >= 1 &&
                    (stack.id & 255) <= inventorySize && stack.count && stack.count <= item.get!uint(4), "Invalid inventory item");
                p.bag.slots[Bag.index(slot)] = stack;
            }
            result ~= p;
        }
        enforce(result.length <= 12, "Invalid roster size");
        return result;
    }

    static bool validName(string label)
    {
        if (label.length < 2 || label.length > 12) return false;
        foreach (char c; label) if (!isAlpha(c)) return false;
        return true;
    }

    uint check(string label)
    {
        if (!validName(label)) return 101;
        if (!writable) return 26;
        return db.query!("SELECT 1 FROM retail_characters.characters WHERE realm_id=1 AND active_name=?")(label).length ? 27 : 0;
    }

    uint create(ref Player player)
    {
        if (auto result = check(player.label)) return result;
        if (list().length >= 12) return 30;
        try
        {
            db.transactionOnce({
                player.id = db.insert!("INSERT INTO retail_characters.characters (account_id,realm_id,name,sex) VALUES (?,1,?,?)")
                    (owner.game, player.label, player.sex);
                foreach (ref choice; player.choices)
                    db.execute!("INSERT INTO retail_characters.character_customizations (guid,option_id,choice_id) VALUES (?,?,?)")
                        (player.id, choice.optionID, choice.choiceID);
            });
        }
        catch (DatabaseException e)
        {
            if (e.code == 1062) return 27;
            throw e;
        }
        return 24;
    }

    bool retire(PackedGuid guid)
    {
        if (!writable || guid.high != Player.init.guidHigh) return false;
        return db.execute!("UPDATE retail_characters.characters SET deleted_at=UTC_TIMESTAMP(6) " ~
            "WHERE guid=? AND account_id=? AND realm_id=1 AND deleted_at IS NULL")(guid.low, owner.game) == 1;
    }
}
