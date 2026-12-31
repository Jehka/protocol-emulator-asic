#!/usr/bin/env bash
# Prove the engine's timing contract and pin discipline for all time.
# Needs: pip install yowasp-yosys yices-solver
#   ./run.sh                    prove        ./run.sh mut/m1.sv    check a mutant is caught
set -uo pipefail
cd "$(dirname "$0")"
DUT=${1:-../../src/engine.sv}; D=${DEPTH:-8}
yowasp-yosys -q -p "read_verilog -sv -formal -DSYNTHESIS $DUT; read_verilog -sv -formal fv_engine.sv; \
  prep -top fv_engine; flatten; connect -set d_dly dut.dly; connect -set d_wait dut.wait_cnt; \
  connect -set d_pinq dut.pin_q; connect -set d_exec dut.exec; connect -set d_stall dut.stall; \
  opt_clean; async2sync; chformal -lower; dffunmap; write_smt2 -wires model.smt2" 2>&1 | grep -v "no driver"
rc=0
echo "BMC from reset, depth $D";  yowasp-yosys-smtbmc -s yices -t $D model.smt2   | grep -E "Status|Assert failed" ; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
echo "k-induction, depth 2";      yowasp-yosys-smtbmc -s yices -i -t 2 model.smt2 | grep -E "Status|Assert failed" ; [ "${PIPESTATUS[0]}" = 0 ] || rc=1
if [ $rc = 0 ]; then
  echo "cover (non-vacuity)";     yowasp-yosys-smtbmc -s yices -c -t 70 model.smt2 | grep -E "Status|Reached|Unreached"
fi
exit $rc
