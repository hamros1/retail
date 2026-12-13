module retail.database.world;

import retail.creatures;
import retail.mysql : MySqlConnection;
import std.exception : enforce;
import std.conv : to;
import std.math : isFinite, abs;

private void checkPosition(const float[4] pos)
{
    foreach (v; pos) enforce(isFinite(v) && abs(v) < 17066, "Invalid world coordinates");
}

Catalog loadCatalog(MySqlConnection db)
{
    Catalog catalog;
    if (!db) return catalog;
    db.transactionOnce({
        auto types = db.queryAs!(CreatureTemplate, "SELECT entry,name,title,display_id,level,health,npc_flags,faction " ~
            "FROM retail_world.creature_template ORDER BY entry")();
        foreach (ref t; types)
            enforce(t.entry > 0 && t.entry < (1 << 23) && t.name.length && t.display > 0, "Invalid creature template");
        catalog.types = types.idup;
        Spawn[] places;
        float[4][][uint] paths;
        foreach (row; db.query!("SELECT spawn_id,x,y,z FROM retail_world.creature_movement ORDER BY spawn_id,point")())
        {
            float[4] point = [row.get!float(1), row.get!float(2), row.get!float(3), 0f];
            checkPosition(point);
            paths[row.get!uint(0)] ~= point;
        }
        import retail.rewards : Rule, Drop;
        Rule[uint] rewards;
        foreach (r; db.query!("SELECT l.entry,l.item_id,l.quantity,i.stack_limit,l.chance,l.kill_xp " ~
            "FROM retail_world.creature_loot_template l JOIN retail_world.item_template i ON i.entry=l.item_id " ~
            "WHERE i.build=70961 AND (i.inventory_type=0 OR i.entry IN (SELECT entry FROM retail_world.keeper_supply))")())
            rewards[r.get!uint(0)] = Rule(Drop(r.get!uint(1),r.get!uint(2),r.get!uint(3)),r.get!uint(4),r.get!int(5));
        bool keeper;
        foreach (row; db.query!("SELECT id,entry,x,y,z,facing,behavior,radius,leash,respawn_seconds FROM retail_world.creature WHERE map_id=0 ORDER BY id")())
        {
            Spawn s;
            s.id = row.get!uint(0);
            s.entry = row.get!uint(1);
            foreach (i; 0 .. 4) s.home[i] = row.get!float(2 + i);
            checkPosition(s.home);
            s.behavior = row.get!string(6).to!Behavior;
            s.radius = row.get!float(7);
            if (auto points = s.id in paths) s.waypoints = (*points).idup;
            enforce(s.id && catalog.find(s.entry), "Unknown creature template");
            if (s.behavior == Behavior.patrol) enforce(s.waypoints.length, "Empty patrol");
            if (s.behavior == Behavior.wander || s.behavior == Behavior.sentry)
                enforce(s.radius > 0 && s.radius <= 100, "Invalid creature radius");
            if (s.id == keeperSpawn.id) keeper = s.entry == keeperEntry;
            if (s.behavior == Behavior.hostile)
            {
                s.leash = row.get!float(8);
                s.respawnSeconds = row.get!uint(9);
                enforce(s.radius >= 5 && s.radius <= 24 && s.leash > s.radius && s.leash <= 100 &&
                    s.respawnSeconds >= 6 && s.respawnSeconds <= 86400, "Invalid hostile spawn settings");
                auto rule = s.entry in rewards;
                enforce(rule !is null && catalog.find(s.entry).faction == 14, "Invalid hostile template or missing loot rule");
                s.reward = *rule;
            }
            places ~= s;
        }
        enforce(keeper, "Missing scripted keeper");
        catalog.placements = places.idup;
        Campfire[] objects;
        foreach (row; db.query!("SELECT t.entry,t.display_id,t.scale,t.stoked_scale,g.x,g.y,g.z,g.facing,g.id " ~
            "FROM retail_world.gameobject g JOIN retail_world.gameobject_template t USING(entry) " ~
            "WHERE g.map_id=0 ORDER BY g.id=2 DESC,g.id")())
        {
            auto fire = Campfire(row.get!int(0), row.get!int(1), row.get!float(2), row.get!float(3));
            fire.id = row.get!uint(8);
            foreach (i; 0 .. 4) fire.position[i] = row.get!float(4+i);
            checkPosition(fire.position);
            enforce(fire.id && fire.entry > 0 && fire.entry < (1 << 23) && fire.display > 0 &&
                fire.scale > 0 && fire.stoked > 0, "Invalid campfire");
            objects ~= fire;
        }
        enforce(objects.length && objects[0].id == 2, "Missing scripted campfire");
        catalog.objects = objects.idup;
        auto menus = db.queryAs!(Menu, "SELECT stoke,restore,goodbye FROM retail_world.gossip_menu WHERE entry=?")(keeperEntry);
        enforce(menus.length == 1, "Missing keeper menu");
        catalog.menu = menus[0];
        import retail.rewards : Supply;
        auto supplies = db.queryAs!(Supply, "SELECT i.entry,i.stack_limit,k.quantity,i.inventory_type,i.subclass_id," ~
            "i.display_id,i.appearance_id,i.sheathe,i.use_spell,k.strength,k.damage,k.armor,k.healing " ~
            "FROM retail_world.keeper_supply k JOIN retail_world.item_template i USING(entry) " ~
            "WHERE i.build=70961 ORDER BY i.inventory_type DESC,i.entry DESC")();
        foreach (item; supplies)
        {
            if (item.inventoryType)
                enforce(item.destination != uint.max && item.limit == 1 && item.quantity == 1 &&
                    item.display && item.appearance && !item.healing, "Invalid equipment template");
            else
                enforce(item.healing && item.spell && item.quantity <= item.limit &&
                    (item.entry == 117 || item.entry == 118), "Unsupported consumable");
        }
        catalog.supplies = supplies.idup;
    });
    return catalog;
}
