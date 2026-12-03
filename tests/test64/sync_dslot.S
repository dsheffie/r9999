/* SYNC as a draining serializing op (2026-12-02): SYNC in delay slots and between
 * stores and loads, checked by the co-sim checker register by register.
 *  - 4000 iterations of an xorshift-low-bit branch (~50% unpredictable, so the
 *    serializing-delay-slot funnel runs on every mispredict) with SYNC in its
 *    delay slot; both paths fold into a checksum
 *  - jal / jr with SYNC in the delay slot (the restart must go to the branch target)
 *  - store; SYNC; load of the same and of a neighbouring word
 * Correct -> 'A' 'B' 'C' 'D' then break with the checksum in $v0 (checker compares it).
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

    /* 1: unpredictable branch, SYNC in its delay slot */
    li    $s0, 0x2545f491    /* xorshift state */
    li    $s1, 4000          /* iterations */
    move  $v0, $zero         /* checksum */
loop:
    sll   $t0, $s0, 13
    xor   $s0, $s0, $t0
    srl   $t0, $s0, 17
    xor   $s0, $s0, $t0
    sll   $t0, $s0, 5
    xor   $s0, $s0, $t0
    andi  $t1, $s0, 1
    bne   $t1, $zero, odd
    sync                     /* DELAY SLOT */
    addiu $v0, $v0, 3        /* even path */
    b     join
    sync                     /* DELAY SLOT of the unconditional branch */
odd:
    xor   $v0, $v0, $s0      /* odd path */
join:
    addiu $s1, $s1, -1
    bne   $s1, $zero, loop
    nop
    li    $t9, 0x42
    mtc0  $t9, $7            /* 'B' */

    /* 2: jal / jr with SYNC in the delay slot */
    li    $s1, 64
call_loop:
    jal   leaf
    sync                     /* DELAY SLOT of jal */
    addu  $v0, $v0, $v1
    addiu $s1, $s1, -1
    bne   $s1, $zero, call_loop
    nop
    li    $t9, 0x43
    mtc0  $t9, $7            /* 'C' */

    /* 3: store; SYNC; loads (cached kseg0 scratch) */
    la    $a0, scratch
    li    $s1, 256
mem_loop:
    sw    $v0, 0($a0)
    addiu $t2, $v0, 7
    sw    $t2, 4($a0)
    sync
    lw    $t3, 0($a0)
    lw    $t4, 4($a0)
    addu  $v0, $t3, $t4
    addiu $a0, $a0, 8
    andi  $a0, $a0, 0x3ff    /* stay inside the scratch block */
    la    $at, scratch
    or    $a0, $a0, $at
    addiu $s1, $s1, -1
    bne   $s1, $zero, mem_loop
    nop
    li    $t9, 0x44
    mtc0  $t9, $7            /* 'D' */
    break

leaf:
    addiu $v1, $v0, 11
    jr    $ra
    sync                     /* DELAY SLOT of jr */
    .size main, .-main

    .data
    .align 10
scratch:
    .space 1024
