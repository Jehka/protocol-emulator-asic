# ZedBoard demo

The chip's RTL and a complete miniNOC in one FPGA, joined by eight real wires between two Pmod
connectors. The processor runs `host/noc_demo.c`: it joins the fabric, uses its memory, then
injects 960 faults into its own link and checks the memory after each one.

**Tested so far:** the C host against this RTL in Verilator (`test/host/run.sh 1 pins`).
**Not yet:** Vivado build, timing, the board itself.

## Before going to the lab

1. `vivado -mode batch -source fpga/zed/build.tcl` from the repo root. `SETUP WNS` and `HOLD WHS`
   must both be positive.
2. In Vitis: platform from `build/zed/zed.xsa` (standalone, `ps7_cortexa9_0`), then an *Empty
   Application (C)* with `pemu.c`, `pemu.h`, `noc_demo.c`, `noc_demo.h`, `programs.h` and `zed_main.c` from `host/`.
   Build it. After any new Vivado build, use *Switch XSA* and rebuild the platform too.

Bring: 8 female-to-female or male-to-male jumpers to suit the Pmods, micro-USB cables for JTAG (J17)
and UART (J14), the laptop, and a logic analyser if the lab has one.

## On the board

1. SW0 **down**. Run from Vitis, UART at 115200 8N1. This joins the link inside the FPGA, so a
   failure here is not the wiring. Expect `RESULT: PASS`.
2. Power off. Wire JA to JB pin for pin: 1-1, 2-2, 3-3, 4-4, 7-7, 8-8, 9-9, 10-10. **Not 6 or 12, which are 3.3 V.**
3. Power on, SW0 **up**, run again. LD7 lights: the link is now on the wires.
4. For the camera: pull the JA3-JB3 wire (data) while the fault list is scrolling. LD4 flashes as frames are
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
