# Programmable protocol emulator

Entry for the [Jane Street Protocol Emulator ASIC Competition](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/),
on Tiny Tapeout IHP CMOS5L. Protocols are programs, not hardware.

| Program | Instructions (of 32) |
|---|---|
| UART TX | 12 |
| UART RX | 11 |
| SPI master, mode 0, full duplex | 17 |
| I2C master, with clock stretching | 32 |

## Status

- One engine. 12 system tests pass on RTL and on a pre-layout netlist of IHP cells.
- 0.090 mm2 of cells before layout, about 7 % of the 8x4 die area.
- `sync_fifo` proven by k-induction; three injected bugs are all caught.
- **Not done:** GDS, precheck, timing, engine proofs, second engine, fault injection.
- **Known limits:** I2C reads are one byte per transaction. No repeated START.

## Layout

| Path | What |
|---|---|
| `src/engine.sv` | the engine |
| `src/host_spi.sv` | host port |
| `src/sync_fifo.sv` | FIFO, reused from [miniNOC](https://github.com/Jehka/miniNOC) |
| `asm/` | assembler and programs |
| `test/` | cocotb system tests with independent bus models |
| `formal/` | proofs, using miniNOC's BMC + k-induction + mutant method |
| `docs/isa.md` | instruction set and host commands |

## Run

```bash
pip install -r test/requirements.txt yowasp-yosys z3-solver   # and Icarus Verilog
cd test && make                       # RTL tests
../formal/sync_fifo/run.sh            # proof
LIB=<sg13cmos5l typ .lib> ../synth/area.sh
```

Gate-level tests need Icarus 13: version 12 does not support the delayed signals in the IHP cell models.

Apache 2.0.
