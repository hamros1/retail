/// Generate create-update writers from a build's wire-ordered declarations.
module retail.protocol.fields.generator;

import retail.bytes : ByteWriter;
import std.exception : enforce;
import std.traits : Unqual, hasUDA, isStaticArray, isIntegral;

/// Only explicitly marked records are serialized. Host padding is never copied.
struct WireRecord {}

/// Group metadata for VALUES updates. Field indexes are local to the group.
struct Projection
{
    uint typeId, maskSize;
}

struct Change
{
    uint parent, bit;
}

/// A snapshot owns its contents, so copying a player and editing the copy
/// cannot mutate the baseline that the client has already seen.
struct Collection(T)
{
    private immutable(T)[] storage;

    @property const(T)[] items() const { return storage; }

    void replace(scope const(T)[] values)
    {
        enforce(values.length <= 4096, "sandbox collection limit exceeded");
        storage = values.idup;
    }
}

/// In CREATE the count and payload are separated by other fields.
/// One marker in each record places its dynamic payloads in schema order.
struct CollectionData {}

void writeMember(size_t i, T)(ref ByteWriter w, const ref T record)
{
    static if (is(Unqual!(typeof(record.tupleof[i])) == CollectionData))
    {
        static foreach (j; 0 .. T.tupleof.length)
        {{
            static if (is(Unqual!(typeof(record.tupleof[j])) == Collection!E, E))
            {
                static assert(j < i, "collection count must precede its payload");
                foreach (ref element; record.tupleof[j].items)
                    writeCreate(w, element);
            }
        }}
    }
    else
        writeCreate(w, record.tupleof[i]);
}

/// Count of a collection whose elements are not implemented for this projection.
/// No mutable count is exposed because the corresponding elements would be absent.
struct EmptyList {}
struct EmptyCString24 {}

struct PackedGuid
{
    ulong low, high;
}

/// One MSB-first group, padded at the end to the next byte boundary.
struct Bits(uint width)
{
    static assert(width > 0 && width <= 32);
    uint value;
}

/// Absent conditionals or empty counts that would otherwise require payloads.
struct ZeroBits(uint width) {}

/// UTF-8 byte length followed by absent optional flags in the same bit group.
struct SizedName(uint lengthBits, uint absentBits)
{
    static assert(lengthBits > 0 && lengthBits + absentBits <= 32);
    string text;
}

private void writeBits(uint width)(ref ByteWriter w, uint value)
{
    enforce(value < (1UL << width), "update field does not fit its bit width");
    enum bytes = (width + 7) / 8;
    const aligned = value << (bytes * 8 - width);
    foreach_reverse (i; 0 .. bytes)
        w.put(cast(ubyte)(aligned >> (8 * i)));
}

/// Each concrete schema instantiates a straight-line writer per record and
/// a loop per fixed array. Reordering a declaration changes the wire order.
void writeCreate(T)(ref ByteWriter w, const ref T value)
{
    alias Field = Unqual!T;
    static if (is(Field == PackedGuid))
    {
        import std.bitmanip : nativeToLittleEndian;
        ushort mask;
        auto start = w.length;
        w.put(mask);
        foreach (half, word; [value.low, value.high])
            foreach (i, b; nativeToLittleEndian(word))
                if (b)
                {
                    mask |= 1 << (half * 8 + i);
                    w.put(b);
                }
        w.patch(start, mask);
    }
    else static if (is(Field == Collection!E, E))
        w.put(cast(uint)value.items.length);
    else static if (is(Field == EmptyList))
        w.put(0u);
    else static if (is(Field == EmptyCString24))
        writeBits!24(w, 1); // length includes a terminator, empty payload omitted
    else static if (is(Field == ZeroBits!count, uint count))
        writeBits!count(w, 0);
    else static if (is(Field == Bits!width, uint width))
        writeBits!width(w, value.value);
    else static if (is(Field == SizedName!(n, flags), uint n, uint flags))
    {
        enforce(value.text.length < (1UL << n), "update name too long");
        writeBits!(n + flags)(w, cast(uint)value.text.length << flags);
        w.putBytes(cast(const(ubyte)[])value.text);
    }
    else static if (isStaticArray!Field)
    {
        foreach (ref item; value)
            writeCreate(w, item);
    }
    else static if (is(Field == struct) && hasUDA!(Field, WireRecord))
    {
        static foreach (i; 0 .. Field.tupleof.length)
            writeMember!i(w, value);
    }
    else static if (isIntegral!Field || is(Field == float))
        w.put(value);
    else
        static assert(false, "unsupported create field: " ~ Field.stringof);
}

unittest
{
    import std.exception : assertThrown;
    import std.array : replicate;
    @WireRecord struct Sample
    {
        short[2] numbers;
        PackedGuid guid;
        SizedName!(6, 3) name;
        uint end;
    }
    Sample row;
    row.numbers = [cast(short)-2, cast(short)0x103];
    row.guid = PackedGuid(0x0400, 0x8100000000000005);
    row.name.text = "Å"; // two UTF-8 bytes
    row.end = 0x01020304;
    ByteWriter w;
    writeCreate(w, row);
    assert(w.data == [0xfe, 0xff, 3, 1, 2, 0x81, 4, 5, 0x81, 8, 0, 0xc3, 0x85, 4, 3, 2, 1]);
    row.name.text = "x".replicate(63);
    w.clear();
    writeCreate(w, row.name);
    assert(w.length == 65 && w.data[0] == 0xfc && w.data[1] == 0);
    row.name.text ~= "x";
    assertThrown!Exception(writeCreate(w, row.name));
    Bits!2 mask = Bits!2(3);
    w.clear();
    writeCreate(w, mask);
    assert(w.data == [0xc0]);
    mask.value = 4;
    assertThrown!Exception(writeCreate(w, mask));
}
