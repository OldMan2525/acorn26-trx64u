// SPDX-License-Identifier: GPL-3.0-or-later
// S5: the whole layer2 with the real machine, running full.S from the ROM area. The host side is sim/l2/tb_l2.cpp's, plus reads on e_* and the media engine.
#include "l2top.h"        // l2.sh: the Verilated top (VTOP), FB_W and FB_H of app/desc.toml [video]
#include "verilated.h"
#include "regs.h"          // l2.sh: R_<BLOCK>_<PROPERTY>, the register offsets of the core's app/gateware.toml
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <unordered_map>
#include <vector>

static VTOP *t;

// ---------------------------------------------------------------- the DDR2: 64 KiB pages on demand, byte addresses
struct Ddr {
    std::unordered_map<uint32_t, std::vector<uint8_t>> pages;
    uint8_t &at(uint32_t a)
    {
        auto &p = pages[a >> 16];
        if (p.empty()) p.assign(65536, 0);
        return p[a & 0xFFFF];
    }
} ddr;

// ---------------------------------------------------------------- the host's side
static uint8_t machine_ctl = 0;     // top.v:412, power-on value
static bool app_stop = false;       // top.v:1292: app_s2[1] & !dbg_own, the app's C64_STOP (Freeze)

static void host_lines()
{
    const bool app_pause = t->gate_frz && !(machine_ctl >> 4 & 1);                     // top.v:1289
    t->app_pause = app_pause;
    t->app_stop = app_stop;
    t->machine_ctl = machine_ctl;
    t->c64_halt_req = (machine_ctl >> 3 & 1) | (app_stop && app_pause);                // top.v:1293
}
static void eval()
{
    host_lines();
    t->eval();
    host_lines();       // gate_frz is the core's output: once more with its new value
    t->eval();
}

// the DDR2 model, run before every rising edge of ui_clk
struct Rd { uint32_t byte; uint64_t due; bool e; };
static std::deque<Rd> rq;
static uint64_t ui_cycle = 0, e_writes = 0, e_reads = 0, c_reads = 0, c_writes = 0;
// the frame buffers as the host's layer reads them; fb_stride 0 until the bench has read the registers
static uint32_t fb_base = 0, fb_stride = 0;
static uint64_t e_outside = 0;                       // e_* writes outside the w * h * 2 bytes of every buffer
static std::vector<uint8_t> fb_seen[4];              // per buffer: the 16-byte words of its w * h * 2 bytes written
static uint32_t lcg = 1;
static void ddr_pre_edge()
{
    t->c_rd_valid = 0;
    t->e_rd_valid = 0;
    if (!rq.empty() && rq.front().due <= ui_cycle) {
        for (int i = 0; i < 4; i++) {
            uint32_t w = 0;
            for (int j = 0; j < 4; j++) w |= (uint32_t)ddr.at(rq.front().byte + i * 4 + j) << (8 * j);
            t->c_rd_data[i] = w;
        }
        (rq.front().e ? t->e_rd_valid : t->c_rd_valid) = 1;
        rq.pop_front();
    }
    t->c_rdy = 1;                   // mig_arb: c_rdy = ok && c_en, the cartridge port first (blocks/host/ddr2_port.v)
    t->c_wdf_rdy = 1;
    lcg = lcg * 1103515245u + 12345u;
    t->e_rdy = ((lcg >> 16) % 8) != 0;
    if (t->c_en) t->e_rdy = 0;       // one command a clock, the cartridge port first
    if (t->e_en && t->e_rdy && t->e_cmd == 1) { rq.push_back({ t->e_addr * 2u, ui_cycle + 22 + (lcg >> 8) % 31, true }); e_reads++; }
    if (t->e_en && t->e_rdy && t->e_cmd == 0) {
        const uint32_t a = t->e_addr * 2u;           // e_addr counts 16-bit units
        for (int j = 0; j < 16; j++)
            if (!(t->e_wdf_mask >> j & 1)) ddr.at(a + j) = (t->e_wdf_data[j / 4] >> (8 * (j % 4))) & 0xFF;
        e_writes++;
        if (fb_stride) {
            const uint32_t off = a - fb_base, b = off / fb_stride, in = off % fb_stride;
            if (a >= fb_base && b < 4 && in < FB_W * FB_H * 2u) fb_seen[b][in / 16] = 1; else e_outside++;
        }
    }
    if (t->c_en && t->c_rdy) {
        const uint32_t a = t->c_addr * 2u;
        if (t->c_cmd == 1) {
            rq.push_back({ a, ui_cycle + 22 + (lcg >> 8) % 31, false });
            c_reads++;
        } else {
            for (int j = 0; j < 16; j++)
                if (!(t->c_wdf_mask >> j & 1)) ddr.at(a + j) = (t->c_wdf_data[j / 4] >> (8 * (j % 4))) & 0xFF;
            c_writes++;
        }
    }
}

// the register window, run before every rising edge of cpu_clk: one access, request for one clock, data with the ack
enum { B_IDLE, B_ISSUE, B_WAIT, B_DONE };
static int bus = B_IDLE, bus_we = 0, bus_wait = 0;
static uint32_t bus_addr = 0;
static uint8_t bus_wdata = 0, bus_rdata = 0;
static void cpu_pre_edge()
{
    t->cw_we = 0;
    t->cw_re = 0;
    if (bus == B_ISSUE) {
        t->cw_we = bus_we; t->cw_re = !bus_we; t->cw_addr = bus_addr; t->cw_wdata = bus_wdata;
        bus = B_WAIT; bus_wait = 0;
    } else if (bus == B_WAIT) {
        if (t->cw_ack) { bus_rdata = t->cw_rdata; bus = B_DONE; }
        else if (++bus_wait > 64) { fprintf(stderr, "tb_l2: no cw_ack for 0x%03X\n", bus_addr); exit(2); }
    }
}

// ---------------------------------------------------------------- time: picoseconds, the next edge of each clock
static uint64_t now = 0;
static const uint64_t H_CPU = 5000, H_UI = 6667, H_SYS = 15859, H_MCLK = 40687;
static uint64_t n_cpu = H_CPU, n_ui = H_UI, n_sys = H_SYS, n_mclk = H_MCLK;
static void step()
{
    uint64_t tn = n_cpu;
    if (n_ui < tn) tn = n_ui;
    if (n_sys < tn) tn = n_sys;
    if (n_mclk < tn) tn = n_mclk;
    if (n_ui == tn && !t->ui_clk) ddr_pre_edge();
    if (n_cpu == tn && !t->cpu_clk) cpu_pre_edge();
    if (n_cpu == tn) { t->cpu_clk = !t->cpu_clk; n_cpu += H_CPU; }
    if (n_ui == tn) { t->ui_clk = !t->ui_clk; n_ui += H_UI; if (t->ui_clk) ui_cycle++; }
    if (n_sys == tn) { t->sys_clk = !t->sys_clk; n_sys += H_SYS; }
    if (n_mclk == tn) { t->mclk = !t->mclk; n_mclk += H_MCLK; }
    now = tn;
    eval();
}
static void run_us(uint64_t us) { const uint64_t end = now + us * 1000000ull; while (now < end) step(); }

static uint8_t access(uint32_t addr, bool we, uint8_t v)
{
    bus = B_ISSUE; bus_we = we; bus_addr = addr; bus_wdata = v;
    while (bus != B_DONE) step();
    bus = B_IDLE;
    return bus_rdata;
}
static uint8_t rd8(uint32_t a) { return access(a, false, 0); }
static void wr8(uint32_t a, uint8_t v) { access(a, true, v); }
static uint32_t rd32(uint32_t a) { uint32_t v = 0; for (int i = 3; i >= 0; i--) v = v << 8 | rd8(a + i); return v; }
static void wr32(uint32_t a, uint32_t v) { for (int i = 0; i < 4; i++) wr8(a + i, (uint8_t)(v >> (8 * i))); }

static int fails = 0;
static void check(bool ok, const char *what)
{
    printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) fails++;
}

// a pixel of buffer b, row y, column x, as the host's layer reads it: PX_STRIDE = w x 2 bytes from row to row
static uint16_t host_pixel(uint32_t b, uint32_t y, uint32_t x)
{
    const uint32_t a = fb_base + b * fb_stride + y * (FB_W * 2u) + x * 2u;
    return (uint16_t)(ddr.at(a) | ddr.at(a + 1) << 8);
}

// ---------------------------------------------------------------- the media engine: the staging sector and its answers
static uint8_t hdbyte(uint32_t a) { return (uint8_t)(a * 7 + (a >> 9) * 31 + 1); }
static uint8_t fdbyte(uint32_t a) { return (uint8_t)(a * 5 + (a >> 10) * 17 + 3); }
static int served = 0, wbad = 0;
static void poll_media()
{
    const uint8_t st = rd8(R_MBOX_STATUS);
    if (!(st & 1)) return;
    const uint32_t lba = rd32(R_MBOX_LBA);
    if (st & 2) { for (int i = 0; i < 512; i++) wbad += ddr.at(0x01E00000 + i) != hdbyte((lba - 14) * 512 + i); }
    else for (int i = 0; i < 512; i++) ddr.at(0x01E00000 + i) = hdbyte(lba * 512 + i);
    printf("mailbox: status %02X lba %u\n", st, lba);
    wr8(R_MBOX_DONE, st & 0xF0);
    served++;
}
static uint32_t ram32(uint32_t a) { uint32_t v = 0; for (int i = 3; i >= 0; i--) v = v << 8 | ddr.at(0x02000000 + a + i); return v; }

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    t = new VTOP;
    FILE *f = fopen(argv[1], "rb");
    if (!f) return 2;
    for (int c, a = 0; (c = fgetc(f)) != EOF; a++) ddr.at(0x02400000 + a) = (uint8_t)c;
    fclose(f);
    for (uint32_t a = 0; a < 819200; a++) ddr.at(0x01C00000 + a) = fdbyte(a);
    t->cpu_rst = 1; t->ui_rst = 1; t->sys_rst = 1; t->mclk_rst = 1; t->ddr_calib = 1;
    eval();
    run_us(2);
    t->cpu_rst = 0; t->ui_rst = 0; t->sys_rst = 0; t->mclk_rst = 0;
    run_us(20);
    wr32(R_VIDEO_FB_BASE, DESC_FB_BASE);
    wr32(R_VIDEO_FB_STRIDE, DESC_FB_STRIDE);
    wr8(R_FLOPPY_MOUNT0, 1);
    wr32(R_HDF_SIZE0, 40320);
    wr8(R_HDF_MOUNT0, 1);
    wr8(R_ARC_RUN, 1);
    uint32_t was = ~0u;
    for (int ms = 0; ms < 700 && ram32(0x6FF0) != 5; ms++) {
        run_us(1000);
        poll_media();
        const uint32_t p = ram32(0x6FF0);
        if (p != was) { printf("%d ms: step %u, e_ reads %llu\n", ms, p, (unsigned long long)e_reads); fflush(stdout); was = p; }
    }
    check(ram32(0x6FF0) == 5, "the program came to its end");
    printf("restore %08X read %08X drive %08X ide status %08X, %d sectors asked\n", ram32(0x6000), ram32(0x6004), ram32(0x6008), ram32(0x600C), served);
    int bad = 0;
    for (int i = 0; i < 1024; i++) bad += ddr.at(0x02010000 + i) != fdbyte(2 * 1024 + i);
    printf("floppy: %d of 1024 bytes wrong\n", bad);
    check(!bad, "floppy sector 2 by FIQ");
    bad = 0;
    for (int i = 0; i < 1024; i++) bad += ddr.at(0x02020000 + i) != hdbyte(6 * 512 + i);
    printf("hard disk: %d of 1024 bytes wrong\n", bad);
    check(!bad, "two hard disk sectors by polling");
    printf("registers %04X (0702), write status %02X, %d bytes wrong\n", ram32(0x6010), ram32(0x6014), wbad);
    check(ram32(0x6010) == 0x0702, "registers written one after the other");
    check(!wbad && served == 4, "two hard disk sectors written");
    printf("%s\n", fails ? "FAIL" : "ALL PASS");
    t->final();
    return fails ? 1 : 0;
}
