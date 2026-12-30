#!/bin/bash
# S4: the app's code on the PC. Usage: sim/app/run.sh <MultiCore tree with the core in it>
set -e
D=$(cd "$(dirname "$0")" && pwd); T=${1:?tree}; O=${TMPDIR:-/tmp}/acorn26-app-sim; mkdir -p "$O"
# the driver table's names this test needs, from the core's TOML A
python3 -I - "$D/../../app/gateware.toml" > "$O/drvtab.h" <<'P'
import re, sys                          # no tomllib: Python 3.10 on the VM
kind = block = addr = None
for l in open(sys.argv[1]):
    l = l.strip()
    if l.startswith("["): kind = l.split("]")[0].strip("[")
    m = re.match(r'(name|address|offset)\s*=\s*"?([\w]+)', l)
    if not m: continue
    k, v = m.groups()
    if kind == "block" and k == "name": block = v
    elif kind == "block" and k == "address": addr = int(v, 0); print("#define DRV_%s_ADDR 0x%08Xu" % (block, addr))
    elif kind == "block.property" and k == "name": prop = v
    elif kind == "block.property" and k == "offset": print("#define DRV_%s_%s_ADDR 0x%08Xu" % (block, prop, addr + int(v, 0)))
P
{ echo 'static const char *const desc_names[] = {'; grep -v '^ *#' "$D/../../app/desc.toml" | grep -oE '"acorn26\.[a-z0-9_.]+"' | sort -u | sed 's/$/,/'; echo '};'; } > "$O/names.h"
g++ -std=gnu++17 -Wall -Wno-unused-function -fsanitize=address,undefined -DVIDEOMODE_NO_BOARD -I"$O" -I"$T/coreapp/src" -I"$T/app/video" -I"$T/app/loader" -I"$T/app/sdk" -I"$T/app/include" -o "$O/t" "$D/test_app.cc" "$T/coreapp/src/video.cc" "$T/tests/coreapp/video_stub.cc" "$T/app/video"/{videomode,edid}.cc
"$O/t" "$O"
g++ -std=gnu++20 -Wall -Wno-unused-function -fsanitize=address,undefined -I"$T/app/sdk" -I"$T/coreapp/src" -I"$T/app/include" -o "$O/r" "$D/test_rommsg.cc"; "$O/r"    # the missing-ROM box
python3 -I "$D/check_adfs.py" "$O"/blank?.img; rm -f "$O"/blank?.img    # the blank images, read by the rules of Linux's fs/adfs
# D41: the picture switch of mode 23 with the base's own Video class; the numbers of both pictures come from desc.toml
python3 -I - "$D/../../app/desc.toml" "$D/../../app/gateware.toml" > "$O/desc23.h" <<'P'
import re, sys
def sec(name):
    out, on = {}, False
    for l in open(sys.argv[1]):
        l = l.split("#")[0].strip()
        if l.startswith("["): on = l == "[%s]" % name
        elif on and "=" in l:
            k, v = [x.strip() for x in l.split("=", 1)]; out[k] = v.strip('"')
    return out
R = {"video.fb_base.reset": 0x01800000, "video.fb_stride.reset": 0x00100000, "video.fb_latest": 0xC0, "video.frame_seq": 0xC1, "video.fb_base": 0xC4, "video.fb_stride": 0xC8}
for name, sym in (("video", "V1"), ("alt_video", "V2")):
    v = {k: R[x] if x in R else int(x, 0) for k, x in sec(name).items() if x in R or re.fullmatch(r"(0x)?[0-9A-Fa-f]+", x)}
    print("static VideoDesc mk_%s() { VideoDesc d; memset((void *)&d, 0, sizeof d);" % sym, " ".join("d.%s = %d;" % (k, v[k]) for k in ("w", "h", "scale", "x0", "y0", "fb_base", "fb_stride", "nbuf", "reg_latest", "reg_seq", "reg_fb_base", "reg_fb_stride")), "return d; }")
    print("static const VideoDesc %s = mk_%s();" % (sym, sym))
P
g++ -std=gnu++17 -O1 -Wall -Wno-unused-function -fsanitize=address,undefined -DVIDEOMODE_NO_BOARD -I"$O" -I"$T/coreapp/src" -I"$T/app/video" -I"$T/app/loader" -I"$T/app/sdk" -I"$T/app/include" -I"$T/uicore" -o "$O/t23" "$D/test_mode23.cc" "$T/coreapp/src/video.cc" "$T/tests/coreapp/video_stub.cc" "$T/app/video"/{videomode,edid}.cc
"$O/t23"
