#!/bin/sh
# acorn26_mem bench (tb_mem.v): random traffic against a DDR2 model, several seeds. iverilog -g2012. Usage: sim/mem/run.sh [N]
set -e
D=$(cd "$(dirname "$0")" && pwd); O=${TMPDIR:-/tmp}/acorn26-mem-sim
mkdir -p "$O"
iverilog -g2012 -Ptb.N=${1:-20000} -o "$O/tb.vvp" "$D/tb_mem.v" "$D/../../rtl/trx/acorn26_mem.v"
ok=1
for s in ${SEEDS:-1 2 3 4 5 6 7 8}; do
  vvp -n "$O/tb.vvp" +seed=$s | grep -E "PASS|FAIL|STATS" | tee "$O/log$s.txt"
  grep -q "^PASS" "$O/log$s.txt" || ok=0
done
[ $ok = 1 ] && echo "ALL PASS" || { echo "SOME FAIL"; exit 1; }
