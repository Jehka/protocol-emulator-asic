; I2C master, open drain, with clock stretching and repeated START.
; Q = quarter bit. Send the host `clear` first: open drain needs the output
; latches at 0, and direction then does all the driving.
;
; The TX FIFO alternates data, control, data, control, ...
;   data     the byte to send. To read, send FF: SDA is released and the target drives.
;   control  what follows it:
;     00  target acknowledges, then another byte   (a write, or an address)
;     80  we acknowledge, then another byte        (a read that continues)
;     20  target acknowledges, then repeated START
;     40  STOP
; A NACK where the target should acknowledge ends in STOP. If the FIFO runs dry the
; engine waits with SCL low, which the bus sees as stretching.
; Each byte seen on the wire is pushed, then a CAP of the pins at its ACK.
.equ SDA 0
.equ SCL 1
.equ NC  7              ; never driven: lets us shift osr without touching the bus
.equ Q   125            ; just under 100 kHz at 50 MHz
.equ TMO 255            ; stretch limit, x64 clocks
        dir SDA 1               ; START
        delay 2*Q
        dir SCL 1, delay 31     ; the 31 gives SDA hold time after SCL falls
byte:   pull
        ldc 7
bit:    out SDA msb, od
        delay 2*Q
        dir SCL 0
        wait SCL high, timeout TMO
        jmp timeout, stop
        delay Q
        in SDA msb
        delay Q
        dir SCL 1, delay 31
        jmp djnz, bit
        push
        pull                    ; control
        dir SDA 0
        jmp obit, ack
        jmp clk
ack:    dir SDA 1
clk:    delay 2*Q
        dir SCL 0
        wait SCL high, timeout TMO
        jmp timeout, stop
        delay 2*Q
        in SDA msb              ; isr[0] = 1 means NACK
        cap
        dir SCL 1, delay 31
        jmp obit, byte          ; we acknowledged: carry on reading
        out NC msb
        jmp obit, stop
        jmp bit, stop           ; NACK
        out NC msb
        jmp obit, again
        jmp byte
again:  dir SDA 0
        delay 2*Q
        dir SCL 0
        wait SCL high, timeout TMO
        delay 2*Q
        dir SDA 1               ; repeated START
        delay 2*Q
        dir SCL 1, delay 31
        jmp byte
stop:   dir SDA 1, SCL 1
        delay 2*Q
        dir SCL 0
        wait SCL high, timeout TMO
        delay 2*Q
        dir SDA 0               ; STOP
        halt
