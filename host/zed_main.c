/* SPDX-License-Identifier: Apache-2.0
 * ZedBoard: PS bit-bangs the chip's host port over EMIO GPIO. Standalone application on
 * build/zed/zed.xsa with pemu.c, noc_demo.c and this file. UART (J14) at 115200 8N1.
 * Registers are addressed directly, so no BSP driver is needed. */
#include "noc_demo.h"
#include "pemu.h"
#include <stdio.h>

#define REG(a)   (*(volatile uint32_t *)(a))
#define GPIO     0xE000A000u          /* EMIO is bank 2 */
#define DATA2    REG(GPIO + 0x048u)
#define DATA2_RO REG(GPIO + 0x068u)
#define DIRM2    REG(GPIO + 0x284u)
#define OEN2     REG(GPIO + 0x288u)
#define GT_LO    REG(0xF8F00200u)     /* global timer, CPU clock / 2 = 333 MHz */
#define GT_CTRL  REG(0xF8F00208u)

static uint32_t out = 0x2;
static void put(uint32_t v) { out = v; DATA2 = v; (void)DATA2_RO; }   /* read back: write has landed */
void pe_hal_pins(int sck, int csn, int mosi) { put((out & 8u) | (uint32_t)(sck | csn << 1 | mosi << 2)); }
int  pe_hal_miso(void) { return (int)(DATA2_RO >> 4 & 1u); }
void pe_hal_half(void) { uint32_t t = GT_LO; while (GT_LO - t < 40u) {} }    /* 120 ns = 6 chip clocks */
void pe_hal_reset(int active) { put((out & 7u) | (active ? 8u : 0u)); }

int main(void) {
    GT_CTRL |= 1u;
    DATA2 = out; DIRM2 = 0xFu; OEN2 = 0xFu;
    printf("\r\n--- protocol emulator joins miniNOC ---\r\n");
    for (unsigned round = 1, passed = 0;; round++) {     /* until the power goes off */
        printf("\r\n=== round %u, %u passed ===\r\n", round, passed);
        if (!noc_demo(1)) { passed++; continue; }
        printf("Link down. Trying again in a second.\r\n");
        fflush(stdout);
        for (uint32_t t = GT_LO; GT_LO - t < 333000000u;) {}
    }
}
