# SPDX-License-Identifier: Apache-2.0
"""Build TX streams for jtag_master.pasm and decode what comes back.

    j = Jtag(); j.reset(); r = j.dr(0, 32); j.finish()
    ... send j.stream() ... then  j.value(r, captured_bytes)
"""


class Jtag:
    """Every method starts and ends in Run-Test/Idle, except before reset()."""

    def __init__(self):
        self.cycles = []                      # (tms, tdi), one per TCK

    def _tms(self, bits):
        self.cycles += [(int(b), 0) for b in bits]

    def _shift(self, value, n):
        first = len(self.cycles)
        for i in range(n):                    # LSB first; TMS=1 on the last bit leaves Shift
            self.cycles.append((int(i == n - 1), value >> i & 1))
        self._tms("10")                       # Update, Idle
        return first, n

    def reset(self):
        self._tms("111110")

    def ir(self, value, n):
        self._tms("1100")
        return self._shift(value, n)

    def dr(self, value, n):
        """Shift n bits through the selected data register. Returns a handle for value()."""
        self._tms("100")
        return self._shift(value, n)

    def finish(self):
        """Pad with idle clocks to a whole number of capture bytes."""
        while len(self.cycles) % 8:
            self._tms("0")

    def stream(self):
        assert len(self.cycles) % 8 == 0, "call finish() first"
        out = []
        for i in range(0, len(self.cycles), 4):
            b = 0
            for tms, tdi in self.cycles[i:i + 4]:
                b = b << 2 | tms << 1 | tdi
            out.append(b)
        return out

    @staticmethod
    def value(handle, captured):
        first, n = handle
        return sum((captured[(first + i) // 8] >> (first + i) % 8 & 1) << i for i in range(n))
