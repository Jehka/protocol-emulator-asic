; SPI master, mode 0, MSB first, full duplex. SCK period = 2*HALF clocks.
; Queue the bytes first: CS stays low until the TX FIFO runs dry.
.equ MISO 0
.equ MOSI 1
.equ SCK  2
.equ CS   3
.equ HALF 25            ; 1 MHz at 50 MHz
        set CS 1, SCK 0
        dir CS 1, SCK 1
        dir MOSI 1
        set CS 0
next:   pull
        ldc 7
bit:    out MOSI msb, side SCK 0
        delay HALF-1
        in MISO msb, side SCK 1
        delay HALF-2
        jmp djnz, bit
        push
        jmp txne, next
        set SCK 0
        delay HALF
        set CS 1
        halt
