#!/usr/bin/env bash
# Quick pre-layout area estimate against the real IHP CMOS5L cells.
#   LIB=/path/to/sg13cmos5l_stdcell_typ_1p20V_25C.lib synth/area.sh
# Uses `yosys` if installed, else `yowasp-yosys`. The GDS action is the real answer.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${LIB:?set LIB to the sg13cmos5l typ liberty file}"
Y=$(command -v yosys || command -v yowasp-yosys)
"$Y" -p "read_liberty -lib $LIB; read_verilog -sv src/sync_fifo.sv src/engine.sv src/channel.sv src/host_spi.sv src/tt_um_jehka_protoemu.sv; \
  synth -flatten -top tt_um_jehka_protoemu; dfflibmap -liberty $LIB; abc -liberty $LIB; opt_clean -purge; \
  check; stat -liberty $LIB; write_verilog -noattr ${NETLIST:-/dev/null}" | tee /tmp/area.log | sed -n '/Printing statistics/,$p'
