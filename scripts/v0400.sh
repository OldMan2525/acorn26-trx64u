#!/usr/bin/env bash
# The Acorn Archimedes core on MultiCore v0.4.0 / SDK 0.10.0 for both FPGAs, in a build tree of its own (~/trx-acorn26-040; no other core's tree is touched).
#   bash scripts/v0400.sh all      tree, app, build, pack (one Vivado run at a time: it refuses to start beside another)
#   bash scripts/v0400.sh tree     v0.4.0 + this repository's committed cores/acorn26, registered and checked; one commit
#   bash scripts/v0400.sh app      the core's app from the published SDK 0.10.0 (the same for both FPGAs)
#   bash scripts/v0400.sh build    the XC7A100T's bitstream (Vivado); the XC7A50T's is the tested one of the release below (its gateware is unchanged, and that is checked)
#   bash scripts/v0400.sh pack     ~/trx64-artifacts/acorn26-<commit>.cor and acorn26_100T-<commit>.cor
# Every step stops with "STOP:" and the reason. Safe to run again. scripts/both.sh has the steps every core shares.
set -euo pipefail
ID=acorn26; REPO=acorn26-trx64u
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-$ID-040}; TAG=v0.4.0; BR=$ID-0.4.0
UP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}
# GW50: the 0.4.0 tree's gateware_id. The 0.3.10 tree's (v0.3.10, build d2918fd9) is 9a087db2035f14d6; the only difference is the hand-over of the part from build_mono.tcl to
# machine_ooc.tcl (A26_OOC_PART, default the XC7A50T): the XC7A50T's synthesis has the same commands, so its tested bitstream stays valid.
REL50=v0.3.10; COM50=d2918fd9; COR50=a59172f2257c5806479675be86042dc6b9119866bf4467b528146527b9ec7849; GW50=94088428bc40f13f
source "$W/scripts/both.sh"

tree() {
  [ -z "$(git -C "$W" status --short)" ] || stop "$W has uncommitted changes (git -C $W status --short)"
  [ -d "$T/.git" ] || git -c advice.detachedHead=false clone -q --branch "$TAG" "$UP" "$T" || stop "clone of $UP"
  cd "$T" || stop "no $T"
  local t; for t in "$TAG" v0.3.7; do git rev-parse -q --verify "refs/tags/$t" >/dev/null || git fetch -q "$UP" "refs/tags/$t:refs/tags/$t" || stop "tag $t"; done
  [ -z "$(git status --short)" ] || stop "$T has uncommitted changes (git -C $T status --short)"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then git checkout -q "$BR"; else git checkout -q -b "$BR" "$TAG"; fi
  [ "$(git merge-base HEAD "$TAG")" = "$(git rev-parse "$TAG^{commit}")" ] || stop "$BR is not based on $TAG"
  rm -rf "cores/$ID"; git -C "$W" archive HEAD "cores/$ID" | tar -x || stop "cores/$ID of $W"
  python3 "cores/$ID/tools/gen_mono.py" --check --ref . || stop "mono/host is not the PET copy of v0.3.7 + the known edits"
  [ "$(git hash-object "cores/$ID/mono/host/bootrom_pkg.vhd")" = 886c4cff075681ba3df1a55db1cf78de51772815 ] || stop "wrong boot ROM in mono/host"
  python3 "cores/$ID/tools/check_ports.py" . || stop "layer 2 ports"
  python3 "cores/$ID/tools/check_late_decl.py" || stop "a name is used before its declaration"
  python3 "cores/$ID/tools/register_$ID.py" || stop "register_$ID.py"
  [ -z "$(git status --short --ignored "cores/$ID" | grep '^!!')" ] || stop ".gitignore of $T hides a file of cores/$ID"
  git add -A "cores/$ID" host/layers.txt tools/core_toml.py
  [ -z "$(git status --porcelain | grep -v '^[AMDR]  ' || true)" ] || stop "unexpected changes in $T (git -C $T status --short)"
  python3 tools/core_toml.py --check || stop "core_toml.py --check"
  python3 tools/toml_a_list.py check "$ID" || stop "toml_a_list.py check $ID"
  python3 tools/check_core_id.py || stop "check_core_id.py"
  bash ci/layers_check.sh || stop "layers_check.sh"
  git diff --cached --quiet || g commit -q -m "$ID: large core on MultiCore 0.4.0 (work repo $(git -C "$W" rev-parse --short HEAD))"
  echo "tree: OK $(git log --oneline -1)"
}
main "$@"
