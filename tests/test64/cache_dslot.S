/* A serializing CACHE op in the delay slot of a mispredicted branch (2026-12-03).
 * The faulted-delay-slot funnel (SERIALIZE_IN_FAULTED_DELAY_SLOT) allocates such a
 * slot and DRAIN then retires it; the line action of a CACHE_OP is performed only
 * in WAIT_FOR_SERIALIZE_AND_RESTART, so it must not be lost on that path.
 * Self-modifying code makes a lost I-side invalidate visible: every iteration
 * rewrites the immediate of `addiu $v0, $v0, imm` in leaf(), writes the line back
 * (cache 0x15, a CHWBINV mem uop), then runs an xorshift-low-bit bne (~50%
 * mispredicted) with cache 0x10 (Hit_Invalidate_I) on leaf in its delay slot, then
 * calls leaf.  A stale L1I line runs the old immediate and $v0 differs from the
 * checker's (the ISS has no I-cache).
 *  - A: bne  (regular delay slot: the slot always runs)
 *  - B: bnel (branch-likely: the slot runs only when taken, and the leaf is
 *            re-patched only on that path)
 * Correct -> 'A' 'B' 'C' 'P' (the self-check: $v0 against a mirror that adds the
 * immediate leaf should hold; 'F' = a stale leaf ran) then break.
 * CACHE_DSLOT_NOINV=1 replaces the I invalidate with a nop: the negative control
 * (must mismatch).  markers via mtc0 $7 as the other test64 tests. */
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
    move  $s4, $zero         /* what leaf should have added */
    move  $s6, $zero         /* immediate leaf holds now */
    la    $s2, leaf
    li    $s3, 0x24420000    /* addiu $v0, $v0, 0 */

    /* A: bne, slot always runs */
    li    $s1, 3000
loop_a:
    sll   $t0, $s0, 13
    xor   $s0, $s0, $t0
    srl   $t0, $s0, 17
    xor   $s0, $s0, $t0
    sll   $t0, $s0, 5
    xor   $s0, $s0, $t0
    andi  $s6, $s0, 0x7ff
    or    $t2, $s3, $s6
    sw    $t2, 0($s2)        /* patch the immediate */
    cache 0x15, 0($s2)       /* D: write the line back */
    andi  $t1, $s0, 1
    bne   $t1, $zero, 1f
#if CACHE_DSLOT_NOINV
    nop
#else
    cache 0x10, 0($s2)       /* DELAY SLOT : I hit invalidate */
#endif
    addiu $v0, $v0, 3
    addiu $s4, $s4, 3
1:
    jal   leaf
    addu  $s4, $s4, $s6      /* DELAY SLOT : the mirror */
    addiu $s1, $s1, -1
    bne   $s1, $zero, loop_a
    nop
    li    $t9, 0x42
    mtc0  $t9, $7            /* 'B' */

    /* B: bnel, slot only when taken; patch only before a taken one would matter,
     * so patch every time and invalidate only on the taken path, then call leaf
     * only on the taken path */
    li    $s1, 3000
loop_b:
    sll   $t0, $s0, 13
    xor   $s0, $s0, $t0
    srl   $t0, $s0, 17
    xor   $s0, $s0, $t0
    sll   $t0, $s0, 5
    xor   $s0, $s0, $t0
    andi  $t1, $s0, 1
    beq   $t1, $zero, 2f     /* not taken below: leave leaf alone */
    nop
    andi  $s6, $s0, 0x7fe
    or    $t2, $s3, $s6
    sw    $t2, 0($s2)
    cache 0x15, 0($s2)
2:
    bnel  $t1, $zero, 3f
#if CACHE_DSLOT_NOINV
    nop
#else
    cache 0x10, 0($s2)       /* DELAY SLOT : runs only when taken */
#endif
    addiu $v0, $v0, 5        /* not taken */
    addiu $s4, $s4, 5
    b     4f
    nop
3:
    jal   leaf
    addu  $s4, $s4, $s6
4:
    addiu $s1, $s1, -1
    bne   $s1, $zero, loop_b
    nop
    li    $t9, 0x43
    mtc0  $t9, $7            /* 'C' */
    li    $t9, 0x50          /* 'P' : $v0 == the mirror */
    beq   $v0, $s4, 5f
    nop
    li    $t9, 0x46          /* 'F' : leaf ran a stale immediate */
5:
    mtc0  $t9, $7
    break
    .size main, .-main

    .align 6
leaf:
    addiu $v0, $v0, 0        /* patched */
    jr    $ra
    nop
