/// Build 70961. Only ordinary, non-equippable items without modifiers.
module retail.protocol.rewards;

import retail.bytes : ByteWriter, ByteReader;
import retail.rewards : Stack, Bag, Drop, bagSize, mainHandSlot;
import retail.protocol.charscreen : Player, writeGuid, readGuid;
import retail.protocol.fields.generator : PackedGuid, writeCreate, Projection, Change;
import retail.protocol.fields.delta : changedFields;
import retail.protocol.fields.v70961 : ObjectData, SelfFields;
import retail.protocol.objects : singleBlock, valuesBlock;
import std.exception : enforce;

PackedGuid itemGuid(const Player player, Stack stack)
{
    if (!stack.id) return PackedGuid.init;
    return PackedGuid(stack.id, (3UL << 58) | (ulong(player.realm) << 42));
}

void projectBag(ref SelfFields fields, const Player player, const ref Bag bag)
{
    foreach (i, stack; bag.slots)
    {
        auto slot = Bag.position(i);
        fields.active.invSlots[slot] = itemGuid(player, stack);
        if (i < bagSize) continue;
        auto spec = bag.info(stack.entry);
        auto visual = &fields.player.visibleItems[slot];
        visual.itemID = cast(int)spec.entry;
        visual.modifiedAppearance = spec.appearance;
        visual.sheatheCategory = cast(ubyte)spec.sheathe;
    }
    const stats = bag.stats;
    fields.unit.stats[0].base = 10 + stats.strength;
    fields.unit.stats[0].positive = stats.strength;
    fields.unit.resistances[0] = stats.armor;
    fields.unit.minDamage = fields.unit.maxDamage = cast(float)stats.outgoing;
    fields.unit.attackPower = stats.strength;
    fields.unit.mainHandWeaponAttackPower = stats.bonusDamage;
    fields.unit.sheatheState = bag.slots[Bag.index(mainHandSlot)].id ? 1 : 0;
}

ubyte[] createItem(const Player player, Stack stack)
{
    ByteWriter w;
    w.put!ubyte(1);
    auto guid = itemGuid(player, stack);
    writeCreate(w, guid);
    w.put!ubyte(1); // item
    w.pad(7); // no movement or pauses
    auto pos = w.length;
    w.put(0u);
    w.putBytes([ubyte(1), 3, 200, 255, 1]); // owner, CGObject, item tag
    auto obj = ObjectData(cast(int)stack.entry, 0, 1);
    writeCreate(w, obj);
    writeGuid(w, player); // owner
    writeGuid(w, player); // contained in backpack
    w.pad(4); // no creators
    w.put(stack.count);
    w.pad(4 + 5 * 4); // expiry and charges
    w.put(player.bag.info(stack.entry).inventoryType ? 1u : 0u); // personal gear is soulbound
    w.pad(13 * 12); // enchantments
    w.pad(8 + 4 + 1 + 8 + 8 + 1); // durability, played, context, created, artifact, appearance
    w.pad(1 + 12); // modifiers, powers, gems, zone flags
    w.put(stack.entry);
    w.pad(8 + 2); // bonus key defaults and debug item level
    w.patch(pos, cast(uint)(w.length - pos - 4));
    return singleBlock(player, w.data);
}

@Projection(1, 41) private struct ItemFields
{
    @Change(0, 7) uint count;
}

ubyte[] updateStack(const Player player, Stack before, Stack after)
{
    struct Fields { ItemFields item; }
    auto a = Fields(ItemFields(before.count));
    auto b = Fields(ItemFields(after.count));
    return valuesBlock(player, itemGuid(player, after), true, changedFields(a, b));
}

ubyte[] lootFlag(const Player player, PackedGuid enemy, bool enabled)
{
    struct Fields { ObjectData object; }
    Fields a, b;
    b.object.dynamicFlags = 4;
    return valuesBlock(player, enemy, false, enabled ? changedFields(a,b) : changedFields(b,a));
}

private void plainItem(ref ByteWriter w, uint entry)
{
    w.put(entry);
    w.pad(2); // no bonuses or modifiers
}

ubyte[] itemReceipt(const Player player, Stack stack, int slot, uint quantity, uint total)
{
    ByteWriter w;
    writeGuid(w, player);
    w.put!ubyte(255);
    w.put(slot);
    plainItem(w, stack.entry);
    w.put(0u);
    w.put(quantity);
    w.put(total);
    w.pad(4 * 4 + 1 + 4); // quest, encounter, battle pet
    auto guid = itemGuid(player, stack);
    writeCreate(w, guid);
    w.put(0u); // no toasts
    w.putBytes([ubyte(4), 0]); // chat notification
    return w.release();
}

ubyte[] xpGain(PackedGuid victim, int amount)
{
    ByteWriter w;
    writeCreate(w, victim);
    w.put(amount);
    w.put!ubyte(0);
    w.put(amount);
    w.put(1f);
    return w.release();
}

ubyte[] levelInfo(int level)
{
    ByteWriter w;
    w.put(level);
    w.pad(18 * 4); // no stat or talent gains in this sandbox
    return w.release();
}

ubyte[] openLoot(PackedGuid enemy, PackedGuid loot, Drop item)
{
    ByteWriter w;
    writeCreate(w, enemy);
    writeCreate(w, loot);
    w.putBytes([ubyte(17), 1, 0, 2]);
    w.put(0u); // coins
    w.put(item.count ? 1u : 0u);
    w.put(0u); // currencies
    if (item.count)
    {
        w.put!ubyte(0); // item, normal
        w.put(item.count);
        w.pad(2); // type and list index
        plainItem(w, item.entry);
    }
    w.put!ubyte(item.count ? 128 : 0);
    return w.release();
}

ubyte[] removeLoot(PackedGuid enemy, PackedGuid loot)
{
    ByteWriter w;
    writeCreate(w, enemy);
    writeCreate(w, loot);
    w.put!ubyte(0);
    return w.release();
}

ubyte[] closeLoot(PackedGuid enemy, PackedGuid loot)
{
    ByteWriter w;
    writeCreate(w, loot);
    writeCreate(w, enemy);
    return w.release();
}

bool readSwap(ref ByteReader r, bool explicitBags, ref Bag bag)
{
    r.skip(2 * (r.read!ubyte >> 6)); // InventoryUpdate, client predictions
    auto dest = explicitBags ? r.read!ubyte : 255;
    auto src = explicitBags ? r.read!ubyte : 255;
    auto b = r.read!ubyte;
    auto a = r.read!ubyte;
    enforce(r.empty, "trailing swap data");
    return src == 255 && dest == 255 && bag.move(a,b);
}

unittest
{
    import retail.protocol.self : initialFields;
    import retail.protocol.charscreen : roster;
    import std.algorithm : canFind;
    Player player;
    assert(player.bag.restock(player.id));
    auto before = initialFields(player);
    assert(player.bag.equip(35) && player.bag.equip(36));
    auto after = initialFields(player);
    assert(after.active.invSlots[15] == before.active.invSlots[35]);
    assert(after.active.invSlots[4] == before.active.invSlots[36]);
    assert(after.unit.minDamage == 20 && after.unit.maxDamage == 20);
    assert(after.unit.resistances[0] == 4 && after.unit.stats[0].base == 12);
    auto fields = changedFields(before, after);
    // Complete nested mask, two clear appearance bits, then the item entry.
    assert(fields.canFind(cast(const(ubyte)[])x"ffe0 19000000") && fields.canFind(cast(const(ubyte)[])x"ffe0 600a0000"));
    auto bytes = roster([player]);
    assert(bytes.canFind(cast(const(ubyte)[])x"19000000 00000000 07 15 06060000"));
    assert(bytes.canFind(cast(const(ubyte)[])x"600a0000 00000000 03 05 d1030000"));
}
