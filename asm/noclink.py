# SPDX-License-Identifier: Apache-2.0
"""Frames for the flit link (noc_tx.pasm, noc_rx.pasm) and miniNOC packets.

Frame, 10 bytes, MSB first:  {4'hA, 1'b0, seq, sop, eop}  flit[63:0]  CRC-8 (poly 07)
"""
T_DATA, T_RD, T_RD_RESP, T_WR, T_WR_RESP, T_ERR = 0, 1, 2, 3, 4, 15
MEM = 8


def crc8(data):
    c = 0
    for b in data:
        c ^= b
        for _ in range(8):
            c = (c << 1 ^ 0x07 if c & 0x80 else c << 1) & 0xFF
    return c


def frame(word, sop, eop, seq):
    body = [0xA0 | seq << 2 | sop << 1 | eop] + list(word.to_bytes(8, "big"))
    return body + [crc8(body)]


def parse(raw):
    """(word, sop, eop, seq), or None if the frame is damaged."""
    if len(raw) != 10 or crc8(raw[:9]) != raw[9] or raw[0] & 0xF8 != 0xA0:
        return None
    return int.from_bytes(bytes(raw[1:9]), "big"), raw[0] >> 1 & 1, raw[0] & 1, raw[0] >> 2 & 1


def header(ptype, dst, length, tag=0):
    return ptype << 60 | dst << 52 | length << 36 | tag << 28


def packet(ptype, dst, payload, tag=0):
    """List of (word, sop, eop). The fabric stamps the source ID itself."""
    words = [header(ptype, dst, len(payload), tag)] + list(payload)
    return [(w, int(i == 0), int(i == len(words) - 1)) for i, w in enumerate(words)]


def fields(h):
    return dict(type=h >> 60, src=h >> 56 & 15, dst=h >> 52 & 15, len=h >> 36 & 0xFFFF,
                tag=h >> 28 & 0xFF, flags=h >> 24 & 15)
