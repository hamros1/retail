/**
 * Little-endian byte streams for reading and writing network packets.
 *
 * `ByteWriter` appends to a dynamic array. `ByteReader` reads from a slice
 * and copies nothing. If a packet has not fully arrived, the reader throws
 * `IncompletePacketException`, and the caller waits for more data before
 * trying again.
 */
module retail.bytes;

import std.bitmanip : littleEndianToNative, nativeToLittleEndian;
import std.exception : basicExceptionCtors;
import std.traits : isFloatingPoint, isIntegral, isSomeChar;

/// Thrown when a packet is malformed. The connection should be dropped.
class PacketException : Exception
{
    mixin basicExceptionCtors;
}

/// Thrown when more bytes are needed to decode a packet. The caller should retry later.
class IncompletePacketException : PacketException
{
    mixin basicExceptionCtors;
}

/// Types that are written as a fixed number of little-endian bytes.
enum isWireScalar(T) = !is(T == enum)
    && (isIntegral!T || isFloatingPoint!T || isSomeChar!T || is(T == bool));

/// The raw bits of a float.
uint floatBits(float f) pure nothrow @nogc @safe
{
    union Bits { float f; uint u; }
    return Bits(f).u;
}

/// The float with these raw bits.
float bitsFloat(uint i) pure nothrow @nogc @safe
{
    union Bits { uint u; float f; }
    return Bits(i).f;
}

/// Builds a packet by appending little-endian values.
struct ByteWriter
{
    private ubyte[] buffer;

    /// Bytes written so far.
    @property const(ubyte)[] data() const pure nothrow @nogc @safe
    {
        return buffer;
    }

    /// Number of bytes written so far.
    @property size_t length() const pure nothrow @nogc @safe
    {
        return buffer.length;
    }

    /// Appends a scalar in little-endian order.
    void put(T)(const T value) if (isWireScalar!T)
    {
        static if (is(T == bool))
            buffer ~= cast(ubyte)(value ? 1 : 0);
        else
        {
            const bytes = nativeToLittleEndian(value);
            buffer ~= bytes[];
        }
    }

    /**
     * Forgets what was written but keeps the memory, so a writer that is used again and again
     * (a cluster link's output) stops allocating once it has grown to its working size. Slices of
     * `data` taken before must no longer be used.
     */
    void clear() pure nothrow @trusted
    {
        buffer.length = 0;
        buffer.assumeSafeAppend();
    }

    /// Forgets what was written from `length` on (keeping the memory).
    void truncate(size_t length) pure nothrow @trusted
    in (length <= buffer.length)
    {
        buffer.length = length;
        buffer.assumeSafeAppend();
    }

    /// Overwrites a scalar written earlier at `offset` (a length known only at the end).
    void patch(T)(size_t offset, const T value) if (isWireScalar!T)
    in (offset + T.sizeof <= buffer.length)
    {
        const bytes = nativeToLittleEndian(value);
        buffer[offset .. offset + T.sizeof] = bytes[];
    }

    /// Appends raw bytes.
    void putBytes(scope const(ubyte)[] bytes) pure nothrow @safe
    {
        buffer ~= bytes;
    }

    void pad(size_t count) pure nothrow @safe
    {
        buffer.length += count;
    }

    /// Returns the written bytes and resets the writer.
    ubyte[] release() pure nothrow @safe
    {
        auto result = buffer;
        buffer = null;
        return result;
    }
}

/// Reads little-endian values from a slice of bytes.
struct ByteReader
{
    private const(ubyte)[] data;
    private size_t offset;

    // Checked around every public method; the attributes let pure/@nogc methods call it.
    pure nothrow @nogc @safe invariant ()
    {
        assert(offset <= data.length, "read position past the end of the buffer");
    }

    this(const(ubyte)[] data) pure nothrow @nogc @safe
    {
        this.data = data;
    }

    /// Number of bytes consumed so far.
    @property size_t position() const pure nothrow @nogc @safe
    {
        return offset;
    }

    /// Number of bytes not yet read.
    @property size_t remaining() const pure nothrow @nogc @safe
    {
        return data.length - offset;
    }

    /// Whether every byte has been read.
    @property bool empty() const pure nothrow @nogc @safe
    {
        return remaining == 0;
    }

    /// Throws `IncompletePacketException` unless `count` more bytes are available.
    void ensureAvailable(size_t count) const pure @safe
    {
        if (remaining < count)
            throw new IncompletePacketException("packet truncated");
    }

    /// Reads a scalar stored in little-endian order.
    T read(T)() if (isWireScalar!T)
    {
        static if (is(T == bool))
            return read!ubyte != 0;
        else
        {
            ensureAvailable(T.sizeof);
            ubyte[T.sizeof] bytes = data[offset .. offset + T.sizeof];
            offset += T.sizeof;
            return littleEndianToNative!T(bytes);
        }
    }

    /// Returns the next `count` bytes as a slice of the underlying buffer, without copying.
    const(ubyte)[] readBytes(size_t count) pure @safe
    {
        ensureAvailable(count);
        auto slice = data[offset .. offset + count];
        offset += count;
        return slice;
    }

    /// Skips `count` bytes.
    void skip(size_t count) pure @safe
    {
        readBytes(count);
    }

}

@safe unittest
{
    import std.exception : assertThrown;
    ByteWriter w;
    w.put!ushort(0x1234);
    w.pad(2);
    w.put(1.5f);
    assert(w.data == [0x34, 0x12, 0, 0, 0, 0, 0xC0, 0x3F]);
    auto r = ByteReader(w.data);
    assert(r.read!ushort == 0x1234);
    r.skip(2);
    assert(r.read!float == 1.5f);
    assert(r.empty);
    assertThrown!IncompletePacketException(r.read!uint);
}

unittest
{
    ByteWriter w;
    w.put(uint(0));
    w.put(ubyte(7));
    w.patch(0, uint(0xDEADBEEF));
    assert(w.data == [0xEF, 0xBE, 0xAD, 0xDE, 7]);
    const before = w.data.ptr;
    w.clear();
    assert(w.length == 0);
    w.put(ulong(1));
    assert(w.data.ptr is before, "the memory is reused");
}

/// MSB-first protocol bits. Alignment is explicit.
struct BitStream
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
