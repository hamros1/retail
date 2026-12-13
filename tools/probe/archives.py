"""Private Wine view of CASC. The installed files are opened read-only."""
import errno
import os
from pathlib import Path
import stat
import sys

from fusepy import FUSE, Operations, FuseOSError


class Archives(Operations):
    def __init__(self, path):
        self.items = {"/" + f.name: f for f in path.glob("data.[0-9][0-9][0-9]") if f.is_file()}
        self.updates = {}
        self.remaining = 32 * 1024 * 1024

    def statfs(self, path):
        st = os.statvfs(next(iter(self.items.values())))
        return {key: getattr(st, key) for key in ("f_bsize", "f_frsize", "f_blocks",
                "f_bfree", "f_bavail", "f_files", "f_ffree", "f_favail", "f_namemax")}

    def getattr(self, path, fh=None):
        attrs = dict(st_uid=os.getuid(), st_gid=os.getgid())
        if path == "/":
            return dict(attrs, st_mode=stat.S_IFDIR | 0o700, st_nlink=2)
        if path not in self.items:
            raise FuseOSError(errno.ENOENT)
        st = self.items[path].stat()
        return dict(attrs, st_mode=stat.S_IFREG | 0o600, st_nlink=1,
                    st_size=st.st_size, st_mtime=st.st_mtime)

    def readdir(self, path, fh):
        return [".", ".."] + [p[1:] for p in self.items]

    def open(self, path, flags):
        return os.open(self.items[path], os.O_RDONLY)

    def release(self, path, fh):
        os.close(fh)
        return 0

    def read(self, path, size, offset, fh):
        data = bytearray(os.pread(fh, size, offset))
        for start, buf in self.updates.get(path, []):
            left = max(start, offset)
            right = min(offset + len(data), start + len(buf))
            if left < right:
                data[left-offset:right-offset] = buf[left-start:right-start]
        return bytes(data)

    def write(self, path, buf, offset, fh):
        if len(buf) > self.remaining or offset + len(buf) > self.items[path].stat().st_size:
            raise FuseOSError(errno.ENOSPC)
        self.remaining -= len(buf)
        self.updates.setdefault(path, []).append((offset, buf))
        return len(buf)


if __name__ == "__main__":
    FUSE(Archives(Path(sys.argv[1])), sys.argv[2], foreground=True, nothreads=True)
