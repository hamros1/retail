/// 70961 VALUES updates, generated from the same records as CREATE.
module retail.protocol.fields.delta;

import retail.bytes : ByteWriter;
import retail.protocol.fields.generator;
import std.algorithm : min, sort;
import std.exception : enforce;
import std.traits : Unqual, getUDAs, isStaticArray;

/// The change mask and list masks share a bit stream. Alignment is explicit.
private struct BitStream
{
    ByteWriter bytes;
    ubyte partial;
    uint used;

    void put(uint value, uint width)
    {
        assert(width <= 32);
        foreach_reverse (i; 0 .. width)
        {
            partial |= ((value >> i) & 1) << (7 - used);
            if (++used == 8) flush();
        }
    }

    void flush()
    {
        if (used) bytes.put(partial);
        partial = 0;
        used = 0;
    }
}

private struct ListChange
{
    uint bit;
    uint size;
    uint[] words;

    void writeMask(ref BitStream stream) const
    {
        stream.put(size, 32);
        foreach (i, word; words)
        {
            auto width = min(32u, size - 32u * cast(uint)i);
            // Full words of a long, byte-aligned list use scalar byte order.
            if (size > 32 && !stream.used && width == 32)
                stream.bytes.put(word);
            else
                stream.put(word, width);
        }
    }
}

private struct ArrayChange
{
    // One array group can span several declarations (power and regen).
    // Values are transmitted by row, even though bit numbers run by column.
    uint order;
    ubyte[] payload;
}

private struct Changes(uint size)
{
    uint[(size + 31) / 32] words;
    uint present;
    ListChange[] lists;
    ByteWriter elements, scalars;
    ArrayChange[] arrays;

    void mark(uint bit)
    {
        assert(bit < size);
        words[bit / 32] |= 1u << (bit % 32);
        present |= 1u << (bit / 32);
    }

    bool has(uint bit) const
    {
        return (words[bit / 32] & (1u << (bit % 32))) != 0;
    }

    void list(E)(Change field, const(E)[] before, const(E)[] after)
    {
        ListChange change;
        change.bit = field.bit;
        change.size = cast(uint)after.length;
        change.words = new uint[(after.length + 31) / 32];
        foreach (i, ref entry; after)
        {
            if (i < before.length && before[i] == entry) continue;
            change.words[i / 32] |= 1u << (i % 32);
            writeCreate(elements, entry);
        }
        lists ~= change;
    }

    void cell(T)(Change field, uint row, uint bit, const ref T before, const ref T after)
    {
        if (before == after) return;
        mark(bit);
        ByteWriter value;
        writeCreate(value, after);
        arrays ~= ArrayChange((field.parent * size + row) * size + bit, value.release());
    }

    void collect(Change field, T)(const ref T before, const ref T after)
    {
        static assert(field.parent < field.bit && field.bit < size);
        if (before == after) return;
        mark(field.parent);
        alias F = Unqual!T;
        static if (isStaticArray!F)
        {
            foreach (uint i; 0 .. F.length)
            {
                static if (is(typeof(F.init[0]) == struct) && !is(typeof(F.init[0]) == PackedGuid))
                {
                    static foreach (j; 0 .. F.init[0].tupleof.length)
                        cell(field, i, cast(uint)(field.bit + j * F.length + i),
                            before[i].tupleof[j], after[i].tupleof[j]);
                }
                else
                    cell(field, i, field.bit + i, before[i], after[i]);
            }
        }
        else
        {
            mark(field.bit);
            static if (is(F == Collection!E, E))
                list(field, before.items, after.items);
            else
                writeCreate(scalars, after);
        }
    }

    void emit(uint typeId)(ref ByteWriter w)
    {
        BitStream stream;
        static if (size <= 32)
            stream.put(words[0], size);
        else
        {
            stream.put(present, words.length);
            foreach (word; words)
                if (word) stream.put(word, 32);
        }
        static if (typeId == 6) stream.put(0, 1); // party mask is present
        static if (typeId == 5) stream.flush();
        static if (typeId == 7)
        {
            // Known titles share the group header. The next batch of masks
            // starts on a new byte, including when titles didn't change.
            foreach (ref entry; lists)
                if (entry.bit < 11) entry.writeMask(stream);
            stream.flush();
            foreach (ref entry; lists)
                if (entry.bit >= 11) entry.writeMask(stream);
        }
        else
            foreach (ref entry; lists) entry.writeMask(stream);
        stream.flush();
        w.putBytes(stream.bytes.data);
        w.putBytes(elements.data);
        w.putBytes(scalars.data);
        // Presence bits for absent optional subrecords in the final group.
        static if (typeId == 5) { if (has(128)) w.put!ubyte(0); }
        static if (typeId == 6) { if (has(32)) w.put!ubyte(0); }
        static if (typeId == 7) { if (has(134)) w.put!ubyte(0); }
        sort!"a.order < b.order"(arrays);
        foreach (ref item; arrays) w.putBytes(item.payload);
    }
}

private uint writeGroup(T)(ref ByteWriter w, const ref T before, const ref T after)
{
    enum group = getUDAs!(T, Projection)[0];
    Changes!(group.maskSize) changes;
    static foreach (i; 0 .. T.tupleof.length)
    {{
        alias member = __traits(getMember, T, __traits(identifier, T.tupleof[i]));
        static if (getUDAs!(member, Change).length)
        {
            enum field = getUDAs!(member, Change)[0];
            changes.collect!field(before.tupleof[i], after.tupleof[i]);
        }
        else
        {
            // A change that needs an unimplemented nested mask must never
            // advance the baseline silently or be sent in CREATE format.
            enforce(before.tupleof[i] == after.tupleof[i],
                "unsupported incremental field " ~ T.stringof ~ "." ~ __traits(identifier, member));
        }
    }}
    if (!changes.present) return 0;
    changes.emit!(group.typeId)(w);
    return 1u << group.typeId;
}

/// Return a group mask and its payloads. An unchanged snapshot emits nothing.
ubyte[] changedFields(T)(const ref T before, const ref T after)
{
    ByteWriter w;
    uint mask;
    w.put(mask);
    static foreach (i; 0 .. T.tupleof.length)
        mask |= writeGroup(w, before.tupleof[i], after.tupleof[i]);
    if (!mask) return null;
    w.patch(0, mask);
    return w.release();
}

unittest
{
    // At 32 elements the whole mask is still MSB-first. A longer list
    // switches to little-endian full words only at a byte boundary.
    BitStream stream;
    auto change = ListChange(11, 32, [1u]);
    change.writeMask(stream);
    stream.flush();
    assert(stream.bytes.release() == x"00000020 00000001");
    change = ListChange(11, 33, [1u, 1u]);
    change.writeMask(stream);
    stream.flush();
    assert(stream.bytes.release() == x"00000021 01000000 80");
    stream.put(0, 1);
    change.writeMask(stream);
    stream.flush();
    assert(stream.bytes.release() == x"00000010 80000000 c0");
    change = ListChange(11, 0, []);
    change.writeMask(stream);
    stream.flush();
    assert(stream.bytes.release() == x"00000000");
}

unittest
{
    import retail.protocol.fields.v70961 : SelfFields, Customization;
    import std.exception : assertThrown;
    SelfFields original;
    auto next = original;
    assert(changedFields(original, next) is null);

    // Independent group masks, a nested dynamic record and a high bit in
    // the final active-player word. Array values follow the scalar region.
    next.object.scale = 0.5f;
    next.player.customizations.replace([Customization(42, 51)]);
    next.active.itemUpgradeHighWatermark[16] = 1.0f;
    assert(changedFields(original, next) == x"c1000000
        90 0000003f
        00200000012000000018 2a000000 33000000
        c0008000000000010000 0000803f");

    next = original;
    next.unit.powers[1].current = 5;
    next.unit.regen[0].flat = 1.0f;
    assert(changedFields(original, next) == x"20000000 30 00002800 00000001 0000803f 05000000");

    next = original;
    next.player.questLog[0].id = 1;
    assertThrown!Exception(changedFields(original, next));
    assertThrown!Exception(next.active.knownTitles.replace(new ulong[4097]));
}
