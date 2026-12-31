/* SPDX-License-Identifier: Apache-2.0 */
#include "pemu.h"
#include "programs.h"

#define N(a) (sizeof(a) / sizeof((a)[0]))
#define POLLS 20000

static void begin(void) { pe_hal_pins(0, 0, 0); pe_hal_half(); }
static void end(void)   { pe_hal_pins(0, 0, 0); pe_hal_half(); pe_hal_pins(0, 1, 0); pe_hal_half(); }

static uint8_t byte(uint8_t out) {
    uint8_t in = 0;
    for (int i = 7; i >= 0; i--) {
        int b = out >> i & 1;
        pe_hal_pins(0, 0, b); pe_hal_half();
        in = (uint8_t)(in << 1 | pe_hal_miso());
        pe_hal_pins(1, 0, b); pe_hal_half();
    }
    return in;
}
static void cmd2(uint8_t a, uint8_t b) { begin(); byte(a); byte(b); end(); }

void pe_clear(void)      { cmd2(0x01, 0x1C); }
void pe_start(int mask)  { cmd2(0x01, (uint8_t)(mask & 3)); }
void pe_stop(int mask)   { cmd2(0x01, (uint8_t)((mask & 3) << 2)); }

bool pe_init(void) {
    pe_hal_pins(0, 1, 0);
    pe_hal_reset(1);
    for (int i = 0; i < 16; i++) pe_hal_half();
    pe_hal_reset(0);
    for (int i = 0; i < 16; i++) pe_hal_half();
    pe_clear();
    return pe_status(PE_A) == 0x01 && pe_status(PE_B) == 0x01;
}
void pe_load(int eng, const uint16_t *w, size_t n) {
    begin(); byte(0x02); byte((uint8_t)(eng ? 64 : 0));
    for (size_t i = 0; i < n; i++) { byte((uint8_t)(w[i] >> 8)); byte((uint8_t)w[i]); }
    end();
}
void pe_poke(int eng, int addr, uint16_t w) {
    begin(); byte(0x02); byte((uint8_t)((eng ? 64 : 0) + addr)); byte((uint8_t)(w >> 8)); byte((uint8_t)w); end();
}
void pe_send(int eng, const uint8_t *d, size_t n) {
    begin(); byte((uint8_t)(0x03 + eng)); while (n--) byte(*d++); end();
}
uint8_t pe_status(int eng) {
    begin(); byte(0x80); uint8_t a = byte(0), b = byte(0); end();
    return eng ? b : a;
}
bool pe_capture(int eng, pe_record *r) {
    uint8_t v[5];
    begin(); byte((uint8_t)(0x81 + eng)); for (int i = 0; i < 5; i++) v[i] = byte(0); end();
    r->snapshot = v[0] & 1; r->data = v[1];
    r->time = (uint32_t)v[2] << 16 | (uint32_t)v[3] << 8 | v[4];
    return v[0] >> 7;
}

/* ------------------------------------------------------------ flit link */
uint8_t nl_crc8(const uint8_t *d, size_t n) {
    uint8_t c = 0;
    while (n--) {
        c ^= *d++;
        for (int i = 0; i < 8; i++) c = (uint8_t)(c & 0x80 ? c << 1 ^ 0x07 : c << 1);
    }
    return c;
}
uint64_t nl_header(int type, int dst, int len, int tag) {
    return (uint64_t)type << 60 | (uint64_t)dst << 52 | (uint64_t)len << 36 | (uint64_t)tag << 28;
}
void nl_rx_on(void) {
    pe_record r;
    pe_stop(2);
    while (pe_capture(PE_B, &r)) {}
    pe_load(PE_B, prog_noc_rx, N(prog_noc_rx));
    pe_start(2);
}
bool nl_send(nl_link *l, uint64_t w, bool sop, bool eop) {
    uint8_t f[10];
    f[0] = (uint8_t)(0xA0 | l->tseq << 2 | sop << 1 | eop);
    for (int i = 0; i < 8; i++) f[1 + i] = (uint8_t)(w >> (56 - 8 * i));
    f[9] = nl_crc8(f, 9);
    for (int t = 0; t < 8; t++) {
        pe_record r = {0};
        int p = 0;
        pe_send(PE_A, f, 10);
        while (!pe_capture(PE_A, &r)) if (++p > POLLS) return false;
        if (r.data & 0x08) { l->tseq ^= 1; return true; }       /* ACK pin was high */
        l->resent++;
    }
    return false;
}
int nl_recv(nl_link *l, uint64_t *w, int max) {
    uint8_t f[10];
    int n = 0, got = 0;
    pe_record r;
    for (int p = 0; p < POLLS; p++) {
        if (!pe_capture(PE_B, &r)) continue;
        p = 0;
        f[got++] = r.data;
        if (got < 10) continue;
        got = 0;
        bool ok = nl_crc8(f, 9) == f[9] && (f[0] & 0xF8) == 0xA0;
        uint8_t verdict = ok ? 0x80 : 0x00;
        pe_send(PE_B, &verdict, 1);
        if (!ok) { l->refused++; continue; }
        if ((f[0] >> 2 & 1) != l->rseq) continue;                 /* repeat of one we have */
        l->rseq ^= 1;
        uint64_t v = 0;
        for (int i = 1; i < 9; i++) v = v << 8 | f[i];
        if (n < max) w[n] = v;
        n++;
        if (f[0] & 1) return n;
    }
    return -1;
}
