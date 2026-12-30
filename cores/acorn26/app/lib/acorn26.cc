// SPDX-License-Identifier: GPL-3.0-or-later
// Made from the example core's file (cores/example/app/lib/example.cc). Owned by this core, yours to change; it is not part of the host contract.
// What this file fixes: a picture of W x H = 352 x 200 RGB565 pixels, rows of W x 2 bytes packed (the host's stride, the same numbers as app/desc.toml [video] w and h
// and the frame writer's COLS and LINES).
//
// The code of the Acorn Archimedes core (the library `acorn26` of app/sdk.toml, the hooks desc.toml names): the core hooks, the operations, one state and a poll.
//   start hook       the stored "Video system" applied (D8, as the SNES / Vectrex: picture_set_system only + VMODE b0), then the RISC OS ROM (the setting
//                    "RISC OS ROM", else roms/riscos.rom, else the first ROM of the roms folder) and its CMOS RAM loaded, the machine let out of reset (RUN b0)
//   acorn26.load_rom a .rom (the setting's file selector or the file browser) loaded, remembered in the setting, the machine restarted
//   acorn26.cmos_defaults  the CMOS RAM back to our defaults, the machine restarted
//   acorn26.set_system  the "Video system" setting
//   acorn26.poll     ten times a second: the picture follows mode 23; twice a second: the clock into the PCF8583, a changed CMOS RAM into its file, a mounted hard disk into the CMOS RAM (IDEFSDiscs)
//   acorn26.new_disk a blank floppy or hard disk image (acorn26_blank.h), written in steps; the states acorn26.new_adf / new_hdf suggest its name
// The images themselves are the base's: window.mount / sectors.mount and media.poll ([window_media], [sector_media] of desc.toml). The IDE card's ROM is a file
// of the person's (roms/ide.rom, 16 KB): the start hook writes it into the card; without it the machine has no card, only floppies.
// The keyboard and the mouse need no code here: the base's media.poll ([core] service_op of desc.toml) writes them to the input registers ([rawkeys], [mouse]).
//   acorn26.frames   the frame counter of the gateware (INFO, 0x0A8): frames the writer completed; it stands while the menu has the machine frozen
// The registers are named by the driver table the SDK generates from gateware.toml (DRV_<block>_<property>_ADDR), relative to the core window.
// The picture is the writer's 640 x 512 canvas, and for mode 23 a second one of 1152 x 896 at 1:1 (rtl/acorn26_fbw.v, D26, D41).
#include <stddef.h>
#include <stdint.h>
#include "libapi.h"
#include "libfmt.h"
#include "core_hooks.h"
#include "drvtab.h"
#include "ctx.h"
#include "desc.h"
#include "video.h"
#include "acorn26_blank.h"
#include "rommsg.h"

namespace {

const LibApi *g_api;

// text helpers (were in bmp.cc with the S0 "Save picture", which S3 removed)
void str_add(char *out, int cap, int *pos, const char *text)
{
    while (*text && *pos < cap - 1) {
        out[(*pos)++] = *text++;
    }
    out[*pos] = 0;
}

void str_num(char *out, int cap, int *pos, uint32_t v, int digits)
{
    char d[12];
    int n = 0;
    do {
        d[n++] = (char)('0' + v % 10);
        v /= 10;
    } while (v && n < 11);
    while (n < digits && n < 11) {
        d[n++] = '0';
    }
    while (n && *pos < cap - 1) {
        out[(*pos)++] = d[--n];
    }
    out[*pos] = 0;
}

char g_frames[16];

uint32_t reg(uint32_t addr) { return addr - DRV_ident_ADDR; }

uint32_t rd32(uint32_t addr)
{
    uint32_t v = 0;
    for (int i = 3; i >= 0; i--) {
        v = (v << 8) | g_api->io->rd(reg(addr) + (uint32_t)i);
    }
    return v;
}

void say(const char *a, const char *b)
{
    char line[200];
    int p = 0;
    str_add(line, sizeof line, &p, a);
    str_add(line, sizeof line, &p, b);
    if (g_api && g_api->log) {
        g_api->log(line);
    }
}

const char *frames(CoreCtx *)
{
    int p = 0;
    str_num(g_frames, sizeof g_frames, &p, g_api && g_api->io ? rd32(DRV_machine_frames_ADDR) : 0, 1);
    return g_frames;
}

// "Video system" (D8), as the SNES (cores/snes/app/lib/snes.cc) and the Vectrex (vectrex-trx64u-dev 44ea318): NTSC (60 Hz) or PAL (50 Hz) through
// video_set_system only (picture_set_system's numbers: 0 PAL, 1 NTSC; api.md 4.16.5), so the Picture list offers the matching HDMI rows. No C64_VIDEOFORMAT
// write: that moves sys_clk (the host's mode controller) and with it the HDMI synthesizer's reference. The System Mode stays PAL; the idle raster's
// 50 / 60 Hz (and so the A/V port's rate and its menu fit) and av_v60 follow VMODE b0 (layer2_acorn26.v). PAL-60 is gone (with sys_clk fixed it would be
// NTSC's row again). The machine's own clocks never depend on it.
void apply_system(int v)
{
    const bool r60 = (v != 1);                          // 0 NTSC (default), 1 PAL; an old stored 2 (PAL-60 / PAL) counts as NTSC 60 Hz
    if (g_api && g_api->board && g_api->board->video_set_system) {
        g_api->board->video_set_system(r60 ? 1 : 0);
    }
    if (g_api && g_api->io) {
        g_api->io->wr(reg(DRV_arc_vmode_ADDR), r60 ? 1 : 0);
    }
}
int set_system(CoreCtx *, const OpArgs &a, OpOut &)
{
    apply_system(a.iv[0]);
    return OPE_OK;
}
const ArgSpec vsys_arg[] = { ARG_INT("value", 0, 1) };

// ---- the CMOS RAM and the clock (rtl/acorn26_cmos.v): the 256 bytes of the PCF8583. 00-0F are the chip's clock, 10-FF the CMOS RAM: RISC OS's location n is
// byte n + 0x40 (n < 0xC0), else n - 0xB0. Locations 128 and 129 are the year and the century, 239 the checksum (RISC OS 3: the sum of 0-238, plus 1).
// One file per ROM, <core folder>/saves/<ROM name>.cmos, because the ROMs use the bytes differently; the layout is the one of MiSTer's cmos.dat.
enum { CMOS_N = 256, C_YEAR = 0xC0, C_CENT = 0xC1, C_SUM = 0x3F, C_MONITOR = 0xC5, C_IDE = 0xB1 };   // C_IDE: the card's location 0x71, b1:0 = IDEFSDiscs
// Archie_MiSTer's rtl/cmos.mif (monitor type 4 = Super VGA, desktop in mode 27 = 640 x 480 at 60 Hz, language = desktop, two floppies) with the filing
// system changed from its IDE podule's to ADFS (8); years and checksum are set in cmos_load
const uint8_t cmos_default[CMOS_N] = {
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x03, 0x00, 0x1B, 0x6F, 0x40, 0x20, 0x80, 0x15, 0xF3, 0x8E, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0D, 0x00, 0x00, 0x0F,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xA2,
    0x00, 0xFE, 0x00, 0xEB, 0x00, 0x08, 0x00, 0x00, 0x00, 0x00, 0x10, 0x50, 0x1D, 0x0C, 0x00, 0x2E,
    0x80, 0x02, 0x00, 0x00, 0x00, 0x00, 0x03, 0x0A, 0x00, 0x01, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x42, 0x42, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x1A, 0x14, 0x00, 0x00, 0x04, 0x91, 0x20, 0x02, 0xF3, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x0A,
    0x00, 0x00, 0x00, 0x00, 0xF0, 0xA8, 0xC3, 0x00, 0xCF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x38, 0x00, 0x01, 0x2E, 0x7C, 0x7B, 0x7D, 0x0A, 0x50, 0x00, 0x80, 0x02, 0x00, 0x00,
};
uint8_t g_cmos[CMOS_N];                 // what the file holds (bytes 00-0F: 0)
char g_cmos_path[240];                  // "" = no place to save
char g_rom_name[64];                    // the ROM in the machine
uint32_t g_rom_size;
bool g_pod;                             // the IDE card has its ROM
uint8_t g_cnt;                          // CMOS_CNT at the last save
uint8_t g_cnt_seen;                     // ... at the last poll: a save waits until it stands still
uint8_t g_sec = 0xFF;

void cmos_wr(int a, uint8_t v)
{
    g_api->io->wr(reg(DRV_cmos_addr_ADDR), (uint8_t)a);
    g_api->io->wr(reg(DRV_cmos_data_ADDR), v);
    g_api->sys->delay_us(1);            // the byte crosses into the machine's clock
}
uint8_t cmos_rd(int a)
{
    g_api->io->wr(reg(DRV_cmos_addr_ADDR), (uint8_t)a);
    g_api->sys->delay_us(1);
    return g_api->io->rd(reg(DRV_cmos_data_ADDR));
}
uint8_t cmos_sum(const uint8_t *c)
{
    uint8_t s = 1;
    for (int n = 0; n < 239; n++) {
        s = (uint8_t)(s + c[n < 0xC0 ? n + 0x40 : n - 0xB0]);
    }
    return s;
}
uint8_t bcd(int v) { return (uint8_t)((v / 10) << 4 | v % 10); }

// the wall clock into the chip's registers 01-06, when the second changed; false: the board has no time
bool clock_write(uint8_t *year)
{
    uint8_t t[6];                       // year - 2000, month, day, hour, minute, second
    if (!SVC_HAS(g_api->sys, wall_time) || !g_api->sys->wall_time(t)) {
        return false;
    }
    if (year) {
        *year = t[0];
    }
    if (t[5] == g_sec && !year) {
        return true;
    }
    g_sec = t[5];
    static const uint8_t md[12] = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
    const int m = t[1] >= 1 && t[1] <= 12 ? t[1] : 1;
    const int y = 2000 + t[0] - (m < 3);
    const int wday = (y + y / 4 - y / 100 + y / 400 + md[m - 1] + t[2]) % 7;       // 0 = Sunday
    cmos_wr(1, 0);
    cmos_wr(2, bcd(t[5]));
    cmos_wr(3, bcd(t[4]));
    cmos_wr(4, bcd(t[3]));
    cmos_wr(5, (uint8_t)((t[0] & 3) << 6 | bcd(t[2])));
    cmos_wr(6, (uint8_t)(wday << 5 | bcd(m)));
    return true;
}

// the machine's CMOS RAM into its file, when it is not what the file holds
void cmos_save()
{
    g_cnt = g_cnt_seen = g_api->io->rd(reg(DRV_cmos_cnt_ADDR));
    uint8_t now[CMOS_N] = { 0 };
    bool same = true;
    for (int a = 16; a < CMOS_N; a++) {
        now[a] = cmos_rd(a);
        same = same && now[a] == g_cmos[a];
    }
    if (same || !g_cmos_path[0]) {
        return;
    }
    for (int a = 0; a < CMOS_N; a++) {
        g_cmos[a] = now[a];
    }
    say(g_api->fs->save(g_cmos_path, g_cmos, CMOS_N) ? "acorn26: CMOS RAM saved to " : "acorn26: CMOS RAM could not be saved to ", g_cmos_path);
}

// what is in the media slot (the file's name), null when empty
char g_media[4][48];
const char *media_name(const char *slot, int ix)
{
    char spec[200];
    if (!g_api || !g_api->ctx || !SVC_HAS(g_api->ctx, media_source) || !g_api->ctx->media_source(slot, spec, sizeof spec) || !spec[0]) {
        return nullptr;
    }
    const char *b = spec;
    for (const char *q = spec; *q; q++) {
        if (*q == '/') {
            b = q + 1;
        }
    }
    int p = 0;
    str_add(g_media[ix], sizeof g_media[ix], &p, b);
    return g_media[ix];
}
const char *fd0(CoreCtx *) { return media_name("FD0", 0); }
const char *fd1(CoreCtx *) { return media_name("FD1", 1); }
const char *hd0(CoreCtx *) { return media_name("HD0", 2); }
const char *hd1(CoreCtx *) { return media_name("HD1", 3); }

// RISC OS shows as many hard disks of the card as "*Configure IDEFSDiscs" says (0 to 2): a mounted one raises the number, nothing lowers it. The new value of the
// byte, or -1 when it stands; the check byte moves by the same difference.
int discs_byte(uint8_t now)
{
    const int want = !g_pod ? 0 : hd1(nullptr) ? 2 : hd0(nullptr) ? 1 : 0;
    return (now & 3) < want ? (now & ~3) | want : -1;
}

// the CMOS RAM for the ROM just loaded (g_rom_name): its file, else (or with `defaults`) our defaults. The machine is in reset.
void cmos_load(bool defaults)
{
    char dir[200];
    int p = 0;
    g_cmos_path[0] = 0;
    if (g_api->ctx && g_api->ctx->core_folder("saves", dir, sizeof dir)) {
        str_add(g_cmos_path, sizeof g_cmos_path, &p, dir);
        str_add(g_cmos_path, sizeof g_cmos_path, &p, "/");
        str_add(g_cmos_path, sizeof g_cmos_path, &p, g_rom_name);
        str_add(g_cmos_path, sizeof g_cmos_path, &p, ".cmos");
    }
    if (defaults || !g_cmos_path[0] || g_api->fs->load(g_cmos_path, g_cmos, CMOS_N) != CMOS_N) {
        for (int a = 0; a < CMOS_N; a++) {
            g_cmos[a] = cmos_default[a];
        }
        if (g_rom_size <= 524288) {
            g_cmos[C_MONITOR] = 0x85;   // Arthur / RISC OS 2 know no monitor type 4: type 1, multiscan
        }
        g_cmos[C_SUM] = cmos_sum(g_cmos);
        if (g_cmos_path[0]) {
            g_api->fs->save(g_cmos_path, g_cmos, CMOS_N);
        }
        say("acorn26: CMOS RAM: defaults for ", g_rom_name);
    }
    const int discs = discs_byte(g_cmos[C_IDE]);
    if (discs >= 0) {
        g_cmos[C_SUM] = (uint8_t)(g_cmos[C_SUM] + discs - g_cmos[C_IDE]);
        g_cmos[C_IDE] = (uint8_t)discs;
        if (g_cmos_path[0]) {
            g_api->fs->save(g_cmos_path, g_cmos, CMOS_N);
        }
    }
    const bool valid = g_cmos[C_SUM] == cmos_sum(g_cmos);
    uint8_t year;
    if (clock_write(&year)) {
        g_cmos[C_YEAR] = year;
        g_cmos[C_CENT] = 20;
        if (valid) {                    // the sum holds the year; a file whose sum is wrong (or a ROM without one) keeps its byte
            g_cmos[C_SUM] = cmos_sum(g_cmos);
        }
    }
    for (int a = 16; a < CMOS_N; a++) {
        cmos_wr(a, g_cmos[a]);
    }
    g_cnt = g_cnt_seen = g_api->io->rd(reg(DRV_cmos_cnt_ADDR));
}

enum { CHUNK = 16384, POD_N = 16384 };
uint8_t g_chunk[CHUNK];                 // the working buffer of everything below

// ---- mode 23 at full size (D41): VID_GEOM b31 says that the frame writer puts its frames into the second picture (desc.toml [alt_video], one buffer, no page
// flips); the pixel layer follows. Video is the only memory of what is shown. The page flip the base asked for last (PX_BACK) names a buffer of the canvas; our
// pix_layer.v drops it, and the address is repeated here a few times a second, so that nothing can leave a wrong picture standing (the Atari ST core's S20).
enum { PX_BACK_REG = 0x6088 };                          // video.h PX_BACK, through the core window; byte 3 commits
int g_tick;
void follow_picture(CoreCtx *c)
{
    if (!c || !c->video || !c->desc || !c->desc->alt_video || !c->started) {
        return;
    }
    const int big = (g_api->io->rd(reg(DRV_vid_geom_ADDR) + 3) & 0x80) ? 1 : 0;
    const bool ours = !c->menu_open && !c->frozen;      // the layer is the core's
    bool changed = false;
    if (big != c->video->picture()) {
        c->video->select_picture(big);
        if (ours) {
            c->video->show();
        }
        changed = true;
    }
    if (big && ours && c->video->visible() && (changed || g_tick % 2 == 0)) {
        for (int i = 0; i < 4; i++) {
            g_api->io->wr(PX_BACK_REG + i, (uint8_t)(c->desc->alt_video->fb_base >> (8 * i)));
        }
    }
}

int poll(CoreCtx *c, const OpArgs &, OpOut &)
{
    rommsg_poll();
    if (!g_api || !g_api->io) {
        return OPE_OK;
    }
    g_tick = (g_tick + 1) % 10;
    follow_picture(c);
    if (!g_rom_size || g_tick % 5) {                    // the rest twice a second
        return OPE_OK;
    }
    clock_write(nullptr);
    const uint8_t n = g_api->io->rd(reg(DRV_cmos_cnt_ADDR));
    if (n != g_cnt && n == g_cnt_seen) {
        cmos_save();
    } else if (n == g_cnt && g_pod) {
        const uint8_t was = cmos_rd(C_IDE);
        const int discs = discs_byte(was);
        if (discs >= 0) {
            const uint8_t sum = (uint8_t)(cmos_rd(C_SUM) + discs - was);
            cmos_wr(C_IDE, (uint8_t)discs);
            cmos_wr(C_SUM, sum);
            cmos_save();
            if (SVC_HAS(g_api->ctx, notice)) {
                g_api->ctx->notice("RISC OS shows the hard disk after a Reset.", true);
            }
        }
    }
    g_cnt_seen = n;
    return OPE_OK;
}

// ---- the IDE card's ROM: roms/ide.rom of the core's folder, 16 KB (the person's own file; never shipped). A card without it does not answer.
void load_podule()
{
    char path[240];
    int p = 0;
    g_pod = false;
    if (!g_api || !g_api->io || !g_api->fs || !g_api->ctx || !g_api->ctx->core_folder("roms", path, 200)) {
        return;
    }
    while (path[p]) {
        p++;
    }
    str_add(path, sizeof path, &p, "/ide.rom");
    uint64_t size = 0;
    bool dir = false;
    if (!g_api->fs->stat(path, &size, &dir) || dir) {
        say("acorn26: no hard disks: no IDE card ROM ", path);
        return;
    }
    if (size != POD_N || g_api->fs->load(path, g_chunk, POD_N) != POD_N) {
        say("acorn26: no hard disks: the IDE card's ROM is not a file of 16384 bytes: ", path);
        return;
    }
    g_api->io->wr(reg(DRV_arc_run_ADDR), 0);                   // the machine in reset while its card changes; load_rom starts it
    g_api->io->wr(reg(DRV_podrom_addr_ADDR), 0);
    g_api->io->wr(reg(DRV_podrom_addr_ADDR) + 1, 0);
    for (int a = 0; a < POD_N; a++) {
        g_api->io->wr(reg(DRV_podrom_data_ADDR), g_chunk[a]);  // the address counts on
        g_api->sys->delay_us(1);
    }
    g_pod = true;
    say("acorn26: IDE card ROM loaded from ", path);
}

// ---- blank disk images (acorn26_blank.h). A hard disk's file is made longer 16 MB at a time, then the boot block, the two maps and the root directory are
// written; the rest of the file keeps what was on the stick there, it is free space to RISC OS. One at a time; the menu calls again while `more`.
struct NewDisk {
    SvcFile *f;
    char path[260];
    char key[270];
    A26Disc d;
    int what;
    uint32_t at;                        // bytes the file has
};
NewDisk g_new;

void new_drop(bool erase)
{
    if (g_new.f) {
        g_api->fs->close(g_new.f);
        g_new.f = nullptr;
        if (erase) {
            g_api->fs->remove(g_new.path);
        }
    }
}
int answer(OpOut &o, int rc, const char *a, const char *b)
{
    if (o.msg && o.msglen > 0) {
        int p = 0;
        o.msg[0] = 0;
        str_add(o.msg, o.msglen, &p, a);
        str_add(o.msg, o.msglen, &p, b);
    }
    return rc;
}
bool same_text(const char *a, const char *b)
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a == *b;
}
bool ends_with(const char *s, const char *ext)         // no regard to case; ext in lower case
{
    int n = 0, e = 0;
    while (s[n]) {
        n++;
    }
    while (ext[e]) {
        e++;
    }
    for (int i = 0; i < e; i++) {
        if (n < e || (char)(s[n - e + i] | (s[n - e + i] >= 'A' && s[n - e + i] <= 'Z' ? 32 : 0)) != ext[i]) {
            return false;
        }
    }
    return true;
}
const char *new_ext(int what) { return what ? ".hdf" : ".adf"; }

// everything RISC OS reads of an empty disc
bool new_format()
{
    const A26Disc &d = g_new.d;
    uint32_t t = g_api->sys->ms ? g_api->sys->ms() : 0;
    const uint16_t id = (uint16_t)(t ^ (t >> 16)) | 1;
    const uint32_t ss = a26_ss(d), per = CHUNK / ss;
    if (g_new.what) {
        a26_clear(g_chunk, 0x1000);
        a26_boot(d, g_chunk + 0xC00, id);
        if (!g_api->fs->write(g_new.f, 0, g_chunk, 0x1000)) {
            return false;
        }
    } else {
        a26_clear(g_chunk, CHUNK);
        for (uint32_t at = 0; at < d.cap; at += CHUNK) {
            if (!g_api->fs->write(g_new.f, at, g_chunk, CHUNK)) {
                return false;
            }
        }
    }
    for (int copy = 0; copy < 2; copy++) {
        for (uint32_t z = 0; z < d.nz; z += per) {
            const uint32_t n = d.nz - z < per ? d.nz - z : per;
            for (uint32_t k = 0; k < n; k++) {
                a26_zone(d, (int)(z + k), g_chunk + k * ss, id);
            }
            if (!g_api->fs->write(g_new.f, a26_map(d) + (copy * d.nz + z) * ss, g_chunk, n * ss)) {
                return false;
            }
        }
    }
    a26_rootdir(d, g_chunk);
    return g_api->fs->write(g_new.f, a26_root(d), g_chunk, A26_ROOT) && g_api->fs->sync(g_new.f);
}

int new_disk(CoreCtx *, const OpArgs &a, OpOut &o)
{
    if (!g_api || !g_api->fs || !g_api->ctx) {
        return OPE_FAILED;
    }
    const char *name = a.s(0) ? a.s(0) : "";
    const int what = a.iv[1];
    char key[270];
    int p = 0;
    str_num(key, sizeof key, &p, (uint32_t)what, 1);
    str_add(key, sizeof key, &p, name);
    const bool stepped = g_api->ctx->job_step(), cancel = g_api->ctx->job_cancelled();
    const bool going = g_new.f && stepped && same_text(key, g_new.key);
    if (going && cancel) {
        new_drop(true);
        return answer(o, OPE_OK, "Cancelled: nothing was written.", "");
    }
    if (!going) {
        new_drop(true);
        bool slash = false;
        for (const char *q = name; *q; q++) {
            slash = slash || *q == '/';
        }
        p = 0;
        g_new.path[0] = 0;
        if (slash) {
            str_add(g_new.path, sizeof g_new.path, &p, name);
            if (!ends_with(name, new_ext(what))) {
                str_add(g_new.path, sizeof g_new.path, &p, new_ext(what));
            }
        } else if (!g_api->ctx->target_path(name[0] ? name : "blank", new_ext(what), g_new.path, sizeof g_new.path)) {
            return answer(o, OPE_FAILED, "No medium to write the image to.", "");
        }
        uint64_t size;
        bool dir;
        if (g_api->fs->stat(g_new.path, &size, &dir)) {
            return answer(o, OPE_FAILED, "Exists already, not overwritten: ", g_new.path);
        }
        const uint8_t zero[512] = { 0 };
        if (!g_api->fs->save(g_new.path, zero, sizeof zero) || !(g_new.f = g_api->fs->open(g_new.path, true))) {
            g_api->fs->remove(g_new.path);
            return answer(o, OPE_FAILED, "Cannot write (read-only medium, full, or not allowed): ", g_new.path);
        }
        p = 0;
        str_add(g_new.key, sizeof g_new.key, &p, key);
        g_new.what = what;
        g_new.d = a26_disc(what);
        g_new.at = sizeof zero;
    }
    while (g_new.at < g_new.d.cap) {
        const uint8_t zero[512] = { 0 };
        const uint32_t left = g_new.d.cap - g_new.at, step = left < 0x1000000 ? left : 0x1000000;
        const uint32_t to = g_new.at + step;
        // the length is asked for: a full medium stops the file short of the place without an error of the seek
        if (!g_api->fs->write(g_new.f, to - sizeof zero, zero, sizeof zero) || g_api->fs->fsize(g_new.f) != to) {
            new_drop(true);
            return answer(o, OPE_FAILED, "The medium is full; nothing was written: ", g_new.path);
        }
        g_new.at = to;
        if (stepped && to < g_new.d.cap) {
            g_api->ctx->job_progress((int)(to / (g_new.d.cap / 100 + 1)), g_new.path);
            o.more = true;
            return OPE_OK;
        }
    }
    if (!new_format()) {
        new_drop(true);
        return answer(o, OPE_FAILED, "The image could not be written: ", g_new.path);
    }
    new_drop(false);
    g_api->ctx->job_progress(100, g_new.path);
    answer(o, OPE_OK, "Created ", g_new.path);
    if (o.msg) {
        g_api->ctx->notice(o.msg, false);
    }
    return OPE_OK;
}
const ArgSpec new_args[] = { ARG_STRING("path", 255), ARG_INT("size", 0, 3) };      // size: 0 an 800 KB floppy, 1, 2, 3 a hard disk of 20, 100, 500 MB

// the free name the menu's prompt starts with: "blank", "blank2" ... in the folder the menu is on
char g_suggest[16];
const char *suggest(const char *ext)
{
    const char *dir = g_api && g_api->ctx ? g_api->ctx->media_dir() : "";
    for (int n = 1; n < 100; n++) {
        int p = 0;
        str_add(g_suggest, sizeof g_suggest, &p, "blank");
        if (n > 1) {
            str_num(g_suggest, sizeof g_suggest, &p, (uint32_t)n, 1);
        }
        char path[260];
        uint64_t size;
        bool is_dir;
        p = 0;
        str_add(path, sizeof path, &p, dir ? dir : "");
        if (p && path[p - 1] != '/') {
            str_add(path, sizeof path, &p, "/");
        }
        str_add(path, sizeof path, &p, g_suggest);
        str_add(path, sizeof path, &p, ext);
        if (!dir || !dir[0] || !g_api->fs->stat(path, &size, &is_dir)) {
            break;
        }
    }
    return g_suggest;
}
const char *new_adf(CoreCtx *) { return suggest(".adf"); }
const char *new_hdf(CoreCtx *) { return suggest(".hdf"); }

// ---- the RISC OS ROM: 512 KB (Arthur 1.2, RISC OS 2.00), 1 MB or 2 MB (RISC OS 3.10 / 3.11), written verbatim to the machine's ROM area (DDR2 0x02400000 =
// window offset 0x01400000, 2 MB; smaller images mirrored, as the ROM sockets do) while the machine is held (RUN b0 = 0), then its CMOS RAM, then RUN b0 = 1.
const char ROM_KEY[] = "RISC OS ROM";
enum { ROM_WIN = 0x01400000, ROM_AREA = 0x200000 };
bool rom_size_ok(uint64_t n) { return n == 524288 || n == 1048576 || n == 2097152; }
// 0 loaded; 1 no such file; 2 wrong size; 3 read error
int load_rom_file(const char *path)
{
    SvcFile *f = g_api->fs->open(path, false);
    if (!f) {
        return 1;
    }
    const uint64_t size = g_api->fs->fsize(f);
    if (!rom_size_ok(size)) {
        g_api->fs->close(f);
        say("acorn26: not a RISC OS ROM (512 KB, 1 MB or 2 MB): ", path);
        return 2;
    }
    if (g_rom_size) {
        cmos_save();                                   // the ROM that goes keeps its settings
    }
    g_rom_size = 0;
    g_api->io->wr(reg(DRV_arc_run_ADDR), 0);           // the machine in reset (its memory flushed) while its ROM is written
    for (uint32_t off = 0; off < (uint32_t)size; off += CHUNK) {
        if (!g_api->fs->read(f, off, g_chunk, CHUNK)) {
            g_api->fs->close(f);
            say("acorn26: the ROM could not be read: ", path);
            return 3;
        }
        for (uint32_t m = 0; m < ROM_AREA; m += (uint32_t)size) {
            g_api->io->ddr_write(ROM_WIN + m + off, g_chunk, CHUNK);
        }
    }
    g_api->fs->close(f);
    const char *base = path;
    for (const char *q = path; *q; q++) {
        if (*q == '/') {
            base = q + 1;
        }
    }
    int p = 0, dot = 0;
    str_add(g_rom_name, sizeof g_rom_name, &p, base);
    for (int i = 0; g_rom_name[i]; i++) {
        if (g_rom_name[i] == '.') {
            dot = i;
        }
    }
    if (dot) {
        g_rom_name[dot] = 0;
    }
    g_rom_size = (uint32_t)size;
    cmos_load(false);
    g_api->io->wr(reg(DRV_arc_run_ADDR), 1);
    say("acorn26: RISC OS ROM loaded from ", path);
    return 0;
}
// At start: the file the setting names; else riscos.rom, else the first file of a ROM's size with .rom, in the roms folder, then in the core folder. None: the
// machine stays in reset and the test picture shows; a box says what to copy where (rommsg.h).
bool ends_rom(const char *n)
{
    int l = 0;
    while (n[l]) {
        l++;
    }
    return l > 4 && n[l - 4] == '.' && (n[l - 3] | 32) == 'r' && (n[l - 2] | 32) == 'o' && (n[l - 1] | 32) == 'm';
}
SvcFsEntryLong g_list[32];
bool load_rom()
{
    if (!g_api || !g_api->io || !g_api->fs || !g_api->ctx) {
        return false;
    }
    g_api->io->wr(reg(DRV_arc_run_ADDR), 0);
    const char *set = g_api->settings ? g_api->settings->cfg_text(ROM_KEY) : "";
    if (set && set[0]) {
        char keep[200];
        int p = 0;
        str_add(keep, sizeof keep, &p, set);
        if (load_rom_file(keep) == 0) {
            return true;
        }
        say("acorn26: the ROM of the setting cannot be loaded, trying the roms folder: ", keep);
    }
    char dir[200], path[240] = "";
    const char *subs[2] = { "roms", nullptr };
    for (int k = 0; k < 2; k++) {
        if (!g_api->ctx->core_folder(subs[k], dir, sizeof dir)) {
            say("acorn26: no core folder (not started from a .cor): no ROM", "");
            return false;
        }
        int p = 0;
        str_add(path, sizeof path, &p, dir);
        str_add(path, sizeof path, &p, "/riscos.rom");
        if (load_rom_file(path) == 0) {
            return true;
        }
        const int n = g_api->fs->list_long(dir, g_list, 32);
        for (int i = 0; i < n; i++) {
            if (!g_list[i].dir && ends_rom(g_list[i].name) && rom_size_ok(g_list[i].size)) {
                p = 0;
                str_add(path, sizeof path, &p, dir);
                str_add(path, sizeof path, &p, "/");
                str_add(path, sizeof path, &p, g_list[i].name);
                if (load_rom_file(path) == 0) {
                    return true;
                }
            }
        }
    }
    say("acorn26: no RISC OS ROM in the core's roms folder or the core folder ", dir);
    rommsg_want(g_api, "The Archimedes needs a RISC OS ROM: copy riscos.rom (RISC OS 3.10 or 3.11, 2 MB) into ", dir, "/roms/, then choose Restart Core in the menu.");
    return false;
}
int load_rom_op(CoreCtx *, const OpArgs &a, OpOut &o)
{
    static const char *const why[4] = { "", "the file cannot be opened", "not a RISC OS ROM: 512 KB, 1 MB or 2 MB", "the file could not be read" };
    if (!g_api || !g_api->io || !g_api->fs) {
        return OPE_FAILED;
    }
    char path[200];
    int p = 0, r = 0;
    path[0] = 0;
    str_add(path, sizeof path, &p, a.s(0) ? a.s(0) : "");
    if (path[0]) {
        r = load_rom_file(path);
    }
    if (r != 0) {
        if (o.msg && o.msglen > 0) {
            p = 0;
            str_add(o.msg, o.msglen, &p, why[r]);
        }
        if (!g_rom_size) {
            load_rom();                                // a read error in the middle: back to the ROM that was there
        }
        return OPE_FAILED;
    }
    const int ix = g_api->settings ? g_api->settings->find(ROM_KEY) : -1;     // remembered for the next start ("" = the roms folder again)
    if (ix >= 0 && SVC_HAS(g_api->settings, set_text) && !g_api->settings->set_text(ix, path) && o.msg && o.msglen > 0) {
        p = 0;
        str_add(o.msg, o.msglen, &p, "Loaded, but the choice could not be stored");
    }
    if (!path[0]) {
        load_rom();
    }
    return OPE_OK;
}
const ArgSpec rom_arg[] = { ARG_PATH("path") };

int cmos_defaults(CoreCtx *, const OpArgs &, OpOut &o)
{
    if (!g_api || !g_api->io || !g_rom_size) {
        if (o.msg && o.msglen > 0) {
            int p = 0;
            str_add(o.msg, o.msglen, &p, "No RISC OS ROM is loaded");
        }
        return OPE_FAILED;
    }
    g_api->io->wr(reg(DRV_arc_run_ADDR), 0);
    cmos_load(true);
    g_api->io->wr(reg(DRV_arc_run_ADDR), 1);
    return OPE_OK;
}

const LibOpDecl ops[] = { { "acorn26.set_system", vsys_arg, 1, set_system }, { "acorn26.load_rom", rom_arg, 1, load_rom_op },
                          { "acorn26.cmos_defaults", nullptr, 0, cmos_defaults }, { "acorn26.poll", nullptr, 0, poll },
                          { "acorn26.new_disk", new_args, 2, new_disk } };
const LibStateDecl states[] = { { "acorn26.frames", frames }, { "acorn26.fd0.image", fd0 }, { "acorn26.fd1.image", fd1 }, { "acorn26.hd0.image", hd0 },
                                { "acorn26.hd1.image", hd1 }, { "acorn26.new_adf", new_adf }, { "acorn26.new_hdf", new_hdf } };

// init and release leave the machine as it is. The members after media_pending are not in the table (`size` and the size of the export both end
// before start), so the base makes no such call (the SDK's example/example.cc does the same).
int hook_done(char *, int) { return 0; }
// start: the stored "Video system" (default NTSC 60 Hz) applied at EVERY core start (D8; the base's start task calls this after picture_start, run.cc),
// then the ROM. A missing ROM is no error of the start: the core runs its test picture.
int a26_start(char *, int)
{
    int v = 0;
    if (g_api && g_api->settings) {
        const int ix = g_api->settings->find("Video system");
        if (ix >= 0) {
            v = g_api->settings->value(ix);
        }
    }
    apply_system(v);
    load_podule();
    load_rom();
    return 0;
}
const CoreHooks hooks = { (uint32_t)(offsetof(CoreHooks, start) + sizeof(void *)), hook_done, hook_done, 0, 0, 0, 0, a26_start };
const LibExportDecl exports[] = { { "corehooks", 1, &hooks, (uint32_t)(offsetof(CoreHooks, start) + sizeof(void *)) } };

}  // namespace

extern "C" int acorn26_register(const LibApi *api, LibRecord *out)
{
    if (api->abi_major != U2A_ABI_MAJOR) {
        return 1;
    }
    g_api = api;
    out->ops = ops;
    out->nops = sizeof ops / sizeof ops[0];
    out->poll.op = "acorn26.poll";
    out->poll.period_ms = 100;
    out->poll.when_frozen = false;
    out->states = states;
    out->nstates = sizeof states / sizeof states[0];
    out->export_list = exports;
    out->nexport_list = sizeof exports / sizeof exports[0];
    return 0;
}
