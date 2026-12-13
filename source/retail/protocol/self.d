/// 70961 CREATE and VALUES updates for the single local human warrior.
module retail.protocol.self;

import retail.bytes : ByteWriter;
import retail.clientversion : realmAddress, buildNumber;
import retail.protocol.charscreen : Player, writeGuid, name, warriorSpec;
import retail.protocol.fields.generator : writeCreate;
import retail.protocol.fields.delta : changedFields;
import retail.protocol.fields.v70961 : SelfFields;

static assert(buildNumber == 70961, "select the matching self-update schema");

/// Character defaults belong to the sandbox, independently of wire layout.
SelfFields initialFields()
{
    SelfFields data;
    with (data.unit)
    {
        displayID = nativeDisplayID = 49;
        spellEmpowerStage = -1;
        race = classId = playerClassId = 1;
        creatureType = 7; // humanoid
        displayPower = 1; // rage
        health = maxHealth = baseHealth = 100;
        powers[0].maximum = 1000;
        level = effectiveLevel = factionTemplate = 1;
        flags = 8; // player controlled
        attackRoundBaseTime[] = rangedAttackRoundBaseTime = 2000;
        boundingRadius = 0.306f;
        combatReach = 1.5f;
        displayScale = nativeXDisplayScale = 1;
        modCastingSpeed = modCastingSpeedNeg = modSpellHaste = 1;
        modHaste = modRangedHaste = modHasteRegen = modTimeRate = 1;
        foreach (ref stat; stats) stat.base = 10;
        maxHealthModifier = 1;
    }
    data.player.virtualPlayerRealm = realmAddress;
    data.player.currentSpecID = warriorSpec;
    data.player.name.text = name;
    with (data.active)
    {
        nextLevelXP = 400;
        foreach (ref rest; restInfo) rest.state = 2;
        foreach (ref school; schools) school.damage = school.healing = 1;
        foreach (ref weapon; weapons) weapon.damage = weapon.speed = 1;
        modSpellPowerPercent = modPetHaste = 1;
        watchedFactionIndex = -1;
        maxLevel = maxCreatureScalingLevel = 90;
        honorNextLevel = 8800;
        numBackpackSlots = 16;
    }
    return data;
}

ubyte[] createSelf(const Player player, uint ticks)
{
    auto fields = initialFields();
    return createSelf(player, ticks, fields);
}

ubyte[] createSelf(const Player player, uint ticks, const ref SelfFields fields)
{
    ByteWriter block;
    block.put!ubyte(2); // create object 2
    writeGuid(block, player);
    block.put!ubyte(7); // active player
    block.putBytes([ubyte(0x8c), 0, 0x80]); // position, self, movement, active player
    block.put(0u); // no pauses
    writeGuid(block, player);
    block.put(0UL); // standing
    block.put(ticks);
    foreach (v; [player.x, player.y, player.z, player.facing]) block.put(v);
    block.pad(16); // pitch, step height, removed forces, move index
    block.put(1.0f); // gravity
    block.pad(2); // no transport, fall, spline or movement extensions
    foreach (speed; [2.5f, 7f, 4.5f, 4.722222f, 2.5f, 7f, 4.5f, 3.141593f, 3.141593f])
        block.put(speed);
    block.put(0u); // no movement forces
    block.put(1.0f);
    block.pad(17 * 4 + 2); // flight parameters, no spline, no scenes or runes
    const sizePosition = block.length;
    block.put(0u);
    // Owner + party visibility, CGObject, unit and player tags, end, object present.
    block.putBytes([ubyte(3), 3, 204, 205, 255, 1]);
    writeCreate(block, fields);
    block.patch(sizePosition, cast(uint)(block.length - sizePosition - uint.sizeof));

    return singleBlock(player, block.data);
}

/// Only the existing indirect CGObject fragment changes. An empty diff never
/// generates an UPDATE_OBJECT frame or consumes a sequence number.
ubyte[] updateSelf(const Player player, const ref SelfFields before, const ref SelfFields after)
{
    auto values = changedFields(before, after);
    if (!values.length) return null;
    ByteWriter block;
    block.put!ubyte(0); // VALUES
    writeGuid(block, player);
    block.put(cast(uint)(3 + values.length));
    block.putBytes([ubyte(1), 0, 3]); // owner, unchanged fragment IDs, present + dirty
    block.putBytes(values);
    return singleBlock(player, block.data);
}

private ubyte[] singleBlock(const Player player, const(ubyte)[] block)
{
    import retail.protocol.limits : maxFrame;
    import std.exception : enforce;
    enforce(block.length + 11 + 4 <= maxFrame, "object update exceeds frame limit");
    ByteWriter update;
    update.put(cast(ushort)player.map);
    update.put(1u);
    update.put!ubyte(0x80); // no removals
    update.put(cast(uint)block.length);
    update.putBytes(block);
    return update.release();
}

unittest
{
    // Perturb early variable-width fields. Check one field at the end of the
    // quest array and the entire active-player suffix against the original.
    auto data = initialFields();
    ByteWriter w;
    writeCreate(w, data);
    auto baseline = w.release();
    assert(baseline.length == 19_907);

    data.player.duelArbiter.low = 0x701; // two additional payload bytes
    data.player.questLog[$ - 1].enabledObjectives = 0x04030201;
    data.player.name.text = "Example"; // three additional bytes
    writeCreate(w, data);
    auto changed = w.release();

    assert(changed.length == baseline.length + 5);
    enum playerStart = 12 + 879;
    enum lastObjective = playerStart + 2 + 58 + 175 * 70 - 4;
    assert(changed[lastObjective .. lastObjective + 4] == [1, 2, 3, 4]);
    enum activeStart = playerStart + 13_400;
    assert(changed[activeStart - 4 .. activeStart + 5] ==
        [28, 0, 'E', 'x', 'a', 'm', 'p', 'l', 'e']);
    assert(changed[activeStart + 5 .. $] == baseline[activeStart .. $]);

    // The outfit has an independent eight-bit length and a following flag.
    data.active.viewedOutfit.name.text = "Hat";
    writeCreate(w, data);
    assert(w.length == changed.length + 3);
    assert(w.data[$ - 31 .. $ - 26] == [3, 0, 'H', 'a', 't']);
}

unittest
{
    import retail.protocol.fields.v70961 : Customization;

    auto original = initialFields();
    auto next = original;
    auto effects = [0x1234, -2];
    next.unit.worldEffects.replace(effects);
    effects[0] = 0;
    next.player.customizations.replace([Customization(42, 51)]);
    assert(original.unit.worldEffects.items.length == 0);
    assert(next.unit.worldEffects.items[0] == 0x1234);

    ByteWriter w;
    writeCreate(w, next);
    assert(w.length == 19_907 + 16);
    assert(w.data[844 .. 848] == x"02000000");
    assert(w.data[890 .. 898] == x"34120000 feffffff");
    // The two world effects shift both the player count and its payload.
    assert(w.data[927 + 8 .. 931 + 8] == x"01000000");
    assert(w.data[14_285 + 8 .. 14_293 + 8] == x"2a000000 33000000");
    assert(w.data[14_293 + 8 .. 14_299 + 8] == [16, 0, 'T', 'e', 's', 't']);
}
