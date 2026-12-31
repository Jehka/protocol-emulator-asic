# SPDX-License-Identifier: Apache-2.0
"""Predicts what one injected fault does to the flit link, without the RTL.

Written from docs/isa.md and docs/noc-link.md: it draws the three wires clock by
clock, pulls one of them low, and samples the result the way the receiver does. The two
clocks are unrelated, so it tries PHASES alignments. If they disagree the answer is
UNCERTAIN: the real outcome depends on where the edges happen to fall.
"""
import noclink as nl

CHIP, FABRIC, PHASES = 20.0, 14.286, 24     # ns, ns


def wires(frame):
    """Lists of FRM, CK, TD per chip clock, and the clock of each CK rise."""
    frm, ck, td, rises = [], [], [], []

    def put(n, f, c, d):
        frm.extend([f] * n), ck.extend([c] * n), td.extend([d] * n)
    put(20, 1, 0, 0)
    put(8, 0, 0, 0)
    d = 0
    for i, byte in enumerate(frame):
        for b in range(7, -1, -1):
            d = byte >> b & 1
            put(4, 0, 0, d)
            rises.append(len(ck))
            put(4, 0, 1, d)
        put(3 if i < 9 else 1, 0, 1, d)        # jmp, pull, jmp between bytes
    put(8, 0, 0, d)
    put(60, 1, 0, d)
    return {"FRM": frm, "CK": ck, "TD": td}, rises


def receive(w, phase):
    """The far end: two-flop synchronisers, bits taken on CK rises while FRM is low."""
    end = len(w["CK"]) * CHIP
    t, prev, bits, frames = phase * FABRIC, None, [], []
    hist = []
    while t < end:
        i = int(t // CHIP)
        cur = (w["FRM"][i], w["CK"][i], w["TD"][i])
        if prev:
            if prev[0] and not cur[0]:
                bits = []
            elif not cur[0] and cur[1] and not prev[1]:
                bits.append(cur[2])
            if cur[0] and not prev[0]:
                frames.append(bits)
        prev = cur
        t += FABRIC
    return frames


def predict(frame, line, edge, late, width, check=True):
    w, rises = wires(frame)
    # rise -> 2 sync -> wait -> jmp -> delay LATE -> dir -> 2 output registers
    start = rises[edge] + 6 + late
    for i in range(start, min(start + width + 1, len(w[line]))):
        w[line][i] = 0
    seen = set()
    for p in range(PHASES):
        ok = []
        for bits in receive(w, p / PHASES):
            bits = bits[-80:]
            raw = [int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, len(bits) - 7, 8)]
            if not check:
                ok.append(raw == list(frame))
            elif len(bits) == 80 and nl.parse(raw):
                ok.append(raw == list(frame))
        if not ok:
            seen.add("RECOVERED")              # nothing accepted, so it is sent again
        else:
            seen.add("MASKED" if all(ok) and len(ok) == 1 else "CORRUPTED")
    return seen.pop() if len(seen) == 1 else "UNCERTAIN"
