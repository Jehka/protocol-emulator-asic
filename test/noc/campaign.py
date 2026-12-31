# SPDX-License-Identifier: Apache-2.0
"""Fault campaign on the flit link. Engine A sends random one-flit packets into the
fabric; engine B pulls one wire low at one chosen moment; another endpoint reports what
really arrived. One fault per packet.

  MASKED     arrived intact the first time     RECOVERED  refused, sent again, arrived intact
  CORRUPTED  wrong or duplicated data arrived  LOST       never arrived

SHARD=i/n runs every n-th fault. Rows go to results/faults_<check>_<shard>.csv.
"""
import csv
import os
import random
from pathlib import Path

import cocotb
from cocotb.triggers import ClockCycles, RisingEdge

import test as T
from link_model import predict
from noc_host import NocChip, nl
from test import program

LINES = {"FRM": 0, "CK": 1, "TD": 2}
FAULTS = [(ln, e, late, w) for ln in ("TD", "CK") for e in range(80) for late in (1, 4) for w in (1, 3, 7)]
FAULTS += [("FRM", e, late, w) for e in range(74, 80) for late in (1, 4) for w in (1, 3, 7, 15)]


@cocotb.test()
async def campaign(dut):
    T.SCK_HALF = 4                                   # the fastest the host port allows
    check = os.environ["LINK_CHECK"] == "1"
    i, n = map(int, os.environ.get("SHARD", "0/1").split("/"))
    c = await NocChip(dut).up()
    got = []

    async def peer():
        while True:
            await RisingEdge(dut.nclk)
            if dut.p_rxv.value == 1:
                got.append(int(dut.p_rxd.value))
    cocotb.start_soon(peer())
    rows, loaded = [], None
    for k, (line, edge, late, width) in list(enumerate(FAULTS))[i::n]:
        words = program("fault_line_low", LINE=LINES[line], EDGE=edge, LATE=late, WIDTH=width)
        if loaded is None:
            await c.load(program("noc_tx"), words)
            await c.run(1)
        else:                                        # rewrite only the words that changed
            for a, (x, y) in enumerate(zip(loaded, words)):
                if x != y:
                    await c.xfer([0x02, 64 + a, y >> 8, y & 0xFF])
        loaded = words
        rnd = random.Random(k)
        word = nl.T_DATA << 60 | 5 << 52 | rnd.getrandbits(28)
        frame = nl.frame(word, 1, 1, c.tseq)
        got.clear()
        await c.run(2)                               # arm the injector
        before = c.retries
        try:
            await c.send_flit(word, 1, 1)
            await ClockCycles(dut.nclk, 60)
            want = word | 3 << 56                    # the fabric stamps source 3
            cls = "CORRUPTED" if got and got != [want] else "LOST" if not got else \
                  "RECOVERED" if c.retries > before else "MASKED"
        except TimeoutError:
            cls = "LOST"
        fired = len(await c.capture(1)) == 1
        assert fired or not check, f"injector did not fire: {line} {edge} {late} {width}"
        await c.xfer([0x01, 0x08])                   # disarm
        rows.append((k, line, edge, late, width, frame[edge // 8] >> (7 - edge % 8) & 1, cls,
                     predict(frame, line, edge, late, width, check)))
        if cls == "LOST":                            # start the next one from a clean link
            dut.nrst_n.value = 0
            await ClockCycles(dut.nclk, 5)
            dut.nrst_n.value = 1
            c.tseq = 0
            loaded = None
    out = Path(__file__).parent / "results"
    out.mkdir(exist_ok=True)
    with open(out / f"faults_{int(check)}_{i}.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow("id line edge late width bit_at_edge result model".split())
        w.writerows(rows)
    bad = [r for r in rows if r[7] not in ("UNCERTAIN", r[6])]
    dut._log.info(f"{len(rows)} faults, {len(bad)} disagree with the model: {bad[:6]}")
