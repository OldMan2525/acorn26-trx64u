#!/bin/sh
# acorn26_fbw bench (tb_fbw.v): VIDC-like source -> frame writer -> DDR2 model (random e_rdy), cases 1..7. iverilog -g2012. Usage: sim/fbw/run.sh [NCHK]
set -e
D=$(cd "$(dirname "$0")" && pwd); O=${TMPDIR:-/tmp}/acorn26-fbw-sim
mkdir -p "$O"
nice -n 15 iverilog -g2012 -Ptb.NCHK=${1:-2} -o "$O/tb.vvp" "$D/tb_fbw.v" "$D/../../rtl/acorn26_fbw.v"
nice -n 15 vvp -n "$O/tb.vvp" +seed=${SEED:-1} | tee "$O/log.txt" | grep -E "^(PASS|FAIL|CASE|ALL PASS|INFO)"
grep -q "^ALL PASS" "$O/log.txt"
