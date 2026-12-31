; JTAG master. The host supplies TMS and TDI for every clock, so any TAP
; sequence can be sent: asm/jtag.py builds them.
; Each TX byte is 4 TCK cycles: TMS TDI TMS TDI ... first cycle in the top bits.
; Send an even number of bytes. Every 2 bytes (8 cycles) push one byte of TDO,
; first bit in bit 0. TCK period = 2*HALF clocks. TMS and TDI change just after
; TCK falls and TDO is sampled as TCK rises, as IEEE 1149.1 expects.
.equ TCK 0
.equ TMS 1
.equ TDI 2
.equ TDO 3
.equ HALF 25            ; 1 MHz at 50 MHz
        set TCK 0, TMS 1
        dir TCK 1, TMS 1
        dir TDI 1
next:   pull
        ldc 3
a:      out TMS msb, side TCK 0
        out TDI msb
        delay HALF-2
        in TDO lsb, side TCK 1
        delay HALF-2
        jmp djnz, a
        pull
        ldc 3
b:      out TMS msb, side TCK 0
        out TDI msb
        delay HALF-2
        in TDO lsb, side TCK 1
        delay HALF-2
        jmp djnz, b
        push
        jmp next
