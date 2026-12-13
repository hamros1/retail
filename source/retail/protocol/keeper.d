/// Build 70961 public creature projection and a small server-authored menu.
module retail.protocol.keeper;

import retail.creatures : CreatureTemplate, Catalog, Menu, keeperSpawn;
import retail.bytes : BitStream, ByteWriter;
import retail.protocol.combat : setVitals;
import retail.protocol.charscreen : Player;
import retail.protocol.fields.generator : PackedGuid, writeCreate, writeMember;
import retail.protocol.fields.v70961 : ObjectData, UnitData, RestrictedUnitField;
import retail.protocol.objects : singleBlock, standingMovement;
import std.traits : hasUDA;

PackedGuid keeperGuid(const Player player)
{
    return keeperSpawn.guid(player.realm);
}

private void publicUnit(ref ByteWriter w, const ref UnitData unit)
{
    static foreach (i; 0 .. UnitData.tupleof.length)
    {{
        alias member = __traits(getMember, UnitData, __traits(identifier, UnitData.tupleof[i]));
        static if (!hasUDA!(member, RestrictedUnitField))
            writeMember!i(w, unit);
    }}
}

ubyte[] createCreature(const Player player, uint ticks, PackedGuid guid,
    const float[4] position, const ref CreatureTemplate t, long hp, bool fighting, bool lootable = false)
{
    ByteWriter w;
    w.put!ubyte(1);
    writeCreate(w, guid);
    w.put!ubyte(5); // unit
    w.putBytes([ubyte(0x84), 0, 0]); // entity position and movement
    w.put(0u);
    writeCreate(w, guid);
    standingMovement(w, ticks, position);
    const sizePos = w.length;
    w.put(0u);
    w.putBytes([ubyte(0), 3, 204, 255, 1]); // public CGObject + unit tag
    auto obj = ObjectData(cast(int)t.entry, lootable ? 4u : 0u, 1);
    writeCreate(w, obj);
    UnitData u;
    with (u)
    {
        displayID = nativeDisplayID = t.display;
        npcFlags = t.npcFlags;
        spellEmpowerStage = -1;
        classId = playerClassId = 1; // race stays zero for the baked creature appearance
        creatureType = 7;
        maxHealth = t.health;
        level = effectiveLevel = t.level;
        factionTemplate = t.faction;
        boundingRadius = 0.306f;
        combatReach = 1.5f;
        displayScale = nativeXDisplayScale = maxHealthModifier = 1;
        modCastingSpeed = modCastingSpeedNeg = modSpellHaste = 1;
        modHaste = modRangedHaste = modHasteRegen = modTimeRate = 1;
        attackRoundBaseTime[] = 2000;
    }
    setVitals(u, hp, fighting);
    publicUnit(w, u);
    w.patch(sizePos, cast(uint)(w.length - sizePos - 4));
    return singleBlock(player, w.data);
}

ubyte[] creatureInfo(uint entry, const ref Catalog catalog)
{
    ByteWriter w;
    w.put(entry);
    auto t = catalog.find(entry);
    if (!t)
    {
        w.put!ubyte(0);
        return w.release();
    }
    w.put!ubyte(0x80);
    // Empty C strings count the terminator in the header but have no body.
    BitStream header;
    header.put(cast(uint)t.title.length + 1, 11);
    header.put(1, 11);
    header.put(1, 6);
    header.put(0, 1);
    header.put(cast(uint)t.name.length + 1, 11);
    foreach (i; 0 .. 7) header.put(1, 11);
    header.flush();
    w.putBytes(header.bytes.data);
    w.putBytes(cast(const(ubyte)[])(t.name ~ "\0"));
    w.pad(12); // three flag words
    w.put!ubyte(7); // humanoid
    w.pad(4 + 1 + 8); // family, classification, proxy entries
    w.put(1u);
    w.put(1f);
    w.put(t.display);
    foreach (i; 0 .. 4) w.put(1f); // scale, probability, health and energy
    w.pad(6 * 4); // no quest items, currencies, movement overrides, expansions or vignette
    w.put(1); // class
    w.pad(3 * 4); // difficulty and widgets
    if (t.title.length) w.putBytes(cast(const(ubyte)[])(t.title ~ "\0"));
    return w.release();
}

enum fireOption = 1u, goodbyeOption = 2u, supplyOption = 3u;

private void option(ref ByteWriter w, uint id, string text)
{
    w.put(id);
    w.pad(4 + 1 + 8 + 4 + 4 + 4); // chat icon, free, no rewards or flags
    w.put(id - 1); // order
    BitStream lengths;
    lengths.put(cast(uint)text.length, 12);
    lengths.put(0, 16); // no confirmation, available, no spell or icon override
    lengths.put(1, 8); // empty failure description
    lengths.flush();
    w.putBytes(lengths.bytes.data);
    w.putBytes(cast(const(ubyte)[])text);
}

ubyte[] keeperMenu(const Player player, uint menuId, bool stoked, const ref Menu menu)
{
    ByteWriter w;
    auto guid = keeperGuid(player);
    writeCreate(w, guid);
    w.put(menuId);
    w.pad(8); // no dungeon or friendship faction
    w.put(3u);
    w.put(0u); // no quests
    option(w, fireOption, stoked ? menu.restore : menu.stoke);
    option(w, supplyOption, "May I have some gear and supplies?");
    option(w, goodbyeOption, menu.goodbye);
    w.put!ubyte(0); // no random or broadcast text
    return w.release();
}

/// A linear, one-destination SMSG_ON_MONSTER_MOVE. A zero-duration
/// stop has no destination and carries the current position at the end.
ubyte[] monsterMovement(PackedGuid guid, uint spline, const float[4] from,
    const float[4] destination, uint durationMs)
{
    ByteWriter w;
    writeCreate(w, guid);
    w.put(spline);
    w.pad(9); // flags, normal facing, elapsed
    w.put(durationMs);
    w.pad(7); // fade time, linear mode, empty transport GUID
    w.put!byte(-1);
    // 16-bit MSB-first point count, no packed deltas or optional extras.
    w.put!ubyte(0);
    w.put!ubyte(durationMs ? 1 : 0);
    w.pad(3);
    if (durationMs)
        foreach (v; destination[0 .. 3]) w.put(v);
    w.put!ubyte(durationMs ? 0 : 0x10); // stop style 2
    foreach (v; from[0 .. 3]) w.put(v);
    return w.release();
}
