/**
 * Slot storage.
 *
 * A `Store!T` keeps values of `T` in a growing array of slots and hands out `Ref!T`: a slot and its
 * generation. Removing a value frees its slot for reuse and bumps its generation, so a reference kept
 * from before no longer finds anything (a stale reference is caught, not misdirected). Lookup is an
 * array index; iterating walks one array. A `SlotBits` is a set of slots, one bit each.
 *
 * Generations are 32 bits: a slot would have to be reused four billion times before an old reference
 * could alias a new value.
 */
module retail.store;

/// A reference to the value in a slot of a `Store!T`; `Ref!T.init` refers to nothing.
struct Ref(T)
{
    uint slot = uint.max;
    uint generation;

    /// Whether it refers to anything at all (it may still be stale).
    bool opCast(B : bool)() const pure nothrow @nogc @safe
    {
        return slot != uint.max;
    }
}

/// See the module documentation.
struct Store(T)
{
    @disable this(this);
    private T[] items;
    private uint[] generations; // odd: the slot holds a value
    private uint[] free;
    private size_t freeCount;
    private size_t live;

    /// Puts `value` in a free slot (or a new one), moved there.
    Ref!T add(T value) pure nothrow @safe
    {
        import std.algorithm.mutation : move;

        uint slot;
        if (freeCount)
            slot = free[--freeCount];
        else
        {
            slot = cast(uint) items.length;
            items.length += 1; // a new slot, default-initialized (T may not be copyable)
            generations ~= 0;
        }
        move(value, items[slot]);
        ++generations[slot];
        ++live;
        return Ref!T(slot, generations[slot]);
    }

    /// The value `r` refers to; null if it is gone (or `r` refers to nothing).
    inout(T)* opIndex(Ref!T r) inout pure nothrow @nogc @trusted
    {
        return holds(r.slot) && generations[r.slot] == r.generation ? &items[r.slot] : null;
    }

    /// The value in `slot`, which must hold one.
    ref inout(T) at(uint slot) inout pure nothrow @nogc @safe
    in (holds(slot))
    {
        return items[slot];
    }

    /// Whether `slot` holds a value.
    bool holds(uint slot) const pure nothrow @nogc @safe
    {
        return slot < items.length && (generations[slot] & 1);
    }

    /// The reference to the value in `slot` now.
    Ref!T refOf(uint slot) const pure nothrow @nogc @safe
    in (holds(slot))
    {
        return Ref!T(slot, generations[slot]);
    }

    /// Takes the value out; its slot is free, and references to it are stale. Nothing if already gone.
    void remove(Ref!T r) pure nothrow @safe
    {
        if (this[r] is null)
            return;
        items[r.slot] = T.init; // what it held is no longer reachable from here
        ++generations[r.slot];
        if (freeCount == free.length)
            free ~= r.slot;
        else
            free[freeCount] = r.slot;
        ++freeCount;
        --live;
    }

    /// How many values it holds.
    @property size_t length() const pure nothrow @nogc @safe
    {
        return live;
    }

    /// How many slots there are (held or free): the bound for `SlotBits` over them.
    @property size_t capacity() const pure nothrow @nogc @safe
    {
        return items.length;
    }

    /// Every value, with its slot.
    int opApply(scope int delegate(uint slot, ref T value) dg)
    {
        foreach (i, ref value; items)
            if (generations[i] & 1)
                if (const r = dg(cast(uint) i, value))
                    return r;
        return 0;
    }
}

/// A set of slots, one bit each. Not copied by assignment: a copy would share the bits but not the count, so a change
/// through one would leave the other's count wrong. `dup` makes an independent set.
struct SlotBits
{
    private ulong[] words;
    private size_t count_;

    @disable this(this);

    /// An independent copy.
    SlotBits dup() const pure nothrow @safe
    {
        SlotBits copy;
        copy.words = words.dup;
        copy.count_ = count_;
        return copy;
    }

    /// Whether `slot` is in it.
    bool opIndex(uint slot) const pure nothrow @nogc @safe
    {
        const w = slot >> 6;
        return w < words.length && (words[w] >> (slot & 63) & 1);
    }

    /// Puts `slot` in; whether it was not in before.
    bool add(uint slot) pure nothrow @safe
    {
        const w = slot >> 6;
        if (w >= words.length)
            words.length = w + 1;
        const bit = 1UL << (slot & 63);
        if (words[w] & bit)
            return false;
        words[w] |= bit;
        ++count_;
        return true;
    }

    /// Takes `slot` out; whether it was in.
    bool remove(uint slot) pure nothrow @nogc @safe
    {
        const w = slot >> 6;
        if (w >= words.length)
            return false;
        const bit = 1UL << (slot & 63);
        if (!(words[w] & bit))
            return false;
        words[w] &= ~bit;
        --count_;
        return true;
    }

    /// How many slots are in it.
    @property size_t length() const pure nothrow @nogc @safe
    {
        return count_;
    }

    /// Empties it.
    void clear() pure nothrow @nogc @safe
    {
        words[] = 0;
        count_ = 0;
    }

    /// Every slot in it, in order.
    int opApply(scope int delegate(uint slot) dg) const
    {
        import core.bitop : bsf;

        foreach (w, const full; words)
            for (ulong word = full; word;)
            {
                const b = bsf(word);
                word &= word - 1;
                if (const r = dg(cast(uint)(w * 64 + b)))
                    return r;
            }
        return 0;
    }
}

unittest
{
    static struct Thing
    {
        int value;
    }

    Store!Thing store;
    const a = store.add(Thing(1)), b = store.add(Thing(2));
    assert(store[a].value == 1 && store[b].value == 2 && store.length == 2);
    store.remove(a);
    assert(store[a] is null && store.length == 1, "gone");
    const freeSlot = Ref!Thing(a.slot, a.generation + 1);
    assert(store[freeSlot] is null);
    store.remove(freeSlot);
    assert(store.length == 1);
    const c = store.add(Thing(3));
    assert(c.slot == a.slot && c.generation != a.generation, "the slot is reused under a new generation");
    assert(store[a] is null && store[c].value == 3, "the old reference does not find the new value");
    assert(!Ref!Thing.init && store[Ref!Thing.init] is null);
    int sum;
    foreach (slot, ref t; store)
        sum += t.value;
    assert(sum == 5);
    store.remove(a); // stale: nothing happens
    assert(store.length == 2);

    SlotBits bits;
    assert(bits.add(3) && bits.add(200) && !bits.add(3) && bits.length == 2);
    assert(bits[3] && bits[200] && !bits[4] && !bits[100_000]);
    uint[] all;
    foreach (slot; bits)
        all ~= slot;
    assert(all == [3, 200]);
    assert(bits.remove(3) && !bits.remove(3) && bits.length == 1);
}
