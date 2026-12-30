# Building the core

You need a [TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore) git checkout at tag `v0.4.0` (bc311c3b) that also has the tag `v0.3.7` (the host copy is made from the PET core in it), Vivado 2024.1 with Artix-7, a RISC-V GCC (the host's documentation says which), and the SDK package
`trx64-sdk-0.10.0.tar.gz` from https://github.com/trx64-mc/sdk-foundation/releases. `scripts/v0400.sh all` does every step on our build machine, for both FPGAs. By hand for the XC7A50T (for the XC7A100T `tools/mono_part.py` of the checkout exchanges the chip in `build_mono.tcl`, and `pack_large_cor.sh` gets `--fpga xc7a100t`), from the root of the checkout:

```
cp -r <this repo>/cores/acorn26 cores/
python3 cores/acorn26/tools/gen_mono.py --check --ref "$PWD"   # the host copy in mono/host is the tag's plus the listed edits
python3 cores/acorn26/tools/register_acorn26.py           # two shared files; idempotent, stops naming file and anchor if the tree differs
git add -A                                                # the checks and the build read tracked files
python3 cores/acorn26/tools/check_ports.py .
python3 tools/toml_a_list.py check acorn26
cores/acorn26/mono/build.sh                               # the bitstream, Vivado (see its header): host/build_mono_acorn26/acorn26_mono.bit
bash tools/sdk_core_app.sh trx64-sdk-0.10.0.tar.gz acorn26 app-out        # the core's own app
tools/pack_large_cor.sh --id acorn26 --name "Acorn Archimedes" --short ARCH --version 0.4.0 --bit host/build_mono_acorn26/acorn26_mono.bit \
    --app-bin app-out/acorn26.app --heap 0 --sizes cores/acorn26/app/sdk.toml --out cor-out                                       # acorn26.cor
```
The machine (`archimedes_top`) is synthesised out of context in a second Vivado process by `build_mono.tcl`. Check that WNS is not negative: the build prints the worst paths (`=== acorn26 path`).

## Layout
- `cores/acorn26/rtl`: our glue; `rtl/src` the machine (Archie_MiSTer, see its NOTICE); `rtl/trx` clocks and the DDR2 memory controller; `layer2_acorn26.v` the core's top.
- `cores/acorn26/app`: the core's app (`desc.toml` the menu, `gateware.toml` the registers, `lib/acorn26.cc` the code); `mono`: the flat build and the generated host copy.
- `cores/acorn26/tools`: `check_late_decl.py` finds names used before their declaration (Vivado makes those undriven wires without an error: run it after every change of the RTL).
- `cores/acorn26/sim`: benches, one `run.sh` each (Icarus Verilog, Verilator 5, g++). `sim/riscos/run.sh <your ROM> <work dir>` runs real RISC OS on the core's RTL.
  `sim/dual/run.sh <MultiCore tree>` shows HDMI and the A/V port together in mode 23 and compares every pixel.

Marks such as D39, S5 or T181 in comments point to development notes that are not part of this repository.
