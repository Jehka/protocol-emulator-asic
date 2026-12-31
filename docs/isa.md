# Instruction set v1

Two identical engines, A and B. Each has 64 instructions of 16 bits, a 16-byte TX FIFO, a
16-record capture FIFO, and this state: 8 output latches, 8 direction bits (1 = drive),
`osr` and `isr` (8-bit shift out / in), `cnt` (8-bit loop counter), a timeout flag.

## Timing

Every instruction takes **1 clock plus its own delay field**. Exceptions: `delay n` takes
exactly n clocks; `wait`, `pull` and `sync` take as long as whatever they wait for (at least 1).
`formal/engine` proves this for every program. Every pin output is delayed by the same one
clock, and every pin input by the same two, so an engine sees its own pin change 3 clocks
later. At 50 MHz a clock is 20 ns.

## Sharing the pins

Both engines see all 8 pins and can drive any of them. If both drive one pin, 0 wins, as on an
open-drain bus. That is how engine B injects a fault into a bus engine A is running: it can pull
a line low, but cannot force one high.

## Encoding

| 15:13 | Instruction | 12:0 |
|---|---|---|
| 0 | `set p v[, p v][, delay n]` | pinA[12:10] valA[9] pinB[8:6] valB[5] delay[4:0]. Both pins change on the same edge |
| 1 | `dir p v[, p v][, delay n]` | same fields, direction bits |
| 2 | `wait p low\|high\|fall\|rise[, timeout n]` | pin[12:10] mode[9:8] timeout[7:0] in units of 64 clocks, 0 = forever. Sets or clears the timeout flag, then continues |
| 3 | `delay n` | 1..8191 clocks |
| 4 | `out p msb\|lsb[, od][, side p v][, delay n]`, `in ...` | in[12] lsb[11] pin[10:8] side pin[7:5] side val[4] side enable[3] open-drain[2] delay[1:0] |
| 5 | `jmp [cond,] label` | cond[12:10] pin[9:7] target[5:0] |
| 6 | `cap` | push {pins, timestamp} to the capture FIFO |
| 7 | system | sub[12:10] imm[7:0]: 0 `halt`, 1 `pull`, 2 `push`, 3 `ldc n`, 4 `sync`, 5 `ldo n` |

Jump conditions 0 to 7: `always`, `djnz` (if cnt != 0, decrement and jump, so `ldc 7` gives 8 passes),
`timeout`, `txempty`, `high p`, `low p`, `bit` (last bit shifted in msb-first is 1), `txne`.
Code 0 with bit 7 set is `obit`: the next bit an `out msb` would send is 1.

- `out ... od`: writes direction instead of level. 0 drives low, 1 releases. Needs the output latch at 0.
- `push` and `cap` never stall. If the FIFO is full the record is dropped and a sticky flag is set.
- `sync` waits until the other engine is also at `sync`; both then continue on the same clock.
  It passes straight through if the other engine is not running.
- `halt` holds the pins. Running past word 63 halts too; it never wraps.

## Host interface

SPI mode 0, MSB first, SCK at most clk/8. CSn frames each command.

| First byte | Then | Effect |
|---|---|---|
| 01 | 1 byte | bit 0 start A, 1 start B, 2 stop A, 3 stop B, 4 clear pins, FIFOs, flags and timestamp. Clear overrides start, so send `1C`, then `01`, `02` or `03`. Bits 0 and 1 together start both on the same clock |
| 02 | addr, then hi, lo, ... | write program words, auto-increment. A is at 0 to 63, B at 64 to 127. Ignored while that engine runs |
| 03, 04 | bytes | queue TX bytes for A, B |
| 80 | read 2 | status of A, then B: run, timeout, capture overflow, TX overflow, capture ready, TX not empty, TX full, 1 |
| 81, 82 | read 5, repeat | capture record from A, B: {valid, 6'b0, kind}, data, timestamp[23:0]. kind 0 = `push` byte, 1 = `cap` pin snapshot |

Both engines share one timestamp, so their records can be compared directly.
The timestamp is 24 bits and wraps every 335 ms at 50 MHz.
