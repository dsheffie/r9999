/* load->load ordering against DMA (the polling-driver case), after superdupersparc's
 * sparc_tests/ldld_dma.S (2026-12-02):
 *     lw a, seqw (kseg1, uncached): the "device" says DMA number a has landed
 *     [sync]
 *     lw b, seql (kseg0, cached):   the DMA'd data
 * ooo_core --dma-seq <seql PA>:<seqw PA>:PERIOD writes the next number into seql by a
 * DMA write through the L2 snoop port (PRE WBINV, DRAM, POST WBINV) and only then into
 * seqw.  An uncached load issues only at the ROB head and an older divu chain keeps it
 * from there, so the younger cached load can perform first: a DMA landing between the
 * two leaves b < a.
 *  - phase 1, no barrier: MIPS does not promise the order, so violations are legal;
 *    they show the window is real (the test can see the hazard)
 *  - phase 2, SYNC between them: must never see one (SYNC is serializing and waits for
 *    mem_quiet, so the cached load cannot issue before the uncached one completes)
 * Prints 'A', the phase-1 count (8 hex digits), 'B', the phase-2 count, then 'P' (phase 2
 * clean) or 'F', and breaks.  Checker off (the harness's DMA writes only RTL memory):
 *   ../../ooo_core -c 0 -f ldld_dma.elf --dma-seq <seql&0x1fffffff>:<seqw&0x1fffffff>:40
 * markers via mtc0 $7 as the other test64 tests. */
    .set mips3
    .set noreorder
    .set noat
    .text
    .globl main
    .type  main, @function
main:
    li    $t9, 0x41
    mtc0  $t9, $7            /* 'A' */
    la    $a0, seql          /* kseg0: cached */
    la    $a1, seqw
    li    $at, 0x20000000
    xor   $a1, $a1, $at      /* kseg0 -> kseg1: uncached */
    li    $s7, 3
    li    $s6, 1000

    /* phase 1: no barrier */
    li    $s1, 20000
    move  $s2, $zero         /* violations */
p1:
    divu  $s6, $s7           /* older and slow: holds the uncached load off the head */
    mflo  $t0
    nop
    nop
    divu  $t0, $s7
    mflo  $t0
    lw    $t1, 0($a1)        /* a: landed so far (uncached) */
    lw    $t2, 0($a0)        /* b: younger, cached, independent: may perform first */
    sltu  $t3, $t2, $t1
    addu  $s2, $s2, $t3
    addu  $s6, $s6, $t0
    addiu $s1, $s1, -1
    bne   $s1, $zero, p1
    nop
    jal   puthex
    move  $a2, $s2

    li    $t9, 0x42
    mtc0  $t9, $7            /* 'B' */

    /* phase 2: SYNC between the two loads */
    li    $s1, 20000
    move  $s3, $zero
p2:
    divu  $s6, $s7
    mflo  $t0
    nop
    nop
    divu  $t0, $s7
    mflo  $t0
    lw    $t1, 0($a1)        /* a */
    sync
    lw    $t2, 0($a0)        /* b */
    sltu  $t3, $t2, $t1
    addu  $s3, $s3, $t3
    addu  $s6, $s6, $t0
    addiu $s1, $s1, -1
    bne   $s1, $zero, p2
    nop
    jal   puthex
    move  $a2, $s3

    li    $t9, 0x50          /* 'P' */
    beq   $s3, $zero, done
    nop
    li    $t9, 0x46          /* 'F' */
done:
    mtc0  $t9, $7
    move  $v0, $s3
    break

/* puthex: $a2 as 8 hex digits on the console; clobbers $t4-$t7 */
puthex:
    li    $t4, 28
1:
    srlv  $t5, $a2, $t4
    andi  $t5, $t5, 15
    sltiu $t6, $t5, 10
    bne   $t6, $zero, 2f
    addiu $t7, $t5, 0x30
    addiu $t7, $t5, 0x57     /* 'a' - 10 */
2:
    mtc0  $t7, $7
    bne   $t4, $zero, 1b
    addiu $t4, $t4, -4
    jr    $ra
    nop
    .size main, .-main

    .data
    .align 6
seqw:
    .word 0, 0, 0, 0
    .align 6
seql:
    .word 0, 0, 0, 0
