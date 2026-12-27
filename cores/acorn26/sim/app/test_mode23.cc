// D41: acorn26.poll and the base's own Video class (coreapp/src/video.cc) against a model of the pixel layer: the layer shows the writer's second picture (1152 x 896, one buffer) exactly
// while VID_GEOM b31 is set, through mode changes, the menu, page flips still armed and a stopped machine. The descriptor's numbers are desc.toml's (desc23.h, run.sh).
#include <cstdio>
#include <cstring>
#include <cstdlib>
#include "../../app/lib/acorn26.cc"
#include "videomode.h"
#include "desc23.h"
static int errs;
#define CK(x) do { if (!(x)) { errs++; if (errs < 20) printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
struct Layer {                                  // host/pix_layer.v: PX_FRONT at once (it drops an armed flip only with `fixed`), PX_BACK at the next frame start
    uint32_t r[64] = {}; uint32_t front = 0, back = 0; bool armed = false, fixed = true;
    void w32(uint32_t reg, uint32_t v) { r[(reg >> 2) & 63] = v; if (reg == PX_FRONT) { front = v; if (fixed) armed = false; } if (reg == PX_BACK) { back = v; armed = true; } }
    void vsync() { if (armed) { front = back; armed = false; } }
    uint32_t get(uint32_t reg) { return r[(reg >> 2) & 63]; }
} lay;
struct Px : PxPort { void w32(uint32_t reg, uint32_t v) { lay.w32(reg, v); } } px;
static uint8_t core[0x1000], stg[4];
static uint8_t rd_(uint32_t a) { return a < sizeof core ? core[a] : 0; }
static void wr_(uint32_t a, uint8_t v) { if (a >= 0x6000 && a < 0x7000) { stg[a & 3] = v; if ((a & 3) == 3) lay.w32(a & ~3u, stg[0] | stg[1] << 8 | stg[2] << 16 | (uint32_t)v << 24); } else if (a < sizeof core) core[a] = v; }
struct Io : CoreIo { uint8_t rd(uint32_t a) { return rd_(a); } void wr(uint32_t a, uint8_t v) { wr_(a, v); } void ddr_write(uint32_t, const void *, uint32_t) {} void ddr_read(uint32_t, void *, uint32_t) {} void rom_write(uint32_t, const void *, uint32_t) {} void rom_read(uint32_t, void *, uint32_t) {}
    void ram_write(uint32_t, const void *, uint32_t) {} void ram_read(uint32_t, void *, uint32_t) {} void stop(bool) {} void mode_reset(bool) {}
    uint32_t now_ms() { return 0; } void delay_ms(uint32_t) {} void delay_us(uint32_t) {} } io2;
int main()
{
    static SvcIo io{}; io.size = sizeof io; io.rd = rd_; io.wr = wr_;
    static LibApi api{}; api.struct_size = sizeof api; api.abi_major = U2A_ABI_MAJOR; api.io = &io; g_api = &api;
    long shown = 0;
    for (int fixed = 0; fixed < 2; fixed++) for (int seed = 1; seed <= 300; seed++) {
        srand(seed); lay = Layer(); lay.fixed = fixed; memset(core, 0, sizeof core);
        CoreDesc d; memset((void *)&d, 0, sizeof d); d.video = V1; d.alt_video = &V2;
        CoreCtx c; memset((void *)&c, 0, sizeof c); c.desc = &d;
        Video v(V1, &px, &io2); v.set_alt(&V2); v.set_gateware(true); c.video = &v; v.init(); v.set_mode(VID_HDMI_1080P, VID_SYS_NTSC60); v.show(); c.started = true;
        bool big = false; uint8_t seq = 0; int since = 0; OpArgs a{}; OpOut o{};
        for (int ms = 0; ms < 4000; ms += 5) {
            if (!big && rand() % 3 == 0) { seq++; core[V1.reg_seq] = seq; core[V1.reg_latest] = 0x80 | (seq & 3); }
            if (rand() % 150 == 0) { big = !big; core[reg(DRV_vid_geom_ADDR) + 3] = big ? 0x80 : 0; since = 0; }
            if (rand() % 150 == 0) { c.menu_open = true; v.hide(); for (int k = 0; k < 4; k++) { lay.w32(PX_FRONT, 0x05000000 + k * 0x100000); lay.w32(PX_BACK, 0x05800000 + k * 0x100000); poll(&c, a, o); CK(lay.front >= 0x05000000); }
                c.menu_open = false; v.show(); since = 0; }
            v.poll();
            if (ms % 100 == 0) poll(&c, a, o);
            if (ms % 15 == 0) lay.vsync();
            since += 5;
            if (since > 350) {
                shown++;
                if (big) CK(lay.front == 0x02600000 && lay.get(PX_SIZE) == (896u << 16 | 1152) && lay.get(PX_OSIZE) == (896u << 16 | 1152) && lay.get(PX_POS) == (92u << 16 | 384) && lay.get(PX_STRIDE) == 2304 && (lay.get(PX_CTRL) & 1));
                else CK(lay.front >= 0x01800000 && lay.front < 0x01C00000 && lay.get(PX_SIZE) == (512u << 16 | 640) && (lay.get(PX_CTRL) & 1));
            }
        }
    }
    printf("%s mode 23 picture: %ld moments looked at\n", errs || shown < 100000 ? "FAIL" : "ok  ", shown);
    return errs != 0 || shown < 100000;
}
