/*
 * test_irq_shadow.S -- no interrupt in the 3 instructions after an mtc0 that sets
 * Status.IE (R4000 Uman Appendix F, Table F-2: "MTC0 Status[IE] -> instruction
 * interrupted, 3 instructions between").  This is R4000-family behaviour; the
 * R5000 and R10000 manuals may promise something else.  r9999 models it only
 * with +define+R4K_HAZARD_BEHAV (the jazz build turns it on).
 *
 * NT 3.1's KiSystemService reads k0 the instruction after the mtc0 that enables
 * interrupts; an interrupt there clobbers k0, PreviousMode comes out Kernel and
 * CSRSS ends in STOP 0x3B.
 *
 * Two cases, each with ip2 held by the TB and IM[2] set:
 *   fast: the mtc0 reaches the ROB head at once
 *   slow: an uncached load just before it makes it wait, so the insns decoded
 *         behind it are thrown away and refetched at its serialize restart.  The
 *         shadow count must be re-armed there (core.sv t_ser_restart); without
 *         that the interrupt lands on the 3rd instruction.
 * Pass: in both, EPC - &mtc0 >= 16 (the 4th instruction or later).
 *
 * RTL-only (the ISS checker does not model the injected line):
 *   R9999_ASSERT_IP=2 R9999_ASSERT_CYCLE=0 ./ooo_core --file tests/irqshadow/test_irq_shadow.elf --checker false
 */
#include "sim.h"

    .set    mips3
    .set    noreorder
    .set    noat

    .macro  HALT
    li      $k0, 0xBFD00000
    li      $k1, 1
    sw      $k1, 0($k0)
1:  b       1b
    nop
    .endm

    .section .except_vec, "ax"
    .org    0x180
    .globl  _exc_handler
_exc_handler:
    mfc0    $k0, $14
    la      $k1, rec_epc
    sw      $k0, 0($k1)
    mfc0    $k0, $12                /* mask IM[2]: the TB holds ip2 */
    li      $k1, ~0x400
    and     $k0, $k0, $k1
    mtc0    $k0, $12
    nop
    nop
    nop
    eret
    nop

    .section .text.startup, "ax"
    .globl  _start
    .type   _start, @function
_start:
    mtc0    $zero, $12              /* BEV=0, kernel, EXL=0, ERL=0, IE=0 */
    nop
    nop
    nop
    li      $sp, 0x80070000
    la      $a0, msg_start
    jal     sim_puts
    nop

    /* ---- fast case ---- */
    la      $t8, rec_epc
    sw      $zero, 0($t8)
    li      $t0, 0x400              /* IM[2], IE=0 */
    mtc0    $t0, $12
    nop
    nop
    nop
    li      $t1, 0x401              /* IM[2], IE=1 */
    la      $t9, mtc0_fast
mtc0_fast:
    mtc0    $t1, $12
    addiu   $t2, $zero, 1
    addiu   $t3, $zero, 2
    addiu   $t4, $zero, 3
    nop
    nop
    nop
    nop
    nop
    nop
    jal     check
    nop

    /* ---- slow case: an uncached load just before the mtc0 ---- */
    la      $t8, rec_epc
    sw      $zero, 0($t8)
    li      $t0, 0x400
    mtc0    $t0, $12
    nop
    nop
    nop
    li      $t1, 0x401
    la      $t9, mtc0_slow
    lui     $t5, 0xa001             /* kseg1 alias of the test text */
    lw      $t5, 0($t5)
mtc0_slow:
    mtc0    $t1, $12
    addiu   $t2, $zero, 1
    addiu   $t3, $zero, 2
    addiu   $t4, $zero, 3
    nop
    nop
    nop
    nop
    nop
    nop
    jal     check
    nop

    la      $a0, msg_pass
    jal     sim_puts
    nop
    HALT

    /* check: the interrupt was taken, and EPC - $t9 (the mtc0) >= 16 */
check:
    la      $t8, rec_epc
    lw      $t6, 0($t8)
    beq     $t6, $zero, bad_noirq
    nop
    subu    $t6, $t6, $t9
    sltiu   $t7, $t6, 16
    bne     $t7, $zero, bad_shadow
    nop
    jr      $ra
    nop

bad_noirq:
    la      $a0, msg_noirq
    b       fail
    nop
bad_shadow:
    la      $a0, msg_shadow
fail:
    jal     sim_puts
    nop
    HALT

    .globl  sim_puts
    .type   sim_puts, @function
sim_puts:
    lbu     $t9, 0($a0)
    beq     $t9, $zero, 2f
    nop
1:  SIMCON_PUTCHAR($t9)
    addiu   $a0, $a0, 1
    lbu     $t9, 0($a0)
    bne     $t9, $zero, 1b
    nop
2:  jr      $ra
    nop

    .section .rodata
msg_start:  .asciiz "mtc0 Status[IE] interrupt shadow test\n"
msg_pass:   .asciiz "PASS: no interrupt in the 3 insns after mtc0 Status (fast and slow)\n"
msg_noirq:  .asciiz "FAIL: the held ip2 was never taken\n"
msg_shadow: .asciiz "FAIL: interrupt taken inside the 3-insn mtc0 shadow\n"

    .section .data
    .align  2
rec_epc:    .word   0
