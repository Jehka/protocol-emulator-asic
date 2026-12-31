// SPDX-License-Identifier: Apache-2.0
// Runs the real C host (host/*.c) against the real RTL (zed_core), with two unrelated
// clocks. ./run.sh [step] [pins] [ms]   step: use every step-th fault. pins: link on the
// Pmods. ms: pull the data wire out at that time. With "flip" in place of pins, no wires are
// fitted: the link starts inside the FPGA and SW0 goes up at that time, which cuts it.
// Then SW0 goes down again and a second round has to pass, as on the board.
#include "Vzed_core.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
extern "C" {
#include "noc_demo.h"
#include "pemu.h"
}
static Vzed_core *t;
static double now, next_c, next_n, cut_at = 1e18;
static bool flip;
static void settle() {
    if (flip) {                                        // bare connectors, each pin on its own pull
        t->use_pins_i = now > cut_at;
        for (int k = 0; k < 2; k++) {
            t->eval();
            t->ja_i = (uint8_t)((0x01 & ~t->ja_oe) | (t->ja_o & t->ja_oe));
            t->jb_i = (uint8_t)((0x01 & ~t->jb_oe) | (t->jb_o & t->jb_oe));
        }
        t->eval();
        return;
    }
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
    flip = argc > 2 && !strcmp(argv[2], "flip");
    t->use_pins_i = argc > 2 && !flip;
    if (argc > 3) cut_at = atof(argv[3]) * 1e6;
    int bad = noc_demo(argc > 1 ? atoi(argv[1]) : 40);
    if (flip) {
        if (!bad) { printf("the cut was not noticed\n"); return 1; }
        if (t->led & 0x40) { printf("the fabric saw a malformed packet\n"); return 1; }
        cut_at = 1e18;
        printf("--- SW0 down again ---\n");
        bad = noc_demo(argc > 1 ? atoi(argv[1]) : 40);
    }
    printf("LEDs %02x, simulated %.1f ms\n", t->led, now / 1e6);
    if (t->led & 0x40) { printf("the fabric saw a malformed packet\n"); bad = 1; }
    delete t;
    return bad;
}
