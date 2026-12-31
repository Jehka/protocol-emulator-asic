/* SPDX-License-Identifier: Apache-2.0
 * The demo: join miniNOC as endpoint 3, use its memory, then attack our own link and
 * show that nothing wrong gets through. Prints to stdout. */
#include "noc_demo.h"
#include "pemu.h"
#include "programs.h"
#include <stdio.h>
#include <string.h>

#define N(a) (sizeof(a) / sizeof((a)[0]))
static nl_link lk;
static uint32_t rng = 0x2027;
static uint32_t rnd(void) { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }

static void hex(uint64_t v) { printf("%08lx%08lx", (unsigned long)(v >> 32), (unsigned long)(v & 0xFFFFFFFFu)); }
static bool packet(int type, int tag, const uint64_t *w, int n) {
    if (!nl_send(&lk, nl_header(type, NL_MEM, n, tag), true, n == 0)) return false;
    for (int i = 0; i < n; i++) if (!nl_send(&lk, w[i], false, i == n - 1)) return false;
    return true;
}
static bool reply(int type, int tag, uint64_t *w, int n) {
    int k = nl_recv(&lk, w, 8);
    return k == n && (int)(w[0] >> 60) == type && (int)(w[0] >> 28 & 0xFF) == tag;
}

static int hello(void) {
    uint64_t q[5] = {0x40, 0x4A65686B61204E6FULL, 0x0123456789ABCDEFULL, rnd(), ~0ULL}, r[8];
    printf("write 4 words at 0x40 ... ");
    if (!packet(NL_WR, 1, q, 5) || !reply(NL_WR_RESP, 1, r, 1)) { printf("FAILED\n"); return 1; }
    printf("acknowledged by endpoint %d\nread them back ...\n", (int)(r[0] >> 56 & 15));
    uint64_t a[2] = {0x40, 4};
    if (!packet(NL_RD, 2, a, 2) || !reply(NL_RD_RESP, 2, r, 5)) { printf("FAILED\n"); return 1; }
    int bad = memcmp(r + 1, q + 1, 32) != 0;
    for (int i = 1; i < 5; i++) { printf("  "); hex(r[i]); printf("\n"); }
    printf("%s\n", bad ? "MISMATCH" : "match");
    uint64_t u[2] = {0x41, 1};
    if (!packet(NL_RD, 3, u, 2) || nl_recv(&lk, r, 8) != 1) { printf("FAILED\n"); return 1; }
    printf("misaligned read: fabric answers type %d, error %d (expect 15, 3)\n", (int)(r[0] >> 60), (int)(r[0] >> 24 & 15));
    return bad || r[0] >> 60 != NL_ERR || (r[0] >> 24 & 15) != 3;
}

/* One fault in the data flit of a memory write, then read the memory to see what landed. */
static int campaign(int step) {
    static const uint8_t late[] = {1, 4}, width[] = {1, 3, 7};
    static const char *const cls[] = {"harmless", "recovered", "CORRUPTED", "FAILED"};
    unsigned count[2][4] = {{0}}, k = 0, ran = 0, unfired = 0;
    for (int line = 0; line < 2; line++)
        for (int edge = 0; edge < 80; edge++)
            for (int l = 0; l < 2; l++)
                for (int w = 0; w < 3; w++, k++) {
                    if (k % (unsigned)step) continue;
                    uint64_t v = (uint64_t)rnd() << 32 | rnd(), r[8], q[2] = {0x80, 1};
                    pe_record rec;
                    pe_stop(2);
                    while (pe_capture(PE_B, &rec)) {}
                    pe_load(PE_B, line ? prog_fault_noc_ck : prog_fault_noc, N(prog_fault_noc));
                    pe_poke(PE_B, 3, (uint16_t)(0xEC00 | edge));          /* ldc   */
                    pe_poke(PE_B, 6, (uint16_t)(0x6000 | late[l]));       /* delay */
                    pe_poke(PE_B, 8, (uint16_t)(0x6000 | width[w]));      /* delay */
                    int tag = (int)(k & 0xFF), c = 3;
                    bool ok = nl_send(&lk, nl_header(NL_WR, NL_MEM, 2, tag), true, false) && nl_send(&lk, 0x80, false, false);
                    pe_start(2);
                    uint32_t before = lk.resent;
                    ok = ok && nl_send(&lk, v, false, true);
                    bool again = lk.resent != before;
                    if (!pe_capture(PE_B, &rec)) unfired++;
                    nl_rx_on();
                    if (ok && reply(NL_WR_RESP, tag, r, 1) && packet(NL_RD, tag, q, 2) && reply(NL_RD_RESP, tag, r, 2))
                        c = r[1] != v ? 2 : again ? 1 : 0;
                    count[line][c]++; ran++;
                    printf("F,%s,%d,%d,%d,%s\n", line ? "CK" : "D", edge, late[l], width[w], cls[c]);
                    if (c == 3) { printf("link lost, stopping\n"); return 1; }
                }
    printf("\n%u faults\n        harmless  recovered  corrupted  failed\n", ran);
    for (int i = 0; i < 2; i++)
        printf("  %-4s %9u %10u %10u %7u\n", i ? "CK" : "D", count[i][0], count[i][1], count[i][2], count[i][3]);
    if (unfired) printf("  %u faults did not fire\n", unfired);
    return count[0][2] + count[1][2] + count[0][3] + count[1][3] + unfired != 0;
}

int noc_demo(int step) {
    memset(&lk, 0, sizeof lk);
    if (!pe_init()) { printf("chip does not answer\n"); return 1; }
    printf("chip answers\n");
    pe_load(PE_A, prog_noc_tx, N(prog_noc_tx));
    pe_start(1);
    nl_rx_on();
    if (hello()) return 1;
    int bad = campaign(step);
    printf("%s\n", bad ? "RESULT: FAIL" : "RESULT: PASS, no wrong data reached the memory");
    return bad;
}
