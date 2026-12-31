# Programmable protocol emulator

Entry for the [Jane Street Protocol Emulator ASIC Competition](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/),
on Tiny Tapeout IHP CMOS5L. Protocols are programs, not hardware. Two engines share eight pins:
one speaks the protocol while the other watches the same wires, injects a fault when it sees a
chosen event, and logs the reaction to the clock.

| Program | Instructions (of 64) |
|---|---|
| UART TX | 12 |
| UART RX | 11 |
| SPI master, mode 0, full duplex | 17 |
| I2C master: stretching, repeated START, multi-byte reads | 52 |
| JTAG master, any TAP sequence (host builds it with `asm/jtag.py`) | 21 |
| Fault: stretch SCL after the ACK of byte N | 13 |
| Fault: clear one chosen bit of one chosen byte | 14 |

## Status

- 19 system tests pass on RTL and on a pre-layout netlist of IHP cells.
- The engine's timing contract is proven for every program and every input (`formal/engine`), and
  the FIFO never loses or reorders data (`formal/sync_fifo`). 7 injected bugs are all caught.
- Trial layout on the 8x4 floorplan with an older OpenROAD: 38 % utilisation, 50 MHz met with
  10.9 ns to spare in the slow corner, hold met in all three corners. Wire delays were estimated
  from global routing, without power grid, detailed routing or DRC. The GDS action is the real answer.
- JTAG was written after the hardware was finished and needed no RTL change.
- **Not done:** GDS, precheck, post-layout simulation, tests on real hardware.
- **Known limit:** a fault can pull a line low, not force it high.

## Layout

| Path | What |
|---|---|
| `src/engine.sv` | the engine |
| `src/channel.sv` | engine plus its program store and FIFOs |
| `src/host_spi.sv` | host port |
| `src/sync_fifo.sv` | FIFO, reused from [miniNOC](https://github.com/Jehka/miniNOC) |
| `asm/` | assembler and programs |
| `test/` | cocotb system tests with independent bus models |
| `formal/` | proofs, using miniNOC's BMC + k-induction + mutant method |
| `docs/isa.md` | instruction set and host commands |

## Run

```bash
pip install -r test/requirements.txt yowasp-yosys z3-solver yices-solver   # and Icarus Verilog
(cd test && make)                     # RTL tests
formal/engine/run.sh                  # proofs
formal/sync_fifo/run.sh
LIB=<sg13cmos5l typ .lib> synth/area.sh
```

Gate-level tests need Icarus 13: version 12 does not support the delayed signals in the IHP cell models.

Apache 2.0.
