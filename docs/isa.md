# Instruction set v0

32 instructions of 16 bits. State: 8 output latches, 8 direction bits (1 = drive),
`osr` and `isr` (8-bit shift out / in), `cnt` (8-bit loop counter), a timeout flag.

## Timing

Every instruction takes **1 clock plus its own delay field**. Exceptions: `delay n` takes
exactly n clocks; `wait` and `pull` take as long as the outside world does (at least 1).
Pin outputs are registered. Pin inputs pass a two-flop synchroniser, so the engine sees
them 2 clocks late, always. At 50 MHz a clock is 20 ns.

## Encoding

| 15:13 | Instruction | 12:0 |
|---|---|---|
| 0 | `set p v[, p v][, delay n]` | pinA[12:10] valA[9] pinB[8:6] valB[5] delay[4:0]. Both pins change on the same edge |
| 1 | `dir p v[, p v][, delay n]` | same fields, direction bits |
| 2 | `wait p low\|high\|fall\|rise[, timeout n]` | pin[12:10] mode[9:8] timeout[7:0] in units of 64 clocks, 0 = forever. Sets or clears the timeout flag, then continues |
| 3 | `delay n` | 1..8191 clocks |
| 4 | `out p msb\|lsb[, od][, side p v][, delay n]`, `in ...` | in[12] lsb[11] pin[10:8] side pin[7:5] side val[4] side enable[3] open-drain[2] delay[1:0] |
| 5 | `jmp [cond,] label` | cond[12:10] pin[9:7] target[4:0] |
| 6 | `cap` | push {pins, timestamp} to the capture FIFO |
| 7 | system | sub[12:10] imm[7:0]: 0 `halt`, 1 `pull`, 2 `push`, 3 `ldc n`, 4 `sync` (reserved, no-op), 5 `ldo n` |

Jump conditions: `always`, `djnz` (if cnt != 0, decrement and jump, so `ldc 7` gives 8 passes),
`timeout`, `txempty`, `high p`, `low p`, `bit` (last bit shifted in msb-first is 1), `txne`.

- `out ... od`: writes direction instead of level. 0 drives low, 1 releases. Needs the output latch at 0.
- `push` and `cap` never stall. If the FIFO is full the record is dropped and a sticky flag is set.
- `halt` holds the pins. Running past word 31 halts too; it never wraps.

## Host interface

SPI mode 0, MSB first, SCK at most clk/8. CSn frames each command.

| First byte | Then | Effect |
|---|---|---|
| 01 | 1 byte | bit 0: 1 = start at word 0, 0 = stop. Bit 1: clear pins, FIFOs, flags, timestamp. Clear overrides start, so send 02 then 01 |
| 02 | addr, then hi, lo, ... | write program words, auto-increment. Ignored while running |
| 03 | bytes | queue TX bytes (8 deep) |
| 80 | read 1 | status: run, timeout, capture overflow, TX overflow, capture ready, TX not empty, TX full, 1 |
| 81 | read 5, repeat | capture record: {valid, 6'b0, kind}, data, timestamp[23:0]. kind 0 = `push` byte, 1 = `cap` pin snapshot |

The timestamp is 24 bits and wraps every 335 ms at 50 MHz.
