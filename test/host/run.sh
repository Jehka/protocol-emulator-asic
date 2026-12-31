#!/usr/bin/env bash
# Run the C host against the RTL. Needs Verilator 5.   test/host/run.sh [step] [pins] [ms]
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 host/gen_programs.py
B=$PWD/test/host/obj; mkdir -p $B; M=test/noc/mininoc
for f in pemu noc_demo; do gcc -std=c99 -O2 -Wall -Wextra -Wno-unused-const-variable -Werror -c host/$f.c -o $B/$f.o; done
verilator --cc --exe --build -j 2 -O3 -Wno-fatal -Wno-lint -DSYNTHESIS --top-module zed_core -GRETRY=6000 --Mdir $B \
  -CFLAGS "-I$PWD/host -O2" $M/noc_pkg.sv src/*.sv $(ls $M/*.sv | grep -v noc_pkg) test/noc/flit_link.sv \
  fpga/zed/zed_core.sv $PWD/test/host/sim_main.cpp $B/pemu.o $B/noc_demo.o > $B.log 2>&1 || { tail -30 $B.log; exit 1; }
$B/Vzed_core "$@"
