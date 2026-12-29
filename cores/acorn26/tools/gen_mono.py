#!/usr/bin/env python3
"""Regenerate the Acorn26 LARGE core's own host copy (cores/acorn26/mono/host) from the PET large core of a TRX64U-MultiCore tree (the model).

  python3 cores/acorn26/tools/gen_mono.py [--ref ~/TRX64U-MultiCore] [--check]

Reads (read only) cores/pet/mono/host of the tag v0.3.7 in the git repository <ref> and writes cores/acorn26/mono/host: Alex's rule 'Copies instead'
(tools/check_large_copies.py). MultiCore 0.3.8 has no PET any more (its cores live in repositories of their own), and none of the host files a large core
copies changed from 0.3.7 to 0.3.8 (pix_layer, av_rgb, hdmi_out, top, overlay, the core boot ROM), so the copy stays the one of the tag v0.3.7 (D40).
The copy plus these edits, the core boot ROM (bootrom_pkg.vhd = host/bootrom_core_pkg.vhd, T320), and the FROM file:
  overlay.v    the two $readmemh paths point into cores/acorn26/mono/host/mem/ (the PET's own folder is not a source of this core)
  pix_layer.v  D7: source pictures up to 1152 wide in RGB565 (was 960; mode 23, D41); a write of PX_FRONT drops a page flip that is still armed (the Atari ST
               core's S20: else the old picture's buffer comes back under the new picture's geometry); the DDR2 line fetcher is tools/host_edits/pix_fetch.v
               (the Vectrex core's: HDMI lines go before A/V lines word by word, so a 1152 wide picture is clean with the A/V port on)
  av_rgb.v     lines up to 1152 pixels and 2 .. 5 source lines a row (896 lines on a TV); the line RAMs are block RAM (the PET had none left)
  ddr2_port.v, hdmi_out.v, top.v   v_first: the core's engine port (e_*) waits while an HDMI line is read
  FROM         documents this
No hotkey mask edit: the T181 D2 mask (registers 0x60..0x6A) only hides keys from a core that reads the C64 keyboard matrix; this core takes its
keys from the app (S4, D9), and the app's hotkeys work without it (as the PET's). The A/V standard is the PET's (av_v60 from layer 2 picks 50 or 60 Hz;
layer2_acorn26.v drives it from VMODE b0, the app's "Video system").
Every edit must match EXACTLY as often as said or the script stops. --check regenerates into a temp dir and diffs the whole folder against the tree.
"""
import argparse, filecmp, hashlib, io, os, shutil, subprocess, sys, tarfile, tempfile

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


def edits(t, name, lst):
    for old, new, n in lst:
        c = t.count(old)
        if c != n:
            sys.exit("gen_mono: %s: expected %d of %r, found %d" % (name, n, old[:90], c))
        t = t.replace(old, new)
    return t


# a new shown buffer replaces a flip that is still armed (atarist-trx64u-dev tools/host_edits.py, S20)
FLIP_EDITS = [
    ("        if (p_front[2] != p_front[1]) c_front <= r_front;\n",
     "        // acorn26 (the Atari ST core's S20): a new shown buffer replaces a flip that is still armed (and that flip counts as done, nobody waits for it)\n"
     "        if (p_front[2] != p_front[1]) begin\n"
     "            c_front <= r_front;\n"
     "            if (flip_req) begin flip_req <= 1'b0; flip_tgl <= ~flip_tgl; flip_seen <= p_back[2]; end\n"
     "        end\n", 1),
    ("    output reg          v_urgent = 1'b0,\n",
     "    output reg          v_urgent = 1'b0,\n"
     "    output wire         v_first,                // acorn26 (Vectrex's fetcher): an HDMI line is being read (or an A/V request is late): before the engine too\n", 1),
]
FETCH_SHA = "e23bad522be35321"      # sha256 (first 16) of the PET copy's fetcher that tools/host_edits/pix_fetch.v replaces: another one stops the script


def edit_pix(t):
    t = edits(edits(t, "pix_layer.v", PIX_EDITS), "pix_layer.v", FLIP_EDITS)
    a, b = "    reg        nxt = 1'b0, run = 1'b0;\n", "    // ======================= still capture (vclk)"
    if t.count(a) != 1 or t.count(b) != 1:
        sys.exit("gen_mono: pix_layer.v: the fetcher's first line matched %d times, its end %d times" % (t.count(a), t.count(b)))
    i, j = t.index(a), t.index(b)
    sha = hashlib.sha256(t[i:j].encode()).hexdigest()[:16]
    if sha != FETCH_SHA:
        sys.exit("gen_mono: pix_layer.v: the DDR2 fetcher is another one (sha256 %s, expected %s): compare it with tools/host_edits/pix_fetch.v" % (sha, FETCH_SHA))
    return t[:i] + rd(os.path.join(HERE, "host_edits/pix_fetch.v")) + t[j:]


# av_rgb.v: the Atari ST core's S20 edits (2 .. 5 lines a row, registered; wider lines), here up to 1152 pixels in format 1; the line RAMs in block RAM
AV_EDITS = [
    ("    reg [9:0]  c_w = 10'd0;\n", "    reg [10:0] c_w = 11'd0;                              // acorn26: up to 1152 (format 1)\n", 1),
    ("c_w <= (r_w > 16'd960) ? 10'd960 : r_w[9:0];", "c_w <= (r_w > 16'd1152) ? 11'd1152 : r_w[10:0];", 1),
    ("    reg [9:0]  f_w = 10'd0;\n", "    reg [10:0] f_w = 11'd0;\n", 1),
    ("{1'b0, c_w[9:3]} + {7'd0, c_w[2:0] != 3'd0};\n", "c_w[10:3] + {7'd0, c_w[2:0] != 3'd0};\n", 1),
    ("&& c_w != 10'd0 &&", "&& c_w != 11'd0 &&", 1),
    ("    wire        k3   = f_two && (vt >= {3'b000, f_rows});\n",
     "    // acorn26 (the Atari ST core's S20): 2 .. 5 source lines a row (one more for every f_rows the accumulator still holds): 896 lines in 224 / 272 rows. The\n"
     "    // factors are registered: vacc changes once a line, they are used at the next line's request\n"
     "    wire [11:0] r1   = {3'b000, f_rows}, r2 = {2'b00, f_rows, 1'b0};\n"
     "    reg         x1 = 1'b0, x2 = 1'b0, x3 = 1'b0;\n"
     "    always @(posedge clk) begin x1 <= f_two && vt >= r1; x2 <= f_two && vt >= r2; x3 <= f_two && vt >= r2 + r1; end\n"
     "    wire [11:0] vsub = x3 ? r2 + r1 : x2 ? r2 : x1 ? r1 : 12'd0;\n", 1),
    (" + (k3 ? st16 : 23'd0);\n", " + (x3 ? {st16[25:4], 1'b0} + st16 : x2 ? {st16[25:4], 1'b0} : x1 ? st16 : 23'd0);\n", 1),
    ("if (f_two) vacc <= k3 ? vt - {3'b000, f_rows} : vt;", "if (f_two) vacc <= vt - vsub;", 1),
    ("    reg [9:0]  pidx = 10'd0;\n", "    reg [10:0] pidx = 11'd0;\n", 1),
    ("    wire [11:0] hsum = hacc + {2'b00, f_w};\n", "    wire [11:0] hsum = hacc + {1'b0, f_w};\n", 1),
    ("pidx <= 10'd0; hacc", "pidx <= 11'd0; hacc", 1),
    ("pidx <= pidx + 10'd1;", "pidx <= pidx + 11'd1;", 1),
    ("f_fmt2 ? pidx[9:2] : {1'b0, pidx[9:3]};", "f_fmt2 ? pidx[9:2] : pidx[10:3];", 1),
    ("    (* ram_style = \"distributed\" *) reg [127:0] lba ", "    (* ram_style = \"block\" *) reg [127:0] lba ", 1),
    ("    (* ram_style = \"distributed\" *) reg [127:0] lbb ", "    (* ram_style = \"block\" *) reg [127:0] lbb ", 1),
    ("    // T259 P6, the PET's copy: distributed, not block - the PET has no RAMB36 left (72 of 75 tiles after synthesis, T134 section 5, plus T216's)\n",
     "    // acorn26: block RAM (the PET's copy: distributed, it has none left); written in ui_clk, read in clk, both ports registered as here\n", 1),
]
HDMI_EDITS = [
    ("    output wire        v_urgent,\n",
     "    output wire        v_urgent,\n    output wire        v_first,             // acorn26: an HDMI line is being read, before the engine too (pix_layer.v)\n", 1),
    (".v_rd_data_valid(v_rd_data_valid), .v_urgent(v_urgent),\n", ".v_rd_data_valid(v_rd_data_valid), .v_urgent(v_urgent), .v_first(v_first),\n", 1),
    ("    av_rgb #(.AW(7)) avr (\n", "    av_rgb #(.AW(8)) avr (              // acorn26: lines of up to 256 words\n", 1),
]
TOP_EDITS = [
    ("    wire         v_en, v_rdy, v_wdf_wren, v_rd_valid, v_urgent;\n", "    wire         v_en, v_rdy, v_wdf_wren, v_rd_valid, v_urgent, v_first;\n", 1),
    ("        .v_urgent(v_urgent),\n", "        .v_urgent(v_urgent), .v_first(v_first),\n", 1),
    (".v_rd_data_valid(v_rd_valid), .v_urgent(v_urgent),\n", ".v_rd_data_valid(v_rd_valid), .v_urgent(v_urgent), .v_first(v_first),\n", 1),
]
# mig_arb: v_first holds the core's engine back while an HDMI line is read, also in the clocks the video client waits for room, so no write splits the burst
PORT_EDITS = [
    ("    input  wire         v_urgent,           // before the pair, not only in turn\n",
     "    input  wire         v_urgent,           // before the pair, not only in turn\n    input  wire         v_first,            // acorn26 (Vectrex): before the engine\n", 1),
    ("e_en && !(v_ok && v_urgent);", "e_en && !(v_en && v_first);", 1),
]

EDITS = {"overlay.v": edit_overlay, "pix_layer.v": edit_pix, "av_rgb.v": lambda t: edits(t, "av_rgb.v", AV_EDITS),
         "hdmi_out.v": lambda t: edits(t, "hdmi_out.v", HDMI_EDITS), "top.v": lambda t: edits(t, "top.v", TOP_EDITS),
         "ddr2_port.v": lambda t: edits(t, "ddr2_port.v", PORT_EDITS)}
PET_TAG = "v0.3.7"            # the last MultiCore release with the PET in its tree
PET_TREE = "6b50cd7f0333cc9734b260867557494ec17af8a7"   # its git tree id
BOOTROM_BLOB = "886c4cff07"   # git blob of host/bootrom_core_pkg.vhd (v0.3.4 .. v0.3.8)


def build(ref, out):
    g = ["git", "-C", ref]
    tree = subprocess.run(g + ["rev-parse", "-q", "--verify", PET_TAG + ":cores/pet/mono/host"], capture_output=True, text=True).stdout.strip()
    if not tree:
        sys.exit("gen_mono: %s has no tag %s with cores/pet (--ref must be a TRX64U-MultiCore clone; git fetch --no-tags upstream tag %s)" % (ref, PET_TAG, PET_TAG))
    if tree != PET_TREE:
        sys.exit("gen_mono: cores/pet/mono/host of %s is tree %s, not %s: the tag moved?" % (PET_TAG, tree, PET_TREE))
    tmp = tempfile.mkdtemp()
    tarfile.open(fileobj=io.BytesIO(subprocess.run(g + ["archive", PET_TAG, "cores/pet/mono/host"], capture_output=True, check=True).stdout)).extractall(tmp)
    src = os.path.join(tmp, "cores/pet/mono/host")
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
           "It is a copy of cores/pet/mono/host/ of the tag v0.3.7 (MultiCore 0.3.8 has no PET; the host files are the same there) plus these edits:\n"
           "- overlay.v: the two $readmemh paths point into this folder (mem/).\n"
           "- pix_layer.v: RGB565 source pictures up to 1152 wide (D7); a write of PX_FRONT drops an armed flip; the DDR2 line fetcher is tools/host_edits/pix_fetch.v\n"
           "  (from the Vectrex core), with v_first through hdmi_out.v and top.v into ddr2_port.v (mig_arb).\n"
           "- av_rgb.v, hdmi_out.v: A/V lines up to 1152 pixels, 2 .. 5 source lines a row, line RAMs in block RAM (AW 8).\n"
           "- bootrom_pkg.vhd: replaced by host/bootrom_core_pkg.vhd of that tree (blob 886c4cff07, the large cores' boot ROM; the PET copy's fbd3547c is the host's\n"
           "  fast-start ROM, which hangs a core started with Core program = Flash: T320, MultiCore #392).\n"
           "The T259 A/V port (AVID_* ports in top.v, av_v60 from layer 2) is the PET copy's; layer2_acorn26.v drives\n"
           "av_v60 from VMODE b0 (the app's \"Video system\").\n\n"
           "--- the PET copy's FROM ---\n" + frm + "Files:\n" + "\n".join(files) + "\n")
    wr(os.path.join(dst, "FROM"), frm)
    shutil.rmtree(tmp)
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
