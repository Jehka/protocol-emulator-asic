# Programmable protocol emulator

**A chip that speaks protocols it was not designed for, breaks them on purpose, and measures what happens.**

Entry for the [Jane Street Protocol Emulator ASIC Competition](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/),
on Tiny Tapeout IHP CMOS5L. Protocols are programs, not hardware. Two engines share eight pins:
one speaks, while the other answers, watches, or injects a fault at a chosen event.

## It joins a network

After the hardware was finished, two programs made it an endpoint on
[miniNOC](https://github.com/Jehka/miniNOC), the author's own packet fabric: framed, sequenced,
retried, with flow control. It writes and reads the fabric's memory and talks to other endpoints. Then
the chip attacked its own link: 1,008 faults, 207 caught and recovered, none delivered as bad data, and
an independent model predicted every outcome. [How it works, and the control run](docs/noc-link.md)

## Programs

| Program | Instructions (of 64) |
|---|---|
| UART TX, RX | 12, 11 |
| SPI master, device | 17, 16 |
| I2C master, device: stretching, repeated START, multi-byte reads | 52, 49 |
| JTAG master, any TAP sequence | 21 |
| Flit link to miniNOC, transmit and receive | 30, 28 |
| Faults: I2C stretch, I2C bit clear, any wire of a clocked link | 13, 14, 11 |

JTAG, the flit link and both device programs were written after the RTL and needed no change to it.

## Status

- 21 system tests, plus 5 against the full miniNOC. All 26 pass on RTL and on the pre-layout gate netlist.
- The C host in `host/` runs unmodified against the RTL (`test/host/run.sh`): 960 faults through the
  ZedBoard design's pin path, 297 recovered, none corrupted.
- The engine's timing contract is proven for every program and every input (`formal/engine`), and
  the FIFO never loses or reorders data (`formal/sync_fifo`). 7 injected bugs are all caught.
- Trial layout on the 8x4 floorplan with an older OpenROAD: 38 % utilisation, 50 MHz met with
  10.9 ns to spare in the slow corner, hold met in all three corners. Wire delays were estimated
  from global routing, without power grid, detailed routing or DRC. The GDS action is the real answer.
- **Not done:** GDS, precheck, post-layout simulation, tests on real hardware (the ZedBoard design is written and simulated, not yet built).
- **Known limits:** a fault can pull a line low, not force it high. SPI covers mode 0 only.

## Layout

| Path | What |
|---|---|
| `src/engine.sv` | the engine |
| `src/channel.sv` | engine plus its program store and FIFOs |
| `src/host_spi.sv` | host port |
| `src/sync_fifo.sv` | FIFO, reused from miniNOC |
| `asm/` | assembler, programs, host helpers |
| `test/` | cocotb system tests with independent bus models |
| `test/noc/` | the network tests and fault campaign, with miniNOC's RTL |
| `host/` | host driver in plain C, and the network demo |
| `fpga/zed/` | ZedBoard demo: this chip and miniNOC joined by real wires |
| `formal/` | proofs, using miniNOC's BMC + k-induction + mutant method |
| `docs/isa.md` | instruction set and host commands |

## Run

```bash
pip install -r test/requirements.txt yowasp-yosys z3-solver yices-solver   # and Icarus Verilog 13
(cd test && make)                     # system tests
python3 test/noc/run.py               # network tests
test/host/run.sh 60 pins              # C host against the RTL, needs Verilator 5
formal/engine/run.sh                  # proofs
formal/sync_fifo/run.sh
LIB=<sg13cmos5l typ .lib> synth/area.sh
```

Icarus 12 runs the system tests on RTL. Gate-level tests need 13, and the network tests are only
tried on 13.

Apache 2.0.
