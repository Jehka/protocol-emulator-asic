; Fault injector for the second engine. Watches an I2C bus, and after the ACK of
; byte number BYTE holds SCL low for HOLD clocks. Records three timestamps:
; injection, release, and the moment SCL really goes high.
.equ SCL  1
.equ SDA  0
.equ BYTE 3
.equ HOLD 5000          ; 100 us at 50 MHz
        wait SDA fall           ; START
        ldc 9*BYTE-1
count:  wait SCL rise
        jmp djnz, count
        wait SCL fall           ; end of that ACK
        dir SCL 1
        cap
        delay HOLD
        dir SCL 0
        cap
        wait SCL high
        cap
        halt
