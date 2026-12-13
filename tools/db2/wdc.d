// WDC5 reader for the fixed-record equipment and journal tables.
// Adapted from wow.export's WDCReader.js. See wow.export.txt.
module wdc;

import binaryio : Bytes, number, span;
import std.algorithm : any;
import std.exception : enforce;
import std.format : format;
import std.string : indexOf;

private struct Field {
    uint bit, width, mode, fallback, elements;
    Bytes palette;
    uint[uint] overrides;
}

struct Row {
    private Table table;
    private Bytes record;
    private long relative;
    uint id, parent;

    uint value(size_t index, uint element = 0) const {
        enforce(index < table.fields.length, "Missing DB2 column");
        ref const f = table.fields[index];
        if (f.mode == 2) return f.overrides.get(id, f.fallback);
        enforce(f.width <= 32 && f.bit + f.width <= record.length*8, "DB2 column outside row");
        ulong raw;
        auto at = f.bit / 8;
        foreach (i; at .. (f.bit + f.width + 7)/8)
            raw |= ulong(record[i]) << (8*(i-at));
        uint x = cast(uint)((raw >> (f.bit % 8)) & ((1UL << f.width)-1));
        if (f.mode == 5 && f.width && x & (1u << (f.width-1)))
            x |= cast(uint)(ulong.max << f.width);
        if (f.mode == 3 || f.mode == 4) {
            enforce(element < f.elements, "Invalid DB2 array index");
            x = number(f.palette, 4UL*(ulong(x)*f.elements+element));
        }
        return x;
    }

    string text(size_t index) const {
        auto offset = value(index);
        if (!offset) return "";
        long at = relative + table.fields[index].bit/8 + offset;
        foreach (block; table.strings) {
            if (at >= cast(long)block.length) { at -= block.length; continue; }
            enforce(at >= 0, "Invalid DB2 string offset");
            auto tail = cast(string)block[cast(size_t)at..$];
            auto end = tail.indexOf('\0');
            enforce(end >= 0, "Unterminated DB2 string");
            return tail[0..end].idup;
        }
        throw new Exception("Invalid DB2 string reference");
    }
}

private struct Section {
    Bytes rows, ids, links, copies;
    uint count;
    long relative;
}

class Table {
    private Field[] fields;
    private Section[] sections;
    private Bytes[] strings;
    private uint stride, idIndex;
    uint skipped;

    this(Bytes data, uint layout) {
        enforce(span(data,0,4) == cast(Bytes)"WDC5" && number(data,156) == layout,
                format("Expected WDC5 layout %08X", layout));
        stride = number(data,144);
        idIndex = number!ushort(data,174);
        uint count = number(data,200), columns = number(data,176);
        enforce(count <= 4096 && columns <= 1024 && stride && number(data,188)==24*columns,
                "Invalid DB2 header");
        auto header = span(data,204,40UL*count);
        auto storage = 204 + header.length + 4UL*columns;
        auto palette = span(data,storage+24*columns,number(data,196));
        auto common = span(data,storage+24*columns+palette.length,number(data,192));
        fields.length = columns;
        foreach (i, ref f; fields) {
            auto meta = span(data,storage+24*i,24);
            f.bit = number!ushort(meta,0);
            f.width = number!ushort(meta,2);
            f.mode = number(meta,8);
            enforce(f.mode <= 5, "Unsupported DB2 storage type");
            uint extra = number(meta,4);
            if (f.mode == 3 || f.mode == 4) {
                f.elements = f.mode == 4 ? number(meta,20) : 1;
                f.palette = span(palette,0,extra);
                palette = palette[extra..$];
            } else if (f.mode == 2) {
                f.fallback = number(meta,12);
                auto values = span(common,0,extra);
                enforce(extra%8 == 0, "Invalid common DB2 column");
                foreach (j; 0..extra/8)
                    f.overrides[number(values,8*j)] = number(values,8*j+4);
                common = common[extra..$];
            }
        }
        long relative = -cast(long)(ulong(number(data,136))*stride);
        foreach (i; 0..count) {
            auto h = header[40*i..$];
            Section sec;
            sec.count = number(h,12);
            auto at = ulong(number(h,8));
            enforce(number(h,32)==0 && !number(h,20), "Expected fixed DB2 records");
            sec.relative = relative;
            sec.rows = span(data,at,ulong(stride)*sec.count);
            relative += sec.rows.length;
            at += sec.rows.length;
            auto block = span(data,at,number(h,16));
            strings ~= block;
            at += block.length;
            sec.ids = span(data,at,number(h,24));
            at += sec.ids.length;
            sec.copies = span(data,at,8UL*number(h,36));
            at += sec.copies.length;
            sec.links = span(data,at,number(h,28));
            // CascLib returns zero-filled ranges for unavailable encrypted chunks.
            if (number!ulong(h,0) && !sec.rows.any!(b=>b!=0) && !sec.ids.any!(b=>b!=0)) {
                skipped += sec.count;
                continue;
            }
            enforce(!sec.ids.length || sec.ids.length == 4UL*sec.count, "Invalid DB2 ID table");
            sections ~= sec;
        }
        enforce(relative == 0, "Inconsistent DB2 record count");
    }

    int opApply(scope int delegate(ref Row) visit) {
        Row[uint] originals;
        bool copies = sections.any!(s=>s.copies.length != 0);
        foreach (ref sec; sections) {
            uint[] parents;
            if (sec.links.length) {
                auto count = number(sec.links,0);
                auto pairs = span(sec.links,12,8UL*count);
                parents.length = sec.count;
                foreach (i; 0..count) {
                    auto index = number(pairs,8*i+4);
                    enforce(index < parents.length, "Invalid DB2 relationship");
                    parents[index] = number(pairs,8*i);
                }
            }
            foreach (i; 0..sec.count) {
                auto pos = size_t(i)*stride;
                Row row = Row(this,sec.rows[pos..pos+stride],sec.relative+pos);
                row.id = sec.ids.length ? number(sec.ids,4*i) : row.value(idIndex);
                if (parents.length) row.parent = parents[i];
                if (copies) originals[row.id] = row;
                if (auto stop = visit(row)) return stop;
            }
        }
        foreach (ref sec; sections) foreach (i; 0..sec.copies.length/8) {
            auto from = number(sec.copies,8*i+4);
            if (auto original = from in originals) {
                auto row = *original;
                row.id = number(sec.copies,8*i);
                if (auto stop = visit(row)) return stop;
            }
        }
        return 0;
    }
}

unittest {
    import std.exception : assertThrown;
    import binaryio : put;
    // Two rows with inline IDs and an array stored in a palette. The third
    // entry copies row 2. A second section is zero-filled and unavailable.
    auto data = new ubyte[400];
    data[0..4] = cast(Bytes)"WDC5";
    put(data,136,3u);
    put(data,140,2u);
    put(data,144,2u);
    put(data,156,42u);
    put(data,176,2u);
    put(data,188,48u);
    put(data,196,16u);
    put(data,200,2u);
    put(data,212,356u);
    put(data,216,2u);
    put(data,232,20u);
    put(data,240,1u);
    put(data,244,1UL);
    put(data,252,388u);
    put(data,256,1u);
    put(data,294,ushort(8));
    put(data,316,ushort(8));
    put(data,318,ushort(1));
    put(data,320,16u);
    put(data,324,4u);
    put(data,336,2u);
    foreach (i; 0..4u) put(data,340+4*i,i+100);
    data[356..360] = [1,0,2,1];
    put(data,360,3u);
    put(data,364,2u);
    put(data,368,1u);
    put(data,380,53u);
    put(data,384,1u);
    auto table = new Table(data,42);
    uint[] ids, values, links;
    foreach (r; table) {
        ids ~= r.id;
        values ~= r.value(1,1);
        links ~= r.parent;
    }
    assert(ids == [1,2,3] && values == [101,103,103] && links == [0,53,53]);
    assert(table.skipped == 1);
    assertThrown!Exception(new Table(data,43));
    assertThrown!Exception(new Table(data[0..370],42));
}
