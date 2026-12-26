#!/bin/sh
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
g++ -std=gnu++17 -Wall -Wno-unused-function -fsanitize=address,undefined -I"$O" -I"$T/coreapp/src" -I"$T/app/loader" -I"$T/app/sdk" -I"$T/app/include" -o "$O/t" "$D/test_app.cc"
"$O/t" "$O"
python3 -I "$D/check_adfs.py" "$O"/blank?.img; rm -f "$O"/blank?.img    # the blank images, read by the rules of Linux's fs/adfs
