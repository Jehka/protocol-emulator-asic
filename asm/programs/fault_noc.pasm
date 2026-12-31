; fault_line_low for the flit link, run by the engine that is normally the receiver.
; Holds the link's return ACK low, so the far end keeps anything it is sending until
; noc_rx is loaded again. The host rewrites EDGE, LATE and WIDTH in words 3, 6 and 8.
.equ FRM   0
.equ CK    1
.equ RACK  7
.equ LINE  2
.equ EDGE  0
.equ LATE  1
.equ WIDTH 1
        set LINE 0, RACK 0
        dir RACK 1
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
