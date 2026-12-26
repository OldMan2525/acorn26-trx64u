#!/usr/bin/env python3
"""Regenerate the Acorn26 LARGE core's own host copy (cores/acorn26/mono/host) from the PET large core of a TRX64U-MultiCore tree (the model).

  python3 cores/acorn26/tools/gen_mono.py [--ref ~/TRX64U-MultiCore] [--check]

Reads (read only) <ref>/cores/pet/mono/host and writes cores/acorn26/mono/host: Alex's rule 'Copies instead' (tools/check_large_copies.py), so a host fix
reaches this core by regenerating the copy from a newer tree, then rebuilding. The copy = the PET copy (host 0.3.7 = 0.3.3 there: the T259 A/V port, T253 keyboard scan)
plus TWO edits, the core boot ROM (bootrom_pkg.vhd = host/bootrom_core_pkg.vhd, T320), and the FROM file:
  overlay.v   the two $readmemh paths point into cores/acorn26/mono/host/mem/ (the PET's own folder is not a source of this core)
  pix_layer.v D7: source pictures up to 1152 wide in RGB565 (was 960): the width counters 11 bit, the nearest line slots use all their 256 words,
              vertical smoothing only up to 1024 (its four slots of 128 words); the 32-bit format keeps its 960 (D7)
  FROM        documents this
No hotkey mask edit: the T181 D2 mask (registers 0x60..0x6A) only hides keys from a core that reads the C64 keyboard matrix; this core takes its
keys from the app (S4, D9), and the app's hotkeys work without it (as the PET's). The A/V standard is the PET's (av_v60 from layer 2 picks 50 or 60 Hz;
layer2_acorn26.v drives it from VMODE b0, the app's "Video system").
The edit must match EXACTLY once or the script stops. --check regenerates into a temp dir and diffs the whole folder against the tree.
"""
import argparse, filecmp, hashlib, os, shutil, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
A26 = os.path.normpath(os.path.join(HERE, ".."))


def rd(p):
    with open(p, encoding="utf-8", newline="") as f:
        return f.read()


def wr(p, t):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(t)


def edit_overlay(t):
    n = t.count("../cores/pet/mono/host/mem/")
    if n != 2:
        sys.exit("gen_mono: overlay.v: expected 2 $readmemh paths into cores/pet, found %d" % n)
    return t.replace("../cores/pet/mono/host/mem/", "../cores/acorn26/mono/host/mem/")


# D7: (old, new, count) exactly as in the PET copy of host 0.3.3 (= 0.3.7); a host move that changes any of them stops the script
PIX_EDITS = [
    ("// Pixel layer: a picture in DDR2, W x H source pixels (W <= 960, H <= 1080),",
     "// Pixel layer: a picture in DDR2, W x H source pixels (W <= 960, acorn26 copy: W <= 1152 in RGB565, H <= 1080),", 1),
    ("    reg [9:0]  f_w;\n", "    reg [10:0] f_w;                     // acorn26 (gen_mono.py, D7): W <= 1152\n", 1),
    ("    wire [9:0]  f_wc = (c_w > 16'd960) ? 10'd960 : c_w[9:0];",
     "    wire [10:0] f_wc = fmt2_new ? ((c_w > 16'd960) ? 11'd960 : c_w[10:0]) : ((c_w > 16'd1152) ? 11'd1152 : c_w[10:0]);", 1),
    ("{6'd0, f_wc} <= c_ow", "{5'd0, f_wc} <= c_ow", 1),
    ("(!fmt2_new || f_wc <= 10'd512)", "(fmt2_new ? f_wc <= 11'd512 : f_wc <= 11'd1024)", 1),
    ("$signed({5'd0, f_wc})", "$signed({4'd0, f_wc})", 3),
    ("{1'b0, f_w[9:3]} + (f_w[2:0] != 3'd0)", "f_w[10:3] + (f_w[2:0] != 3'd0)", 1),
    ("dv_num <= {1'b0, f_w, 10'd0};", "dv_num <= {f_w, 10'd0};", 1),
    ("        reg [9:0]  pidx;\n", "        reg [10:0] pidx;\n", 1),
    ("pidx <= 10'd0;", "pidx <= 11'd0;", 1),
    ("pidx <= pidx + {8'd0, hq};", "pidx <= pidx + {9'd0, hq};", 1),
    ("{slot_cur, 1'b0, pidx[9:3]}", "{slot_cur, pidx[10:3]}", 1),
    ("        reg [9:0]  ridx;\n", "        reg [10:0] ridx;\n", 1),
    ("ridx <= 10'd0;", "ridx <= 11'd0;", 1),
    ("ridx <= f_hsm ? 10'd1 : 10'd0;", "ridx <= f_hsm ? 11'd1 : 11'd0;", 1),
    ("ridx <= ridx + {8'd0, hq};", "ridx <= ridx + {9'd0, hq};", 1),
    ("(f_fmt2 ? ridx[9:2] : {1'b0, ridx[9:3]})", "(f_fmt2 ? ridx[9:2] : ridx[10:3])", 1),
]


def edit_pix(t):
    for old, new, n in PIX_EDITS:
        c = t.count(old)
        if c != n:
            sys.exit("gen_mono: pix_layer.v: expected %d of %r, found %d" % (n, old, c))
        t = t.replace(old, new)
    return t


EDITS = {"overlay.v": edit_overlay, "pix_layer.v": edit_pix}
BOOTROM_BLOB = "886c4cff07"   # git blob of host/bootrom_core_pkg.vhd (v0.3.4 .. v0.3.7)


def build(ref, out):
    src = os.path.join(ref, "cores/pet/mono/host")
    if not os.path.isdir(src):
        sys.exit("gen_mono: %s not found (--ref must be a TRX64U-MultiCore tree)" % src)
    dst = os.path.join(out, "mono/host")
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst)
    for name, fn in EDITS.items():
        wr(os.path.join(dst, name), fn(rd(os.path.join(src, name))))
    # The boot ROM (notes/large-core-60hz-menu-recipe.md of rix-multicore-management, T320 / MultiCore #392): the PET copy carries the host's fast-start ROM
    # (blob fbd3547c), which takes the FTST marker of "Core program = Flash" for a failed fast start and waits for JTAG. A core takes host/bootrom_core_pkg.vhd
    # (blob 886c4cff07, the VC-20's large-core ROM) as its bootrom_pkg.vhd, as cps1 does. Another blob stops the script: look before taking it.
    core_rom = os.path.join(ref, "host/bootrom_core_pkg.vhd")
    if not os.path.isfile(core_rom):
        sys.exit("gen_mono: %s not found" % core_rom)
    with open(core_rom, "rb") as f:
        blob = f.read()
    h = hashlib.sha1(b"blob %d\0" % len(blob) + blob).hexdigest()
    if not h.startswith(BOOTROM_BLOB):
        sys.exit("gen_mono: host/bootrom_core_pkg.vhd is blob %s, not %s: check it is still the core boot ROM before taking it" % (h[:10], BOOTROM_BLOB))
    with open(os.path.join(dst, "bootrom_pkg.vhd"), "wb") as f:
        f.write(blob)
    files = sorted(os.path.relpath(os.path.join(r, f), dst) for r, _, fs in os.walk(dst) for f in fs if f != "FROM")
    frm = rd(os.path.join(src, "FROM"))
    frm = frm[:frm.index("Files:")] if "Files:" in frm else frm
    frm = ("Copy of the host files cores/acorn26/mono/build_mono.tcl reads, made by cores/acorn26/tools/gen_mono.py (overlay layout: the copy is regenerated from the\n"
           "MultiCore tree it is built in, so a host fix in that tree reaches this core by running the script again).\n"
           "It is a copy of cores/pet/mono/host/ of that tree (host 0.3.7) plus these edits:\n"
           "- overlay.v: the two $readmemh paths point into this folder (mem/).\n"
           "- pix_layer.v (D7): RGB565 source pictures up to 1152 wide (was 960; the 32-bit format keeps 960): width counters 11 bit, the nearest line slots\n"
           "  use all their 256 words, vertical smoothing only up to 1024 wide. av_rgb.v is unchanged: a line over 1024 pixels leaves the A/V port black (its n_fits).\n"
           "- bootrom_pkg.vhd: replaced by host/bootrom_core_pkg.vhd of that tree (blob 886c4cff07, the large cores' boot ROM; the PET copy's fbd3547c is the host's\n"
           "  fast-start ROM, which hangs a core started with Core program = Flash: T320, MultiCore #392).\n"
           "The T259 A/V port (av_rgb.v, AVID_* ports in top.v, av_v60 from layer 2 = layer2_extra in mono/core.toml) is the PET copy's, unchanged; layer2_acorn26.v drives\n"
           "av_v60 from VMODE b0 (the app's \"Video system\").\n\n"
           "--- the PET copy's FROM ---\n" + frm + "Files:\n" + "\n".join(files) + "\n")
    wr(os.path.join(dst, "FROM"), frm)
    return files


def same_tree(a, b):
    la = sorted(os.path.relpath(os.path.join(r, f), a) for r, _, fs in os.walk(a) for f in fs)
    lb = sorted(os.path.relpath(os.path.join(r, f), b) for r, _, fs in os.walk(b) for f in fs)
    if la != lb:
        return "file lists differ: %s" % sorted(set(la) ^ set(lb))[:6]
    for rel in la:
        if not filecmp.cmp(os.path.join(a, rel), os.path.join(b, rel), shallow=False):
            return "%s differs" % rel
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", default=os.path.expanduser("~/TRX64U-MultiCore"))
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--out", default=A26, help="(testing) write into this folder instead of cores/acorn26")
    a = ap.parse_args()
    if a.check:
        tmp = tempfile.mkdtemp()
        build(a.ref, tmp)
        bad = same_tree(os.path.join(tmp, "mono/host"), os.path.join(a.out, "mono/host"))
        shutil.rmtree(tmp)
        if bad:
            sys.exit("gen_mono --check: %s" % bad)
        print("gen_mono --check: identical")
    else:
        files = build(a.ref, a.out)
        print("gen_mono: wrote mono/host (%d files + FROM)" % len(files))


if __name__ == "__main__":
    main()
