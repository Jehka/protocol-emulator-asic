/* SPDX-License-Identifier: Apache-2.0
 * Host driver for the protocol emulator, plain C99, no allocation.
 * To port it, supply the four pe_hal_ functions. Commands: docs/isa.md */
#ifndef PEMU_H
#define PEMU_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Board layer. Each half SCK period must last at least 4 chip clocks. */
void pe_hal_pins(int sck, int csn, int mosi);
int  pe_hal_miso(void);
void pe_hal_half(void);            /* wait half an SCK period */
void pe_hal_reset(int active);

enum { PE_A = 0, PE_B = 1 };
enum { PE_RUN = 0x80, PE_TIMEOUT = 0x40, PE_CAPOVF = 0x20, PE_TXOVF = 0x10, PE_CAP = 0x08, PE_TX = 0x04, PE_TXFULL = 0x02 };
typedef struct { bool snapshot; uint8_t data; uint32_t time; } pe_record;

bool pe_init(void);                                  /* reset; false if the chip does not answer */
void pe_clear(void);                                 /* stop both engines, clear pins and FIFOs */
void pe_start(int mask);                             /* bit 0 = A, bit 1 = B */
void pe_stop(int mask);
void pe_load(int eng, const uint16_t *w, size_t n);  /* engine must be stopped */
void pe_poke(int eng, int addr, uint16_t w);
void pe_send(int eng, const uint8_t *d, size_t n);   /* at most 16 bytes fit */
uint8_t pe_status(int eng);
bool pe_capture(int eng, pe_record *r);              /* false if empty */

/* Flit link to miniNOC: docs/noc-link.md. A runs noc_tx, B runs noc_rx. */
typedef struct { uint8_t tseq, rseq; uint32_t resent, refused; } nl_link;
enum { NL_DATA = 0, NL_RD = 1, NL_RD_RESP = 2, NL_WR = 3, NL_WR_RESP = 4, NL_ERR = 15, NL_MEM = 8 };
uint8_t  nl_crc8(const uint8_t *d, size_t n);
uint64_t nl_header(int type, int dst, int len, int tag);
void nl_rx_on(void);                                 /* (re)start the receiver on engine B */
bool nl_send(nl_link *l, uint64_t w, bool sop, bool eop);
int  nl_recv(nl_link *l, uint64_t *w, int max);      /* words received, or -1 */
#endif
