#!/usr/bin/env python3
# Reads an ADFS new-map image (E floppy or a hard disk with a boot block) by the rules of Linux's fs/adfs (super.c, map.c, dir_f.c): boot block, disc record, map
# checks, every bit of every zone accounted for, the system object, an empty root directory. Usage: check_adfs.py <image> ...
import struct, sys
def die(m): sys.exit("check_adfs: " + m)
def ror13(v): return ((v >> 13) | (v << 19)) & 0xFFFFFFFF
def u32(b, o): return struct.unpack_from("<I", b, o)[0]
def zonecheck(m):
    v = [0] * 4
    for i in range(len(m) - 4, 0, -4):
        for k in range(4):
            v[k] += m[i + k] + (v[k - 1] >> 8); v[k - 1] &= 0xFF
    v[0] += v[3] >> 8
    for k in (1, 2, 3): v[k] += m[k] + (v[k - 1] >> 8)
    return (v[0] ^ v[1] ^ v[2] ^ v[3]) & 0xFF
def check(path):
    f = open(path, "rb"); f.seek(0, 2); cap = f.tell()
    def rd(o, n): f.seek(o); return f.read(n)
    if cap == 819200: rec = rd(4, 60)
    else:
        bb = rd(0xC00, 512); r = 0
        for x in reversed(bb[:511]): r = (r & 0xFF) + (r >> 8) + x
        if r & 0xFF != bb[511]: die("boot block check byte")
        if bb[:4] != b"\0\0\0\x20": die("defect list")
        rec = bb[0x1C0:0x1FC]
    ss, spt, heads, dens, idlen, bpmb, skew, opt, low, nz = rec[:10]
    spare, root, size = struct.unpack_from("<HII", rec, 10); S = 1 << ss
    if not (8 <= ss <= 10 and ss + 3 <= idlen <= 16) or any(rec[32:]): die("disc record")
    if size > cap: die("the disc is larger than the file")
    if cap != 819200 and cap % (spt * heads * S): die("no whole cylinder")
    zs = 8 * S - spare; ids = zs // (idlen + 1)
    if nz > 127 or nz * ids > 1 << idlen: die("too many zones")
    blk = lambda bits: (bits << bpmb) >> ss
    ma = blk((nz >> 1) * zs - (480 if nz > 1 else 0)) * S
    m = rd(ma, nz * S)
    if m != rd(ma + nz * S, nz * S): die("the two maps differ")
    if m[4:64] != rec: die("map's disc record")
    cross = 0; free = 0; frags = {}
    for z in range(nz):
        b = m[z * S:(z + 1) * S]; cross ^= b[3]
        if zonecheck(b) != b[0]: die("zone %d check" % z)
        bit = lambda i: b[i >> 3] >> (i & 7) & 1
        get = lambda i, n: sum(bit(i + k) << k for k in range(n))
        start = 32 + (480 if z == 0 else 0); base = 0 if z == 0 else z * zs - 480
        end = 32 + zs if z < nz - 1 else 32 + (size >> bpmb) - ((nz - 1) * zs - 480)
        if end > 32 + zs or end <= start: die("last zone")
        link = get(8, 15); nextfree = 8 + link if link else 0; at = start
        while at < end:
            idv = get(at, idlen); e = at + idlen
            while e < end and not bit(e): e += 1
            if e >= end: die("zone %d: a run without its end at %d" % (z, at))
            n = e + 1 - at
            if at == nextfree: free += n; nextfree = at + (idv & 0x7FFF) if idv & 0x7FFF else 0
            else: frags.setdefault(idv, []).append((z, base + at - start, n))
            at = e + 1
        if nextfree: die("zone %d: free link" % z)
    if cross != 0xFF: die("cross check")
    if set(frags) != {2}: die("objects %s" % frags)
    order = sorted(frags[2], key=lambda t: (t[0] - (nz >> 1)) % nz)      # scan_map starts in the middle zone
    if order[0][1] << bpmb != ma: die("the system object does not start at the map")
    off = ((root & 0xFF) - 1) * S
    if root >> 8 != 2 or off + 2048 > order[0][2] << bpmb: die("root address")
    if nz > 1 and not (order[-1][1] == 0 and order[-1][2] << bpmb >= 0xE00): die("the boot block is not in the system object")
    d = rd(ma + off, 2048)
    if d[1:5] != b"Nick" or d[0] != d[2042] or d[2043:2047] != b"Nick" or any(d[2007:2010]) or d[5]: die("root directory")
    if int.from_bytes(d[2010:2013], "little") != root: die("root's parent")
    c = u32(d, 0); c = d[4] ^ ror13(c)
    for a in range(2008, 2044, 4): c = u32(d, a) ^ ror13(c)
    if (c ^ c >> 8 ^ c >> 16 ^ c >> 24) & 0xFF != d[2047]: die("directory check byte")
    used = sum(x[2] for x in frags[2])
    if (free + used) << bpmb != size: die("free %d + used %d is not the disc" % (free, used))
    print("ok   %s: %d zones, unit %d, %d bytes, free %d, file %d (%d cylinders)" % (path.split("/")[-1], nz, 1 << bpmb, size, free << bpmb, cap, cap // (spt * heads * S)))
for p in sys.argv[1:]: check(p)
