; Fault injector for the second engine. Watches an I2C bus and forces SDA low
; during bit BIT (0 = first on the wire) of byte BYTE, turning a 1 into a 0.
; Records the pins at injection and at the ACK that follows, so the capture shows
; whether the target noticed.
.equ SCL  1
.equ SDA  0
.equ BYTE 1
.equ BIT  0
        wait SDA fall           ; START
        ldc 9*(BYTE-1)+BIT
count:  wait SCL fall           ; the fall that opens each bit
        jmp djnz, count
        dir SDA 1
        cap
        wait SCL rise
        wait SCL fall
        dir SDA 0
        ldc 7-BIT
rest:   wait SCL rise
        jmp djnz, rest
        cap                     ; SDA here: 0 = acknowledged, 1 = refused
        halt
