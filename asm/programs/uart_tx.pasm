; UART transmit, 8N1, continuous. Each byte comes from the TX FIFO.
; Every bit is exactly BIT clocks; the stop bit is BIT + 1 or longer.
.equ TX  0
.equ BIT 434            ; 50 MHz / 115200
        set TX 1
        dir TX 1
next:   pull
        set TX 0        ; start bit
        delay BIT-2
        ldc 7
bit:    out TX lsb
        delay BIT-2
        jmp djnz, bit
        set TX 1        ; stop bit
        delay BIT-2
        jmp next
