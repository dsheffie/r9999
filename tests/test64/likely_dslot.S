/* Branch-likely delay slots across mispredicts (2026-12-03), after superdupersparc's
 * rp_drain.S: an xorshift-low-bit bnel (~50% unpredictable, so it mispredicts both
 * ways and a predicted-taken one that resolves not-taken must DISCARD its slot):
 *  - A: the slot is addiu $s5 (a register that otherwise only counts the taken
 *       path), so a nullified slot executed by mistake shows in $s5 (checker)
 *  - B: the slot is SYNC (a serializing op: the faulted-delay-slot funnel)
 *  - C: the slot is CACHE Hit_Writeback_Invalidate_D on a scratch line (serializing,
 *       and l1d admits it only non-speculatively)
 * Correct -> 'A' 'B' 'C' 'D' then break with the checksum in $v0.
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
    li    $s0, 0x2545f491    /* xorshift state */
    move  $v0, $zero
    move  $s5, $zero
    la    $a0, scratch

    /* A: visible slot */
    li    $s1, 4000
loop_a:
    sll   $t0, $s0, 13
    xor   $s0, $s0, $t0
    srl   $t0, $s0, 17
    xor   $s0, $s0, $t0
    sll   $t0, $s0, 5
    xor   $s0, $s0, $t0
    andi  $t1, $s0, 1
    bnel  $t1, $zero, taken_a
    addiu $s5, $s5, 1        /* DELAY SLOT : runs only when taken */
    addiu $v0, $v0, 3        /* not-taken path */
taken_a:
    addiu $s1, $s1, -1
    bne   $s1, $zero, loop_a
    nop
    addu  $v0, $v0, $s5
    li    $t9, 0x42
    mtc0  $t9, $7            /* 'B' */

    /* B: SYNC slot */
    li    $s1, 2000
loop_b:
    sll   $t0, $s0, 13
    xor   $s0, $s0, $t0
    srl   $t0, $s0, 17
    xor   $s0, $s0, $t0
    sll   $t0, $s0, 5
    xor   $s0, $s0, $t0
    andi  $t1, $s0, 1
    bnel  $t1, $zero, taken_b
    sync                     /* DELAY SLOT */
    addiu $v0, $v0, 5
taken_b:
    addiu $s1, $s1, -1
    bne   $s1, $zero, loop_b
    nop
    li    $t9, 0x43
    mtc0  $t9, $7            /* 'C' */

    /* C: CACHE slot */
    li    $s1, 2000
loop_c:
    sll   $t0, $s0, 13
    xor   $s0, $s0, $t0
    srl   $t0, $s0, 17
    xor   $s0, $s0, $t0
    sll   $t0, $s0, 5
    xor   $s0, $s0, $t0
    andi  $t1, $s0, 1
    sw    $s0, 0($a0)        /* dirty the line */
    bnel  $t1, $zero, taken_c
    cache 0x15, 0($a0)       /* DELAY SLOT : Hit_Writeback_Invalidate_D */
    addiu $v0, $v0, 7
taken_c:
    lw    $t2, 0($a0)
    addu  $v0, $v0, $t2
    addiu $s1, $s1, -1
    bne   $s1, $zero, loop_c
    nop
    li    $t9, 0x44
    mtc0  $t9, $7            /* 'D' */
    break
    .size main, .-main

    .data
    .align 6
scratch:
    .word 0, 0, 0, 0
