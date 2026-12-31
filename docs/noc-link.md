# Flit link: the chip as an endpoint on a packet network

[miniNOC](https://github.com/Jehka/miniNOC) is the author's own 8-endpoint packet fabric. It has no
serial port, and nothing in this chip was designed for it. This link was invented after the
RTL was finished, and joins the two with two programs and no hardware change.

```
 host -- SPI --> chip: engine A runs noc_tx ==FRM,CK,D==> flit_link --> miniNOC endpoint 3
                                            <==ACK=======
                 chip: engine B runs noc_rx <==FRM,CK,D== flit_link <-- miniNOC endpoint 3
                                            ===ACK=======>
```

One frame carries one 64-bit flit, MSB first:

| Bits | Field |
|---|---|
| 79:75 | `10100` marker |
| 74 | sequence bit |
| 73, 72 | SOP, EOP |
| 71:8 | flit |
| 7:0 | CRC-8, polynomial 07, over the 72 bits above |

- FRM is low for the whole frame. Data changes when CK falls and is taken when it rises.
- The receiver raises ACK once it has checked the frame **and has room for the next one**, so
  acknowledgement is also flow control. It drops ACK when the next frame starts.
- A damaged frame gets silence. The sender times out and sends it again.
- If the ACK itself is lost, the repeat carries the same sequence bit. The receiver
  acknowledges it again and does not deliver it twice.

The host builds and checks the CRC (`asm/noclink.py`). The chip does the wire timing, the
handshake and the timeouts. `test/noc/flit_link.sv` is the far end, in the fabric's clock domain.

At 50 MHz a frame takes 13.6 us, or about 4.7 Mbit/s of flit payload before the handshake.
The host port is usually the slower part.

## Tests

`python3 test/noc/run.py` runs the chip against the complete miniNOC RTL, chip at 50 MHz and
fabric at 70 MHz: memory write and read-back, the fabric's own error reply, traffic both ways
with another endpoint, a damaged frame, and a lost ACK. All five also pass with the chip
replaced by its pre-layout gate netlist.

## Fault campaign

Engine A sends one-flit packets while engine B (`fault_line_low.pasm`) pulls one wire low at a chosen
moment. 1,008 faults: data and clock wires at all 80 bit positions with 2 offsets and 3 widths, and
the last 6 bit positions for FRM. Another endpoint on the fabric reports what really arrived.

| Wire | Faults | Harmless | Refused, resent, delivered | Wrong data delivered | Lost |
|---|---|---|---|---|---|
| D | 480 | 380 | 100 | 0 | 0 |
| CK | 480 | 373 | 107 | 0 | 0 |
| FRM | 48 | 48 | 0 | 0 | 0 |

`link_model.py` predicts each outcome from the documents alone, without the RTL. It agreed on all 1,008.

**Control.** With the far end's checks switched off, 122 of 504 faults did damage: 37 packets
arrived wrong and 85 vanished. Two of the 37 were hit by the fault before them, which had erased an
end-of-packet flag, so the fabric joined two packets. A result of zero damage is only worth
reporting because this run is not zero.

**What this does not show.** One fault per packet, always pulling low, in simulation. A fault can only
clear a data bit that was 1. ACK wires were not attacked in the campaign.

Rerun: `python3 test/noc/run.py campaign`, then `python3 test/noc/report.py`. It takes about 15 minutes
on two cores with `SHARD=0/2` and `SHARD=1/2`.
