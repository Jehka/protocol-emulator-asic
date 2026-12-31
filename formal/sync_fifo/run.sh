#!/usr/bin/env bash
# Prove sync_fifo for all time (BMC from reset + k-induction).
# Needs: pip install yowasp-yosys z3-solver
#   ./run.sh                    prove        ./run.sh mut/m1.sv    check a mutant is caught
set -uo pipefail
cd "$(dirname "$0")"
DUT=${1:-../../src/sync_fifo.sv}; D=${DEPTH:-12}
CONNECT="connect -set rp dut.rptr;"
for i in 0 1 2 3 4 5 6 7; do CONNECT+=" connect -set m$i \\dut.mem[$i];"; done
yowasp-yosys -q -p "read_verilog -sv -formal -DSYNTHESIS $DUT; read_verilog -sv -formal fv_sync_fifo.sv; \
  prep -top fv_sync_fifo; flatten; memory_map; $CONNECT opt_clean; async2sync; chformal -lower; dffunmap; \
  write_smt2 -wires model.smt2"
rc=0
echo "BMC from reset, depth $D";  yowasp-yosys-smtbmc -s z3 -t $D model.smt2    | grep -E "Status|Assert failed" ; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
echo "k-induction, depth 2";      yowasp-yosys-smtbmc -s z3 -i -t 2 model.smt2  | grep -E "Status|Assert failed" ; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
echo "cover (non-vacuity)";       yowasp-yosys-smtbmc -s z3 -c -t 24 model.smt2 | grep -E "Status|Reached|Unreached" || true
exit $rc
