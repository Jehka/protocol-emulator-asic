; UART receive, 8N1. Each byte is pushed to the capture FIFO, timestamped.
.equ RX  1
.equ BIT 434
        dir RX 0
        wait RX high
next:   wait RX fall
        delay BIT//2
        ldc 7
bit:    delay BIT-2
        in RX lsb       ; middle of each data bit
        jmp djnz, bit
        push
        wait RX high    ; stop bit (or end of a break)
        jmp next
