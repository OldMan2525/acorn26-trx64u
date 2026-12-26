#!/usr/bin/env python3
"""Registers the Acorn Archimedes core in a TRX64U-MultiCore 0.3.7 tree (tag v0.3.7, d33b827; cores/<id>/app, D24). Branch host-0.3.3 of the overlay keeps the 0.3.3 form.
Run from the root of the tree the overlay was copied into:  python3 cores/acorn26/tools/register_acorn26.py
Idempotent: every edit is skipped when its marker is already there, and must otherwise match its anchor exactly once (else the script stops
naming the file and the anchor; nothing is written for that file). Files are written only after every edit of the run has been computed
(plan first, write second), so a stop leaves the tree as it was. A large core with an app of its own, like pet and vectrex.
Needs from the overlay (copied beforehand, see docs/DEVELOPMENT.md): cores/acorn26/** (app/ = the SDK app: sdk.toml, gateware.toml, desc.toml,
ue2emu.toml, lib/; mono/core.toml is the core's only descriptor, mono/host is made by tools/gen_mono.py).
What 0.3.7 discovers by itself (no edit here): the core's lane (tools/core_toml.py lanes: cores/acorn26/app/sdk.toml + mono/core.toml), its app (tools/sdk_core_app.sh,
ci/lane.sh), its .cor (tools/pack_large_cor.sh), the core table (the app's, from the record), toml_a_list / check_d24 / check_core_id / check_large_copies.
Only the edits a new large core with its own app needs, 3 files:
 (a) tools/core_toml.py: a core is an "own app" core (so it gets a lane) when its TOML B names a descriptor symbol (desc) OR says desc_record = true.
     This core is described by its record (desc.toml, D25: no compiled-in descriptor), so it has no `desc`; without this edit `core_toml.py lanes` does not list it and
     build_core.sh has no lane large-acorn26. Generic, no core name (D24); a core with a desc keeps its behaviour.
 (b) host/layers.txt: every tracked file of cores/ is in exactly one section (ci/layers_check.sh); a large core is in ignore:.
 (c) tools/release_notes_mc.py: the core's lines in the release text tables (tools/test_make_release_mc.py wants one for every core).
Not done here (not needed by the checks or the build): icon/logo registration in tools/core_logos/build.py (the core keeps its own logo/icon.rgb565, which
pack_large_cor.sh takes), tools/check_core_id.py (it reads a compiled-in descriptor's four letters; this core's id is in desc.toml and gateware.toml, which
toml_a_list.py checks against the RTL), host ROM table (host/app/lib/romreq_table.inc: the app does not load a ROM yet, S4), LICENSING.md / PROVENANCE.md /
docs/manual rows, CI sim lists (ci/sims.*)."""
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
    sys.exit("%s: run from the root of the TRX64U-MultiCore tree (0.3.7)" % ME)
with open("coreapp/version.toml", encoding="utf-8") as f:
    if 'base_api' not in f.read():
        sys.exit("%s: coreapp/version.toml has no base_api: this is not a 0.3.x tree" % ME)
for p in ("cores/acorn26/app/sdk.toml", "cores/acorn26/app/gateware.toml", "cores/acorn26/app/desc.toml", "cores/acorn26/app/ue2emu.toml",
          "cores/acorn26/app/lib/acorn26.cc", "cores/acorn26/mono/core.toml", "cores/acorn26/mono/build_mono.tcl", "cores/acorn26/mono/avid_pins.xdc",
          "cores/acorn26/mono/host/FROM", "cores/acorn26/machine_ooc.tcl", "cores/acorn26/layer2_acorn26.v", "cores/acorn26/rtl/acorn26_regs.v"):
    need(p)
if os.path.exists("coreapp/cores/acorn26.cc"):
    sys.exit("%s: coreapp/cores/acorn26.cc is in the tree: D24 forbids it (remove it)" % ME)

# (a) own app = a descriptor symbol or a record-described core (desc_record = true): two places in tools/core_toml.py (0.3.7: list-own-app and lanes; 0.3.3 had a third, DFX), the same text each
P = "tools/core_toml.py"
OLD = 'sdk_table(n).get("desc")]'
NEW = '(sdk_table(n).get("desc") or sdk_table(n).get("desc_record") is True)]'
sub(P, 'get("desc_record") is True)]', OLD, NEW, count=2)

# (b) every tracked file of cores/ is in exactly one section of host/layers.txt (ci/layers_check.sh): a large core is in ignore:
edit("host/layers.txt", "\ncores/acorn26\n", "\ncores/pet\n", "cores/acorn26\n")

# (c) the release text (tools/release_notes_mc.py): the core's table line, its ROM line, its notes, its media line
R = "tools/release_notes_mc.py"
edit(R, 'id="acorn26"', '    dict(id="amiga", match=("amiga (ocs"',
     '    dict(id="acorn26", match=("acorn archimedes",), title="Acorn Archimedes", folder="acorn26",\n'
     '         files="`riscos.rom` (any .rom also from the file browser)", needed="none (without it: test picture)",\n'
     '         sources="cores/acorn26/app/desc.toml; cores/acorn26/mono/core.toml (roms)"),\n', after=False)
edit(R, '    "acorn26": "riscos.rom', '    "amiga": "any name.rom, 256 KB or 512 KB (Kickstart)",\n',
     '    "acorn26": "riscos.rom, 512 KB, 1 MB or 2 MB (Arthur 1.2, RISC OS 2.00, 3.10, 3.11)",\n', after=False)
edit(R, '    "acorn26": [\n', '    "c64scpu": [\n',
     '    "acorn26": [\n'
     '        "Experimental: the app loads `riscos.rom` from `cores/acorn26/roms/` at start (any `.rom` can be loaded from the file browser); without it the core shows a test picture.",\n'
     '        "Where to get it later: **there is no free legal source for the RISC OS ROMs of the Archimedes.** Take it from your own machine or your own licence. We cannot point you to a download.",\n'
     '    ],\n', after=False)
edit(R, '    "acorn26": "none', '    "c64scpu": "`.prg`',
     '    "acorn26": "none yet (no disk, no cartridge): the machine starts from riscos.rom.",\n', after=False)

changed = sorted(PENDING)
for p in changed:
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(PENDING[p])
print("changed:" if changed else "no changes", *changed, sep="\n  ")
