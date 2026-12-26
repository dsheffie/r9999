`ifndef __machine_hdr__
`define __machine_hdr__

/* Retire-ring depth, log2 of TOTAL records (split across two banks).  MUST be
 * outside `ifdef VERILATOR -- core.sv uses it in the synthesized ring, so a
 * sim-only definition builds under Verilator and then fails sv2v with
 * "Undefined macro: LG_RTRACE_ENTRIES".
 * 8=256 (original), 14=16K (~57 BRAM36), 15=32K (~114 BRAM36, 93% of the part). */
`ifndef LG_RTRACE_ENTRIES
 /* 2048 entries.  Measured on three real captures: the whole evidence window (the
  * jalr that set ra, the epilogue reload, the faulting jr) spans ~20 retires, i.e.
  * 0.09% of the old 32K ring -- which cost ~125 BRAM tiles and forced 98.6% BRAM
  * occupancy.  Shallow-and-wide beats deep-and-narrow here. */
 `define LG_RTRACE_ENTRIES 11
`endif

// Debug trace infrastructure (ROB cycle stamps + HW trace buffer): sim-only.
// Synth/FPGA builds omit it -- the 256x384-bit trace RAM dominates build time.
`ifdef VERILATOR
 `define ENABLE_CYCLE_ACCOUNTING 1
`define ENABLE_TRACE_BUFFER 1
`endif

/* HENRY_DEBUG: the on-silicon debug/perf infra (off by default -- it pushes a 100 MHz
 * Ultra96 build past what routes).  Here it turns on HW_TOPDOWN and the watchpoint;
 * henry's S00 wrapper gates its perf counters and debug readbacks on the same name
 * (gen_mipscore.sh: SV2V_DEFINES="HENRY_DEBUG"). */
//`define HENRY_DEBUG 1

/* HW_TOPDOWN: synthesizable top-down counters (core.sv), read one at a time through
 * core_l1d_l1i's pmu_sel / pmu_value (henry: AXI write 0x25 {high half, sel}, read 0x2C).
 * On in Verilator (top.cc --pmu) and with HENRY_DEBUG. */
`ifdef VERILATOR
`define HW_TOPDOWN 1
`endif
`ifdef HENRY_DEBUG
`ifndef HW_TOPDOWN
`define HW_TOPDOWN 1
`endif
`ifndef ENABLE_DEBUG_WATCHPOINT
`define ENABLE_DEBUG_WATCHPOINT 1
`endif
`endif

// On-silicon HW breakpoint/value-watchpoint in core.sv (freeze the pipe at an offending
// instruction; read GPRs/DRAM coherently over AXI).  OFF by default -- uncomment to
// re-enable the on-silicon watchpoint (see docs/methodology.md "Chasing a bug on silicon").
//`define ENABLE_DEBUG_WATCHPOINT 1  // OFF for verilator TLB-dump run
// Tiny 8-line L2 (congestion experiment; no real LUT win -- the FPU dominates).  OFF by default.
//`define TINY_DEBUG_L2 1
// R4400-exact CP0 hazard: defer irq injection after mtc0 c0_sr. REDUNDANT (mtc0 serializes); study only.
//`define R4K_HAZARD_BEHAV 1
//`define DUMP_TLB_WRITES 1  // (off for FPGA synth)

`define FPGA 1

// LL/SC reservation model -- KEEP IN SYNC with interpret.hh (LLSC_BREAK_ON_LOAD).
//   default (undefined) = BERI/CHERI: a STORE to the linked cache line breaks the
//     link; loads (and stores to other lines) do not.  Matches cheritest.
//   LLSC_BREAK_ON_LOAD  = R10000 conservative (p.27): ANY intervening load OR
//     store breaks the link.  R4400 (p.289) breaks only on external coherence +
//     ERET.  Selecting this requires quarantining cheri scd_alias / lld_ld_scd.
//`define LLSC_BREAK_ON_LOAD 1

//`define RESPECT_MAPPED 1

/* L1D request skid buffer: bypass the r_mem_q FIFO when it is empty and the L1D
 * can accept, driving the freshly-AGU'd request straight to the L1D the same
 * cycle (saves 1 cycle of load-to-use); falls back to enqueue ("skid") when the
 * L1D is busy.  Validated: load-to-use 3->2 cyc / +44% IPC on the dependent-load
 * microbench (tests/memlat), randgen 400/400 + FP co-sim 15/15 clean, henry synth
 * WNS +0.204 (worst path unchanged = ITLB CAM, not the bypass).  Comment out to
 * fall back to the plain enqueue-then-dequeue path. */

`define ENABLE_L1D_SKID 1

/* FMAX: the high-clock configuration (AWS F2, 143+ MHz).  Turns on every knob below
 * that trades a little IPC or area for cycle time; each can also be set on its own. */
//`define FMAX 1

/* VIVT L1D (vivt_key.sv, l1d.sv): virtually tagged lines bound to {JTLB index, epoch}.
 * Stage A = shadow only: the key state is kept and checked (sim) against the dtlb, the
 * dtlb still decides every access. */
//`define VIVT_L1D 1
/* Stage B: the VIVT result decides port 2; the dtlb moves a cycle later (r_req2) and a
 * VIVT miss replays.  Requires VIVT_L1D. */
//`define VIVT_L1D_FAST 1
/* VIVT L1I (l1i.sv): a mapped fetch hits on {VA tag, key}; the JTLB moves to the slow path
 * (WAIT_FOR_TLB) and the micro-ITLB goes away. */
//`define VIVT_L1I 1
/* FP_CVT_2STAGE (exec.sv, fpu_f2i/fpu_i2f STAGE=1): register the int<->float converts
 * mid-path; convert, sign ops and FP cmov complete at pop+3 instead of pop+2. */
//`define FP_CVT_2STAGE 1

`ifdef FMAX
`ifndef VIVT_L1D
`define VIVT_L1D 1
`endif
`ifndef VIVT_L1D_FAST
`define VIVT_L1D_FAST 1
`endif
`ifndef VIVT_L1I
`define VIVT_L1I 1
`endif
`ifndef FP_CVT_2STAGE
`define FP_CVT_2STAGE 1
`endif
`endif // FMAX

/* Pipeline performance knobs (PERF_TOPDOWN.md has the measurements).  All off by
 * default; area/timing cost not yet characterized.
 *   ENABLE_SCHED_BYPASS: when no ALU scheduler entry is ready, a ready uop-queue
 *     head issues directly instead of spending a cycle in the scheduler.
 *   ENABLE_UQ_DUAL_POP: move up to two uops/cycle from the uop queue into the
 *     ALU scheduler (allocation pushes two, the queue used to pop one). */
//`define ENABLE_SCHED_BYPASS 1

/* ENABLE_R10000: model an R10000 (IP28 / Indigo2) instead of the R4400 (Indy / IP22).
 * Implies the CPU's ISA and TLB: ENABLE_MIPS4 and a 64-entry JTLB (N_TLB_ENTRIES).
 * Address space: 44-bit virtual addresses (SEGBITS), so the 44-bit XContext layout
 * and a 31-bit TLB match; and TLB_PA_WIDTH 31, for IP28's 1 GB at
 * 0x20000000..0x5fffffff.  The IP28 IRIX kernel's K2 heap sets VA[43:40]
 * (0xc0000fc0...).  An R4400 must take an Address Error there, so this is a
 * CPU-model switch, not a free widening.  The C++ checker follows it (Makefile ->
 * -DENABLE_R10000). */
//`define ENABLE_R10000 1
/* validation knob: keep the L1I coherent with core stores by making a line live in the
 * L1I XOR the L1D (the L2 drops it from the L1I before an L1D fill or uncached store, and
 * probes it out of the L1D before an L1I fill).  The architecture allows a stale L1I;
 * this makes the RTL match an ISS with no I-cache.  Instructions already fetched are not
 * covered, nor is DMA.  Off for FPGA builds. */
//`define ENABLE_COHERENT_L1I 1

/* ENABLE_MIPS4: the MIPS IV (R5000/R10000) instructions; on by itself for an R4400
 * with MIPS IV bolted on (the cmov silicon builds), and implied by ENABLE_R10000.
 *
 * - Conditional moves: int movn/movz (SPECIAL 0x0b/0x0a), movt/movf (SPECIAL 0x01),
 *   and movt/movf/movz/movn.fmt (COP1 0x11-0x13).  Each is "two data sources + one
 *   condition bit": the old destination is a renamed source (no extra RAT/PRF port).
 *   The GPR-rt conditions read a 1-bit zero flag per int physical register, written
 *   with every int PRF write (a third ALU-scheduler ready bit; the in-order FP queue
 *   checks rt's inflight bit); the FCC conditions reuse the renamed FCC that BC1x reads.
 * - COP1X indexed FP loads/stores lwxc1/ldxc1/swxc1/sdxc1 (index register in srcC,
 *   a 2:1 mux in front of the AGU's offset) and prefx (a NOP).
 * - madd/msub/nmadd/nmsub.fmt: NOT fused -- the R10000 rounds the product, so the
 *   fpu runs multiply, then re-injects for the add (third FP read port for fr).
 * - recip/rsqrt.fmt (COP1 0x15/0x16) on the iterative divider (uni_divider).
 *
 * Already present WITHOUT this knob: pref (a NOP) and the eight FCCs (c.cond.fmt
 * cc / bc1t/f cc).  The C++ checker follows it (Makefile -> -DENABLE_MIPS4). */
//`define ENABLE_MIPS4 1
`ifdef ENABLE_R10000
 `ifndef ENABLE_MIPS4
  `define ENABLE_MIPS4 1
 `endif
`endif
//`define ENABLE_UQ_DUAL_POP 1

/* SECOND_EXEC_PORT: rv64core's second integer port -- a cheap ALU with its own
 * 8-entry scheduler (LG_INT_SCHED2_ENTRIES), RF read ports 5/6, RF write port 2
 * (rf7r3w) and ROB completion port 3.  Cheap = single-cycle, at most two register
 * sources, no branch/jump, trap, HI/LO, FCR or CP0 (is_cheap_int in uop.vh); the
 * three-source ops (movn/movz, FP cmov on a GPR, indexed FP) stay off it.  The uop queue
 * pops up to two per cycle, at most one into each scheduler (rv64core swizzle).
 * Off by default. */
//`define SECOND_EXEC_PORT 1
`define LG_INT_SCHED2_ENTRIES 3
`ifdef SECOND_EXEC_PORT
 `ifdef ENABLE_SCHED_BYPASS
  `SECOND_EXEC_PORT_EXCLUDES_ENABLE_SCHED_BYPASS /* undefined: stops the build */
 `endif
 `ifdef ENABLE_UQ_DUAL_POP
  `SECOND_EXEC_PORT_EXCLUDES_ENABLE_UQ_DUAL_POP /* undefined: stops the build */
 `endif
`endif

/* Register the L1D -> core response instead of driving it combinationally.
 *
 * rv64core does this unconditionally (l1d.sv: BOTH arms of its `ifdef FOUR_CYCLE_L1D
 * use r_core_mem_rsp*), r9999 did not.  Two reasons to follow it:
 *   TIMING: core_mem_rsp is a wide combinational output of the L1D that feeds the
 *   PRF write port and the load-data forward, and closed inside its own noise floor.
 *   CORRECTNESS: those consumers must AGREE.  If the path is marginal they can latch
 *   inconsistent values -- the forward flag set while the data is stale -- which is
 *   the 2026-09-02 silicon symptom (a consumer read a value its producer never
 *   wrote), and the kind of thing Verilator, having no delays, can never reproduce.
 * Costs one cycle of load-use latency.  r_core_mem_rsp/_valid are already maintained
 * in l1d.sv -- this only changes which one drives the output. */
`define REG_L1D_RSP 1

`define LG_M_WIDTH 6

/* MIPS_EL: little-endian build (Jazz / Windows NT); make EL=1 passes +define+MIPS_EL.  Default big-endian. */
`ifndef MIPS_EL
 `define BIG_ENDIAN 1
`endif

/* TINY_CORE: a deliberately small core (LSU 4, ALU scheduler 4, L1D 4KB, L1I 2x4KB,
 * L2 16KB; ROB stays 16) for fast synth/impl turnaround when core performance does not
 * matter -- SoC/device bring-up (e.g. Newport).  Sizes passed explicitly still win. */

/* ALU int matrix scheduler: 4 entries (LG=2), downsized from 8 (LG=3).  The O(N^2)
 * wakeup/select was on the critical path, so 8->4 is a WNS win (timing margin vs
 * metastability) at a small IPC cost -- kept per functional>IPC.  Bump to 3 for full IPC. */
`ifdef TINY_CORE
 `define LG_INT_SCHED_ENTRIES 2
`else
 `define LG_INT_SCHED_ENTRIES 3
`endif
/* usable ALU scheduler entries, at most 1 << LG_INT_SCHED_ENTRIES (e.g. 12 of 16);
 * the top entries are never allocated and synthesis prunes them, as for the LSU */
`ifndef INT_SCHED_ENTRIES
 `define INT_SCHED_ENTRIES (1 << `LG_INT_SCHED_ENTRIES)
`endif

//PHT: the PC-indexed bimodal under the mini-TAGE tagged tables
`ifdef FORMAL
 `define LG_PHT_SZ 2
`else
 `define LG_PHT_SZ 14
`endif

/* Mini-TAGE: the PHT is a PC-indexed bimodal (one entry per 16B fetch line, a 2b
 * counter per slot) plus two tagged tables (T1: 16b history, T2: 48b) of 2^LG_TAGE_SZ
 * per-fetch-line entries {valid, tag, slot, 3b ctr, 2b useful}, each indexed by line
 * pc ^ folded global history; the longest hit overrides the bimodal for the one slot
 * its entry was allocated to.  Single-cycle lookup; update at retire from fetch-time
 * metadata held in the front-end bpu table.  The folds in l1i.sv are written for
 * exactly these widths. */
`define GBL_HIST_LEN 48
`define LG_TAGE_SZ 10
`define TAGE_TAG_W 9

/* branch-predictor update state stays in the front end: each fetch group's PHT index
 * is written to a 2^LG_BPU_TBL_SZ-entry table in l1i, and only that table index rides
 * through decode/ROB to retire (rv64core 291b0cb).  64 entries >> the ~30 insns that
 * can be in flight (FQ 8 + DQ 4 + ROB 16 + stage regs), so a live entry never wraps. */
`define LG_BPU_TBL_SZ 6

//page size
`define LG_PG_SZ 12

`define LG_PRF_ENTRIES 7

`define LG_HILO_PRF_ENTRIES 2

//queue between decode and alloc
`define LG_DQ_ENTRIES 2

//queue between fetch and decode
`define LG_FQ_ENTRIES 3

//rob size
`ifdef FORMAL
 `define LG_ROB_ENTRIES 2
`else
 `define LG_ROB_ENTRIES 4
`endif

/* ROB_ENTRIES may be any EVEN count in (2^(LG-1), 2^LG] (even: two-wide
 * alloc/retire banks the ROB by ptr[0]); defaults to 2^LG_ROB_ENTRIES */
`ifndef ROB_ENTRIES
 `define ROB_ENTRIES (1<<`LG_ROB_ENTRIES)
`endif

`define LG_RET_STACK_ENTRIES 2

/* non-uop queue */
`define LG_UQ_ENTRIES 3
/* mem uop queue */
`define LG_MEM_UQ_ENTRIES 2
/* LSU (exec.sv): age-ordered pool fed by the in-order mem uop queue.  Simple
 * loads are held until answered, plain stores until retired and written; slots
 * also index the l1d-side store buffer */
`ifdef TINY_CORE
 `define LG_MEM_SCHED_ENTRIES 2
`else
 `define LG_MEM_SCHED_ENTRIES 3
`endif
/* usable LSU slots, at most 1 << LG_MEM_SCHED_ENTRIES.  A smaller count (e.g. 12
 * of 16) never allocates the top slots, so their valid bits are constant 0 and
 * synthesis prunes their state in exec and the l1d store buffer */
`ifndef MEM_SCHED_ENTRIES
 `define MEM_SCHED_ENTRIES (1 << `LG_MEM_SCHED_ENTRIES)
`endif
/* mem data queue */
`define LG_MEM_DQ_ENTRIES 2
/* mem uop queue */
`define LG_MQ_ENTRIES 2

/* mem retry queue */
`define LG_MRQ_ENTRIES 3

`define MUL_LAT 3

/* FP unit: fixed-latency pipelined add/sub/mul/compare (mirrors mipscore fpu.sv).
 * FP completes on its own ROB port (complete_bundle_2), so no shared wb-bitvec. */
`define FPU_LAT 4
`define FP_MAX_LAT `FPU_LAT
/* renamed FP condition-code (FCR) register file */
`define LG_FCR_PRF_ENTRIES 2
/* FP issue queue (in-order, mirrors the int UQ) */
`define LG_FP_UQ_ENTRIES 3

/* nu_divider worst case = IDLE -> CLZ -> DIVIDE(M_WIDTH) -> PACK -> WAIT: one
 * cycle longer than the old fixed divider (the extra CLZ state), so the writeback
 * reservation is M_WIDTH+2 (== rv64core DIV64_LAT=66 for M_WIDTH=64).  Must be
 * >= the worst-case latency or the deadlock backstop under-reserves. */
`define DIV32_LAT (`M_WIDTH+2)

`define MAX_LAT (`DIV32_LAT)


// cacheline length (in bytes)
/* L1D_STATE_PROFILE: per-state cycle occupancy of the L1D FSM, dumped every
 * L1D_PROFILE_PERIOD cycles.  Off by default -- pure instrumentation. */
//`define L1D_STATE_PROFILE 1   /* uncomment to dump L1D FSM occupancy */
`ifndef L1D_PROFILE_PERIOD
 `define L1D_PROFILE_PERIOD 100000000
`endif

`define LG_L1D_CL_LEN 4

//number of sets in direct mapped cache
/* GEOMETRY OVERRIDE: each size below is wrapped in `ifndef, so ANY of them can be set
 * straight from the build command line and wins over every branch here:
 *     SV2V_DEFINES="... LG_L2_NUM_SETS=8"      ./gen_mipscore.sh     (FPGA)
 *     make VFLAGS_EXTRA=+define+LG_L2_NUM_SETS=8                     (verilator)
 * A size is a NUMBER, so pass the number -- this replaces the per-size boolean knobs
 * (ENABLE_L1_4K, ENABLE_L2_4K, ...) that were accreting one `elsif per experiment,
 * and the chosen value is echoed into the build log so the artifact records what it
 * actually is.  The branches below remain the DEFAULTS when nothing is passed. */
`ifndef LG_L1D_NUM_SETS
`ifdef FORMAL
 `define LG_L1D_NUM_SETS 2
`elsif TINY_CORE
 `define LG_L1D_NUM_SETS 8    // 256 sets x 16B = 4KB (one page: no colours)
`else
 `define LG_L1D_NUM_SETS 10   // 1024 sets x 16B = 16KB
`endif
`endif
/* L1D set colour bits: the index bits above the page offset (2 at 16KB, 4 at 64KB);
 * the inclusive L2 records the colour each line lives at (pidx).  1 when the L1D
 * fits in a page (no colours; the bit is then always 0). */
`define L1D_N_COLOUR (((`LG_L1D_CL_LEN + `LG_L1D_NUM_SETS) > `LG_PG_SZ) ? (`LG_L1D_CL_LEN + `LG_L1D_NUM_SETS - `LG_PG_SZ) : 1)


/* L1I: 2 ways of LG_L1I_NUM_SETS sets (2 x 16KB = 32KB with the default 1024 sets).
 * 16KB per way keeps the index inside the VIPT alias bits the direct-mapped L1I already
 * had.  1-bit/set LRU. */
`ifndef LG_L1I_NUM_SETS
`ifdef FORMAL
 `define LG_L1I_NUM_SETS 2
`elsif TINY_CORE
 `define LG_L1I_NUM_SETS 8    // 2 x 4KB
`else
 `define LG_L1I_NUM_SETS 10   // 1024 sets x 16B = 16KB (4KB direct-mapped thrashed dhry_henny code -> L1I conflict misses)
`endif
`endif


// EXPERIMENT: shrink the L2 to 4 lines (LG_L2_NUM_SETS=2).  Keeps the correct
// write-back path but a 4-set direct-mapped L2 aliases constantly, so a
// speculatively-filled line is evicted almost immediately and can't survive as a
// stale reservoir to a later read (the R10000-class non-coherent-DMA bug).
// Comment out to restore the full 128KB L2.
//`define ENABLE_L2_TINY 1
// EXPERIMENT: fully bypass the L2 as a cache (see l2.sv) -- data ops go straight
// to DRAM, L2 holds nothing.  Comment out to restore the write-back L2.
//`define ENABLE_L2_NOCACHE 1   // off by default on main; enable for the L2-bypass (non-coherent-DMA) workaround

`ifndef LG_L2_NUM_SETS
`ifdef FORMAL
 `define LG_L2_NUM_SETS 2
`elsif TINY_CORE
 `define LG_L2_NUM_SETS 10       /* 1024 lines x 16B = 16KB */
`elsif ENABLE_L2_TINY
 `define LG_L2_NUM_SETS 2        /* 4 lines x 16B = 64B -- effectively no retention */
`else
 `ifdef TINY_DEBUG_L2
  `define LG_L2_NUM_SETS 3
 `elsif BIG_SIM_L2
  `define LG_L2_NUM_SETS 16     /* 65536 lines x 16B = 1MB (sim-only; too big for FPGA BRAM) */
 `else
  `define LG_L2_NUM_SETS 13      /* 8192 lines x 16B = 128KB (restored for debug bit; deep trace lives in DRAM, not BRAM) */
 `endif
`endif
`endif

/* L2_WAYS: L2 associativity, any integer >= 1 (the way select is one-hot).
 * LG_L2_NUM_SETS is then the sets PER WAY, so the L2 holds
 * L2_WAYS * 2^LG_L2_NUM_SETS * 16 B (512KB 2-way = L2_WAYS=2 LG_L2_NUM_SETS=14).
 * 1 is the direct-mapped L2.  Replacement is NRU (LRU at 2 ways).  With
 * ENABLE_R10000 at most 2: the index-form block op names the way with address bit 0. */
`ifndef L2_WAYS
 `define L2_WAYS 1
`endif
/* L2_SEL_STAGE (off unless defined; only with L2_WAYS > 1): spend one more L2 cycle
 * per lookup so the N-way tag compare and the way mux in front of the 128-bit data
 * are in different cycles (FPGA timing; l2.sv r_way / r_hit). */



`define M_WIDTH (1 << `LG_M_WIDTH)

/* Physical address width. VAs stay `M_WIDTH (64); physical addresses (cache tags,
 * the memory bus, TLB PA, L2) are PA_WIDTH. R4000 = 36; IRIX/Indy needs only 29
 * (kseg0 mask is 0x1fffffff = 29 bits). Shmoo {29,32,36} for the area/timing curve. */
`define PA_WIDTH 36

/* Supported virtual-address bits within a region (MIPS SEGBITS). A non-compat 64b
 * VA must fit in SEGBITS, i.e. VA[61:SEGBITS]==0, else Address Error (Sail
 * TLBTranslate MAX_VA). R4000 = 40; R10000 = 44. This also bounds the VPN width
 * carried through the TLB/CAM, so shrinking it saves bits on the critical path. */
`ifdef ENABLE_R10000
`define SEGBITS 44
`else
`define SEGBITS 40
`endif
/* VPN2 = VA[SEGBITS-1:13]: what a TLB entry, EntryHi and BadVPN2 hold (27 / 31 bits) */
`define VPN2_WIDTH (`SEGBITS - 13)

/* Page-frame-number width = PA_WIDTH - 12 (4KB page offset). The TLB stores
 * PFN this wide (so PA = {pfn, va[11:0]} is exactly PA_WIDTH and can never exceed
 * it -- no translate-time PA-range check needed). 36-bit PA -> 24-bit PFN. */
`define PFN_WIDTH (`PA_WIDTH - 12)

/* PA bits the TLBs actually STORE (dtlb, itlb + micro-ITLB, exec's TLBR shadow):
 * everything IP22/henry maps is below 0x20000000, so 29 bits; the stored PFN is
 * zero-filled up to PFN_WIDTH on read and PA_WIDTH stays 36 everywhere else.  A
 * PFN with bits set above TLB_PA_WIDTH aliases low (no PA-range check). */
`ifndef TLB_PA_WIDTH
 `ifdef ENABLE_R10000
  `define TLB_PA_WIDTH 31
 `else
  `define TLB_PA_WIDTH 30
 `endif
`endif
`define TLB_PFN_WIDTH (`TLB_PA_WIDTH - 12)

/* EntryLo's PFN as the architecture defines it -- what dmtc0 / tlbwi / tlbr / dmfc0 keep
 * (exec.sv's EntryLo registers and the TLBR shadow RAM): the R10000's is 28 bits,
 * EntryLo[33:6].  The translating TLBs still store only TLB_PFN_WIDTH: IRIX keeps
 * software bits (the PFN lock among them) just above the PFN, they reach EntryLo as PA
 * bits 32 and up, and the board decodes 32 -- so translation drops them, tlbr must not. */
`ifdef ENABLE_R10000
`define ENTRYLO_PFN_WIDTH 28
`else
`define ENTRYLO_PFN_WIDTH `PFN_WIDTH
`endif

/* JTLB entry count -- the knob for the TLB-CAM timing tradeoff. R4000/R4400 is
 * architecturally 48 (IRIX + Linux both hardcode it by PRId -- there's no Config1
 * MMU-size reg on R4x00), so 48 is the default and the ONLY value IRIX accepts.
 * Set 16 for a Linux-only, timing-optimized FPGA build: the fully-associative TLB
 * CAM is henry's #1 timing path (48->16 measured WNS -0.240 -> +0.191, passes),
 * but it ALSO requires a matching Linux cpu-probe.c `c->tlbsize = 16` and BREAKS
 * IRIX. The keeper fix (both OSes + the timing win) is a micro-TLB in front of a
 * 48-entry JTLB. Single source of truth for tlb.sv (N) + exec.sv (Random reset/
 * wrap + shadow depth); flip here, nowhere else.  ENABLE_R10000 = 64 entries (the
 * R10000's JTLB); interpret.hh derives the same value for the C++ checker. */
`ifdef ENABLE_R10000
 `define N_TLB_ENTRIES 64
`else
 `define N_TLB_ENTRIES 48
`endif

/* Micro-ITLB: a small fully-associative cache of translations in front of the
 * 48-way JTLB CAM (itlb.sv).  Hit = 1-cycle translate (skips WAIT_FOR_TLB); miss =
 * probe the 48-way, install with LFSR-random replacement.  Flushed on TLBWR/TLBWI
 * (tlb_entry_in_valid) and on ASID change.  Small = small CAM = closes timing AND
 * removes the per-fetch JTLB re-prime stall.  Power of 2 (for the LFSR replace). */
`define N_UITLB_ENTRIES 2

/* TEMPORARY sim experiment (revert before commit): inject extra timer IRQs to
 * crank exception frequency ~100x and hunt the "corrupt after an interrupt"
 * mapped-corruption bug under Verilator. Period in core cycles between injected
 * IRQs (normal tick ~= 400000 cyc at HZ=250). NOT for synth. */
/* `define TIMER_ACCEL 1   -- DISABLED: the injected timer ticks advance jiffies
 * (fast-time) and wedge the boot in a poll loop before the initcalls. Using random
 * memory latency alone to perturb timing instead. */
`define TIMER_ACCEL_PERIOD 32'd40000

/* Per-structure block-RAM synthesis-attribute guards. Defined as the attribute =
 * force that array into block RAM (frees the LUT/FF fabric, which is the bottleneck
 * on Ultra96); define empty to let Vivado choose (FF/LUTRAM). These apply only to
 * plain INDEXED RAMs -- the associative TLB CAMs (l1i/l1d r_tlb) must stay FFs.
 *   TLB_SHADOW_RAM_STYLE -> exec's CP0 maintenance shadow TLB (r_shadow_tlb)
 *   RF_RAM_STYLE         -> the rf4r2w register-file banks (int/FP/hilo PRFs) */
`define TLB_SHADOW_RAM_STYLE (* ram_style = "block" *)
/* rw_addr_collision: force Vivado to insert explicit read-during-write BYPASS
 * logic on the register-file banks.  Two reasons:
 *   1. ram_style="block" is NOT being honoured -- 4 read + 2 write ports exceed
 *      what a BRAM can do, so synthesis reports
 *        [Synth 8-6849] Infeasible attribute ram_style = "block" ... using LUTRAM
 *      and the banks are built from ~1678 LUTs of REPLICATED distributed RAM.
 *   2. The 2026-09-02 captures put the fault in a same-cycle read/write window on
 *      exactly these arrays, and today nothing but the operand mux covers that
 *      collision -- there is no RAM-level bypass.  AMD documents a bug class where
 *      synthesized hardware diverges from RTL simulation on RAM address collisions,
 *      with rw_addr_collision as the documented remedy (UG901 RAM_STYLE; see also
 *      beyond-circuits.com 2019/10 "RAM address conflicts and a Vivado synthesis
 *      bug").  That matches the shape of this bug: reproduces on silicon, will not
 *      reproduce in 1.24e9 Verilator cycles.
 * If the fault survives this, the whole RAM-collision class is eliminated rather
 * than merely suspected. */

`define RF_RAM_STYLE         (* ram_style = "block" *)

/* CP0 PRId (processor identification) values. imp field is bits [15:8];
 * the R4000 family shares imp=0x04 and is distinguished by the revision byte. */
`define PRID_R4000  32'h00000400   /* imp 0x04, rev 0x00 */
`define PRID_R4400  32'h00000440   /* imp 0x04, rev 0x40 */
`define PRID_R4600  32'h00002020   /* imp 0x20, rev 0x20 */
`define PRID_R10000 32'h00000900   /* imp 0x09, rev 0x00 */
/* IRIX /unix branches on PRId.IMP in `start`: imp 0x20 (R4600) takes the
 * Indy per-CPU init path; imp 0x04 (R4000/R4400) falls through to a different
 * cache/TLB-refill path that diverges before the KPTEBASE page-table backing
 * (MAME_QUESTIONS.md Q5). The old R4000/R4400 divergence turned out to be a
 * since-fixed TLB bug: R4400 now reaches the SCSI scan, and unlike R4600 (fixed
 * 32-byte L1 line) its Config DB bit lets IRIX manage 16-byte lines matching
 * r9999's LG_L1D_CL_LEN=4. Present R4400. */
/* Which MIPS cache-coherency attributes (xkphys VA[61:59], EntryLo C) cache.  The R4400
 * model caches only CCA 3 (cacheable noncoherent: what IRIX/Linux on an Indy use).  The
 * R10000's coherent CCAs 4 (exclusive) and 5 (exclusive-on-write) are cacheable too and,
 * with one CPU, behave as 3 -- and the IP28 kernel runs at xkphys CCA 5 (0xa8...): as
 * uncached it ran wholly uncached, half-aliased with its CCA 3 K2 mappings. */
`ifdef ENABLE_R10000
`define CCA_CACHED(c) (((c) == 3'd3) || ((c) == 3'd4) || ((c) == 3'd5))
`else
`define CCA_CACHED(c) ((c) == 3'd3)
`endif

/* I/O physical space: the reserved range, the GIO slots, MC, HPC3 and IOC
 * (0x18000000-0x1fbfffff; the PROM at 0x1fc00000 runs and reads cached), plus on
 * IP28 the EISA window.  A CACHED access here never leaves the core (l1d.sv): an
 * out-of-order core issues cached misses speculatively, and a garbage address in
 * I/O space would read a device (side effects) or trip the MC's unsquashable GIO
 * time-out + bus-error interrupt.  Real software only reaches I/O space uncached.
 *   IP22: the access completes as if the space read 0 (stores are dropped).
 *   IP28: precise DBE on the instruction, as the R10000 does for an ERR completion
 *         of a block read (the IP28 module rejects cached I/O; IRIX checks this at
 *         boot: "Processor Module allows GIO speculation"). */
`ifdef ENABLE_R10000
`define IS_IO_PA(pa) ((((pa) >= `PA_WIDTH'(36'h18000000)) && ((pa) < `PA_WIDTH'(36'h1fc00000))) || \
		      (((pa) >= `PA_WIDTH'(36'h00080000)) && ((pa) < `PA_WIDTH'(36'h000a0000))))
`else
`define IS_IO_PA(pa) (((pa) >= `PA_WIDTH'(36'h18000000)) && ((pa) < `PA_WIDTH'(36'h1fc00000)))
`endif

`ifdef ENABLE_R10000
/* IP28: an R10000 rev 2.5 (0x0925, as IRIS and indysim report; the IP28 kernel
 * panics in r1nk_perf_architecture on an R4400 PRId), its FPU (FIR imp 0x09), and
 * the R10000 Config layout: IC = DC = 32 KB [31:29]/[28:26], BE [15], SB = 128-byte
 * secondary lines [13], SS = 0 (512 KB) [18:16], K0 = 2.  SS must be at least the
 * L2's real size: the kernel's index-op sweep (l2.sv MEM_BLK_IDX) covers what
 * Config claims. */
`define PRID_VALUE  32'h00000925
`define FIR_VALUE   32'h00000900
`define CONFIG_VALUE_BE 32'h6c00a002
`else
`define PRID_VALUE  `PRID_R4400
`define FIR_VALUE   32'h00000500   /* imp 0x05 (R4000 FPU), rev 0 */
`define CONFIG_VALUE_BE 32'h0002e483  /* see exec.sv CP0 'd16 */
`endif

/* Config.BE (bit 15) follows the build: 0 for a little-endian (MIPS_EL) core */
`ifdef BIG_ENDIAN
`define CONFIG_VALUE (`CONFIG_VALUE_BE)
`else
`define CONFIG_VALUE (`CONFIG_VALUE_BE & 32'hffff7fff)
`endif

`define LG_BTB_SZ 7
/* mini-ITTAGE: one tagged indirect-target table over the PC-indexed BTB (see l1i.sv) */
`define LG_ITT_SZ 8
`define ITT_TAG_W 9

/* Poison for a COLD/INVALID branch-target prediction.  MUST NOT be zero.
 *
 * The tagless BTB returns its "no entry" value straight into n_pc with no
 * validity check at the use site, so every cold indirect call speculatively
 * fetches it.  With that value = 0, a wild jump to 0 is AMBIGUOUS: it looks
 * identical to a genuine NULL function pointer in the program (which is what
 * the 2026-08-24 __split_vma oops looked like).  A distinct poison separates
 * the two in a crash dump: land here => the PREDICTOR produced it; land on 0
 * => it was real data.
 *
 * Kept in USER space and 4-byte aligned ON PURPOSE.  A kernel-space poison
 * would turn the routine cold-indirect speculative fetch from a TLB miss into
 * a privilege AdEL, changing the fault class in exactly the squash window
 * under investigation; an unaligned one may not fault cleanly at all (see the
 * Sail conformance gap on address-errors for out-of-range fetch). */
`define BTB_POISON_PC 64'h00000000deadcafc

typedef enum logic [5:0] {
   MEM_LB   = 6'd0,
   MEM_LBU  = 6'd1,
   MEM_LH   = 6'd2,
   MEM_LHU  = 6'd3,
   MEM_LW   = 6'd4,
   MEM_SB   = 6'd5,
   MEM_SH   = 6'd6,
   MEM_SW   = 6'd7,
   MEM_SWR  = 6'd8,
   MEM_SWL  = 6'd9,
   MEM_LWR  = 6'd10,
   MEM_LWL  = 6'd11,
   MEM_SC   = 6'd12,
   MEM_TLBP = 6'd13,
   MEM_LD   = 6'd14,
   MEM_SD   = 6'd15,
   MEM_LWU  = 6'd16,
   MEM_LDL  = 6'd17,
   MEM_LDR  = 6'd18,
   MEM_SDL  = 6'd19,
   MEM_SDR  = 6'd20,
   MEM_LL   = 6'd21,   /* load-linked word  */
   MEM_LLD  = 6'd22,   /* load-linked dword */
   MEM_SCD  = 6'd23,   /* store-conditional dword */
   MEM_INVL = 6'd24,   /* L2 line invalidate -- CACHE DMA-in drop; a dirty L2 line (or a dirty
                        * other-colour L1D copy found by the alias probe) is written back first */
   MEM_MOV  = 6'd25,   /* GPR<->FPR move: data carried in req.addr, echoed by L1D (no memory access) */
   MEM_WB   = 6'd26,   /* CACHE writeback-through: L2 hit -> flush line to DRAM + invalidate;
                        * L2 miss -> write the carried data straight to DRAM (so a CACHE
                        * D-writeback reaches memory instead of sitting dirty in L2) */
   MEM_CHWB    = 6'd27, /* CACHE D Hit-Writeback: mem-pipe (dtlb-translated) per-line op */
   MEM_CHWBINV = 6'd28, /* CACHE D Hit-Writeback-Invalidate (mem-pipe) */
   MEM_CHINV   = 6'd29, /* CACHE D Hit-Invalidate, no WB (DMA-in drop; mem-pipe) */
   MEM_SNOOP_INVL = 6'd30, /* DMA-coherence snoop: drop the L2 line, DISCARD even if dirty
                           * (a stale prior-owner dirty line must not clobber DMA data), and
                           * emit NO L1 response (the request came from the snoop FIFO, not an L1) */
   MEM_PGDROP = 6'd31, /* injected page drop (XPG_INV, after a DMA deposit): drop the L2 line
                        * WITHOUT writeback and ack the L1D; rsp_data[0] = the line was dirty
                        * (never expected: the pre-transfer XPG_WBINV cleaned the page) */
   /* R10000 secondary-cache ops (CA_BLK_*): one request for the 128-byte block at
    * PA & ~0x7f, sequenced by the L2.  L1 -> L2 only: the L2's memory-side opcode
    * stays 5 bits and never carries these. */
   MEM_BLK_WBINV = 6'd32,  /* Hit WB-Inv S (0x17) */
   MEM_BLK_INV   = 6'd33,  /* Hit Inv S (0x13): drop, no writeback */
   MEM_BLK_IDX   = 6'd34   /* Index WB-Inv S (0x03): the sets the address indexes */
} mem_op_t;

/* What a MIPS CACHE instruction does to this core's caches.  The encodings
 * (insn[20:16]) differ by CPU -- decode_mips.sv maps them with one table per CPU
 * model (r4400_cache_act / r10k_cache_act, chosen by ENABLE_R10000) -- and
 * everything past decode sees only these actions.  CA_I_LINE_INV..CA_D_LINE_INV
 * are the serializing retire-time actions the ROB carries (kept in the low two
 * bits); CA_NOP and the CA_D_HIT_* become a NOP uop and the CHINV/CHWBINV/CHWB
 * mem uops in decode.  CA_BLK_* are the R10000 secondary-cache ops: a 128-byte L2
 * block, inclusive of the L1s. */
typedef enum logic [3:0] {
   CA_NONE            = 4'd0,  /* not a CACHE op */
   CA_I_LINE_INV      = 4'd1,  /* invalidate the L1I set the EA indexes (both ways) */
   CA_D_LINE_WB       = 4'd2,  /* flush_cl: write back the L1D line at the EA */
   CA_D_LINE_INV      = 4'd3,  /* flush_cl: drop the L1D line at the EA, no writeback */
   CA_NOP             = 4'd4,  /* no cache effect (barrier, tag/data diagnostics, CDX) */
   CA_D_HIT_INV       = 4'd5,  /* CHINV mem uop: translated, drop the line */
   CA_D_HIT_WBINV     = 4'd6,  /* CHWBINV mem uop */
   CA_D_HIT_WB        = 4'd7,  /* CHWB mem uop */
   CA_BLK_INDEX_WBINV = 4'd8,  /* R10000 Index WB-Inv S: the 128 B block at the index */
   CA_BLK_HIT_INV     = 4'd9,  /* R10000 Hit Inv S: the 128 B block, translated */
   CA_BLK_HIT_WBINV   = 4'd10  /* R10000 Hit WB-Inv S */
} cache_act_t;

/* MIPS R10000 exception ordering 
* Cold Reset (highest priority)
* Soft Reset
* Nonmaskable Interrupt (NMI)‡
* Cache error –– Instruction cache*
* Cache error –– Data cache*
* Cache error –– Secondary cache*
* Cache error –– System interface*
* Address error –– Instruction fetch
* TLB refill –– Instruction fetch
* TLB invalid –– Instruction fetch
* Bus error –– Instruction fetch
* Integer overflow, 
* Trap, 
* System Call,
* Breakpoint, 
* Reserved Instruction, 
* Coprocessor Unusable
* Floating-Point Exception
* Address error –– Data access
* TLB refill –– Data access
* TLB invalid –– Data access
* TLB modified –– Data write
* Watch
* Bus error –– Data access
* Interrupt (lowest priority)
*/

typedef enum logic [4:0] {
 NO_ERROR = 5'd0,			   
 IC_ERROR = 5'd1,
 DC_ERROR = 5'd2,
 IA_ERROR = 5'd3, /* instruction address error */
 ITLB_REFILL_ERROR = 5'd4,
 ITLB_INVALID_ERROR = 5'd5,
 INSN_BUS_ERROR = 5'd6,
 INT_OVERFLOW = 5'd7,
 RESERVED_INSN = 5'd8,
 COPROC_UNUSABLE = 5'd9,
 FP_EXCEPTION = 5'd10,
 DA_ERROR = 5'd11, /* data address error */
 DTLB_REFILL_ERROR = 5'd12,
 DTLB_INVALID_ERROR = 5'd13,
 DTLB_MODIFIED_ERROR = 5'd14,
 DATA_BUS_ERROR	= 5'd15,
 BR_MISPREDICT = 5'd16			  
} exception_t;


function logic [31:0] bswap32(logic [31:0] in);
`ifdef BIG_ENDIAN
   return {in[7:0], in[15:8], in[23:16], in[31:24]};
`else
   return in;
`endif
endfunction

function logic [15:0] bswap16(logic [15:0] in);
`ifdef BIG_ENDIAN
   return {in[7:0], in[15:8]};
`else
   return in;
`endif
endfunction

function logic sext16(logic [15:0] in);
`ifdef BIG_ENDIAN
   return in[7];
`else
   return in[15];
`endif
endfunction

/* Byte offset that selects an LWL/LWR/SWL/SWR (ua_off2) or LDL/LDR/SDL/SDR (ua_off3) merge arm.
 * The arms are written for big-endian on the endian-corrected (bswap) value; little-endian
 * LWL/LWR at byte offset k is big-endian LWL/LWR at 3-k (7-k for the doubleword ops). */
function logic [1:0] ua_off2(logic [1:0] a);
`ifdef BIG_ENDIAN
   return a;
`else
   return ~a;
`endif
endfunction

function logic [2:0] ua_off3(logic [2:0] a);
`ifdef BIG_ENDIAN
   return a;
`else
   return ~a;
`endif
endfunction

function logic [`M_WIDTH-1:0] sign_extend32(logic [31:0] in);
   logic [`M_WIDTH-1:0]	x;
   x = {   {(`M_WIDTH-32){in[31]}}, in};
   return x;
endfunction // is_mult

function logic [`M_WIDTH-1:0] zero_extend32(logic [31:0] in);
   logic [`M_WIDTH-1:0]	x;
   x = {   {(`M_WIDTH-32){1'b0}}, in};
   return x;
endfunction // is_mult

`endif
//`define GHOST_DEBUG 1  // TLB side-effect trace (spray bug diagnosis)
//`define CHOP_DEBUG 1  // l1d mem-pipe CACHE-op trace
