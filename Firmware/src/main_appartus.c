/*
 * main_appartus.c - AppartusOS C entry point
 *
 * Minimal C glue: initialises hardware then hands off to the ASM shell.
 * _os_main() never returns.
 *
 * Interrupt handlers are defined in appartus_shell.asm.
 */

#include "utils.h"
#include "jumptable.h"
#include "acia.h"
#include "picovga.h"

extern void __fastcall__ os_main(void);
extern void fio_init(void);     /* appartus_fileio.asm – init FD table */
extern void tick_start(void);

void main(void) {
    INTDI();
    init_vec();
    irq_init();
    acia_init();
    picovga_init();
    fio_init();     /* open FD 0/1/2 as CON (stdin/stdout/stderr) */
    tick_start();   /* enable VIA T1 tick and CPU IRQs */
    os_main();      /* defined in appartus_shell.asm – never returns */
}
