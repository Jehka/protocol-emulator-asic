#!/usr/bin/env bash
# Run the system tests on a locally synthesised (pre-layout) netlist.
#   CELLS=/path/to/sg13cmos5l_stdcell/verilog NETLIST=../build/netlist.v ./gl_local.sh
# CI runs the same tests on the post-layout netlist.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf sim_build/gl_local results.xml
make SIM_BUILD=sim_build/gl_local COMPILE_ARGS="-g2012 -DGL_TEST -DFUNCTIONAL -DSIM" \
  VERILOG_SOURCES="$CELLS/sg13cmos5l_udp.v $CELLS/sg13cmos5l_stdcell.v $(realpath "$NETLIST") $PWD/tb.v"
