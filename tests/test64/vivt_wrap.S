/* vivt_wrap.S -- an L1 line must not outlive its translation, even when the TLB entry's
 * epoch comes back to the value the line was bound with (vivt_key.sv wrap + sweep).
 *
 * For N TLB writes, N = 1, 2, 4, 8, 1024, 2048 (a wrap for 0- to 3-bit and 10-bit epochs):
 *   1. entry 5: VA -> page A; load and call through VA until both L1s hit on it
 *   2. N-1 writes of entry 5 with other valid translations (each bumps the epoch)
 *   3. entry 5: VA -> page B; the load and the call must see page B
 * Without the bump N=1 fails; without the sweep the N that wraps fails.
 * Two rounds: VA in kseg2 (instruction fetch there is uncached: each fill is used once, and
 * must not need a key) and in kuseg (cached in both L1s).
 * Prints one letter per N (a-f kseg2, g-l kuseg), then 'P', or 'D' (stale data) / 'I' (stale
 * instruction) and the failing N's letter.  Run: ooo_core -c 1 -f vivt_wrap.elf
 */
#include "sim.h"
#define VA_K2 0xc0100000
#define VA_KU 0x00400000
#define VA2   0x00800000
#define PA_A  0x00100000
#define PA_B  0x00110000
#define PA_X  0x00120000
#define LO(pa) ((((pa) >> 12) << 6) | 0x1f)	/* C=3 (cached) D V G */
    .set mips3
    .set noreorder
    .set noat

    .macro PUTC reg
8:  mfc0  $k0, $7
    andi  $k0, $k0, 1
    bne   $k0, $zero, 8b
    nop
    mtc0  \reg, $7
    .endm

    /* entry 5 := va -> (lo0 = reg, lo1 = reg + one page) */
    .macro MAP va lo
    mtc0  \va, $10
    mtc0  \lo, $2
    addiu $k1, \lo, 0x40
    mtc0  $k1, $3
    tlbwi
    .endm

    .text
    .globl main
    .type  main, @function
main:
    move  $s7, $ra
    /* data word 0 and a two-instruction function at +0x80, written uncached */
    li    $t0, 0xa0000000 + PA_A
    li    $t1, 0xa0000000 + PA_B
    li    $t2, 0xaaaa
    li    $t3, 0xbbbb
    sw    $t2, 0($t0)
    sw    $t3, 0($t1)
    li    $t4, 0x03e00008		/* jr ra */
    sw    $t4, 0x80($t0)
    sw    $t4, 0x80($t1)
    li    $t4, 0x3402aaaa		/* ori v0, zero, 0xaaaa */
    sw    $t4, 0x84($t0)
    li    $t4, 0x3402bbbb
    sw    $t4, 0x84($t1)
    lw    $zero, 0x84($t1)

    mfc0  $t0, $12			/* ERL = EXL = 0: kuseg is mapped */
    li    $t1, ~6
    and   $t0, $t0, $t1
    mtc0  $t0, $12
    nop
    nop
    mtc0  $zero, $5
    li    $t0, 5
    mtc0  $t0, $0
    li    $s1, 0x61
    li    $fp, VA2
    li    $s3, VA_K2
round:
    la    $s0, counts
    addiu $s4, $s3, 0x80
next:
    lw    $s2, 0($s0)
    beq   $s2, $zero, endround
    nop
    li    $a0, LO(PA_A)
    MAP   $s3, $a0
    li    $s5, 6			/* bind: miss, fill, then hit in both L1s */
1:  lw    $s6, 0($s3)
    jalr  $s4
    nop
    addiu $s5, $s5, -1
    bne   $s5, $zero, 1b
    nop
    li    $t8, 0xaaaa
    bne   $s6, $t8, bad_d
    nop
    bne   $v0, $t8, bad_i
    nop

    addiu $s5, $s2, -1			/* N-1 other translations, never two alike in a row */
    li    $a1, LO(PA_X)
    li    $a2, LO(PA_X + 0x2000)
2:  beq   $s5, $zero, 3f
    nop
    MAP   $fp, $a1
    move  $a3, $a1
    move  $a1, $a2
    move  $a2, $a3
    b     2b
    addiu $s5, $s5, -1
3:
    li    $a0, LO(PA_B)
    MAP   $s3, $a0
    lw    $s6, 0($s3)
    jalr  $s4
    nop
    li    $t8, 0xbbbb
    bne   $s6, $t8, bad_d
    nop
    bne   $v0, $t8, bad_i
    nop
    PUTC  $s1
    addiu $s1, $s1, 1
    b     next
    addiu $s0, $s0, 4

endround:
    li    $t0, VA_KU
    beq   $s3, $t0, pass
    nop
    b     round
    move  $s3, $t0
pass:
    li    $t9, 0x50
    PUTC  $t9
    break
bad_d:
    li    $t9, 0x44
    PUTC  $t9
    PUTC  $s1
    break
bad_i:
    li    $t9, 0x49
    PUTC  $t9
    PUTC  $s1
    break
    .size main, .-main
    .data
    .align 2
counts:
    .word 1, 2, 4, 8, 1024, 2048, 0
