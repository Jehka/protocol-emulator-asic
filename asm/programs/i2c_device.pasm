; I2C device at address ADDR. Writes are pushed byte by byte. Reads are answered from
; the TX FIFO; while it is empty the device stretches the clock.
; Handles repeated START and STOP at any bit. Send the host `clear` first.
.equ SDA  0
.equ SCL  1
.equ NC   7
.equ ADDR 0x50
        dir SDA 0, SCL 0
idle:   wait SDA fall
        jmp low SCL, idle       ; only a fall while SCL is high is a START
start:  wait SCL low
        ldo ADDR*2
        ldc 6
abit:   wait SCL rise
        jmp obit, one
        jmp high SDA, idle      ; not our address
        jmp same
one:    jmp low SDA, idle
same:   out NC msb
        jmp djnz, abit
        wait SCL rise
        in SDA msb              ; 1 = read
        wait SCL fall
        dir SDA 1               ; ACK
        wait SCL fall
        dir SDA 0
        jmp bit, read
write:  ldc 7
wbit:   wait SCL high
        in SDA msb
hold:   jmp low SCL, wnext      ; watch SDA while SCL is high
        jmp bit, was1
        jmp high SDA, idle      ; it rose: STOP
        jmp hold
was1:   jmp low SDA, start      ; it fell: repeated START
        jmp hold
wnext:  jmp djnz, wbit
        push
        dir SDA 1               ; ACK
        wait SCL fall
        dir SDA 0
        jmp write
read:   dir SCL 1               ; stretch until there is a byte
        pull
        ldc 7
rbit:   out SDA msb, od
        dir SCL 0, delay 15     ; SDA settles before SCL is let go
        wait SCL high
        wait SCL fall
        jmp djnz, rbit
        dir SDA 0
        wait SCL rise
        in SDA msb
        wait SCL fall
        jmp bit, idle           ; NACK: the controller is done
        jmp read
