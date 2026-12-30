// S4: acorn26.cc against a small model of the base's api and the register block: which ROM starts, the CMOS file (defaults, checksum, year, save, per ROM), the clock.
#include <vector>
#include <string>
#include <cstring>
#include "names.h"
#include "../../app/lib/acorn26.cc"
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>
typedef std::vector<uint8_t> Buf;
static std::map<std::string, Buf> files;
static uint8_t ram[256], cnt, addr_r, run_r; static int runs, errs; static uint8_t now_t[6] = { 27, 12, 31, 23, 59, 58 }; static bool has_time = true;
static std::string setting; static std::vector<uint8_t> romarea(0x200000);
#define CK(x) do { if (!(x)) { errs++; printf("FAIL line %d: %s\n", __LINE__, #x); } } while (0)
static Buf pod(16384); static unsigned poda; static std::map<std::string, std::string> media; static bool step_on, cancel_on; static uint64_t room = ~0ull; static int notices, pct;
static uint8_t rdr(uint32_t r) { r += DRV_ident_ADDR; return r == DRV_cmos_data_ADDR ? ram[addr_r] : r == DRV_cmos_cnt_ADDR ? cnt : 0; }
static void wrr(uint32_t r, uint8_t v) { r += DRV_ident_ADDR; if (r == DRV_cmos_addr_ADDR) addr_r = v; else if (r == DRV_cmos_data_ADDR) ram[addr_r] = v; else if (r == DRV_podrom_addr_ADDR) poda = (poda & 0x3F00) | v; else if (r == DRV_podrom_addr_ADDR + 1) poda = (poda & 0xFF) | v << 8; else if (r == DRV_podrom_data_ADDR) { CK(!run_r); pod[poda++ & 0x3FFF] = v; } else if (r == DRV_arc_run_ADDR) { if (v && !run_r) runs++; run_r = v; } }
static void ddr(uint32_t o, const void *p, uint32_t n) { CK(!run_r); CK(o >= 0x01400000 && o + n <= 0x01600000); memcpy(&romarea[o - 0x01400000], p, n); }
struct SvcFile { Buf *b; };
static SvcFile *fopen_(const char *p, bool) { auto i = files.find(p); return i == files.end() ? nullptr : new SvcFile{ &i->second }; }
static bool fread_(SvcFile *f, uint64_t o, void *b, uint32_t n) { if (o + n > f->b->size()) return false; memcpy(b, f->b->data() + o, n); return true; }
static bool fwr(SvcFile *f, uint64_t o, const void *b, uint32_t n) { if (o > f->b->size()) f->b->resize(o < room ? o : room, 0xE5); if (f->b->size() < o || o + n > room) return false; if (o + n > f->b->size()) f->b->resize(o + n); memcpy(f->b->data() + o, b, n); return true; }
static bool fst(const char *p, uint64_t *z, bool *d) { auto i = files.find(p); if (i == files.end()) return false; *z = i->second.size(); *d = false; return true; }
static uint64_t fsz(SvcFile *f) { return f->b->size(); }
static void fcl(SvcFile *f) { delete f; }
static int fload(const char *p, void *b, uint32_t m) { auto i = files.find(p); if (i == files.end()) return -1; uint32_t n = i->second.size() < m ? i->second.size() : m; memcpy(b, i->second.data(), n); return n; }
static int saves; static bool fsave(const char *p, const void *b, uint32_t n) { saves++; files[p] = Buf((const uint8_t *)b, (const uint8_t *)b + n); return true; }
static int flist(const char *d, SvcFsEntryLong *o, int m) { int n = 0; std::string pre = std::string(d) + "/"; for (auto &f : files) if (n < m && f.first.compare(0, pre.size(), pre) == 0) { memset(&o[n], 0, sizeof o[n]); snprintf(o[n].name, sizeof o[n].name, "%s", f.first.c_str() + pre.size()); o[n].size = f.second.size(); n++; } return n; }
static bool cfold(const char *s, char *o, int n) { snprintf(o, n, "/SD/cores/acorn26%s%s", s ? "/" : "", s ? s : ""); return true; }
static bool wt(uint8_t t[6]) { memcpy(t, now_t, 6); return has_time; }
static void dly(uint32_t) {}
static int sfind(const char *k) { return !strcmp(k, "RISC OS ROM") ? 1 : -1; }
static const char *sct(const char *) { return setting.c_str(); }
static bool sst(int i, const char *t) { CK(i == 1); setting = t; return true; }
static uint8_t sum(const uint8_t *c) { int s = 1; for (int a = 0x40; a < 0x100; a++) s += c[a]; for (int a = 0x10; a < 0x3F; a++) s += c[a]; return s; }
static int op1(const char *n, const char *path) { for (auto &d : ops) if (!strcmp(d.name, n)) { OpArgs a{}; char m[240] = ""; OpOut o{ m, 240, false, nullptr, 0, 0 }; a.n = 1; a.sv[0] = path; return d.fn(nullptr, a, o); } CK(false); return -1; }
static int op(const char *n, const char *path) { for (int i = 0; i < 4 && !strcmp(n, "acorn26.poll"); i++) op1(n, path); return op1(n, path); }      // the poll comes ten times a second, its CMOS part twice
static bool msrc(const char *k, char *b, int n) { auto i = media.find(k); snprintf(b, n, "%s", i == media.end() ? "" : i->second.c_str()); return i != media.end(); }
static bool tpath(const char *nm, const char *e, char *o, int n) { snprintf(o, n, "/usb0/%s%s", nm, e); return true; }
static int mk(const char *nm, int what, bool *more = nullptr, std::string *msg = nullptr) { OpArgs a{}; char m[240] = ""; OpOut o{ m, 240, false, nullptr, 0, 0 }; a.n = 2; a.sv[0] = nm; a.iv[1] = what; int rc = new_disk(nullptr, a, o); if (more) *more = o.more; if (msg) *msg = m; return rc; }
int main(int argc, char **argv)
{
    static SvcFs fs{}; fs.size = sizeof fs; fs.open = fopen_; fs.read = fread_; fs.fsize = fsz; fs.close = fcl; fs.load = fload; fs.save = fsave; fs.list_long = flist; fs.write = fwr; fs.stat = fst; fs.sync = [](SvcFile *) { return true; }; fs.remove = [](const char *p) { return files.erase(p) != 0; };
    static SvcIo io{}; io.size = sizeof io; io.rd = rdr; io.wr = wrr; io.ddr_write = ddr; io.ddr_read = [](uint32_t o, void *p, uint32_t n) { for (uint32_t i = 0; i < n; i++) ((uint8_t *)p)[i] = (uint8_t)((o + i) * 3 + ((o + i) >> 12)); };
    static SvcSys sys{}; sys.size = sizeof sys; sys.delay_us = dly; sys.wall_time = wt;
    static SvcCtx cx{}; cx.size = sizeof cx; cx.core_folder = cfold; cx.media_source = msrc; cx.target_path = tpath; cx.media_dir = []() { return "/usb0"; }; cx.job_step = []() { return step_on; }; cx.job_cancelled = []() { bool c = cancel_on; cancel_on = false; return c; }; cx.job_progress = [](int p, const char *) { pct = p; }; cx.notice = [](const char *, bool) { notices++; return true; };
    static SvcSettings st{}; st.size = sizeof st; st.find = sfind; st.cfg_text = sct; st.set_text = sst; st.value = [](int) { return 0; };
    static LibApi api{}; api.struct_size = sizeof api; api.abi_major = U2A_ABI_MAJOR; api.fs = &fs; api.io = &io; api.sys = &sys; api.ctx = &cx; api.settings = &st;
    LibRecord rec{}; CK(acorn26_register(&api, &rec) == 0); CK(rec.poll.op);
    // every row the record counts is read (a count over the table's end: the sanitizer stops here), and every operation and state desc.toml names is registered (names.h, run.sh)
    { std::vector<std::string> have; for (int i = 0; i < rec.nops; i++) { CK(!strncmp(rec.ops[i].name, "acorn26.", 8)); have.push_back(rec.ops[i].name); }
      for (int i = 0; i < rec.nstates; i++) { CK(!strncmp(rec.states[i].name, "acorn26.", 8)); have.push_back(rec.states[i].name); }
      for (int i = 0; i < rec.nexport_list; i++) CK(rec.export_list[i].name && rec.export_list[i].table);
      for (const char *n : desc_names) { bool f = false; for (auto &h : have) f |= h == n; if (!f) printf("not registered: %s\n", n); CK(f); } }
    char m[200];
    const std::string R = "/SD/cores/acorn26/roms/", S = "/SD/cores/acorn26/saves/";
    hooks.start(m, 200); CK(!run_r && runs == 0);                                                  // no ROM: held
    CK(g_rommsg.state == 1 && strstr(g_rommsg.text, "riscos.rom") && strstr(g_rommsg.text, "into /SD/cores/acorn26/roms/, then choose Restart Core"));    // the box is asked for, its text whole
    CK(op("acorn26.poll", "") == OPE_OK); CK(op("acorn26.cmos_defaults", "") == OPE_FAILED);
    g_rommsg.state = 0;                                                                            // (no dlg service here: test_rommsg.cc has the box itself)
    files[R + "a.txt"] = Buf(5); files[R + "ROS311.ROM"] = Buf(0x200000, 0x31);
    hooks.start(m, 200); CK(run_r && runs == 1 && romarea[5] == 0x31); CK(g_rommsg.state == 0);                              // any .rom of a ROM's size
    CK(files.count(S + "ROS311.cmos")); CK(ram[0xC0] == 27 && ram[0xC1] == 20 && ram[0x3F] == sum(ram)); CK(ram[0xC5] == 0x91 && ram[0x14] == 27);
    CK(ram[2] == 0x58 && ram[3] == 0x59 && ram[4] == 0x23 && ram[5] == (0xC0 | 0x31) && ram[6] == (5 << 5 | 0x12));    // Friday 31 December 2027
    files[R + "riscos.rom"] = Buf(0x80000, 0x20);
    hooks.start(m, 200); CK(romarea[0x180005] == 0x20 && ram[0xC5] == 0x85 && ram[0x3F] == sum(ram));                  // riscos.rom first, mirrored, RISC OS 2 defaults
    CK(op("acorn26.load_rom", "/SD/x.rom") == OPE_FAILED && run_r && setting.empty());
    CK(op("acorn26.load_rom", (R + "a.txt").c_str()) == OPE_FAILED && run_r);
    // the machine changes a byte: saved when it stands still, once; and before another ROM comes
    int s0 = saves; ram[0x50] = 0x90; cnt++; op("acorn26.poll", ""); CK(saves == s0); op("acorn26.poll", ""); CK(saves == s0 + 1); op("acorn26.poll", ""); CK(saves == s0 + 1);
    CK(files[S + "riscos.cmos"][0x50] == 0x90 && files[S + "riscos.cmos"][2] == 0);
    ram[0x51] = 7; cnt++;
    CK(op("acorn26.load_rom", (R + "ROS311.ROM").c_str()) == OPE_OK && setting == R + "ROS311.ROM" && run_r && files[S + "riscos.cmos"][0x51] == 7 && ram[0x51] != 7 && ram[0xC5] == 0x91);
    // the setting wins at the next start; the year moves with a valid sum, a wrong sum stays as it is
    now_t[0] = 28; hooks.start(m, 200); CK(romarea[5] == 0x31 && ram[0xC0] == 28 && ram[0x3F] == sum(ram));
    files[S + "ROS311.cmos"][0x3F] ^= 1; uint8_t bad = files[S + "ROS311.cmos"][0x3F]; hooks.start(m, 200); CK(ram[0x3F] == bad);
    CK(op("acorn26.cmos_defaults", "") == OPE_OK && run_r && ram[0x3F] == sum(ram));
    CK(op("acorn26.load_rom", "") == OPE_OK && setting.empty() && romarea[5] == 0x20);                                    // cleared: riscos.rom again
    files.erase(R + "riscos.rom"); setting = R + "gone.rom"; hooks.start(m, 200); CK(romarea[5] == 0x31);                  // a missing file: the folder
    has_time = false; hooks.start(m, 200); CK(ram[0x3F] == sum(ram));
    now_t[5] = 1; has_time = true; op("acorn26.poll", ""); CK(ram[2] == 0x01);
    // S5: the IDE card's ROM and the number of hard disks in the CMOS RAM
    const std::string SV = S + "ROS311.cmos"; setting.clear();
    media["HD0"] = "/usb0/a/disc.hdf"; op("acorn26.poll", ""); CK((ram[0xB1] & 3) == 0 && !strcmp(hd0(nullptr), "disc.hdf") && !hd1(nullptr));                // no card: nothing changes
    files[R + "ide.rom"] = Buf(100); hooks.start(m, 200); CK(!g_pod && run_r);
    Buf pr(16384); for (int i = 0; i < 16384; i++) pr[i] = i * 7 + (i >> 8); files[R + "ide.rom"] = pr; media.clear();
    hooks.start(m, 200); CK(g_pod && pod == pr && run_r && (ram[0xB1] & 3) == 0);
    ram[0xB1] |= 0x28; ram[0x3F] = sum(ram); cnt++; op("acorn26.poll", ""); op("acorn26.poll", ""); notices = 0;
    media["HD0"] = "/usb0/a/disc.hdf"; op("acorn26.poll", ""); CK(ram[0xB1] == 0x29 && ram[0x3F] == sum(ram) && files[SV][0xB1] == 0x29 && files[SV][0x3F] == ram[0x3F] && notices == 1);
    op("acorn26.poll", ""); CK(notices == 1); media.clear(); op("acorn26.poll", ""); CK(ram[0xB1] == 0x29);
    media["HD1"] = "/usb0/b.hdf"; hooks.start(m, 200); CK(ram[0xB1] == 0x2A && ram[0x3F] == sum(ram) && files[SV][0xB1] == 0x2A); media.clear();
    // blank images: whole, in steps, cancelled, a full medium, an existing name
    std::string msg; bool more = false; CK(!strcmp(new_adf(nullptr), "blank"));
    CK(mk("blank", 0, &more, &msg) == OPE_OK && !more && files["/usb0/blank.adf"].size() == 819200 && msg == "Created /usb0/blank.adf" && !strcmp(new_adf(nullptr), "blank2") && !strcmp(new_hdf(nullptr), "blank"));
    CK(mk("/usb1/x/Work.HDF", 1) == OPE_OK && files["/usb1/x/Work.HDF"].size() == 20643840); CK(mk("/usb1/x/Work.HDF", 1) == OPE_FAILED && files["/usb1/x/Work.HDF"].size() == 20643840);
    step_on = true; int n = 0; do { n++; CK(mk("/usb1/w", 2, &more) == OPE_OK); } while (more && n < 99); CK(n == 7 && files["/usb1/w.hdf"].size() == 104251392 && pct == 100);
    n = 0; do { n++; CK(mk("/usb1/big", 3, &more) == OPE_OK); } while (more && n < 99); CK(files["/usb1/big.hdf"].size() == 499064832);
    CK(mk("/usb1/c", 2, &more) == OPE_OK && more); cancel_on = true; CK(mk("/usb1/c", 2, &more) == OPE_OK && !more && !files.count("/usb1/c.hdf"));
    room = 30000000; step_on = false; CK(mk("/usb1/f", 2) == OPE_FAILED && !files.count("/usb1/f.hdf")); CK(!g_new.f);
    const char *im[4] = { "/usb0/blank.adf", "/usb1/x/Work.HDF", "/usb1/w.hdf", "/usb1/big.hdf" };
    for (int i = 0; i < 4 && argc > 1; i++) { FILE *f = fopen((std::string(argv[1]) + "/blank" + char('0' + i) + ".img").c_str(), "wb"); fwrite(files[im[i]].data(), 1, files[im[i]].size(), f); fclose(f); }
    puts(errs ? "FAIL" : "ALL PASS"); return errs != 0;
}
