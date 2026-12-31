## How it works

A small processor whose instructions act on pins with cycle-exact timing. The chip contains no
UART, SPI or I2C logic: each protocol is a program of at most 32 instructions, loaded over a host
SPI port. Received bytes and pin snapshots go to a capture FIFO with a 24-bit timestamp, so the
host can see what a target did and exactly when. The instruction set is in [isa.md](isa.md).

## How to test

1. Assemble a program: `python3 asm/protoasm.py asm/programs/uart_tx.pasm`
2. Over the host SPI port send `01 02` (clear), `02 00 <words>` (load), `03 <bytes>` (queue data), `01 01` (start).
3. Read results with `81`.

`test/test.py` does exactly this for all four example programs.

## External hardware

None for UART loopback. I2C needs pull-ups on SDA and SCL.
