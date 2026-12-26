#!/bin/sh
# acorn26_vce / acorn26_ace enable rates (tb_clk.v). iverilog -g2012.
set -e
D=$(cd "$(dirname "$0")" && pwd); O=${TMPDIR:-/tmp}/acorn26-clk-sim; mkdir -p "$O"
iverilog -g2012 -DACORN26_SIM_CLOCKS -o "$O/tb.vvp" "$D/tb_clk.v" "$D/../../rtl/trx/acorn26_clocks.v"
vvp -n "$O/tb.vvp" | grep -E "MHz|PASS|FAIL" | tee "$O/log.txt"
grep -q "^PASS" "$O/log.txt"
