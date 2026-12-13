/// Build 70961 inventory requests and instant self-use casts.
module retail.protocol.gear;

import retail.bytes : ByteReader, ByteWriter;
import retail.protocol.charscreen : Player, readGuid, writeGuid;
import retail.protocol.fields.generator : PackedGuid, writeCreate;
import retail.protocol.rewards : itemGuid, readSwap;
import retail.rewards : Bag, bagSize;
import retail.world.session.opcodes;
import std.exception : enforce;

bool readInventory(uint op, ref ByteReader r, const Player player, ref Bag bag)
{
    if (op == swapItem || op == swapInvItem) return readSwap(r, op == swapItem, bag);
    r.skip(2 * (r.read!ubyte >> 6)); // predicted changes
    if (op == autoEquipSlot)
    {
        auto guid = readGuid(r);
        auto slot = r.read!ubyte;
        enforce(r.empty, "trailing equip slot data");
        foreach (i, stack; bag.slots[0..bagSize])
            if (stack.id && guid == itemGuid(player, stack) && bag.info(stack.entry).destination == slot)
                return bag.move(Bag.position(i), slot);
        return false;
    }
    bool backpack = true;
    if (op == autoStoreBag) backpack = r.read!ubyte == 255;
    auto container = r.read!ubyte;
    auto src = r.read!ubyte;
    enforce(r.empty, "trailing auto-equip data");
    if (!backpack || container != 255) return false;
    return op == autoStoreBag || !Bag.valid(src) ? bag.store(src) : bag.equip(src);
}

ubyte[] inventoryFailure(int result)
{
    ByteWriter w;
    w.put(result);
    w.pad(5); // no item GUIDs or container type
    return w.release();
}

struct Use
{
    ubyte container, slot;
    PackedGuid item, castId;
    uint spell;
    bool simple;
}

// The only supported effects are untargeted or self-targeted. Never use
// predicted inventory, movement or effect values from a cast to change state.
Use readUse(ref ByteReader r, const Player player)
{
    Use use;
    use.container = r.read!ubyte;
    use.slot = r.read!ubyte;
    use.item = readGuid(r);
    use.castId = readGuid(r);
    r.skip(1 + 3 * 4);
    use.spell = r.read!uint;
    r.skip(8); // client visuals
    auto flags = r.read!uint;
    auto target = readGuid(r);
    auto item = readGuid(r);
    auto house = readGuid(r);
    if ((flags & ~2u) || (target != PackedGuid.init && target != PackedGuid(player.id, player.guidHigh)) ||
        item != PackedGuid.init || house != PackedGuid.init || r.read!ushort) return use;
    r.skip(8); // trajectory
    if (readGuid(r) != PackedGuid.init || r.read!uint || r.read!uint || r.read!uint || r.read!ubyte) return use;
    auto optional = r.read!ubyte;
    if (optional & 0x80) r.skip(4);
    use.simple = !(optional & 0x78) && r.empty;
    return use;
}

ubyte[] prepareUse(Use use, PackedGuid castId)
{
    ByteWriter w;
    writeCreate(w, use.castId);
    writeCreate(w, castId);
    return w.release();
}

ubyte[] rejectUse(Use use, int reason)
{
    ByteWriter w;
    writeCreate(w, use.castId);
    w.put(use.spell);
    w.pad(8);
    w.put(reason);
    w.pad(10);
    return w.release();
}

ubyte[] completeUse(const Player player, Use use, PackedGuid castId, uint ticks)
{
    ByteWriter w;
    writeCreate(w, use.item);
    writeGuid(w, player);
    writeCreate(w, castId);
    w.pad(2); // original cast
    w.put(use.spell);
    w.pad(8 + 12); // visual and cast flags
    w.put(ticks);
    w.put(2u); // target unit
    writeGuid(w, player);
    w.pad(6); // no item, house, locations or name
    w.pad(8 + 5 + 8 + 10); // trajectory, ammo, immunity, prediction
    w.putBytes([ubyte(0),1,0,0,0,1]); // one hit and one hit status
    w.pad(6); // misses, power, runes, points
    writeGuid(w, player);
    w.pad(2); // hit and no advanced log
    return w.release();
}

ubyte[] potionHistory(uint spell, int remainingMs)
{
    ByteWriter w;
    w.put(1u);
    w.put(spell);
    w.put(118u);
    w.put(30u); // healing potion category
    w.put(remainingMs);
    w.put(remainingMs);
    w.put(1f);
    w.put!ubyte(0);
    return w.release();
}

unittest
{
    import retail.rewards : mainHandSlot;
    Player player;
    Bag bag;
    assert(bag.restock(player.id));
    auto sword = bag.slots[0];
    auto original = bag;
    // Equip by GUID, move back via auto-store, then try two invalid moves.
    auto equip = ByteReader(x"00 03a00101040c 0f");
    assert(readInventory(autoEquipSlot, equip, player, bag));
    assert(bag.slots[Bag.index(mainHandSlot)] == sword);
    auto store = ByteReader(x"00 ff ff 0f");
    assert(readInventory(autoStoreBag, store, player, bag) && bag == original);
    auto wrongGuid = ByteReader(x"00 03a00102040c 0f");
    assert(!readInventory(autoEquipSlot, wrongGuid, player, bag) && bag == original);
    auto otherBag = ByteReader(x"00 01 ff 0f 23");
    assert(!readInventory(swapItem, otherBag, player, bag) && bag == original);
}
