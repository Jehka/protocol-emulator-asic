; Fault injector for the second engine, for any framed and clocked link. Waits for
; a frame, counts EDGE+1 rising clocks, waits LATE clocks more, then holds LINE
; low for WIDTH clocks. One fault per start. The CAP marks when it began.
.equ FRM   0
.equ CK    1
.equ LINE  2
.equ EDGE  0
.equ LATE  1
.equ WIDTH 1
        set LINE 0
        wait FRM fall
        ldc EDGE
count:  wait CK rise
        jmp djnz, count
        delay LATE
        dir LINE 1
        delay WIDTH
        dir LINE 0
        cap
        halt
