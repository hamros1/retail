/// Inspect the generated writer for the current spawn. Run from the project root:
/// rdmd -Isource tools/update_fields.d [--fields]
module update_fields;

import retail.bytes : ByteWriter;
import retail.clientversion : build;
import retail.protocol.fields.generator : writeMember;
import retail.protocol.self : initialFields;
import std.stdio : writefln, writeln, stderr;

void describe(T)(ref ByteWriter w, const ref T record, bool detail)
{
    auto start = w.length;
    static foreach (i; 0 .. T.tupleof.length)
    {{
        enum field = __traits(identifier, T.tupleof[i]);
        auto before = w.length;
        writeMember!i(w, record);
        if (detail) writefln("%s.%s\t%s\t%s", T.stringof, field, before, w.length - before);
    }}
    writefln("%s\t%s\t%s", T.stringof, start, w.length - start);
}

int main(string[] args)
{
    if (args.length > 2 || (args.length == 2 && args[1] != "--fields"))
    {
        stderr.writeln("Usage: rdmd -Isource tools/update_fields.d [--fields]");
        return 2;
    }
    auto data = initialFields();
    ByteWriter w;
    writefln("# %s self CREATE, relative to the first object field", build);
    writeln("record\toffset\tbytes");
    static foreach (i; 0 .. data.tupleof.length)
        describe(w, data.tupleof[i], args.length == 2);
    writefln("total\t0\t%s", w.length);
    return 0;
}
