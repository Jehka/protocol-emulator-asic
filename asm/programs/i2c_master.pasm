; I2C master, open drain, with clock stretching. Q = quarter bit.
; Write: queue addr<<1, then the data bytes. Stops early on a NACK.
; Read one byte: queue addr<<1|1, then 0xFF (releases SDA while the target
; drives). Our released ACK bit is the NACK that ends the read.
; Open drain needs the output latches at 0: send the host `clear` first (loading
; a program always should). Direction then does all the driving.
; Every byte on the wire is pushed, followed by a CAP of the pins at its ACK.
.equ SDA 0
.equ SCL 1
.equ Q   125            ; just under 100 kHz at 50 MHz
.equ TMO 255            ; stretch limit, x64 clocks
        dir SDA 1               ; START
        delay 2*Q
        dir SCL 1, delay 31     ; the 31 gives SDA hold time after SCL falls
next:   pull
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
        dir SDA 0               ; release for ACK
        delay 2*Q
        dir SCL 0
        wait SCL high, timeout TMO
        delay 2*Q
        in SDA msb              ; isr[0] = 1 means NACK
        cap
        dir SCL 1, delay 31
        jmp bit, stop
        jmp txne, next
stop:   dir SDA 1, SCL 1        ; SCL is low here unless a stretch timed out
        delay 2*Q
        dir SCL 0
        wait SCL high, timeout TMO      ; the target may still be stretching
        delay 2*Q
        dir SDA 0               ; STOP. Word 31: running off the end halts.
