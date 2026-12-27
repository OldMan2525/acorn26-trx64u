#!/usr/bin/env python3
"""layer2_acorn26.v must have the port list of cores/vc20/layer2_vc20.v of the tag v0.3.7 (the host's contract; 0.3.8 has no VC-20) plus av_v60.
   python3 cores/acorn26/tools/check_ports.py [<tree>]     (default ~/TRX64U-MultiCore)
Compares name, direction and width of every port, sorted; stops with the differences."""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))


def ports(path, mod, tree=None):
    if tree:
        q = subprocess.run(["git", "-C", tree, "show", path], capture_output=True, text=True)
        if q.returncode:
            sys.exit("check_ports: %s: no %s (git fetch --no-tags upstream tag v0.3.7)" % (tree, path))
        t = q.stdout
    else:
        t = open(path, encoding="utf-8").read()
    t = re.sub(r"//[^\n]*", "", t)
    m = re.search(r"\bmodule\s+" + mod + r"\s*(?:#\(.*?\))?\s*\((.*?)\)\s*;", t, re.S)
    if not m:
        sys.exit("check_ports: module %s not found in %s" % (mod, path))
    out = {}
    for item in m.group(1).split(","):
        item = " ".join(item.split())
        if not item:
            continue
        mm = re.match(r"(input|output|inout)\s+(?:wire\s+|reg\s+)?(signed\s+)?(\[[^\]]*\]\s*)?(\w+)$", item)
        if not mm:
            sys.exit("check_ports: cannot read port %r in %s" % (item, path))
        out[mm.group(4)] = (mm.group(1), (mm.group(3) or "").replace(" ", ""), bool(mm.group(2)))
    return out


def main():
    tree = os.path.expanduser(sys.argv[1]) if len(sys.argv) > 1 else os.path.expanduser("~/TRX64U-MultiCore")
    ref = ports("v0.3.7:cores/vc20/layer2_vc20.v", "layer2_vc20", tree)
    mine = ports(os.path.join(HERE, "..", "layer2_acorn26.v"), "layer2_acorn26")
    ref["av_v60"] = ("output", "", False)
    bad = [("only in vc20" if n not in mine else "only in acorn26" if n not in ref else "differs %s vs %s" % (ref[n], mine[n]), n)
           for n in sorted(set(ref) | set(mine)) if ref.get(n) != mine.get(n)]
    if bad:
        sys.exit("check_ports: " + "; ".join("%s: %s" % b for b in bad))
    print("check_ports: ok (%d ports = vc20's %d + av_v60)" % (len(mine), len(mine) - 1))


main()
