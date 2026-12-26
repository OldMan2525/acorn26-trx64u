#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Unpack a RISC OS zip onto 800K floppy images (ADFS D format), file types kept. Python 3 only, nothing to install.
  zip2adf.py <in.zip or .adf with a zip in its root directory> <out>      writes <out>1.adf, and <out>2.adf ... when one disk is too small
A directory split over several disks: copy it from every disk to the same place on the hard disk, the parts join."""
import io, os, random, re, struct, sys, time, zipfile

SIZE, FIRST = 819200, 0xC00          # the map (2 x 256), the root directory at 0x400 (2 KB), then files


def u24(b): return b[0] | b[1] << 8 | b[2] << 16
def p24(v): return bytes((v & 255, v >> 8 & 255, v >> 16 & 255))


def zip_of(path):
    d = open(path, "rb").read()
    if d[:4] == b"PK\x03\x04":
        return d
    if d[0x401:0x405] not in (b"Nick", b"Hugo"):
        sys.exit("not a zip and not an ADFS D floppy image: " + path)
    for i in range(77):
        e = d[0x405 + 26 * i:0x41F + 26 * i]
        if not e[0]:
            break
        n, a = struct.unpack("<I", e[18:22])[0], u24(e[22:25]) * 256
        if d[a:a + 4] == b"PK\x03\x04":
            return d[a:a + n]
    sys.exit("no zip in the root directory of " + path)


def files_of(z):
    out = []
    for i in zipfile.ZipFile(io.BytesIO(z)).infolist():
        name = i.filename
        load = execa = None; attr = 3
        x, p = i.extra, 0
        while p + 4 <= len(x):
            t, n = struct.unpack_from("<HH", x, p)
            if t == 0x4341 and x[p + 4:p + 8] == b"ARC0":
                load, execa, attr = struct.unpack_from("<III", x, p + 8)
            p += 4 + n
        if name.endswith("/"):
            out.append((name.rstrip("/").split("/"), None, 0, 0, 0)); continue
        m = re.search(r",([0-9a-fA-F]{3})$", name)
        if m:
            name = name[:-4]
        if load is None:
            cs = int((time.mktime(i.date_time + (0, 0, -1)) + 2208988800) * 100)
            load, execa = 0xFFF00000 | (int(m.group(1), 16) if m else 0xFFF) << 8 | cs >> 32 & 255, cs & 0xFFFFFFFF
        out.append((name.split("/"), zipfile.ZipFile(io.BytesIO(z)).read(i), load, execa, attr & 0x1F))
    return out


def leaf(n):
    r = "".join("/" if c == "." else c for c in n)
    r = re.sub(r"[ $&%@\\^:#*\"|\x7f]", "_", r)[:10]
    if r != n:
        print("  name changed: %s -> %s" % (n, r))
    return r


class Disk:
    def __init__(self):
        self.root, self.used, self.n = {}, FIRST, 0

    def dirs(self, path, make):
        d, new = self.root, 0
        for p in path:
            if p not in d:
                new += 2048
                if not make:
                    d = {}; continue
                d[p] = {}
            d = d[p]
        return d, new

    def add(self, path, item):
        d, new = self.dirs(path[:-1], False)
        need = new + (-(-len(item[0]) // 1024) * 1024 if item else 0)
        if self.used + need > SIZE or len(d) >= 77:
            return False
        d, _ = self.dirs(path[:-1], True)
        if path[-1] in d:
            sys.exit("two files with the same name: " + ".".join(path))
        d[path[-1]] = item; self.used += need; self.n += 1
        return True


def dir_check(d):
    n = 0
    while n < 77 and d[5 + 26 * n]:
        n += 1
    end, a, p = 5 + 26 * n, 0, 0
    r = lambda v: (v >> 13 | v << 19) & 0xFFFFFFFF
    while p + 4 <= end:
        a = struct.unpack_from("<I", d, p)[0] ^ r(a); p += 4
    while p < end:
        a = d[p] ^ r(a); p += 1
    for p in range(2008, 2044, 4):
        a = struct.unpack_from("<I", d, p)[0] ^ r(a)
    return (a ^ a >> 8 ^ a >> 16 ^ a >> 24) & 255


def map_check(s):
    c = 255
    for i in range(254, -1, -1):
        if c > 255:
            c = (c & 255) + 1
        c += s[i]
    return c & 255


def image(disk, title):
    img, pos = bytearray(SIZE), [FIRST]

    def take(n):
        a = pos[0]; pos[0] += -(-n // 1024) * 1024
        return a

    def put(tree, at, parent, name):
        d = bytearray(2048); d[1:5] = b"Nick"
        for i, k in enumerate(sorted(tree, key=str.upper)):
            it = tree[k]
            if isinstance(it, dict):
                a = take(2048); put(it, a, at, k); f = (0xFFFFFD00, 0, 2048); attr = 0x0D
            else:
                a = take(len(it[0])) if it[0] else FIRST
                img[a:a + len(it[0])] = it[0]; f = (it[1], it[2], len(it[0])); attr = it[3]
            d[5 + 26 * i:31 + 26 * i] = k.encode("latin-1").ljust(10, b"\r") + struct.pack("<III", *f) + p24(a // 256) + bytes((attr,))
        d[2010:2013] = p24(parent // 256)
        d[2013:2032] = name.encode("latin-1").ljust(19, b"\r"); d[2032:2042] = name.encode("latin-1").ljust(10, b"\r")
        d[2043:2047] = b"Nick"; d[2047] = dir_check(d)
        img[at:at + 2048] = d
    put(disk.root, 0x400, 0x400, "$")
    t = title.encode("latin-1")[:10].ljust(10, b"\0")
    free = SIZE - pos[0]
    if free:
        img[0:3] = p24(pos[0] // 256); img[0x100:0x103] = p24(free // 256)
    img[0xF7:0xFC] = t[0::2]; img[0x1F6:0x1FB] = t[1::2]; img[0xFC:0xFF] = p24(SIZE // 256)
    img[0x1FB:0x1FD] = struct.pack("<H", random.randrange(65536)); img[0x1FE] = 3 if free else 0
    img[0xFF] = map_check(img[:256]); img[0x1FF] = map_check(img[256:512])
    return img


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    fs = files_of(zip_of(sys.argv[1])); disks = [Disk()]
    for path, data, load, execa, attr in fs:
        path = [leaf(p) for p in path if p]
        if data is None:
            disks[0].dirs(path, True); continue
        it = (data, load, execa, attr)
        if not any(d.add(path, it) for d in disks):
            disks.append(Disk())
            if not disks[-1].add(path, it):
                sys.exit("%s: %d bytes, does not fit on a floppy" % (".".join(path), len(data)))
    base = re.sub(r"\W", "", os.path.basename(sys.argv[2]))[:8] or "Disk"
    for i, d in enumerate(disks, 1):
        n = "%s%d.adf" % (sys.argv[2], i)
        open(n, "wb").write(image(d, "%s%d" % (base, i)))
        print("%s: %d files, %d KB free" % (n, d.n, (SIZE - d.used) // 1024))


main()
