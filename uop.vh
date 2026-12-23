`ifndef __uop_hdr__
`define __uop_hdr__

`include "machine.vh"

typedef enum logic [7:0]
  {
   SLL = 'd0, //0
   SRL = 'd1, //1
   SRA = 'd2, //2
   SLLV = 'd3, //3
   SRLV = 'd4,
   SRAV = 'd5, //6
   JR = 'd6, //7
   JALR = 'd7,
   MFHI = 'd8,
   MTHI = 'd9,
   MULT = 'd10,
   MULTU = 'd11,
   DIV = 'd12,
   DIVU = 'd13,
   ADD = 'd14,
   ADDU = 'd15,
   SUB = 'd16,
   SUBU = 'd17,
   AND = 'd18,
   OR = 'd19,
   XOR = 'd20,
   NOR = 'd21,
   SLT = 'd22,
   SLTU = 'd23,
   MFLO = 'd24,
   MTLO = 'd25,
   BEQ  = 'd26,
   BNE  = 'd27,
   BLEZ = 'd28,
   BGTZ = 'd29,
   ADDI = 'd30,
   ADDIU = 'd31,
   SLTI = 'd32,
   SLTIU = 'd33,
   ANDI = 'd34,
   ORI = 'd35,
   XORI = 'd36,
   LUI = 'd37,
   J = 'd38, 
   JAL = 'd39,
   MFC0 = 'd40,
   MTC0 = 'd41,
   MFC1 = 'd42,
   MTC1 = 'd43,
   LW = 'd44,
   LB = 'd45,
   LBU = 'd46,
   LH = 'd47,
   LHU = 'd48,
   SB = 'd49,
   SH = 'd50,
   SW = 'd51,
   BEQL = 'd52,
   BNEL = 'd53, 
   BLTZ = 'd54, 
   BGEZ = 'd55,
   BLTZL = 'd56,
   BGEZL = 'd57,
   BGTZL = 'd58,
   BLEZL = 'd59,
   TEQ = 'd60,
   LWL = 'd61,
   LWR = 'd62,
   SWL = 'd63,
   SWR = 'd64,
   BAL = 'd65,
   BGEZAL = 'd66,
   BGEZALL = 'd67,
   SC = 'd68,
   BREAK = 'd69,
   MTC1_MERGE = 'd70,
   MFC1_MERGE = 'd71,
   MOVI = 'd72,
   MOV = 'd73,
   NOP = 'd75,
   ERET = 'd76,
   SYSCALL = 'd77,
   TLBR = 'd78,
   TLBWI = 'd79,
   TLBWR = 'd80,
   TLBP = 'd81,
   DADD = 'd82,
   DADDU = 'd83,
   DSUB = 'd84,
   DSUBU = 'd85,
   DADDIU = 'd86,
   DADDI = 'd87,
   LD = 'd88,
   SD = 'd89,
   DSLL   = 'd90,
   DSRL   = 'd91,
   DSRA   = 'd92,
   DSLL32 = 'd93,
   DSRL32 = 'd94,
   DSRA32 = 'd95,
   DSLLV  = 'd96,
   DSRLV  = 'd97,
   DSRAV  = 'd98,
   DMFC0  = 'd99,
   DMTC0  = 'd100,
   LWU    = 'd101,
   DMULT  = 'd102,
   DMULTU = 'd103,
   DDIV   = 'd104,
   DDIVU  = 'd105,
   LDL    = 'd106,
   LDR    = 'd107,
   SDL    = 'd108,
   SDR    = 'd109,
   LL     = 'd110,
   LLD    = 'd111,
   SCD    = 'd112,
   TNE    = 'd113,
   FETCH_MISALIGNED = 'd114,
   FETCH_ADDR_ERROR = 'd115,   /* i-side AdEL: access-level / VA-range violation (BadVAddr=PC, ExcCode 4) */
   FETCH_TLB_MISS = 'd116,
   FETCH_TLB_INVALID = 'd117,
   II = 'd118,
   IRQ = 'd119,
   CPU = 'd120,
   CACHE_OP = 'd121,  /* MIPS CACHE: completes benignly in the ALU, then serializes to flush */
   CHWB = 'd122,      /* CACHE D Hit-Writeback -- mem uop, dtlb-translated (mapped K2SEG buffers) */
   CHWBINV = 'd123,   /* CACHE D Hit-Writeback-Invalidate -- mem uop */
   CHINV = 'd124,     /* CACHE D Hit-Invalidate -- mem uop */
   /* branch-and-link REGIMM variants (BGEZAL/BGEZALL already above) */
   BLTZAL,
   BLTZALL,
   /* register/immediate traps (the immediate forms reuse these ops with
    * srcB_valid=0 and compare against the sign-extended imm; TEQ/TNE reused) */
   TGE,
   TGEU,
   TLT,
   TLTU,
   /* FP loads/stores */
   LWC1,
   SWC1,
   LDC1,
   SDC1,
   CFC1,  /* move from FP control reg (FCR0=FIR / FCR31=FCSR) -> GPR */
   CTC1,  /* move GPR -> FP control reg (FCR31=FCSR) */
   DMTC1, /* 64-bit GPR -> FPR move (full reg, no sign-ext) */
   DMFC1, /* 64-bit FPR -> GPR move (full reg) */
   /* FP arithmetic (COP1) -- routed to the FP issue queue / fpu unit.
    * Names match mipscore's fpu.sv (which fpu.sv references). */
   SP_ADD,
   DP_ADD,
   SP_SUB,
   DP_SUB,
   SP_MUL,
   DP_MUL,
   /* FP divide / sqrt: NOT implemented in hardware -- the fpu just raises the
    * Unimplemented-Op (E) bit so they fault (FPE, ExcCode 15, FCSR.Cause.E) and
    * the OS soft-float emulator handles them. */
   SP_DIV,
   DP_DIV,
   SP_SQRT,
   DP_SQRT,
   /* FP compares: all 16 C.cond predicates, cond[3:0] carried in uop.imm[6:3]
    * (cc index in imm[2:0]); writes the FCR condition-code bit */
   SP_CMP,
   DP_CMP,
   /* FP sign ops (single-cycle, bit-twiddle): abs / neg / mov */
   SP_ABS,
   DP_ABS,
   SP_NEG,
   DP_NEG,
   SP_MOV,
   DP_MOV,
   /* FP branches (read the FCR condition-code bit; run in the int pipe) */
   BC1T,
   BC1F,
   BC1TL,
   BC1FL,
   /* FP converts -- single-cycle (fpu_f2i / fpu_i2f), share the FP writeback
    * port with the multi-cycle fpu via r_fp_wb_bitvec.  f2i = FP->int, i2f = int->FP. */
   TRUNC_W_S,  /* f2i, single src, W dst, RZ */
   TRUNC_W_D,  /* f2i, double src, W dst, RZ */
   CVT_S_W,    /* i2f, W src, single dst, FCSR.RM */
   CVT_D_W,    /* i2f, W src, double dst, FCSR.RM */
   CVT_S_D,    /* f2f, double src -> single dst (narrow, FCSR.RM, E-trap on underflow/denorm) */
   CVT_D_S,    /* f2f, single src -> double dst (widen, exact) */
   /* f2i->W with selectable rounding (ROUND/CEIL/FLOOR/CVT.W); rm carried in imm:
    * imm[2]=1 -> FCSR.RM (CVT.W); else imm[1:0] = fixed rm (RN/RP/RM). src fmt by op. */
   CVT_W_S,
   CVT_W_D,
   /* f2i->L (64-bit): ROUND/TRUNC/CEIL/FLOOR.L + CVT.L; same imm rm carrier
    * (imm[1:0]=RZ for TRUNC.L).  dst_long=1.  src fmt by op. */
   CVT_L_S,
   CVT_L_D,
   /* i2f from L (64-bit int -> float/double); src_long=1.  dst fmt by op. */
   CVT_S_L,
   CVT_D_L,
   /* catch-all: any COP1 op not implemented in HW -> raise Unimplemented (E) like
    * div/sqrt, so the OS soft-float emulator handles it instead of SIGILL. */
   FP_UNIMPL,
   /* Zero-compare branches decoded into their OWN uops so exec compares against a
    * literal 0 instead of reading $zero through the PRF/forwarding network.
    * `beqz rs' IS `beq rs,$zero' and `b lbl' IS `beq $0,$0', so today every one of
    * them reads physreg 0 (measured: 10240 physreg-0 port-B reads in one ds hammer
    * run).  These carry NO srcB, which removes that read, drops a source from the
    * ALU scheduler's O(N^2) wakeup, and makes the branch immune to $zero
    * corruption on the bypass.  BRA is `beq $0,$0' -- taken, no sources at all.
    * APPENDED AT THE END ON PURPOSE: this enum mixes explicit 'dN entries with
    * IMPLICIT ones, so inserting in the middle silently renumbers everything
    * downstream (it collided with BLTZAL/BLTZALL/TGE when tried). */
   BEQZ,
   BNEZ,
   BRA,
   /* Same treatment for the register-form traps.  GCC's divide-by-zero guard is
    * exactly `teq'/`tne' against $zero (and the `break 0x7' that the SIGFPE
    * signature fires), so these were reading physreg 0 on the operand that decides
    * whether the trap fires.  TEQZ/TNEZ carry only the non-zero operand.
    * teq $0,$0 / tne $0,$0 are degenerate and stay plain TEQ/TNE. */
   TEQZ,
   TNEZ,
   /* Single-source bitwise complement.  `nor rd,rs,$0' is the canonical MIPS
    * `not rd,rs'.  NOR(x,x) yields the same value without reading physreg 0,
    * but still occupies TWO register read ports -- which defeats the point if
    * we ever want to exploit single-reader uops to shrink the RF port count.
    * NOT reads exactly one source. */
   NOT,
   /* Overflow-CHECK forms of the trapping arithmetic: `add $0,rs,rt' and friends.
    * These are documented MIPS idioms -- the result is discarded but Integer
    * Overflow is STILL raised (the exception is independent of rd/rt; interpret.cc
    * raises it before the gpr[] write), so they cannot be folded to NOP the way
    * `addu $0,..' can -- that silently disarms the check.  Nor can they keep the
    * trapping opcode: ADD & co. assert t_wr_int_prf, and with dst_valid=0 the dst
    * field keeps its default of 0, which the (unguarded) bypass compares would then
    * match against every concurrent $zero read.  The CHK forms keep the trap and
    * have NO destination, so they are not int-PRF writers and can never present
    * dst==0 to the bypass.  One per {overflow signal, operand-mux group}: the csa
    * operand selects in exec.sv key off the opcode and MUST list these. */
   ADDCHK,      /* add   $0,rs,rt  -> w_add32_overflow, addend = t_srcB  */
   ADDICHK,     /* addi  $0,rs,imm -> w_add32_overflow, addend = imm     */
   SUBCHK,      /* sub   $0,rs,rt  -> w_sub32_overflow, addend = ~t_srcB */
   DADDCHK,     /* dadd  $0,rs,rt  -> w_add64_overflow, addend = t_srcB  */
   DADDICHK,    /* daddi $0,rs,imm -> w_add64_overflow, addend = imm     */
   DSUBCHK,     /* dsub  $0,rs,rt  -> w_sub64_overflow, addend = ~t_srcB */
   /* Branch-LIKELY zero compares.  `beqzl rs' IS `beql rs,$0' and `bnezl rs' IS
    * `bnel rs,$0', so they read physreg 0 exactly like the non-likely forms that
    * BEQZ/BNEZ already fixed -- these were simply missed.  They matter in a
    * workload the earlier measurements could not see: modern gcc emits NO
    * branch-likely (0 in wc/dhrystone/hello), but big-csmith has 7942 of them,
    * 514 with a $0 operand, and MIPSpro-built IRIX code uses them idiomatically
    * -- IRIX being where this bug was first observed.
    * Identical to BEQZ/BNEZ except t_mispred_br also asserts when NOT taken,
    * which is how the likely form nullifies its delay slot. */
   BEQZL,
   BNEZL,
   /* Zero-extended immediate load.  `ori rt,$0,imm' is how gas builds any constant
    * that does not fit a signed 16-bit `li' -- measured 1935 static occurrences
    * across wc+dhrystone+big-csmith+hello, the largest remaining physreg-0 reader
    * after `move' was fixed.  MOVI cannot be reused: it SIGN-extends, so it is
    * wrong whenever imm[15] is set.  Same uop serves `xori rt,$0,imm'. */
   MOVIU,
   /* Single-source compare-against-zero forms of slt/sltu.
    *   sltu rd,$0,rt  ==  (rt != 0)   -> SNEZ   (461 occurrences)
    *   slt  rd,$0,rt  ==  (rt >  0)   -> SGTZ   (16)
    *   slt  rd,rs,$0  ==  (rs <  0)   -> SLTZ   (0 measured; same arm, free)
    * (sltu rd,rs,$0 is unsigned `< 0' -- statically 0 -> MOVI, no uop needed.) */
   SNEZ,
   SGTZ,
   SLTZ,
   /* 32-bit negate, single source.  `subu rd,$0,rt' is `negu rd,rt' -- 6039 static
    * occurrences across wc+dhrystone+big-csmith+hello, the last large physreg-0
    * reader.  Result is sign-extended like SUBU. */
   NEG,
   /* TRAPPING negate: `sub rd,$0,rt' (gas/objdump spell it `neg rd,rt').  Unlike
    * NEG it can raise Integer Overflow -- but for exactly ONE input, rt ==
    * INT_MIN, because -INT_MIN is not representable in 32 bits.  It is NOT
    * "trap if negative": the overflow rule needs the result sign to differ from
    * the minuend's, and with a $0 minuend only 0x80000000 does that.  So the
    * whole overflow condition collapses to a single equality. */
   NEGT,
   /* ARM-requested cache maintenance, injected by decode like an IRQ (see
    * core.sv ext_flush_req); the page's physical address rides in {jmp_imm, imm}.
    * Not architectural instructions: they never count as retired. */
   XFLUSH,       /* whole L1D then L2: write back + invalidate */
   XPG_WBINV,    /* one page, before a transfer: write back + invalidate (L1D, then L2) */
   XPG_INV,      /* one page, after a deposit: drop, no write back (L2, then L1D) */
   /* ENABLE_MIPS4 (MIPS IV): rd = (rt != 0 / == 0) ? rs : rd.  srcA = rs, srcB = rd
    * (renamed: the old rd), srcC = rt, read only as its physical register's zero flag */
   MOVN,
   MOVZ,
   /* ENABLE_MIPS4 (MIPS IV movt/movf): rd = (FCC[cc] == tf) ? rs : rd.  srcA = rs,
    * srcB = rd (renamed: the old rd), the renamed FCC like BC1x (fcr_src_valid,
    * hilo_src), cc in srcC (not renamed), tf in imm[0] */
   MOVCI,
   /* ENABLE_MIPS4 (MIPS IV movt/movf/movz/movn.fmt): fd = cond ? fs : fd.  srcA = fs,
    * srcB = fd (renamed: the old fd); imm[5:4] = 0 FCC (imm[2:0] cc, imm[3] tf),
    * 1 movz / 2 movn on GPR rt = srcC (int-renamed, read as its zero flag) */
   FP_CMOV,
   /* ENABLE_MIPS4 (MIPS IV COP1X): fd = fs*ft + fr / fs*ft - fr / -(fs*ft + fr) /
    * -(fs*ft - fr).  NOT fused (R5000/R10000, IV ISA): the product is rounded first.
    * srcA = fs, srcB = ft, srcC = fr (FP).  fpu.sv: a mul pass, then the rounded
    * product goes round again through the adder FPU_LAT later. */
   SP_MADD,
   DP_MADD,
   SP_MSUB,
   DP_MSUB,
   SP_NMADD,
   DP_NMADD,
   SP_NMSUB,
   DP_NMSUB,
   /* ENABLE_MIPS4 (MIPS IV): fd = 1/fs and 1/sqrt(fs) on the divider (uni_divider):
    * recip is a divide of 1.0; rsqrt a square root, then 1.0 / the rounded root */
   SP_RECIP,
   DP_RECIP,
   SP_RSQRT,
   DP_RSQRT,
   /* R10000 secondary-cache CACHE ops (decode_mips.sv r10k_cache_act CA_BLK_*): one
    * mem uop each, carried to the L2 as MEM_BLK_* for the 128-byte block */
   CHBWBINV,   /* 0x17 Hit WB-Inv S */
   CHBINV,     /* 0x13 Hit Inv S */
   CHBIDX,     /* 0x03 Index WB-Inv S */
   SYNC        /* serializing, and waits for the l1d to go quiet (MIPS IV SYNC) */
   } opcode_t;

function logic is_mult(opcode_t op);
   logic     x;
   case(op)
     MULT:
       x = 1'b1;
     MULTU:
       x = 1'b1;
     DMULT:
       x = 1'b1;
     DMULTU:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase
   return x;
endfunction // is_mult

/* The FCR phys-reg pointer rides in the uop's hilo_src/hilo_dst field (an FCR
 * op has no HI/LO operand).  That field is LG_HILO_PRF_ENTRIES wide, at least
 * LG_FCR_PRF_ENTRIES (checked in exec.sv); the pointer goes in zero-extended
 * and comes out as its low LG_FCR_PRF_ENTRIES bits. */
function logic [`LG_HILO_PRF_ENTRIES-1:0] fcr_to_hilo(logic [`LG_FCR_PRF_ENTRIES-1:0] p);
   logic [`LG_HILO_PRF_ENTRIES-1:0] x;
   x = 'd0;
   x[`LG_FCR_PRF_ENTRIES-1:0] = p;
   return x;
endfunction // fcr_to_hilo

function logic [`LG_FCR_PRF_ENTRIES-1:0] hilo_to_fcr(logic [`LG_HILO_PRF_ENTRIES-1:0] h);
   return h[`LG_FCR_PRF_ENTRIES-1:0];
endfunction // hilo_to_fcr

/* SECOND_EXEC_PORT: ops the cheap ALU executes -- single-cycle integer results with
 * no branch/jump, overflow trap, HI/LO, FCR or CP0 side.  Must match the ALU2 case
 * in exec.sv arm for arm. */
function logic is_cheap_int(opcode_t op);
   logic     x;
   case(op)
     SLL:
       x = 1'b1;
     SRA:
       x = 1'b1;
     SRL:
       x = 1'b1;
     SRAV:
       x = 1'b1;
     SLLV:
       x = 1'b1;
     SRLV:
       x = 1'b1;
     DSLL:
       x = 1'b1;
     DSLL32:
       x = 1'b1;
     DSRL:
       x = 1'b1;
     DSRL32:
       x = 1'b1;
     DSRA:
       x = 1'b1;
     DSRA32:
       x = 1'b1;
     DSLLV:
       x = 1'b1;
     DSRLV:
       x = 1'b1;
     DSRAV:
       x = 1'b1;
     ADDU:
       x = 1'b1;
     DADDU:
       x = 1'b1;
     SUBU:
       x = 1'b1;
     DSUBU:
       x = 1'b1;
     NEG:
       x = 1'b1;
     AND:
       x = 1'b1;
     MOV:
       x = 1'b1;
     OR:
       x = 1'b1;
     XOR:
       x = 1'b1;
     NOR:
       x = 1'b1;
     NOT:
       x = 1'b1;
     SLT:
       x = 1'b1;
     SLTU:
       x = 1'b1;
     MOVIU:
       x = 1'b1;
     SNEZ:
       x = 1'b1;
     SGTZ:
       x = 1'b1;
     SLTZ:
       x = 1'b1;
     ANDI:
       x = 1'b1;
     ORI:
       x = 1'b1;
     XORI:
       x = 1'b1;
     LUI:
       x = 1'b1;
     ADDIU:
       x = 1'b1;
     DADDIU:
       x = 1'b1;
     MOVI:
       x = 1'b1;
     SLTI:
       x = 1'b1;
     SLTIU:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase
   return x;
endfunction // is_cheap_int

/* CP0 ordering: every CP0 writer bumps a sequence number at alloc and at retire
 * (core.sv r_cp0_alloc_seq / r_cp0_retire_seq); every CP0 reader snapshots the alloc
 * sequence into uop.cp0_seq and issues only once exec's commit sequence has caught up,
 * i.e. every older CP0 write has retired and committed.  Together this renames all of
 * CP0 as ONE register whose versions become ready at retire: CP0 ops are totally
 * ordered, nothing else waits on them.  (D)MTC0 data is staged per ROB entry at exec
 * and committed at retire (exec.sv r_cp0_stage_*). */
function logic is_cp0_wr(logic [7:0] op);
   logic     x;
   case(op)
     MTC0:
       x = 1'b1;
     DMTC0:
       x = 1'b1;
     TLBP:
       x = 1'b1;
     TLBR:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase
   return x;
endfunction // is_cp0_wr

function logic is_cp0_rd(opcode_t op);
   logic     x;
   case(op)
     MFC0:
       x = 1'b1;
     DMFC0:
       x = 1'b1;
     TLBR:
       x = 1'b1;
     TLBWI:
       x = 1'b1;
     TLBWR:
       x = 1'b1;
     TLBP:
       x = 1'b1;
     ERET:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase
   return x;
endfunction // is_cp0_rd

function logic is_xflush(logic [7:0] op);
   logic     x;
   case(op)
     XFLUSH:
       x = 1'b1;
     XPG_WBINV:
       x = 1'b1;
     XPG_INV:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase
   return x;
endfunction // is_xflush

function logic is_div(opcode_t op);
   logic     x;
   case(op)
     DIV:
       x = 1'b1;
     DIVU:
       x = 1'b1;
     DDIV:
       x = 1'b1;
     DDIVU:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase
   return x;
endfunction // is_div

/* the stores the LSU holds until retirement and drains itself: all of them but
 * the CACHE ops (serializing, answered when done) */
function logic is_lsu_store(opcode_t op);
   return (op == SB) | (op == SH) | (op == SW) | (op == SD) | (op == SWC1) | (op == SDC1) |
	  (op == SWL) | (op == SWR) | (op == SDL) | (op == SDR) | (op == SC) | (op == SCD);
endfunction

function logic is_store(logic [7:0] op);
   logic     x;
   case(op)
     SB:
       x = 1'b1;
     SH:
       x = 1'b1;
     SW:
       x = 1'b1;
     SC:
       x = 1'b1;
     SWR:
       x = 1'b1;
     SWL:
       x = 1'b1;
     SD:
       x = 1'b1;
     SDL:
       x = 1'b1;
     SDR:
       x = 1'b1;
     SCD:
       x = 1'b1;
     SWC1:   /* FP stores are stores too -- exec.sv remaps SWC1->MEM_SW / SDC1->MEM_SD,
              * but t_rob_tail.is_store and t_blocked_by_store use is_store() on the
              * ORIGINAL op, so without these an sdc1/swc1 was is_store=0 in the ROB and
              * did not block a younger load (FP interrupt-resume wedge suspect). */
       x = 1'b1;
     SDC1:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase // case (op)
   return x;
endfunction // is_store

function logic is_load(logic [7:0] op);
   logic     x;
   case(op)
     LB:
       x = 1'b1;
     LBU:
       x = 1'b1;     
     LH:
       x = 1'b1;
     LHU:
       x = 1'b1;     
     LW:
       x = 1'b1;
     LWU:
       x = 1'b1;     
     LD:
       x = 1'b1;
     LWR:
       x = 1'b1;
     LWL:
       x = 1'b1;
     LDL:
       x = 1'b1;
     LDR:
       x = 1'b1;
     LLD:
       x = 1'b1;
     LWC1:   /* FP loads are loads too (exec.sv remaps LWC1->MEM_LW / LDC1->MEM_LD) */
       x = 1'b1;
     LDC1:
       x = 1'b1;
     default:
       x = 1'b0;
   endcase // case (op)
   return x;
endfunction // is_load


typedef struct packed {
   opcode_t op;
   
   logic [`LG_PRF_ENTRIES-1:0] srcA;
   logic 		       srcA_valid;
   logic 		       fp_srcA_valid;
   logic [`LG_PRF_ENTRIES-1:0] srcB;
   logic 		       srcB_valid;
   logic 		       fp_srcB_valid;
   logic [`LG_PRF_ENTRIES-1:0] srcC;
   logic 		       srcC_valid;
   logic 		       fp_srcC_valid;
   logic [`LG_PRF_ENTRIES-1:0] dst;
   logic 		       dst_valid;
   logic 		       fp_dst_valid;
   logic 		       fcr_dst_valid;

   logic 		       hilo_dst_valid;
   logic [`LG_HILO_PRF_ENTRIES-1:0] hilo_dst;

   logic 			    hilo_src_valid;
   logic [`LG_HILO_PRF_ENTRIES-1:0] hilo_src;
   logic 			    fcr_src_valid;
     
   logic 		       has_delay_slot;
   logic 		       has_nullifying_delay_slot;
   logic [15:0] 	       imm;
   logic [`M_WIDTH-17:0]       jmp_imm;
   logic [`M_WIDTH-1:0]        pc;
   logic [`M_WIDTH-1:0]        pred_target;
   logic [`LG_ROB_ENTRIES-1:0] rob_ptr;
   logic [`LG_ROB_ENTRIES+1:0] cp0_seq;   /* CP0 readers: CP0 writers allocated before this op (see is_cp0_wr) */
   logic 		       serializing_op;
   logic 		       must_restart;
   logic 		       oldest_first;
   logic 		       br_pred;
   logic 		       is_int;
   logic 		       is_br;
   logic 		       is_mem;
   logic 		       is_store;
   logic 		       is_cache;   /* MIPS CACHE op (serializing flush) */
   cache_act_t 	       cache_act;  /* the CACHE op's retire-time action (machine.vh) */
   logic 		       is_fp;   /* compute FP op (routes to the FP issue queue) */
   logic 		       cpu_ce1; /* CpU is for CP1 (Status.CU1=0) -> Cause.CE=1 (vs CP0 CpU = CE=0) */
   logic [`LG_BPU_TBL_SZ-1:0]      bpu_idx;
   logic		       mode_when_fetched;
`ifdef VERILATOR
   logic [31:0] 	       clear_id;
   logic [31:0] 	       raw_insn;   /* the fetched word, for the co-sim checker (stale-L1I fetches) */
`endif
`ifdef ENABLE_CYCLE_ACCOUNTING
   logic [63:0] 	    fetch_cycle;
`endif
`ifdef ENABLE_EXC_RING
   /* raw fetched instruction word, carried decode->alloc so the exception ring can
    * record what the core ACTUALLY decoded -- diff vs DRAM[pc] catches I-side fetch
    * corruption (fetched != memory). Debug-only; dropped when ENABLE_EXC_RING is off. */
   logic [31:0] 	    insn;
`endif
} uop_t;



`endif
