# SPDX-License-Identifier: Apache-2.0
"""System tests. Everything goes through the chip's pins, so the same file runs
on RTL and on the gate-level netlist. The bus models below are written from the
protocol definitions, not from the engine."""
import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "asm"))
from protoasm import assemble  # noqa: E402

SCK_HALF = 5  # host SCK = clk/10


def program(name, **defs):
    return assemble((ROOT / "asm/programs" / f"{name}.pasm").read_text(), defs)


class Chip:
    """Host side plus the external pins. ext[i]: None = nobody drives, else 0/1.
    Undriven lines read 1 (pull-up)."""

    def __init__(self, dut):
        self.dut, self.ext, self.cycle = dut, [None] * 8, 0
        self.listeners = []

    async def boot(self):
        d = self.dut
        cocotb.start_soon(Clock(d.clk, 20, unit="ns").start())
        d.ena.value, d.ui_in.value, d.uio_in.value, d.rst_n.value = 1, 0b010, 0xFF, 0
        await ClockCycles(d.clk, 10)
        d.rst_n.value = 1
        await ClockCycles(d.clk, 5)
        cocotb.start_soon(self._bus())

    async def _bus(self):
        """Resolve the pins once per clock, on the falling edge."""
        while True:
            await FallingEdge(self.dut.clk)
            self.cycle += 1
            oe, out = int(self.dut.uio_oe.value), int(self.dut.uio_out.value)
            v = 0
            for i in range(8):
                drv = [self.ext[i]] if self.ext[i] is not None else []
                if oe >> i & 1:
                    drv.append(out >> i & 1)
                assert len(set(drv)) < 2, f"contention on P{i}"
                v |= (drv[0] if drv else 1) << i
            self.pins = v
            for f in self.listeners:
                f(self.cycle, v)
            self.dut.uio_in.value = v

    async def xfer(self, data):
        d, rx = self.dut, []
        d.ui_in.value = 0
        await ClockCycles(d.clk, SCK_HALF)
        for byte in data:
            r = 0
            for i in range(7, -1, -1):
                d.ui_in.value = (byte >> i & 1) << 2
                await ClockCycles(d.clk, SCK_HALF)
                r = r << 1 | (int(d.uo_out.value) & 1)
                d.ui_in.value = (byte >> i & 1) << 2 | 1
                await ClockCycles(d.clk, SCK_HALF)
            rx.append(r)
        d.ui_in.value = 0
        await ClockCycles(d.clk, SCK_HALF)
        d.ui_in.value = 0b010
        await ClockCycles(d.clk, SCK_HALF)
        return rx

    async def load(self, words):
        await self.xfer([0x01, 0x02])  # stop + clear
        await self.xfer([0x02, 0] + [b for w in words for b in (w >> 8, w & 0xFF)])

    async def run(self):
        await self.xfer([0x01, 0x01])

    async def send(self, data):
        await self.xfer([0x03] + list(data))

    async def status(self):
        s = (await self.xfer([0x80, 0]))[1]
        return dict(zip(("one", "txfull", "tx", "cap", "txovf", "capovf", "timeout", "run"),
                        ((s >> i) & 1 for i in range(8))))

    async def capture(self):
        """Pop records until empty: [(kind, data, timestamp)]"""
        out = []
        while True:
            r = (await self.xfer([0x81] + [0] * 5))[1:]
            if not r[0] >> 7:
                return out
            out.append((r[0] & 1, r[1], r[2] << 16 | r[3] << 8 | r[4]))

    async def until_halt(self, limit=200000):
        for _ in range(limit // 50):
            await ClockCycles(self.dut.clk, 50)
            if not int(self.dut.uo_out.value) >> 2 & 1:
                return
        raise AssertionError("program did not halt")


async def chip(dut):
    c = Chip(dut)
    await c.boot()
    return c


# ---------------------------------------------------------------- bus models

class Edges:
    """Records (cycle, level) changes on one pin."""

    def __init__(self, c, pin):
        self.pin, self.log = pin, []
        c.listeners.append(self)

    def __call__(self, t, v):
        b = v >> self.pin & 1
        if not self.log or self.log[-1][1] != b:
            self.log.append((t, b))

    def at(self, t):
        return [b for (u, b) in self.log if u <= t][-1]


class I2CTarget:
    """Register-less I2C target: stores writes, returns `reply` on reads."""

    def __init__(self, c, addr, reply=0x00, stretch=0, stuck=False):
        self.c, self.addr, self.reply = c, addr, reply
        self.stretch, self.stuck = stretch, stuck
        self.sda = self.scl = 1
        self.active, self.got, self.events = False, [], []
        self.hold = 0
        self.n = 0
        self.rises, self.falls = [], []
        c.listeners.append(self)

    def __call__(self, t, v):
        sda, scl = v & 1, v >> 1 & 1
        if self.hold:
            self.hold -= 1
            if self.hold == 0 and not self.stuck:
                self.c.ext[1] = None
        if scl and self.scl and sda != self.sda:
            if sda:
                self.events.append("P"); self.active = False; self.c.ext[0] = None
            else:
                self.events.append("S"); self.active, self.n, self.sh, self.mode = True, 0, 0, "addr"
            self.last_cond = t
        elif self.active and scl and not self.scl:
            self.rises.append(t)
            if self.n < 8:
                self.sh = self.sh << 1 | sda
            else:
                self.ack = sda
            self.n += 1
        elif self.active and not scl and self.scl:
            self.falls.append(t)
            self._fall()
        self.sda, self.scl = sda, scl

    def _fall(self):
        c = self.c
        if self.stretch and self.n:
            c.ext[1], self.hold = 0, self.stretch
        if self.n == 8:
            ok = True
            if self.mode == "addr":
                ok = self.sh >> 1 == self.addr
                self.rw = self.sh & 1
            elif self.mode == "write":
                self.got.append(self.sh)
            c.ext[0] = 0 if (ok and self.mode != "read") else None
            if not ok:
                self.active = False
        elif self.n == 9:
            if self.mode == "read" and self.ack:
                self.mode = "done"
            if self.mode == "addr":
                self.mode = "read" if self.rw else "write"
            self.n, self.sh = 0, 0
            c.ext[0] = None
        if self.mode == "read" and self.n < 8:
            c.ext[0] = None if self.reply >> (7 - self.n) & 1 else 0


# ---------------------------------------------------------------- tests

@cocotb.test()
async def host_interface(dut):
    c = await chip(dut)
    s = await c.status()
    assert s["one"] == 1 and s["run"] == 0 and s["tx"] == 0 and s["cap"] == 0
    await c.send(range(8))
    s = await c.status()
    assert s["txfull"] and not s["txovf"]
    await c.send([9])
    assert (await c.status())["txovf"]
    await c.xfer([0x01, 0x02])
    s = await c.status()
    assert not s["tx"] and not s["txovf"]
    assert await c.capture() == []


@cocotb.test()
async def uart_tx_exact_timing(dut):
    c = await chip(dut)
    bit = 40
    data = [0x00, 0xFF, 0x55, 0xA3]
    await c.load(program("uart_tx", TX=0, BIT=bit))
    await c.send(data)
    e = Edges(c, 0)
    await c.run()
    await ClockCycles(dut.clk, bit * 10 * 5)
    t = next(u for u, b in e.log if b == 0)
    for byte in data:
        assert e.at(t) == 0 and e.at(t - 1) == 1, "start bit"
        # Every level change inside the frame must fall exactly on a bit boundary.
        for u, _ in e.log:
            if t <= u < t + 9 * bit:
                assert (u - t) % bit == 0, f"edge {u - t} clocks into the frame"
        got = sum(e.at(t + bit * (i + 1)) << i for i in range(8))
        assert got == byte, f"{got:02x} != {byte:02x}"
        assert e.at(t + 9 * bit) == 1, "stop bit"
        nxt = [u for u, b in e.log if b == 0 and u >= t + 10 * bit]
        t = nxt[0] if nxt else None
    assert t is None


@cocotb.test()
async def uart_rx_with_baud_error(dut):
    c = await chip(dut)
    bit = 100
    await c.load(program("uart_rx", RX=1, BIT=bit))
    c.ext[1] = 1
    await c.run()
    await ClockCycles(dut.clk, 100)
    rnd = random.Random(1)
    sent = []
    for sender_bit in (100, 96, 104):        # +-4 % sender clock error
        for _ in range(2):
            b = rnd.randrange(256)
            sent.append(b)
            for level in [0] + [b >> i & 1 for i in range(8)] + [1]:
                c.ext[1] = level
                await ClockCycles(dut.clk, sender_bit)
    got = await c.capture()
    assert [d for _, d, _ in got] == sent
    assert all(k == 0 for k, _, _ in got)


@cocotb.test()
async def spi_full_duplex(dut):
    c = await chip(dut)
    half = 8
    tx, reply = [0x9F, 0x00, 0xC5], [0x12, 0xEF, 0x81]
    seen, st = [], {"sck": 0, "n": 0, "sh": 0, "cs": 1, "rise": []}
    bits = [r >> i & 1 for r in reply for i in range(7, -1, -1)]

    def target(t, v):
        sck, cs, mosi = v >> 2 & 1, v >> 3 & 1, v >> 1 & 1
        if st["cs"] and not cs:
            assert sck == 0, "mode 0: SCK idles low"
            c.ext[0] = bits[0]
        if not cs and sck and not st["sck"]:
            st["rise"].append(t)
            st["sh"] = (st["sh"] << 1 | mosi) & 0xFF
            st["n"] += 1
            if st["n"] % 8 == 0:
                seen.append(st["sh"])
        if not cs and st["sck"] and not sck and st["n"] < len(bits):
            c.ext[0] = bits[st["n"]]
        if cs and not st["cs"]:
            c.ext[0] = None
        st["sck"], st["cs"] = sck, cs

    await c.load(program("spi_master", HALF=half))
    await c.send(tx)
    c.listeners.append(target)
    await c.run()
    await c.until_halt()
    assert seen == tx
    assert [d for _, d, _ in await c.capture()] == reply
    r = st["rise"]
    assert all(b - a == 2 * half for i, (a, b) in enumerate(zip(r, r[1:])) if i % 8 != 7)
    assert c.pins >> 3 & 1 == 1, "CS released"


@cocotb.test()
async def i2c_write(dut):
    c = await chip(dut)
    await c.load(program("i2c_master"))
    t = I2CTarget(c, 0x50)
    await c.send([0xA0, 0x12, 0x34])
    await c.run()
    await c.until_halt()
    assert t.events == ["S", "P"] and t.got == [0x12, 0x34]
    rec = await c.capture()
    assert [d for k, d, _ in rec if k == 0] == [0xA0, 0x12, 0x34]
    assert all(d & 1 == 0 for k, d, _ in rec if k == 1), "ACK visible in snapshots"
    # 100 kHz standard-mode minimums, in 20 ns clocks
    low = min(r - f for f, r in zip(t.falls, t.rises))
    high = min(f - r for r, f in zip(t.rises, t.falls[1:]))
    period = min(b - a for a, b in zip(t.rises, t.rises[1:]))
    dut._log.info(f"I2C low {low} high {high} period {period} clocks")
    assert low >= 235 and high >= 200 and period >= 500


@cocotb.test()
async def i2c_read(dut):
    c = await chip(dut)
    await c.load(program("i2c_master"))
    t = I2CTarget(c, 0x50, reply=0xB7)
    await c.send([0xA1, 0xFF])
    await c.run()
    await c.until_halt()
    assert t.events == ["S", "P"]
    assert [d for k, d, _ in await c.capture() if k == 0] == [0xA1, 0xB7]


@cocotb.test()
async def i2c_nack_stops(dut):
    c = await chip(dut)
    await c.load(program("i2c_master"))
    t = I2CTarget(c, 0x50)
    await c.send([0x42, 0x99])
    await c.run()
    await c.until_halt()
    assert t.events == ["S", "P"] and t.got == []
    s = await c.status()
    assert s["tx"] == 1, "data byte must not have been sent"


@cocotb.test()
async def i2c_clock_stretching(dut):
    c = await chip(dut)
    await c.load(program("i2c_master"))
    t = I2CTarget(c, 0x50, stretch=900)
    await c.send([0xA0, 0x5A])
    await c.run()
    await c.until_halt()
    assert t.got == [0x5A] and t.events == ["S", "P"]
    assert not (await c.status())["timeout"]


@cocotb.test()
async def i2c_stuck_clock_times_out(dut):
    c = await chip(dut)
    await c.load(program("i2c_master", TMO=10))
    I2CTarget(c, 0x50, stretch=1, stuck=True)
    await c.send([0xA0, 0x5A])
    await c.run()
    await c.until_halt(20000)
    assert (await c.status())["timeout"]


@cocotb.test()
async def timestamps_and_halt_at_end(dut):
    """CAP spacing must equal the programmed delay, and word 31 must not wrap."""
    c = await chip(dut)
    src = "cap\ndelay 1\ncap\ndelay 777\ncap\nset 0 1, delay 31\ncap\nldc 3\nl: jmp djnz, l\ncap\n"
    words = assemble(src)
    words += assemble("\n".join(["ldo 0"] * (31 - len(words)) + ["dir 5 1"]))
    assert len(words) == 32
    await c.load(words)
    await c.run()
    await c.until_halt()
    ts = [t for _, _, t in await c.capture()]
    assert [b - a for a, b in zip(ts, ts[1:])] == [2, 778, 33, 6]


@cocotb.test()
async def capture_overflow_is_flagged_not_blocking(dut):
    c = await chip(dut)
    await c.load(assemble("ldc 19\nl: cap\njmp djnz, l\nhalt"))
    await c.run()
    await c.until_halt()
    assert (await c.status())["capovf"]
    ts = [t for _, _, t in await c.capture()]
    assert len(ts) == 8 and all(b - a == 2 for a, b in zip(ts, ts[1:]))


@cocotb.test()
async def host_can_stop_a_runaway(dut):
    c = await chip(dut)
    await c.load(assemble("l: jmp l"))
    await c.run()
    assert (await c.status())["run"]
    await c.xfer([0x01, 0x00])
    assert not (await c.status())["run"]
