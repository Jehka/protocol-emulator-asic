#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""python3 test/noc/run.py [test_noc | campaign] [--no-check]"""
import os
import sys
from pathlib import Path

from cocotb_tools.runner import get_runner

H = Path(__file__).resolve().parent
S = H.parents[1] / "src"
mod = next((a for a in sys.argv[1:] if not a.startswith("-")), "test_noc")
check = "--no-check" not in sys.argv
os.environ["LINK_CHECK"] = str(int(check))
N = [H / "mininoc" / f"{m}.sv" for m in ("noc_pkg", "rr_arbiter", "skid_reg", "route_decode",
     "output_port_ctrl", "noc_switch", "endpoint_port", "memory_adapter", "bram_sdp", "noc_top")]
# Two constructs Icarus 13 does not accept are respelled, with the same meaning, in a
# build-time copy. mininoc/ itself stays as the author wrote it.
FIX = {"noc_switch": [("automatic int n = 0;", "int n; n = 0;")],
       "memory_adapter": [('state <= eop ? S_RESP : S_DRAIN;', "state <= state_e'(eop ? S_RESP : S_DRAIN);")]}
b = H / f"sim_build_{int(check)}"
b.mkdir(exist_ok=True)
for i, f in enumerate(N):
    if f.stem in FIX:
        t = f.read_text()
        for old, new in FIX[f.stem]:
            assert t.count(old) == 1, f"{f.name}: expected one '{old}'"
            t = t.replace(old, new)
        N[i] = b / f.name
        N[i].write_text(t)
C = [S / f"{m}.sv" for m in ("sync_fifo", "engine", "channel", "host_spi", "tt_um_jehka_protoemu")]
r = get_runner("icarus")
r.build(sources=N[:1] + C + N[1:] + [H / "flit_link.sv", H / "tb_noc.sv"], hdl_toplevel="tb_noc",
        build_dir=b, build_args=["-g2012"], parameters={"CHECK": int(check)}, timescale=("1ns", "1ps"))
sys.path[:0] = [str(H), str(H.parent), str(H.parents[1] / "asm")]
os.environ["PYTHONPATH"] = os.pathsep.join(sys.path[:3] + [os.environ.get("PYTHONPATH", "")])
res = r.test(hdl_toplevel="tb_noc", test_module=mod, build_dir=b, test_dir=H)
from cocotb_tools.runner import get_results  # noqa: E402
sys.exit(1 if get_results(res)[1] else 0)
