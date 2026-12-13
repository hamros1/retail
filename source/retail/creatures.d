/// Shared creature definitions for the simulation and the client query cache.
module retail.creatures;

import retail.rewards : Rule;
import retail.protocol.fields.generator : PackedGuid;

struct CreatureTemplate
{
    uint entry;
    string name, title;
    int display, level;
    long health;
    uint npcFlags;
    int faction = 35; // friendly
}

enum keeperEntry = 900001u, guardEntry = 900002u, scoutEntry = 900003u, raiderEntry = 900005u;
immutable CreatureTemplate[] templates = [
    CreatureTemplate(keeperEntry, "Rowan Ashford", "Camp Keeper", 1985, 5, 100, 1),
    CreatureTemplate(guardEntry, "Valley Watch", "Camp Guard", 3167, 8, 160, 0),
    CreatureTemplate(scoutEntry, "Ellis Reed", "Trail Scout", 1859, 4, 85, 0),
    CreatureTemplate(raiderEntry, "Briar Hollow Raider", "Outlaw", 3258, 1, 40, 0, 14)
];

immutable(CreatureTemplate)* creatureTemplate(uint entry)
{
    foreach (ref t; templates)
        if (t.entry == entry) return &t;
    return null;
}

enum Behavior { patrol, sentry, wander, stationary, hostile }

struct Spawn
{
    uint id, entry;
    float[4] home;
    Behavior behavior;
    immutable(float[4])[] waypoints; // after home, then loop back to home
    float radius;
    float leash = 13;
    uint respawnSeconds = 20;
    Rule reward;

    PackedGuid guid(ushort realm) const
    {
        return PackedGuid(id, (8UL << 58) | (ulong(realm) << 42) | (ulong(entry) << 6));
    }
}

immutable Spawn keeperSpawn = Spawn(3, keeperEntry, [-8946.45f, -134.093f, 82.49f, 2.71f],
    Behavior.patrol, [[-8947.25f, -129.62f, 82.65f, 0f], [-8948.70f, -134.90f, 82.52f, 0f]]);

immutable Spawn raiderSpawn = Spawn(7, raiderEntry, [-8935.95f, -132.493f, 82.4f, 3.14159f],
    Behavior.hostile, null, 8);

immutable Spawn[9] spawns = [
    keeperSpawn,
    Spawn(4, guardEntry, [-8941.9f, -127.8f, 82.5f, 3.67f], Behavior.sentry, null, 6),
    Spawn(5, guardEntry, [-8942f, -138.1f, 82.6f, 2.53f], Behavior.sentry, null, 6),
    Spawn(6, scoutEntry, [-8947f, -125.6f, 82.7f, 4.3f], Behavior.wander, null, 1.8f),
    raiderSpawn,
    Spawn(8, raiderEntry, [-8939.95f,-142.493f,82.5f,2.36f], Behavior.hostile, null, 8),
    Spawn(9, raiderEntry, [-8939.95f,-122.493f,82.5f,3.93f], Behavior.hostile, null, 8),
    Spawn(10, raiderEntry, [-8929.95f,-142.493f,82.4f,2.68f], Behavior.hostile, null, 8),
    Spawn(11, raiderEntry, [-8929.95f,-122.493f,82.4f,3.61f], Behavior.hostile, null, 8)
];

unittest
{
    foreach (ref t; templates)
    {
        assert(t.entry && t.entry < (1 << 23) && creatureTemplate(t.entry) is &t);
        assert(t.name.length && t.name.length < 2047 && t.title.length < 2047);
    }
    bool[uint] used;
    foreach (ref s; spawns)
    {
        assert(s.id && s.id !in used && creatureTemplate(s.entry));
        used[s.id] = true;
        if (s.behavior != Behavior.stationary && s.behavior != Behavior.hostile)
            assert(s.behavior == Behavior.patrol ? s.waypoints.length > 0 : s.radius > 0);
    }
    assert(creatureTemplate(0) is null);
}

struct Campfire
{
    int entry = 176274, display = 396;
    float scale = 1.83f, stoked = 2.85f;
    float[4] position = [-8944.95f, -130.493f, 82.546f, 0f];
    uint id = 2;

    PackedGuid guid(ushort realm, int map = 0) const
    {
        return PackedGuid(id, (11UL << 58) | (ulong(realm) << 42) |
            (ulong(map) << 29) | (ulong(entry) << 6));
    }
}

struct Menu
{
    string stoke = "Could you stoke the fire?";
    string restore = "Let the fire die down.";
    string goodbye = "Goodbye.";
}

/// One read-only snapshot per world server. Defaults support the offline fixture.
struct Catalog
{
    import retail.rewards : Supply, defaults;
    immutable(Supply)[] supplies = defaults;
    immutable(CreatureTemplate)[] types = templates;
    immutable(Spawn)[] placements = spawns[];
    immutable(Campfire)[] objects = [Campfire.init];
    // The keeper menu controls only the original camp's fire.
    Campfire fire() const { return objects[0]; }
    import retail.world.core.spawner : SpawnIndex;
    SpawnIndex index;
    bool trace;
    Menu menu;
    import retail.world.core.terrain : Terrain;
    Terrain terrain;

    immutable(CreatureTemplate)* find(uint entry) const
    {
        foreach (ref t; types)
            if (t.entry == entry) return &t;
        return null;
    }
}
