# ZedBoard demo

The chip's RTL and a complete miniNOC in one FPGA, joined inside the FPGA or, optionally, by eight
real wires between two Pmod connectors. The processor runs `host/noc_demo.c`: it joins the fabric, uses its memory, then
injects 960 faults into its own link and checks the memory after each one.

**Tested so far:** the C host against this RTL in Verilator (`test/host/run.sh 1 pins`), and the Vivado
build, which meets timing.  **Not yet:** the board itself.

## Before going to the lab

1. `vivado -mode batch -source fpga/zed/build.tcl` from the repo root. `SETUP WNS` and `HOLD WHS`
   must both be positive.
2. `vitis -s fpga/zed/app.py` builds the program into `build/zed_vitis`. Rerun it after every Vivado
   build, so the software and the bitstream always match. Then open that folder in Vitis to run it.
   By hand instead: platform from `build/zed/zed.xsa` (standalone, `ps7_cortexa9_0`), then an *Empty
   Application* with `pemu.c`, `pemu.h`, `noc_demo.c`, `noc_demo.h`, `programs.h` and `zed_main.c` from `host/`.

Bring: micro-USB cables for JTAG (J17)
and UART (J14), and the laptop. For the optional wired run, also 8 male-to-male jumpers.

## On the board, no wiring

The program repeats the whole demo until the power goes off.

1. SW0 **down**, nothing plugged into JA or JB. Run from Vitis, UART at 115200 8N1. The link runs
   inside the FPGA. Expect `RESULT: PASS` every round.
2. For the camera: while the fault list scrolls, put SW0 **up**. With nothing on the connectors this cuts
   the link. LD7 lights and the run stops with `link lost` and `RESULT: FAIL`, which is right: the link
   is gone. LD6 must stay dark throughout: the fabric never saw a bad packet.
3. SW0 **down** again: the next round reconnects by itself and passes.

## Optional: the link on real wires

1. Power off. Wire JA to JB pin for pin: 1-1, 2-2, 3-3, 4-4, 7-7, 8-8, 9-9, 10-10. **Not 6 or 12, which are 3.3 V.**
2. Power on, SW0 **up**, run again. LD7 lights: the link is now on the wires.
3. Pull the JA3-JB3 wire (data) while the fault list is scrolling. LD4 flashes as frames are
   refused, and the run stops with `link lost`. LD6 must stay dark throughout: the fabric never saw a bad packet.

| Pmod pin | 1 | 2 | 3 | 4 | 7 | 8 | 9 | 10 |
|---|---|---|---|---|---|---|---|---|
| Signal | FRM | CK | D | ACK | FRM | CK | D | ACK |
| Driven by | JA | JA | JA | JB | JB | JB | JB | JA |

| LED | Meaning |
|---|---|
| LD0 | alive |
| LD1, LD2 | engine A, engine B running |
| LD3 | a flit crossed into the fabric |
| LD4 | a damaged frame was refused |
| LD5 | the far end sent a frame again |
| LD6 | the fabric saw a malformed packet. Must stay dark |
| LD7 | link is on the Pmod pins |
