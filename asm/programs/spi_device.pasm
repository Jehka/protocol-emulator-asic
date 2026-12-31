; SPI device, mode 0, MSB first, full duplex: the other side owns CS and SCK.
; Replies with TX FIFO bytes, or FF if none are queued. Pushes every byte received.
; Starting a byte takes one reply byte, so the one fetched after the last full byte of
; a transfer is dropped. SCK high and low must each last at least 10 clocks.
.equ MISO 0
.equ MOSI 1
.equ SCK  2
.equ CS   3
idle:   dir MISO 0
        wait CS low
byte:   jmp txempty, none
        pull
        jmp go
none:   ldo 0xFF
go:     ldc 7
bit:    out MISO msb
        dir MISO 1
poll:   jmp high CS, idle
        jmp low SCK, poll
        in MOSI msb
        wait SCK fall
        jmp djnz, bit
        push
        jmp byte
