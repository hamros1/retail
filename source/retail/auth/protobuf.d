/// Bounded protobuf wire subset for the local RPC service.
module retail.auth.protobuf;

import std.exception : enforce;
import retail.bytes : ByteReader, ByteWriter;

struct Proto
{
    private ByteWriter w;
    const(ubyte)[] data() const { return w.data; }

    private void varint(ulong value)
    {
        while (value >= 128)
        {
            w.put(cast(ubyte)(value | 128));
            value >>= 7;
        }
        w.put(cast(ubyte)value);
    }

    void number(uint field, ulong value)
    {
        varint(field << 3);
        varint(value);
    }

    void fixed(uint field, uint value)
    {
        varint((field << 3) | 5);
        w.put(value);
    }

    void bytes(uint field, scope const(ubyte)[] value)
    {
        varint((field << 3) | 2);
        varint(value.length);
        w.putBytes(value);
    }

    void text(uint field, scope const(char)[] value)
    {
        bytes(field, cast(const(ubyte)[])value);
    }
}

private ulong varint(ref ByteReader reader)
{
    ulong result;
    for (uint shift = 0; shift < 64; shift += 7)
    {
        auto b = reader.read!ubyte;
        enforce(shift < 63 || b <= 1, "varint overflow");
        result |= ulong(b & 127) << shift;
        if (!(b & 128)) return result;
    }
    throw new Exception("overlong varint");
}

struct Field
{
    uint id, kind;
    ulong value;
    const(ubyte)[] data;
}

struct Fields
{
    Field[] all;

    this(const(ubyte)[] bytes)
    {
        auto r = ByteReader(bytes);
        while (!r.empty)
        {
            auto tag = varint(r);
            enforce(tag >= 8 && tag <= uint.max && all.length < 128, "invalid field or count");
            Field f;
            f.id = cast(uint)(tag >> 3);
            f.kind = tag & 7;
            switch (f.kind)
            {
                case 0: f.value = varint(r); break;
                case 1: f.value = r.read!ulong; break;
                case 2:
                    auto n = varint(r);
                    enforce(n <= r.remaining, "truncated protobuf");
                    f.data = r.readBytes(cast(size_t)n);
                    break;
                case 5: f.value = r.read!uint; break;
                default: throw new Exception("invalid protobuf type");
            }
            all ~= f;
        }
    }

    private Field one(uint id, uint kind, bool required) const
    {
        Field result;
        foreach (ref f; all)
            if (f.id == id)
            {
                enforce(!result.id && f.kind == kind, "duplicate or mistyped field");
                result = f;
            }
        enforce(!required || result.id, "missing field");
        return result;
    }

    uint number(uint id, bool required = true) const
    {
        auto n = one(id, 0, required).value;
        enforce(n <= uint.max, "integer overflow");
        return cast(uint)n;
    }

    uint fixed(uint id) const { return cast(uint)one(id, 5, true).value; }
    const(ubyte)[] bytes(uint id, bool required = true) const { return one(id, 2, required).data; }
    string text(uint id) const { return (cast(const(char)[])bytes(id)).idup; }
}

unittest
{
    import std.exception : assertThrown;
    Proto p;
    p.number(1, 70961);
    p.fixed(11, 0xfeed0102);
    p.text(5, "WoW");
    auto fields = Fields(p.data);
    assert(fields.number(1) == 70961 && fields.fixed(11) == 0xfeed0102 && fields.text(5) == "WoW");
    assertThrown(fields.number(5));
    assertThrown(Fields([10, 4, 1]));
    assertThrown(Fields([8, 255, 255, 255, 255, 255, 255, 255, 255, 255, 2]));
    assertThrown(Fields([8, 1, 8, 1]).number(1));
}
