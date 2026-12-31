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
from jtag import Jtag  # noqa: E402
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

    async def load(self, a, b=None):
        """Stop, clear, and load engine A (and B)."""
        await self.xfer([0x01, 0x1C])
        for base, words in ((0, a), (64, b)):
            if words:
                await self.xfer([0x02, base] + [x for w in words for x in (w >> 8, w & 0xFF)])

    async def run(self, mask=1):
        await self.xfer([0x01, mask])

    async def send(self, data, eng=0):
        await self.xfer([0x03 + eng] + list(data))

    async def status(self, eng=0):
        s = (await self.xfer([0x80, 0, 0]))[1 + eng]
        return dict(zip(("one", "txfull", "tx", "cap", "txovf", "capovf", "timeout", "run"),
                        ((s >> i) & 1 for i in range(8))))

    async def capture(self, eng=0):
        """Pop records until empty: [(kind, data, timestamp)]"""
        out = []
        while True:
            r = (await self.xfer([0x81 + eng] + [0] * 5))[1:]
            if not r[0] >> 7:
                return out
            out.append((r[0] & 1, r[1], r[2] << 16 | r[3] << 8 | r[4]))

    async def stream(self, data, eng=0):
        """Feed a running program more data than its FIFO holds, draining captures."""
        got = []
        for b in data:
            while (await self.status(eng))["txfull"]:
                pass
            await self.send([b], eng)
            if (await self.status(eng))["cap"]:
                got += await self.capture(eng)
        while (await self.status(eng))["tx"]:
            pass
        return got

    async def until_halt(self, limit=200000):
        for _ in range(limit // 50):
            await ClockCycles(self.dut.clk, 50)
            if not int(self.dut.uo_out.value) >> 2 & 3:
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
        self.c, self.addr = c, addr
        self.replies = list(reply) if isinstance(reply, (list, tuple)) else [reply]
        self.stretch, self.stuck = stretch, stuck
        self.sda = self.scl = 1
        self.active, self.got, self.events = False, [], []
        self.hold = 0
        self.n = 0
        self.rises, self.falls, self.acks = [], [], []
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
            if self.mode == "read":
                self.acks.append(self.ack)
                self.replies.pop(0)
                if self.ack or not self.replies:
                    self.mode = "done"
            if self.mode == "addr":
                self.mode = "read" if self.rw else "write"
            self.n, self.sh = 0, 0
            c.ext[0] = None
        if self.mode == "read" and self.n < 8:
            c.ext[0] = None if self.replies[0] >> (7 - self.n) & 1 else 0


class JtagTap:
    """IEEE 1149.1 TAP, from the standard's state table. 4-bit IR; IDCODE (reset
    default), BYPASS, and an 8-bit read/write register at IR = 2."""

    NEXT = {"TLR": ("RTI", "TLR"), "RTI": ("RTI", "SDS"),
            "SDS": ("CDR", "SIS"), "CDR": ("SDR", "E1D"), "SDR": ("SDR", "E1D"), "E1D": ("PDR", "UDR"),
            "PDR": ("PDR", "E2D"), "E2D": ("SDR", "UDR"), "UDR": ("RTI", "SDS"),
            "SIS": ("CIR", "TLR"), "CIR": ("SIR", "E1I"), "SIR": ("SIR", "E1I"), "E1I": ("PIR", "UIR"),
            "PIR": ("PIR", "E2I"), "E2I": ("SIR", "UIR"), "UIR": ("RTI", "SDS")}
    IDCODE = 0x149511C3

    def __init__(self, c):
        self.c, self.state, self.ir, self.reg = c, "PIR", 0xF, 0x3C
        # TCK starts at 1: the pull-up holds it there until the program drives it
        self.tck, self.sh, self.len, self.rises, self.pins = 1, 0, 1, [], None
        c.listeners.append(self)

    def __call__(self, t, v):
        tck, tms, tdi = v & 1, v >> 1 & 1, v >> 2 & 1
        if tck and not self.tck:
            assert self.pins == (tms, tdi), "TMS/TDI must be stable before TCK rises"
            self.rises.append(t)
            if self.state == "TLR":
                self.ir = 1
            elif self.state == "CDR":
                self.sh, self.len = {1: (self.IDCODE, 32), 2: (self.reg, 8)}.get(self.ir, (0, 1))
            elif self.state == "CIR":
                self.sh, self.len = 0b0101, 4
            elif self.state in ("SDR", "SIR"):
                self.sh = self.sh >> 1 | tdi << (self.len - 1)
            self.state = self.NEXT[self.state][tms]
        elif self.tck and not tck:
            if self.state == "UIR":
                self.ir = self.sh
            elif self.state == "UDR" and self.ir == 2:
                self.reg = self.sh
            self.c.ext[3] = self.sh & 1 if self.state in ("SDR", "SIR") else None
        self.tck, self.pins = tck, (tms, tdi)


# ---------------------------------------------------------------- tests

@cocotb.test()
async def host_interface(dut):
    c = await chip(dut)
    s = await c.status()
    assert s["one"] == 1 and s["run"] == 0 and s["tx"] == 0 and s["cap"] == 0
    await c.send(range(16))
    s = await c.status()
    assert s["txfull"] and not s["txovf"]
    await c.send([9])
    assert (await c.status())["txovf"]
    assert not (await c.status(1))["tx"], "engine B's FIFO is separate"
    await c.xfer([0x01, 0x10])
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
    await c.send([0xA0, 0, 0x12, 0, 0x34, 0x40])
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
async def i2c_register_read_with_repeated_start(dut):
    """Write a register number, repeated START, read three bytes: ACK, ACK, NACK."""
    c = await chip(dut)
    await c.load(program("i2c_master"))
    t = I2CTarget(c, 0x50, reply=[0xDE, 0xAD, 0x01])
    await c.send([0xA0, 0, 0x07, 0x20, 0xA1, 0, 0xFF, 0x80, 0xFF, 0x80, 0xFF, 0x40])
    await c.run()
    await c.until_halt()
    assert t.events == ["S", "S", "P"] and t.got == [0x07] and t.acks == [0, 0, 1]
    assert [d for k, d, _ in await c.capture() if k == 0] == [0xA0, 0x07, 0xA1, 0xDE, 0xAD, 0x01]


@cocotb.test()
async def i2c_read(dut):
    c = await chip(dut)
    await c.load(program("i2c_master"))
    t = I2CTarget(c, 0x50, reply=0xB7)
    await c.send([0xA1, 0, 0xFF, 0x40])
    await c.run()
    await c.until_halt()
    assert t.events == ["S", "P"]
    assert [d for k, d, _ in await c.capture() if k == 0] == [0xA1, 0xB7]


@cocotb.test()
async def i2c_nack_stops(dut):
    c = await chip(dut)
    await c.load(program("i2c_master"))
    t = I2CTarget(c, 0x50)
    await c.send([0x42, 0, 0x99, 0x40])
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
    await c.send([0xA0, 0, 0x5A, 0x40])
    await c.run()
    await c.until_halt()
    assert t.got == [0x5A] and t.events == ["S", "P"]
    assert not (await c.status())["timeout"]


@cocotb.test()
async def i2c_stuck_clock_times_out(dut):
    c = await chip(dut)
    await c.load(program("i2c_master", TMO=10))
    I2CTarget(c, 0x50, stretch=1, stuck=True)
    await c.send([0xA0, 0, 0x5A, 0x40])
    await c.run()
    await c.until_halt(20000)
    assert (await c.status())["timeout"]


@cocotb.test()
async def timestamps_and_halt_at_end(dut):
    """CAP spacing must equal the programmed delay, and word 63 must not wrap."""
    c = await chip(dut)
    src = "cap\ndelay 1\ncap\ndelay 777\ncap\nset 0 1, delay 31\ncap\nldc 3\nl: jmp djnz, l\ncap\n"
    words = assemble(src)
    words += assemble("\n".join(["ldo 0"] * (63 - len(words)) + ["dir 5 1"]))
    assert len(words) == 64
    await c.load(words)
    await c.run()
    await c.until_halt()
    ts = [t for _, _, t in await c.capture()]
    assert [b - a for a, b in zip(ts, ts[1:])] == [2, 778, 33, 6]


@cocotb.test()
async def capture_overflow_is_flagged_not_blocking(dut):
    c = await chip(dut)
    await c.load(assemble("ldc 29\nl: cap\njmp djnz, l\nhalt"))
    await c.run()
    await c.until_halt()
    assert (await c.status())["capovf"]
    ts = [t for _, _, t in await c.capture()]
    assert len(ts) == 16 and all(b - a == 2 for a, b in zip(ts, ts[1:]))


@cocotb.test()
async def host_can_stop_a_runaway(dut):
    c = await chip(dut)
    await c.load(assemble("l: jmp l"))
    await c.run()
    assert (await c.status())["run"]
    await c.xfer([0x01, 0x04])
    assert not (await c.status())["run"]


# ------------------------------------------------------ two engines, faults

@cocotb.test()
async def sync_aligns_engines_to_the_clock(dut):
    c = await chip(dut)
    a = assemble("dir 0 1\ndelay 300\nsync\nset 0 1\nhalt")
    b = assemble("dir 1 1\nsync\nset 1 1\nsync\nset 1 0\nhalt")
    await c.load(a, b)
    ea, eb = Edges(c, 0), Edges(c, 1)
    await c.run(3)
    await c.until_halt()
    rise = [next(t for t, v in e.log if v and t > e.log[0][0]) for e in (ea, eb)]
    assert rise[0] == rise[1], "both leave SYNC on the same clock"
    # B's second SYNC has a halted partner and must pass, not hang
    assert eb.log[-1][1] == 0


@cocotb.test()
async def shared_pin_is_wired_and(dut):
    c = await chip(dut)
    a = assemble("set 4 1\ndir 4 1\nsync\ndelay 200\nhalt")
    b = assemble("set 4 0\nsync\ndelay 50\ndir 4 1\ndelay 50\ndir 4 0\nhalt")
    await c.load(a, b)
    e = Edges(c, 4)
    await c.run(3)
    await c.until_halt()
    assert [v for _, v in e.log] == [1, 0, 1]
    assert e.log[2][0] - e.log[1][0] == 51


@cocotb.test()
async def fault_stretch_after_third_ack(dut):
    """B stalls the bus after byte 3. The transfer must survive, and the capture
    must agree with what an outside observer measures."""
    c = await chip(dut)
    hold = 3000
    await c.load(program("i2c_master"), program("fault_i2c_stretch", BYTE=3, HOLD=hold))
    t = I2CTarget(c, 0x50)
    await c.send([0xA0, 0, 1, 0, 2, 0, 3, 0x40])
    await c.run(3)
    await c.until_halt()
    assert t.got == [1, 2, 3] and t.events == ["S", "P"]
    gaps = [r - f for f, r in zip(t.falls, t.rises)]
    assert max(gaps) == gaps[27], "the long low is the one after the 27th clock"
    inject, release, high = [ts for _, _, ts in await c.capture(1)]
    assert release - inject == hold + 2
    assert abs((high - inject) - gaps[27]) <= 8
    dut._log.info(f"injected {hold}, observer saw SCL low for {gaps[27]} clocks")


@cocotb.test()
async def fault_bitflip_in_address(dut):
    """Clear one address bit: the target must refuse, and the master must stop."""
    c = await chip(dut)
    await c.load(program("i2c_master"), program("fault_i2c_bitflip", BYTE=1, BIT=0))
    t = I2CTarget(c, 0x50)
    await c.send([0xA0, 0, 0x77, 0x40])
    await c.run(3)
    await c.until_halt()
    assert t.got == [] and t.events == ["S", "P"]
    assert [d for k, d, _ in await c.capture() if k == 0] == [0x20], "0xA0 with bit 7 cleared"
    rec = await c.capture(1)
    assert len(rec) == 2 and rec[1][1] & 1 == 1, "injector saw the NACK"


@cocotb.test()
async def fault_bitflip_in_data(dut):
    """The same fault in a data byte is accepted silently: I2C has no checksum."""
    c = await chip(dut)
    await c.load(program("i2c_master"), program("fault_i2c_bitflip", BYTE=2, BIT=5))
    t = I2CTarget(c, 0x50)
    await c.send([0xA0, 0, 0xFF, 0x40])
    await c.run(3)
    await c.until_halt()
    assert t.got == [0xFB]
    rec = await c.capture(1)
    assert len(rec) == 2 and rec[1][1] & 1 == 0


# ----------------------------------- protocols added after the hardware was fixed

@cocotb.test()
async def jtag_idcode_register_and_bypass(dut):
    c = await chip(dut)
    half = 25
    await c.load(program("jtag_master", HALF=half))
    tap = JtagTap(c)
    j = Jtag()
    j.reset()
    idcode = j.dr(0, 32)              # IDCODE is selected by reset
    ir = j.ir(2, 4)
    old = j.dr(0xA5, 8)               # returns the old value, writes the new
    new = j.dr(0x5A, 8)
    j.ir(0xF, 4)
    byp = j.dr(0b1011001, 7)          # BYPASS: one bit of delay
    j.finish()
    await c.run()
    got = await c.stream(j.stream())
    await ClockCycles(dut.clk, half * 20)
    got = [d for _, d, _ in got + await c.capture()]
    s = await c.status()
    assert not s["txovf"] and not s["capovf"]
    assert j.value(idcode, got) == JtagTap.IDCODE
    assert j.value(ir, got) == 0b0101, "fixed pattern captured by the IR"
    assert j.value(old, got) == 0x3C and j.value(new, got) == 0xA5 and tap.reg == 0x5A
    assert j.value(byp, got) == 0b0110010
    assert tap.state == "RTI" and len(tap.rises) == len(j.cycles)
    assert min(b - a for a, b in zip(tap.rises, tap.rises[1:])) == 2 * half


# ------------------------------------------- the chip as the device, not the master

@cocotb.test()
async def spi_device_answers_a_host(dut):
    c = await chip(dut)
    await c.load(program("spi_device"))
    c.ext[1], c.ext[2], c.ext[3] = 0, 0, 1
    await c.send([0x9A, 0x01, 0xFE])
    await c.run()
    rnd, seen, sent = random.Random(5), [], []

    async def transfer(n, half, cut=0):
        c.ext[3] = 0
        await ClockCycles(dut.clk, 40)
        for i in range(n):
            b, r = rnd.randrange(256), 0
            for k in range(7, -1, -1):
                if cut and i == n - 1 and k < 8 - cut:
                    break
                c.ext[1] = b >> k & 1
                await ClockCycles(dut.clk, half)
                r = r << 1 | c.pins & 1
                c.ext[2] = 1
                await ClockCycles(dut.clk, half)
                c.ext[2] = 0
            else:
                sent.append(b)
                seen.append(r)
        await ClockCycles(dut.clk, half)
        c.ext[3] = 1
        await ClockCycles(dut.clk, 40)
    await transfer(2, 10)
    await transfer(1, 10)                     # 0xFE was fetched and dropped: replies FF
    await transfer(1, 30, cut=3)              # host gives up after 3 bits
    await transfer(1, 10)                     # and the next byte is still aligned
    assert seen == [0x9A, 0x01, 0xFF, 0xFF]
    assert [d for _, d, _ in await c.capture()] == sent
    assert int(dut.uio_oe.value) & 1 == 0, "MISO released when not selected"


@cocotb.test()
async def i2c_device_serves_the_other_engine(dut):
    """Engine A is the master already checked against an independent target model."""
    c = await chip(dut)
    await c.load(program("i2c_master"), program("i2c_device"))
    witness = I2CTarget(c, 0x7F)              # address never used: only records S and P
    await c.send([0xBE, 0xEF, 0x01], 1)
    await c.run(2)
    await c.send([0xA0, 0, 0x07, 0, 0x3C, 0x20, 0xA1, 0, 0xFF, 0x80, 0xFF, 0x40])
    await c.run(1)
    while (await c.status())["run"]:
        await ClockCycles(dut.clk, 500)
    assert [d for _, d, _ in await c.capture(1)] == [0x07, 0x3C]
    assert [d for k, d, _ in await c.capture() if k == 0] == [0xA0, 0x07, 0x3C, 0xA1, 0xBE, 0xEF]
    assert witness.events[0] == "S" and witness.events[-1] == "P"
    # another address: refused, and nothing recorded
    await c.send([0xA2, 0, 0x55, 0x40])
    await c.run(1)
    while (await c.status())["run"]:
        await ClockCycles(dut.clk, 500)
    rec = await c.capture()
    assert [d for k, d, _ in rec if k == 0] == [0xA2] and rec[-1][1] & 1 == 1
    assert await c.capture(1) == []
