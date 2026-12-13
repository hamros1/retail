module casc;

import std.algorithm : map;
import std.array : array, split;
import std.exception : enforce;
import std.file : readText;
import std.format : format;
import std.path : buildPath;
import std.string : splitLines, toStringz;

enum sourceVersion = "12.1.5.70961";
private enum enUS = 2u;
private enum byFileId = 3u;
private enum zeroMissingBlocks = 0x20u; // CascLib returns zeroes for unavailable encrypted blocks.

private extern(C) {
    bool CascOpenStorage(const char*, uint, void**);
    bool CascCloseStorage(void*);
    bool CascOpenFile(void*, const void*, uint, uint, void**);
    bool CascGetFileSize64(void*, ulong*);
    bool CascReadFile(void*, void*, uint, uint*);
    bool CascCloseFile(void*);
    uint GetCascError();
}

string buildKey(string metadata)
{
    auto lines = metadata.splitLines;
    enforce(lines.length >= 2, "Incomplete .build.info");
    auto fields = lines[0].split("|").map!(s => s.split("!")[0]).array;
    foreach (line; lines[1 .. $]) {
        auto values = line.split("|");
        if (values.length != fields.length) continue;
        string[string] row;
        foreach (i, name; fields) row[name] = values[i];
        if (row.get("Product", "") != "wow" || row.get("Active", "") != "1") continue;
        auto versionName = row.get("Version", "");
        enforce(versionName == sourceVersion, "Expected WoW " ~ sourceVersion ~ ", found " ~ versionName);
        auto key = row.get("Build Key", "");
        enforce(key.length == 32, "Invalid build key");
        return key;
    }
    throw new Exception("No active retail WoW product in .build.info");
}

final class Storage
{
    private void* handle;
    string key;

    this(string root)
    {
        key = buildKey(readText(buildPath(root, ".build.info")));
        enforce(CascOpenStorage((root ~ "*wow").toStringz, enUS, &handle),
                format("Cannot open local CASC storage at %s (error %s)", root, GetCascError()));
    }

    void close()
    {
        if (handle) CascCloseStorage(handle);
        handle = null;
    }

    // Reading only a prefix keeps large tables and textures out of memory.
    ubyte[] read(uint id, uint prefix = 0, bool allowMissingSections = false)
    {
        import std.algorithm : min;
        enforce(id != 0, "FileDataID must be positive");
        void* file;
        if (!CascOpenFile(handle, cast(const void*)cast(size_t)id, enUS, byFileId | (allowMissingSections ? zeroMissingBlocks : 0u), &file))
            throw new Exception(format("Cannot open FileDataID %s (CASC error %s)", id, GetCascError()));
        scope(exit) CascCloseFile(file);
        ulong size;
        enforce(CascGetFileSize64(file, &size), format("Cannot size FileDataID %s", id));
        if (prefix) size = min(size, prefix);
        enforce(size && size <= 128UL * 1024 * 1024, format("Unexpected size for FileDataID %s", id));
        auto data = new ubyte[cast(size_t)size];
        uint received;
        if (!CascReadFile(file, data.ptr, cast(uint)size, &received) || received != size)
            throw new Exception(format("Cannot read FileDataID %s (CASC error %s)", id, GetCascError()));
        return data;
    }
}

unittest
{
    import std.exception : assertThrown;
    enum key = "1234567890abcdef1234567890abcdef";
    enum header = "Product!STRING:0|Build Key!HEX:16|Version!STRING:0|Active!DEC:1\r\n";
    enum rows = "wow|" ~ key ~ "|12.1.7.71423|0\r\nwow|" ~ key ~ "|";
    assert(buildKey(header ~ rows ~ sourceVersion ~ "|1") == key);
    assertThrown!Exception(buildKey(header ~ rows ~ "12.1.7.71423|1"));
}
