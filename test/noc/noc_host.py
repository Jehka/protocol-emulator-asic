# SPDX-License-Identifier: Apache-2.0
"""Host side of the flit link: sends frames until acknowledged, checks what arrives."""
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from test import Chip, program  # noqa: E402
import noclink as nl  # noqa: E402


class NocChip(Chip):
    async def _bus(self):          # the pads are resolved in tb_noc.sv
        return

    async def up(self):
        d = self.dut
        cocotb.start_soon(Clock(d.nclk, 14286, unit="ps").start())
        d.nrst_n.value = 0
        await self.boot()
        await ClockCycles(d.nclk, 5)
        d.nrst_n.value = 1
        self.tseq = self.rseq = self.retries = self.refused = 0
        return self

    async def link_up(self):
        await self.load(program("noc_tx"), program("noc_rx"))
        await self.run(3)

    async def ack(self, limit=400):
        for _ in range(limit):
            if (await self.status())["cap"]:
                return (await self.capture())[-1][1] >> 3 & 1
        raise TimeoutError("transmitter did not finish the frame")

    async def send_flit(self, word, sop, eop, tries=5):
        for _ in range(tries):
            await self.send(nl.frame(word, sop, eop, self.tseq))
            if await self.ack():
                self.tseq ^= 1
                return
            self.retries += 1
        raise TimeoutError("no ACK")

    async def send_packet(self, pkt):
        for w, s, e in pkt:
            await self.send_flit(w, s, e)

    async def recv_packet(self, limit=3000):
        words, raw = [], []
        for _ in range(limit):
            raw += [d for _, d, _ in await self.capture(1)]
            if len(raw) < 10:
                continue
            f, raw = nl.parse(raw[:10]), raw[10:]
            await self.send([0x80 if f else 0x00], 1)
            if not f:
                self.refused += 1
            elif f[3] == self.rseq:
                self.rseq ^= 1
                words.append(f[0])
                if f[2]:
                    return words
        raise TimeoutError("no packet")
