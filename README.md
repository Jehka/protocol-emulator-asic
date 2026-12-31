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
- The Tiny Tapeout GDS action passes on 8x4 tiles: routing, DRC, LVS and antenna clean, no setup or
  hold violations at 50 MHz in the slow, typical and fast corners, and Tiny Tapeout's precheck passes.
  The 21 system tests also pass on the post-layout netlist.
- The ZedBoard design builds and meets timing in Vivado 2025.2, and its program builds in Vitis.
- **Not done:** tests on real hardware.
- **Known limits:** a fault can pull a line low, not force it high. SPI covers mode 0 only.

## Run log

All times are IST (UTC+5:30), from GitHub's job records and the tools' own logs. Failed runs are kept.

**31 December 2026**

| Start | End | Run | Commit | Result |
|---|---|---|---|---|
| 14:35:53 | 14:37:05 | [GitHub: 21 system tests](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52936555786/job/163892041185) | `59818aa` | pass |
| 14:35:53 | 17:16:58 | [GitHub: GDS](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52936555803/job/163892041400) | `59818aa` | pass |
| 16:06:57 | 16:07:37 | [GitHub: 21 system tests](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52949319263/job/163934700377) | `6d3efd6` | pass |
| 16:06:57 | 17:38:39 | [GitHub: GDS](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52949319252/job/163934699917) | `6d3efd6` | pass |
| 17:17:01 | 17:27:31 | [GitHub: tests on the post-layout netlist](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52936555803/job/163966746854) | `59818aa` | pass |
| 17:17:01 | 19:37:35 | [GitHub: Tiny Tapeout precheck](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52936555803/job/163966746814) | `59818aa` | pass |
| 17:38:42 | 17:44:44 | [GitHub: tests on the post-layout netlist](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52949319252/job/163976450604) | `6d3efd6` | pass |
| 17:38:42 | 19:50:43 | [GitHub: Tiny Tapeout precheck](https://github.com/Jehka/protocol-emulator-asic/actions/runs/52949319252/job/163976450667) | `6d3efd6` | pass |
| 18:46:04 | 18:46:10 | Laptop: Vivado, ZedBoard | `d88a2f9` | failed: script did not find the board files |
| 18:50:07 | 18:50:12 | Laptop: Vivado, ZedBoard | `d88a2f9` | failed: same |
| 18:59:34 | 19:03:48 | Laptop: Vivado, ZedBoard | `d88a2f9` + script fix | pass: setup +1.734 ns, hold +0.037 ns |
| 20:12:27 | 20:16:49 | Laptop: Vivado, ZedBoard | `d9f4f94` | pass: setup +2.127 ns, hold +0.033 ns, 1,984 LUTs |
| - | 20:17:37 | Laptop: Vitis, ZedBoard program | `d9f4f94` | pass |
| - | 20:29:48 | Laptop: Vitis, ZedBoard program that repeats and reconnects | `71c8579` | pass |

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
| `fpga/zed/` | ZedBoard demo: this chip and miniNOC in one FPGA |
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
