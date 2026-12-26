// SPDX-License-Identifier: GPL-3.0-or-later
// Blank disk images in Acorn's ADFS "new map" format (S5), made sector by sector: a floppy of 800 KB (format E) and hard disks for the IDE card (IDEFS).
// Written from the format as RISC OS's Programmer's Reference Manual describes it; sim/app/check_adfs.py reads the images back by the rules of Linux's fs/adfs.
//
// A disc is `nz` zones; a zone's map is one sector: a check byte, the free link, a cross check byte, then one bit for each `bpmb` bytes of the disc. An object is
// a run of bits: its number in the low IDLEN bits, zeros, a 1 at the end. Free space is the same with the distance to the next free run in place of the number.
// The object 2 is the system: the start of the disc (with a hard disk's boot block at 0xC00), and in the middle zone two copies of the map and the root directory.
#ifndef ACORN26_BLANK_H
#define ACORN26_BLANK_H
#include <stdint.h>

struct A26Disc {
    uint8_t log2ss, spt, heads, density, log2bpmb, skew, nz;
    uint16_t zspare;
    uint32_t cap;               // the file's size
};
enum { A26_IDLEN = 15, A26_DR_BITS = 480, A26_ROOT = 2048 };

// the disc of the choice `what`: 0 the 800 KB floppy; 1, 2, 3 a hard disk of 20, 100, 500 MB. A hard disk's file system ends with its last zone, and the
// file is the next whole cylinder (16 heads of 63 sectors, what the drive reports).
static inline A26Disc a26_disc(int what)
{
    if (what == 0) {
        return { 10, 5, 2, 2, 7, 1, 1, 0x520, 819200 };
    }
    A26Disc d = { 9, 63, 16, 0, (uint8_t)(what == 3 ? 10 : 9), 0, (uint8_t)(what == 1 ? 10 : what == 2 ? 50 : 120), 32, 0 };
    const uint32_t cyl = 16u * 63u * 512u;
    d.cap = ((((uint32_t)d.nz * 4064u - A26_DR_BITS) << d.log2bpmb) + cyl - 1) / cyl * cyl;
    return d;
}
static inline uint32_t a26_ss(const A26Disc &d) { return 1u << d.log2ss; }
static inline uint32_t a26_zbits(const A26Disc &d) { return (8u << d.log2ss) - d.zspare; }
static inline uint32_t a26_size(const A26Disc &d) { return (d.nz * a26_zbits(d) - A26_DR_BITS) << d.log2bpmb; }
// where the map stands: the middle zone's first byte (zone 0 of a floppy, whose map is at 0)
static inline uint32_t a26_map(const A26Disc &d) { return d.nz > 1 ? ((d.nz / 2) * a26_zbits(d) - A26_DR_BITS) << d.log2bpmb : 0; }
static inline uint32_t a26_root(const A26Disc &d) { return a26_map(d) + 2u * d.nz * a26_ss(d); }

static inline void a26_le(uint8_t *p, uint32_t v, int n)
{
    for (int i = 0; i < n; i++) {
        p[i] = (uint8_t)(v >> (8 * i));
    }
}
static inline void a26_clear(uint8_t *p, uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) {
        p[i] = 0;
    }
}
static inline void a26_text(uint8_t *p, const char *s)
{
    while (*s) {
        *p++ = (uint8_t)*s++;
    }
}
static inline uint32_t a26_rootaddr(const A26Disc &d) { return 0x200u | (2u * d.nz + 1); }     // object 2, the sector offset plus 1

// the 60 bytes of the disc record
static inline void a26_record(const A26Disc &d, uint8_t *p, uint16_t id)
{
    p[0] = d.log2ss; p[1] = d.spt; p[2] = d.heads; p[3] = d.density; p[4] = A26_IDLEN; p[5] = d.log2bpmb; p[6] = d.skew;
    p[7] = 0;                   // boot option: none
    p[8] = 0;                   // lowest sector number
    p[9] = d.nz;
    a26_le(p + 10, d.zspare, 2);
    a26_le(p + 12, a26_rootaddr(d), 4);
    a26_le(p + 16, a26_size(d), 4);
    a26_le(p + 20, id, 2);
    a26_text(p + 22, d.nz > 1 ? "HardDisc  " : "Floppy    ");
}

// one zone's map sector
static inline void a26_zone(const A26Disc &d, int z, uint8_t *p, uint16_t id)
{
    const uint32_t ss = a26_ss(d), end = 32 + a26_zbits(d);
    a26_clear(p, ss);
    uint32_t at = z == 0 ? 32u + A26_DR_BITS : 32u;
    if (z == 0) {
        a26_record(d, p + 4, id);
        p[3] = 0xFF;                                        // the cross check bytes of all zones make FF
    }
    uint32_t sys = 0;                                       // bytes of the system object in this zone
    if (z == d.nz / 2) {
        sys = 2u * d.nz * ss + A26_ROOT;
    } else if (z == 0) {
        sys = 0x1000;                                       // the boot block
    }
    if (sys) {
        uint32_t n = (sys + (1u << d.log2bpmb) - 1) >> d.log2bpmb;
        if (n < A26_IDLEN + 1) {
            n = A26_IDLEN + 1;
        }
        p[(at + 1) >> 3] |= (uint8_t)(1 << ((at + 1) & 7));             // the number 2
        p[(at + n - 1) >> 3] |= (uint8_t)(1 << ((at + n - 1) & 7));
        at += n;
    }
    a26_le(p + 1, 0x8000u | (at - 8), 2);
    p[(end - 1) >> 3] |= (uint8_t)(1 << ((end - 1) & 7));               // one free run to the end of the zone, the last of its chain
    uint32_t v0 = 0, v1 = 0, v2 = 0, v3 = 0;
    for (uint32_t i = ss - 4; i; i -= 4) {
        v0 += p[i] + (v3 >> 8);     v3 &= 0xFF;
        v1 += p[i + 1] + (v0 >> 8); v0 &= 0xFF;
        v2 += p[i + 2] + (v1 >> 8); v1 &= 0xFF;
        v3 += p[i + 3] + (v2 >> 8); v2 &= 0xFF;
    }
    v0 += v3 >> 8;
    v1 += p[1] + (v0 >> 8);
    v2 += p[2] + (v1 >> 8);
    v3 += p[3] + (v2 >> 8);
    p[0] = (uint8_t)(v0 ^ v1 ^ v2 ^ v3);
}

// an empty root directory, 2048 bytes
static inline void a26_rootdir(const A26Disc &d, uint8_t *p)
{
    a26_clear(p, A26_ROOT);
    a26_text(p + 1, "Nick");
    uint8_t *t = p + A26_ROOT - 41;
    a26_le(t + 3, a26_rootaddr(d), 3);                      // the root's parent is the root
    t[6] = '$'; t[7] = 13;                                  // title (19) and name (10)
    t[25] = '$'; t[26] = 13;
    a26_text(t + 36, "Nick");
    uint32_t c = 0;
    auto word = [&](uint32_t at) { c = (p[at] | (uint32_t)p[at + 1] << 8 | (uint32_t)p[at + 2] << 16 | (uint32_t)p[at + 3] << 24) ^ ((c >> 13) | (c << 19)); };
    word(0);
    c = p[4] ^ ((c >> 13) | (c << 19));
    for (uint32_t a = A26_ROOT - 40; a < A26_ROOT - 4; a += 4) {
        word(a);
    }
    p[A26_ROOT - 1] = (uint8_t)(c ^ (c >> 8) ^ (c >> 16) ^ (c >> 24));
}

// a hard disk's boot block (512 bytes at 0xC00): no defects, the disc record, its check byte
static inline void a26_boot(const A26Disc &d, uint8_t *p, uint16_t id)
{
    a26_clear(p, 512);
    p[3] = 0x20;                                            // the end of an empty defect list, check byte 0
    a26_record(d, p + 0x1C0, id);
    uint32_t r = 0;
    for (int i = 510; i >= 0; i--) {
        r = (r & 0xFF) + (r >> 8) + p[i];
    }
    p[511] = (uint8_t)r;
}
#endif
