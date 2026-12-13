module binaryio;

import std.exception : enforce;
import std.bitmanip : littleEndianToNative, nativeToLittleEndian;

alias Bytes = const(ubyte)[];

Bytes span(Bytes data, ulong offset, ulong size)
{
    enforce(offset <= data.length && size <= data.length - offset, "Truncated or invalid binary range");
    return data[cast(size_t)offset .. cast(size_t)(offset + size)];
}

T number(T = uint)(Bytes data, ulong offset)
{
    return littleEndianToNative!T(span(data, offset, T.sizeof)[0 .. T.sizeof]);
}

void put(T)(ref ubyte[] data, size_t offset, T value)
{
    enforce(offset <= data.length && T.sizeof <= data.length - offset, "Invalid writer offset");
    data[offset .. offset + T.sizeof] = nativeToLittleEndian(value)[];
}
