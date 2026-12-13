/// Build 70961 melee messages and the public subset of the unit projection.
module retail.protocol.combat;

import retail.bytes : ByteWriter;
import retail.protocol.charscreen : Player;
import retail.protocol.fields.generator : PackedGuid, writeCreate;
import retail.protocol.fields.v70961 : UnitData;
import retail.protocol.fields.delta : changedFields;
import retail.protocol.objects : valuesBlock;

ubyte[] startMelee(PackedGuid attacker, PackedGuid victim)
{
    ByteWriter w;
    writeCreate(w, attacker);
    writeCreate(w, victim);
    return w.release();
}

ubyte[] stopMelee(PackedGuid attacker, PackedGuid victim, bool attackerDead)
{
    ByteWriter w;
    writeCreate(w, attacker);
    writeCreate(w, victim);
    w.put!ubyte(attackerDead ? 0x80 : 0);
    return w.release();
}

/// One normal physical hit without advanced log data or level scaling.
ubyte[] meleeHit(PackedGuid attacker, PackedGuid victim, int damage, bool lethal)
{
    ByteWriter w;
    w.put!ubyte(0);
    w.put(0u); // round size
    w.put(2u); // affects victim
    writeCreate(w, attacker);
    writeCreate(w, victim);
    w.put(damage);
    w.put(damage); // original damage
    w.put(lethal ? 0 : -1); // exact lethal or no overkill
    w.put!ubyte(1);
    w.put(1u); // physical school
    w.put(cast(float)damage);
    w.put(damage);
    w.put!ubyte(1); // victim hit
    w.pad(8); // default attacker state, no spell
    w.pad(25); // item levels, deltas, curves, target level, expansion
    w.put(3u); // no level or item scaling
    w.pad(12); // no content tuning IDs
    w.put(1f);
    w.put!ubyte(0);
    w.patch(1, cast(uint)(w.length - 5));
    return w.release();
}

void setVitals(ref UnitData unit, long hp, bool fighting)
{
    enum inCombat = 0x0008_0000u;
    unit.health = hp;
    unit.flags = fighting ? unit.flags | inCombat : unit.flags & ~inCombat;
    unit.standState = hp ? 0 : 7;
}

ubyte[] creatureVitals(const Player player, PackedGuid guid,
    int oldHP, bool wasFighting, int hp, bool fighting)
{
    struct PublicFields { UnitData unit; }
    PublicFields before, after;
    setVitals(before.unit, oldHP, wasFighting);
    setVitals(after.unit, hp, fighting);
    auto fields = changedFields(before, after);
    return fields.length ? valuesBlock(player, guid, false, fields) : null;
}
