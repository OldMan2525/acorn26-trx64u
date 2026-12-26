# SPDX-License-Identifier: GPL-3.0-or-later
# acorn26: the core's PLL clocks (rtl/trx/acorn26_clocks.v) are asynchronous to every other clock and to each other: all crossings go
# through 2-flop synchronisers, toggles or Gray-code FIFOs (acorn26_mem, the regs block's two-samples-agree). Vivado names the PLL's generated
# clocks after their nets, a26_pll_sys (42 MHz) and a26_pll_pix (96.923 MHz). XDC takes no Tcl control flow (no if): one plain line.
set_clock_groups -asynchronous -group [get_clocks a26_pll_sys] -group [get_clocks a26_pll_pix] -group [get_clocks -filter {NAME != a26_pll_sys && NAME != a26_pll_pix}]
