/// Build 70961 item metadata, including supplies absent from ItemSearchName.
module catalog;

import casc, wdc, binaryio;
import std.stdio;
import std.conv : to;
import std.exception : enforce;
import std.json : JSONValue;
import std.string : indexOf;

/// ItemSparse has per-record offsets, five inline strings and a numeric tail.
/// Only direct rows are imported. Missing sections or aliases cannot create items.
void sparse(Bytes data, ref JSONValue[uint] items)
{
    enforce(span(data, 0, 4) == cast(Bytes)"WDC5" && number(data, 156) == 0x1C17D17F &&
        number(data, 176) == 67, "Expected build 70961 ItemSparse");
    auto sections = number(data, 200);
    enforce(sections <= 4096, "Invalid section count");
    foreach (i; 0 .. sections)
    {
        auto h = span(data, 204 + i * 40, 40);
        auto count = number(h, 32);
        ulong end = number(h, 20);
        enforce(number(h, 24) == 4UL * count && count == number(h, 12), "Unexpected sparse ID table");
        auto ids = span(data, end, 4UL * count);
        auto map = span(data, end + ids.length + 8UL * number(h, 36), 6UL * count);
        foreach (j; 0 .. count)
        {
            auto item = number(ids, 4UL * j) in items;
            if (!item) continue;
            auto off = number(map, 6UL * j);
            auto size = number!ushort(map, 6UL * j + 4);
            enforce(off >= number(h, 8) && ulong(off) + size <= end, "Invalid sparse record");
            auto row = span(data, off, size);
            foreach (field; 0 .. 5)
            {
                auto nul = (cast(string)row).indexOf(char(0));
                enforce(nul >= 0, "Missing inline string");
                if (field == 4) (*item)["name"] = (cast(const(char)[])row[0 .. nul]).idup;
                row = row[nul + 1 .. $];
            }
            // Nine 32-bit columns followed by three ten-element stat arrays.
            (*item)["stack_limit"] = number(row, (9 + 3 * 10) * 4);
        }
    }
}

// Use the base (modifier zero) appearance for ordinary gear. Client display IDs
// are used on the roster, modified appearance IDs on the in-world player.
void details(Storage storage, ref JSONValue[uint] items)
{
    auto mods = new Table(storage.read(982457, 0, true), 0x03A6C979);
    uint[][uint] appearances;
    foreach (r; mods)
    {
        auto id = r.value(1);
        auto item = id in items;
        if (!item || !(*item)["inventory_type"].uinteger || r.value(2)) continue;
        (*item)["appearance_id"] = r.id;
        appearances[r.value(3)] ~= id;
    }
    auto skins = new Table(storage.read(982462, 0, true), 0x481C4281);
    foreach (r; skins)
        foreach (id; appearances.get(r.id, null))
            items[id]["display_id"] = r.value(1);

    auto links = new Table(storage.read(3177687, 0, true), 0x96F083AD);
    uint[][uint] effects;
    foreach (r; links)
        if (r.parent in items) effects[r.value(0)] ~= r.parent;
    auto spells = new Table(storage.read(969941, 0, true), 0x4CA77678);
    foreach (r; spells)
        if (r.value(1) == 0 && r.value(0) == 0)
            foreach (id; effects.get(r.id, null))
                items[id]["use_spell"] = r.value(6);
}

version (unittest) void main() {}
else void main(string[] args)
{
    enforce(args.length >= 3, "usage: catalog game-root item-id ...");
    auto storage = new Storage(args[1]);
    scope(exit) storage.close();
    JSONValue[uint] items;
    foreach (arg; args[2..$])
    {
        auto id = arg.to!uint;
        enforce(id > 0 && id !in items, "invalid or repeated item");
        items[id] = JSONValue(["entry":JSONValue(id)]);
    }
    auto base = new Table(storage.read(841626, 0, true), 0x996192AA);
    foreach (r; base)
    {
        auto item = r.id in items;
        if (!item) continue;
        (*item)["class_id"] = r.value(0);
        (*item)["subclass_id"] = r.value(1);
        (*item)["inventory_type"] = r.value(3);
        (*item)["sheathe"] = r.value(4);
        (*item)["appearance_id"] = 0u;
        (*item)["display_id"] = 0u;
        (*item)["use_spell"] = 0u;
        (*item)["icon_id"] = r.value(6);
    }
    sparse(storage.read(1572924, 0, true), items);
    details(storage, items);
    JSONValue[] output;
    foreach (id, item; items)
    {
        enforce("class_id" in item && "name" in item && item["name"].str.length,
            "Missing readable DB2 metadata for item " ~ id.to!string);
        enforce(!item["inventory_type"].uinteger || (item["appearance_id"].uinteger && item["display_id"].uinteger),
            "No base appearance for item " ~ id.to!string);
        enforce((id != 117 && id != 118) || item["use_spell"].uinteger, "Missing supply spell");
        output ~= item;
    }
    writeln(JSONValue(output).toString());
}

unittest
{
    import std.exception : assertThrown;
    // One direct record with four empty strings, a name and a numeric tail.
    ubyte[] data = new ubyte[423];
    data[0..4] = cast(Bytes)"WDC5";
    put(data, 156, 0x1C17D17Fu);
    put(data, 176, 67u);
    put(data, 200, 1u);
    put(data, 212, 244u);
    put(data, 216, 1u);
    put(data, 224, 413u);
    put(data, 228, 4u);
    put(data, 236, 1u);
    data[248..252] = cast(Bytes)"Flax";
    put(data, 409, 200u);
    put(data, 413, 11u);
    put(data, 417, 244u);
    put(data, 421, ushort(169));
    JSONValue[uint] items;
    items[11] = JSONValue(["entry":JSONValue(11)]);
    sparse(data, items);
    assert(items[11]["name"].str == "Flax" && items[11]["stack_limit"].uinteger == 200);
    assertThrown!Exception(sparse(data[0..$-1], items));
    put(data, 417, 245u);
    assertThrown!Exception(sparse(data, items));
}
