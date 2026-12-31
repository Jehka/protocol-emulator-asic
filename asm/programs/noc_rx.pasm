; Flit link receiver: the far end drives the clock, so here the chip is the device.
; Pushes the 10 bytes of a frame, then waits for the host's verdict: 80 = good,
; raise ACK; 00 = bad, stay silent and the far end sends it again. Not queueing a
; verdict holds the link, which is the flow control.
; The timeout keeps a lost clock edge from hanging the receiver: the frame then
; ends with the wrong bits, fails its CRC and is refused.
.equ FRM 4
.equ CK  5
.equ RD  6
.equ ACK 7
        set ACK 0
        dir ACK 1
next:   wait FRM fall
        set ACK 0
        ldc 9
byte:
        wait CK rise, timeout 2
        in RD msb
        wait CK rise, timeout 2
        in RD msb
        wait CK rise, timeout 2
        in RD msb
        wait CK rise, timeout 2
        in RD msb
        wait CK rise, timeout 2
        in RD msb
        wait CK rise, timeout 2
        in RD msb
        wait CK rise, timeout 2
        in RD msb
        wait CK rise, timeout 2
        in RD msb
        push
        jmp djnz, byte
        pull
        jmp obit, good
        jmp next
good:   set ACK 1
        jmp next
