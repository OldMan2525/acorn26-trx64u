#!/usr/bin/env python3
# Used unchanged in a v0.3.10 tree (2395b4d8). Only comments may change here without a new Vivado run: this file is in the bitstream key (ci/lib.sh mono_key), comments are not.
"""Registers the Acorn Archimedes core in a TRX64U-MultiCore 0.3.8 tree (tag v0.3.8, ee0ea383). Branch host-0.3.7 of the overlay keeps the 0.3.7 form.
Run from the root of the tree the overlay was copied into:  python3 cores/acorn26/tools/register_acorn26.py
Idempotent: every edit is skipped when its marker is already there, and must otherwise match its anchor (else the script stops naming the file and the anchor).
Files are written only after every edit of the run has been computed, so a stop leaves the tree as it was.
Two files (D40):
 (a) tools/core_toml.py: a core is an "own app" core (so it gets a lane) when its TOML B names a descriptor symbol (desc) OR says desc_record = true.
     This core is described by its record (desc.toml), so it has no `desc`; without this edit `core_toml.py lanes` does not list it and build_core.sh has no lane
     large-acorn26. Generic, no core name.
 (b) host/layers.txt: every tracked file of cores/ is in exactly one section (ci/layers_check.sh); a large core is in ignore:.
The release text (tools/release_notes_mc.py) is no longer touched: in 0.3.8 the released cores live in repositories of their own, ours too (tools/test_make_release_mc.py is not our check)."""
import os
import sys

ME = "register_acorn26"
PENDING = {}      # path -> new text (nothing is written until every edit has been computed)


def cur(path):
    if path in PENDING:
        return PENDING[path]
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def put(path, new):
    if new != cur(path):
        PENDING[path] = new


def once(text, path, marker, anchor, new, after=True):
    """Insert `new` after (or before) the one occurrence of `anchor`; nothing when `marker` is in the text already."""
    if marker in text:
        return text
    n = text.count(anchor)
    if n != 1:
        sys.exit("%s: %s: anchor matched %d times (want 1): %r" % (ME, path, n, anchor[:80]))
    i = text.index(anchor)
    j = i + len(anchor) if after else i
    return text[:j] + new + text[j:]


def edit(path, marker, anchor, new, after=True):
    put(path, once(cur(path), path, marker, anchor, new, after))


def sub(path, marker, old, new, count=1):
    """Replace `old` (exactly `count` occurrences) by `new`; nothing when `marker` is in the text already."""
    t = cur(path)
    if marker in t:
        return
    if t.count(old) != count:
        sys.exit("%s: %s: %r matched %d times (want %d)" % (ME, path, old[:80], t.count(old), count))
    put(path, t.replace(old, new))


def need(path):
    if not os.path.isfile(path):
        sys.exit("%s: missing %s (overlay not copied in?)" % (ME, path))


if not os.path.isdir("coreapp/src") or not os.path.isfile("tools/check_core_id.py") or not os.path.isfile("tools/core_move.py"):
    sys.exit("%s: run from the root of the TRX64U-MultiCore tree (0.3.8)" % ME)
with open("coreapp/version.toml", encoding="utf-8") as f:
    if 'base_api' not in f.read():
        sys.exit("%s: coreapp/version.toml has no base_api: this is not a 0.3.x tree" % ME)
if os.path.isdir("cores/pet"):
    sys.exit("%s: this tree has cores/pet: it is a MultiCore before 0.3.8 (use the overlay branch host-0.3.7)" % ME)
for p in ("cores/acorn26/app/sdk.toml", "cores/acorn26/app/gateware.toml", "cores/acorn26/app/desc.toml", "cores/acorn26/app/ue2emu.toml",
          "cores/acorn26/app/lib/acorn26.cc", "cores/acorn26/mono/core.toml", "cores/acorn26/mono/build_mono.tcl", "cores/acorn26/mono/avid_pins.xdc",
          "cores/acorn26/mono/host/FROM", "cores/acorn26/machine_ooc.tcl", "cores/acorn26/layer2_acorn26.v", "cores/acorn26/rtl/acorn26_regs.v"):
    need(p)
if os.path.exists("coreapp/cores/acorn26.cc"):
    sys.exit("%s: coreapp/cores/acorn26.cc is in the tree: D24 forbids it (remove it)" % ME)

# (a) own app = a descriptor symbol or a record-described core (desc_record = true): two places in tools/core_toml.py (list-own-app and lanes), the same text each
P = "tools/core_toml.py"
OLD = 'sdk_table(n).get("desc")]'
NEW = '(sdk_table(n).get("desc") or sdk_table(n).get("desc_record") is True)]'
sub(P, 'get("desc_record") is True)]', OLD, NEW, count=2)

# (b) every tracked file of cores/ is in exactly one section of host/layers.txt (ci/layers_check.sh): a large core is in ignore:
edit("host/layers.txt", "\ncores/acorn26\n", "\ncores/diag\n", "cores/acorn26\n")

changed = sorted(PENDING)
for p in changed:
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(PENDING[p])
print("changed:" if changed else "no changes", *changed, sep="\n  ")
