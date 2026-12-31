; Flit link transmitter: sends one 10-byte frame, then waits for the far end to
; raise ACK. Frame format and rules: docs/noc-link.md. asm/noclink.py builds frames.
; Silence means the frame was lost or rejected. The CAP after each frame shows
; which (ACK pin high or low) and the host decides whether to send it again.
; 8 clocks per bit: 6.25 Mbit/s at 50 MHz.
.equ FRM 0              ; low during a frame
.equ CK  1
.equ TD  2
.equ ACK 3
.equ TMO 32             ; x64 clocks
        set FRM 1, CK 0
        dir FRM 1, CK 1
        dir TD 1
next:   pull
        ldc 9
        set FRM 0, delay 7
byte:
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        out TD msb, side CK 0, delay 3
        set CK 1, delay 3
        jmp djnz, more
        set CK 0, delay 7
        set FRM 1
        wait ACK high, timeout TMO
        cap
        jmp next
more:   pull
        jmp byte
