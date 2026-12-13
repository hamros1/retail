/// Character-owned state. A pending drop is rolled once, even across reconnects.
module retail.rewards;

import std.algorithm : min, swap;

enum firstSlot = 35;
enum bagSize = 16;
enum chestSlot = 4;
enum mainHandSlot = 15;
enum inventorySize = bagSize + 2;
enum maxPlayerLevel = 90;

struct Drop
{
    uint entry, count, limit;
}

struct Respawn
{
    uint id;
    long readyAt;
    Drop pending;
    float[4] position;
}

struct Rule
{
    Drop item = Drop(2589, 2, 1000);
    uint chance = 100;
    int xp = 200;
}

struct Stack
{
    ulong id;
    uint entry, count;
}

struct Supply
{
    uint entry, limit, quantity;
    uint inventoryType, subclass, display, appearance, sheathe, spell;
    int strength, damage, armor, healing;

    uint destination() const
    {
        if (inventoryType == 21) return mainHandSlot;
        if (inventoryType == 5) return chestSlot;
        return uint.max;
    }
}

immutable Supply[] defaults = [
    Supply(25,1,1,21,7,1542,15,3,0,2,8,0,0),
    Supply(2656,1,1,5,3,977,915,0,0,0,0,4,0),
    Supply(118,200,2,0,1,0,0,0,439,0,0,0,30),
    Supply(117,20,2,0,5,0,0,0,433,0,0,0,20)
];

struct GearStats
{
    int strength, bonusDamage, armor;
    int outgoing() const { return 10 + strength + bonusDamage; }
    int incoming() const { return 16 - min(15, armor); }
}

struct Bag
{
    // Backpack first, followed by chest and main hand. Translate wire slots
    // only at the boundaries so auto-placement cannot equip a new drop.
    Stack[inventorySize] slots;
    immutable(Supply)[] supplies = defaults;

    static uint index(uint slot)
    {
        if (slot == chestSlot) return bagSize;
        if (slot == mainHandSlot) return bagSize + 1;
        return valid(slot) ? slot - firstSlot : inventorySize;
    }

    static uint position(size_t i)
    {
        assert(i < inventorySize);
        return i < bagSize ? cast(uint)i + firstSlot : i == bagSize ? chestSlot : mainHandSlot;
    }

    Supply info(uint entry) const
    {
        foreach (ref item; supplies) if (item.entry == entry) return item;
        return Supply.init;
    }

    GearStats stats() const
    {
        GearStats result;
        foreach (ref stack; slots[bagSize..$])
        {
            auto item = info(stack.entry);
            result.strength += item.strength;
            result.bonusDamage += item.damage;
            result.armor += item.armor;
        }
        return result;
    }

    bool fits(uint slot, Stack stack) const
    {
        return index(slot) < inventorySize && (!stack.id || valid(slot) ||
            (stack.count == 1 && info(stack.entry).destination == slot));
    }

    bool equip(uint src)
    {
        if (!valid(src)) return false;
        return move(src, info(slots[index(src)].entry).destination);
    }

    bool store(uint src)
    {
        if (src != chestSlot && src != mainHandSlot) return false;
        foreach (i; 0 .. bagSize)
            if (!slots[i].id) return move(src, position(i));
        return false;
    }

    bool needsSupplies() const
    {
        foreach (ref item; supplies)
            if (total(item.entry) < item.quantity) return true;
        return false;
    }

    bool restock(ulong owner)
    {
        Bag next = this;
        foreach (ref item; supplies)
        {
            auto have = total(item.entry);
            if (have < item.quantity && !next.add(owner, Drop(item.entry, item.quantity - have, item.limit)))
                return false;
        }
        if (next.slots == slots) return false;
        this = next;
        return true;
    }

    static bool valid(uint slot)
    {
        return slot >= firstSlot && slot < firstSlot + bagSize;
    }

    bool move(uint a, uint b)
    {
        auto src = index(a), dest = index(b);
        if (src == inventorySize || dest == inventorySize || src == dest ||
            (!slots[src].id && !slots[dest].id) ||
            !fits(b, slots[src]) || !fits(a, slots[dest])) return false;
        swap(slots[src], slots[dest]);
        return true;
    }

    uint total(uint entry) const
    {
        uint result;
        foreach (ref stack; slots)
            if (stack.entry == entry) result += stack.count;
        return result;
    }

    // IDs follow stacks when moved. Reserve a small range per character.
    private ulong unused(ulong owner) const
    {
        nextId: foreach (i; 1 .. inventorySize + 1)
        {
            auto id = (owner << 8) | i;
            foreach (ref stack; slots) if (stack.id == id) continue nextId;
            return id;
        }
        assert(0);
    }

    bool add(ulong owner, Drop drop)
    {
        if (!owner || owner > (ulong.max >> 8) || !drop.entry || !drop.count || !drop.limit) return false;
        Bag next = this;
        foreach (ref stack; next.slots[0..bagSize])
        {
            if (stack.entry != drop.entry || stack.count >= drop.limit) continue;
            uint n = min(drop.count, drop.limit - stack.count);
            stack.count += n;
            drop.count -= n;
            if (!drop.count) break;
        }
        foreach (ref stack; next.slots[0..bagSize])
        {
            if (!drop.count) break;
            if (stack.id) continue;
            uint n = min(drop.count, drop.limit);
            stack = Stack(next.unused(owner), drop.entry, n);
            drop.count -= n;
        }
        if (drop.count) return false;
        this = next;
        return true;
    }
}

int threshold(ubyte level)
{
    return level >= maxPlayerLevel ? 0 : 400 + 100 * (level - 1);
}

struct Progress
{
    ubyte level = 1;
    int xp;
    Bag bag;
    long potionReadyAt;

    int potionRemaining(long now) const
    {
        if (potionReadyAt <= now) return 0;
        return cast(int)min(300L, potionReadyAt - now) * 1000;
    }

    int killed(Rule rule, uint roll, ref Drop pending)
    {
        pending = roll < rule.chance ? rule.item : Drop.init;
        int gain = level < maxPlayerLevel ? rule.xp : 0;
        long remaining = cast(long)xp + gain;
        while (level < maxPlayerLevel && remaining >= threshold(level))
        {
            remaining -= threshold(level);
            ++level;
        }
        xp = level == maxPlayerLevel ? 0 : cast(int)remaining;
        return gain;
    }

    bool take(ulong owner, ref Drop pending)
    {
        if (!bag.add(owner, pending)) return false;
        pending = Drop.init;
        return true;
    }
}

unittest
{
    Progress p;
    Drop pending;
    auto rule = Rule.init;
    rule.chance = 50;
    assert(p.killed(rule, 50, pending) == 200 && !p.take(1, pending));
    assert(p.killed(rule, 49, pending) == 200 && p.level == 2 && p.xp == 0);
    assert(p.take(1, pending) && !p.take(1, pending));
    auto first = p.bag.slots[0];
    assert(!p.bag.move(34, 50) && !p.bag.move(35, 51));
    assert(p.bag.move(35, 50) && p.bag.slots[15] == first);
    assert(p.bag.add(1, Drop(2589, 1000, 1000)));
    assert(p.bag.slots[15].count == 1000 && p.bag.slots[0].count == 2 && p.bag.slots[0].id != first.id);
    auto before = p.bag;
    pending = Drop(2589, 15000, 1000);
    assert(!p.take(1, pending) && p.bag == before && pending.count == 15000);
    rule.xp = 1200;
    p.killed(rule, 99, pending);
    assert(p.level == 4 && p.xp == 100);
    p.level = 89;
    p.xp = threshold(89) - 1;
    assert(p.killed(rule, 0, pending) && p.level == 90 && p.xp == 0 && !p.killed(rule, 0, pending));
}

unittest
{
    Bag b;
    assert(b.restock(7) && !b.restock(7));
    assert(!b.move(35, chestSlot) && !b.move(37, mainHandSlot));
    assert(b.equip(35) && b.equip(36));
    assert(!b.restock(7) && b.stats.outgoing == 20 && b.stats.incoming == 12);
    assert(b.slots[Bag.index(mainHandSlot)].id == (7 << 8) + 1);
    assert(!b.move(mainHandSlot, chestSlot) && !b.move(37, chestSlot));
    assert(b.add(7, Drop(2589,14,1)) && !b.store(mainHandSlot));
    assert(b.total(2589) == 14 && !b.add(7, Drop(2589,1,1)));
    assert(b.slots[15].id == (7 << 8) + 18);
    b.slots[0] = Stack.init;
    assert(b.store(mainHandSlot) && b.stats.outgoing == 10 && b.stats.incoming == 12);
    b.slots[3] = Stack.init;
    assert(b.add(7, Drop(2589,1,1)));
    b.slots[2].count = 1;
    assert(!b.restock(7) && b.slots[2].count == 1);
}
