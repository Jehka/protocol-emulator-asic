// SPDX-License-Identifier: Apache-2.0
// Runs the real C host (host/*.c) against the real RTL (zed_core), with two unrelated
// clocks. ./run.sh [step] [pins] [ms]   step: use every step-th fault. pins: link on the
// Pmods. ms: pull the data wire out at that time.
#include "Vzed_core.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
extern "C" {
#include "noc_demo.h"
#include "pemu.h"
}
static Vzed_core *t;
static double now, next_c, next_n, cut_at = 1e18;
static void settle() {
    // eight wires between the connectors, with the pulls set in zed.xdc
    for (int k = 0; k < 2; k++) {
        t->eval();
        unsigned drv = t->ja_oe | t->jb_oe, v = 0x01;
        if (t->ja_oe & t->jb_oe) { printf("CONTENTION %02x\n", t->ja_oe & t->jb_oe); exit(2); }
        v = (v & ~drv) | (t->ja_o & t->ja_oe) | (t->jb_o & t->jb_oe);
        t->ja_i = t->jb_i = (uint8_t)v;
        if (now > cut_at) t->jb_i &= (uint8_t)~4;      // data wire pulled out: JB3 falls to its pull-down
    }
    t->eval();
}
static void run(double ns) {
    double end = now + ns;
    while (true) {
        double n = next_c < next_n ? next_c : next_n;
        if (n > end) break;
        now = n;
        if (next_c == n) { t->clk_chip = !t->clk_chip; next_c += 10.0; }
        if (next_n == n) { t->clk_noc = !t->clk_noc; next_n += 7.143; }
        settle();
    }
    now = end;
}
extern "C" void pe_hal_pins(int sck, int csn, int mosi) { t->host_sck = sck; t->host_csn = csn; t->host_mosi = mosi; }
extern "C" int pe_hal_miso(void) { return t->host_miso; }
extern "C" void pe_hal_half(void) { run(100.0); }
extern "C" void pe_hal_reset(int a) { t->host_rst = a; }
int main(int argc, char **argv) {
    t = new Vzed_core;
    next_c = 10.0; next_n = 3.0;
    t->use_pins_i = argc > 2;
    if (argc > 3) cut_at = atof(argv[3]) * 1e6;
    int bad = noc_demo(argc > 1 ? atoi(argv[1]) : 40);
    printf("LEDs %02x, simulated %.1f ms\n", t->led, now / 1e6);
    if (t->led & 0x40) { printf("the fabric saw a malformed packet\n"); bad = 1; }
    delete t;
    return bad;
}
