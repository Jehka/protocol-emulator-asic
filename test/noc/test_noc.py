# SPDX-License-Identifier: Apache-2.0
"""The chip as an endpoint on a real packet network."""
import random

import cocotb
from cocotb.triggers import ClockCycles, RisingEdge

from noc_host import NocChip, nl


async def up(dut):
    c = await NocChip(dut).up()
    await c.link_up()
    return c


@cocotb.test()
async def memory_write_and_read_back(dut):
    c = await up(dut)
    data = [0x0123456789ABCDEF, 0xFFFFFFFFFFFFFFFF, 0, 0xA5A5A5A55A5A5A5A]
    await c.send_packet(nl.packet(nl.T_WR, nl.MEM, [0x40] + data, tag=7))
    r = nl.fields((await c.recv_packet())[0])
    assert (r["type"], r["src"], r["dst"], r["tag"]) == (nl.T_WR_RESP, nl.MEM, 3, 7)
    await c.send_packet(nl.packet(nl.T_RD, nl.MEM, [0x40, 4], tag=8))
    p = await c.recv_packet()
    assert nl.fields(p[0])["type"] == nl.T_RD_RESP and p[1:] == data
    assert c.retries == 0 and c.refused == 0


@cocotb.test()
async def illegal_request_gets_the_fabrics_error(dut):
    c = await up(dut)
    await c.send_packet(nl.packet(nl.T_RD, nl.MEM, [0x41, 1], tag=9))
    r = nl.fields((await c.recv_packet())[0])
    assert (r["type"], r["flags"], r["tag"]) == (nl.T_ERR, 3, 9), "E_ALIGN"


@cocotb.test()
async def talks_to_another_endpoint(dut):
    c = await up(dut)
    rnd = random.Random(3)
    out = [rnd.getrandbits(64) for _ in range(3)]
    got = []

    async def peer():
        while len(got) < 4:
            await RisingEdge(dut.nclk)
            if dut.p_rxv.value == 1:
                got.append(int(dut.p_rxd.value))
    task = cocotb.start_soon(peer())
    await c.send_packet(nl.packet(nl.T_DATA, 5, out))
    await task
    assert nl.fields(got[0])["src"] == 3, "the fabric knows the chip as endpoint 3"
    assert got[1:] == out
    back = nl.packet(nl.T_DATA, 3, [rnd.getrandbits(64) for _ in range(2)])
    for w, s, e in back:
        dut.p_txd.value, dut.p_txs.value, dut.p_txe.value, dut.p_txv.value = w, s, e, 1
        await RisingEdge(dut.nclk)
    dut.p_txv.value = 0
    p = await c.recv_packet()
    assert p[1:] == [w for w, _, _ in back][1:] and nl.fields(p[0])["src"] == 5


@cocotb.test()
async def damaged_inbound_frame_is_sent_again(dut):
    c = await up(dut)

    async def damage():
        await RisingEdge(dut.l_frm)            # let one frame through, hit the next
        for _ in range(20):
            await RisingEdge(dut.l_ck)
        dut.cut.value = 1
        for _ in range(3):
            await RisingEdge(dut.l_ck)
        dut.cut.value = 0
    await c.send_packet(nl.packet(nl.T_WR, nl.MEM, [0, 0xFFFFFFFFFFFFFFFF]))
    await c.recv_packet()
    cocotb.start_soon(damage())
    await c.send_packet(nl.packet(nl.T_RD, nl.MEM, [0, 1]))
    p = await c.recv_packet()
    assert p[1:] == [0xFFFFFFFFFFFFFFFF]
    assert c.refused == 1 and int(dut.n_resent.value) == 1


@cocotb.test()
async def lost_ack_does_not_duplicate_the_flit(dut):
    c = await up(dut)
    dut.cut_ack.value = 1

    async def heal():
        await RisingEdge(dut.c_frm)
        await RisingEdge(dut.c_frm)
        await ClockCycles(dut.clk, 3)
        dut.cut_ack.value = 0
    cocotb.start_soon(heal())
    await c.send_packet(nl.packet(nl.T_WR, nl.MEM, [8, 0x77]))
    r = nl.fields((await c.recv_packet())[0])
    assert r["type"] == nl.T_WR_RESP, "a duplicated flit would break LENGTH"
    assert c.retries >= 1 and int(dut.n_dup.value) >= 1 and int(dut.n_ok.value) == 3
