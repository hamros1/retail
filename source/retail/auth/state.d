module retail.auth.state;

import core.sys.posix.sys.stat : stat_t, lstat, S_ISDIR, S_IRWXG, S_IRWXO;
import core.sys.posix.unistd : geteuid;
import std.exception : enforce;
import std.file : read;
import std.path : buildPath;
import std.string : toStringz;

/// The supervisor creates a new, owner-only directory for each run.
void checkDirectory(string path)
{
    stat_t info;
    enforce(lstat(path.toStringz, &info) == 0 && S_ISDIR(info.st_mode)
            && info.st_uid == geteuid() && (info.st_mode & (S_IRWXG | S_IRWXO)) == 0,
            "expected private sandbox directory");
}

ubyte[N] material(size_t N)(string path, string name)
{
    auto data = cast(ubyte[])read(buildPath(path, name), N + 1);
    enforce(data.length == N, "invalid sandbox key length");
    return data[0 .. N];
}
