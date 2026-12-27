`include "uop.vh"
`include "rob.vh"

`ifdef VERILATOR
import "DPI-C" function void report_exec(input int int_valid, 
					 input int int_blocked,
					 input int mem_valid, 
					 input int mem_blocked,
					 input int fp_valid, 
					 input int fp_blocked,
					 input int iq_full,
					 input int mq_full,
					 input int fq_full,
					 input int blocked_by_store,
					 input int int_ready
					 );
/* checkpoint resume seeds (Verilator only): full control-register + HILO state */
import "DPI-C" function int     have_checkpoint();
import "DPI-C" function int     loadcp0(input int regid);
import "DPI-C" function longint loadcp0_64(input int regid);
import "DPI-C" function longint loadhilo(input int half);
import "DPI-C" function int     loadfcsr();
`endif

module exec(clk, 
	    reset,
	    ip6,
	    ip5,
	    ip4,
	    ip3,
	    ip2,
	    retire,
	    retire_two,
	    single_step,
	    core_epc,
	    core_wr_epc,
	    core_cause,
	    core_ce,
	    core_wr_cause,
	    core_wr_badvaddr,
	    core_badvaddr,
	    core_fcsr_we,
	    core_fcsr_cause6,
	    core_fcsr_flags5,
	    exec_epc,
	    cause_ip,
	    core_wr_tlbp,
	    core_tlbp_hit,
	    core_tlbp_index,
	    save_to_tlb_regs,
	    asid,
	    sr_bev,
	    sr_exl,
	    exc_in_delay,
	    in_kernel_mode,
	    in_supervisor_mode,
	    in_user_mode,
	    in_64b_user_mode,
	    in_64b_supervisor_mode,
	    cu1,
	    fr,
	    in_64b_kernel_mode,
	    putchar_fifo_out,
	    putchar_fifo_empty,
	    putchar_fifo_pop,
	    putchar_fifo_wptr,
	    putchar_fifo_rptr,
`ifdef VERILATOR
	    clear_cnt,
`endif
	    divide_ready,
	    ds_done,
	    restart_complete,
	    head_of_rob_ptr_valid,
	    head_of_rob_ptr,
	    dbg_exec_snap,
	    next_head_of_rob_ptr,
	    head_of_rob_ds_committable,
`ifdef VIVT_L1D
	    mem_quiet,
`endif
	    retire_cp0_valid,
	    retire_cp0_staged,
	    retire_cp0_rob_ptr,
	    cpr0_status_reg,
	    uq_wait,
	    mq_wait,
	    fp_uq_wait,
	    dbg_memop_idx,
	    dbg_memop_pc,
	    uq_full,
	    uq_next_full,
	    uq_uop,
	    uq_uop_two,
	    uq_push,
	    uq_push_two,
	    complete_bundle_1,
	    complete_valid_1,
	    complete_bundle_2,
	    complete_valid_2,
	    complete_bundle_3,
	    complete_valid_3,
	    mem_req,
	    mem_req_valid, 
	    mem_req_ack,
	    //tell rob store data has been read
	    core_store_data_ptr,
	    core_store_data_ptr_valid,
	    mem_rsp_dst_ptr,
	    mem_rsp_dst_valid,
	    mem_rsp_fp_dst,
	    mem_rsp_fp_merge,
	    mem_rsp_fp_hi,
	    mem_rsp_fp_pres,
	    mem_rsp_rob_ptr,
	    mem_rsp_load_data,
	    mem_rsp_valid,
	    mem_rsp_lsu_hold,
	    mem_rsp_lsu_idx,
	    mem_blk_valid,
	    mem_blk_code,
	    mem_blk_st,
	    mem_wake_valid,
	    mem_st_done_valid,
	    mem_st_done_idx,
	    lsu_sb,
	    restart_color,
	    mem_color_pending,
	    retired_rob_ptr_valid,
	    retired_rob_ptr_two_valid,
	    retired_rob_ptr,
	    retired_rob_ptr_two,
	    tlb_entry_out,
	    tlb_entry_out_valid,
	    irq_pending,
	    cp0_count,
	    cp0_random
	    );
   input logic clk;
   input logic reset;
   input logic ip6;
   input logic ip5;
   input logic ip4;
   input logic ip3;
   input logic ip2;
   input logic retire;
   input logic retire_two;
   input logic single_step;
   input logic [`M_WIDTH-1:0] core_epc;
       
   input logic		      core_wr_epc;
   input logic [4:0]	      core_cause;
   input logic [1:0]	      core_ce;     /* Cause.CE (coprocessor #) for a CpU exception */
   input logic		      core_wr_cause;
   input logic		      core_wr_badvaddr;
   input logic [`M_WIDTH-1:0] core_badvaddr;
   /* FCSR (FCR31) update from retire/fault: set the Cause field (bits 17:12) and
    * OR sticky exceptions into the Flags field (bits 6:2). */
   input logic		      core_fcsr_we;
   input logic [5:0]	      core_fcsr_cause6;  /* {E,V,Z,O,U,I} this op raised */
   input logic [4:0]	      core_fcsr_flags5;  /* {V,Z,O,U,I} to OR into Flags (0 on a trap) */

   output logic [`M_WIDTH-1:0] exec_epc;
   input logic		       save_to_tlb_regs;
   input logic		       core_wr_tlbp;
   input logic		       core_tlbp_hit;
   input logic [5:0]	       core_tlbp_index;
   
   output logic [7:0]	       asid;
   output logic [7:0]	       cause_ip;   /* Cause.IP[7:0] pending bits, for co-sim ISR dispatch */

   output logic		       sr_bev;
   output logic		       sr_exl;

   input logic			exc_in_delay;
   output logic			in_kernel_mode;
   output logic			in_supervisor_mode;
   output logic			in_user_mode;

   output logic			in_64b_kernel_mode;
   output logic			in_64b_supervisor_mode;
   output logic			in_64b_user_mode;
   output logic			cu1;   /* Status.CU1 (FPU enable) -> decode CP1 CpU gate */
   output logic			fr;    /* Status.FR (FP reg mode) -> decode FR=0 odd-reg gate */
   output logic			irq_pending;
   output logic [31:0]		cp0_count;
   output logic [5:0]		cp0_random;   /* CP0 Random, for the co-sim checker (timing-dependent) */

   
   output logic [7:0]		putchar_fifo_out;
   output logic       putchar_fifo_empty;
   input logic 	      putchar_fifo_pop;
   output logic [3:0] putchar_fifo_wptr;
   output logic [3:0] putchar_fifo_rptr;   
   
`ifdef VERILATOR
   input logic [31:0] clear_cnt;
`endif
   output logic       divide_ready;
   input logic ds_done;
   input logic restart_complete;
   input logic head_of_rob_ptr_valid;
   input logic [`LG_ROB_ENTRIES-1:0] head_of_rob_ptr;
   output logic [319:0] dbg_exec_snap;   /* STALL_SNAP: head/scheduler/LSU/PRF state for the AXI debug port */
   input logic [`LG_ROB_ENTRIES-1:0] next_head_of_rob_ptr;
   input logic			     head_of_rob_ds_committable;
`ifdef VIVT_L1D
   input logic			     mem_quiet;
`endif
   /* a CP0 writer (uop.vh is_cp0_wr) retired last cycle; staged = (D)MTC0, whose data
    * is committed from r_cp0_stage_* at retire_cp0_rob_ptr */
   input logic			     retire_cp0_valid;
   input logic			     retire_cp0_staged;
   input logic [`LG_ROB_ENTRIES-1:0] retire_cp0_rob_ptr;
   output logic [31:0]     cpr0_status_reg;
      
   localparam N_ROB_ENTRIES = (1<<`LG_ROB_ENTRIES);   
   output logic [N_ROB_ENTRIES-1:0]  uq_wait;
   output logic [N_ROB_ENTRIES-1:0]  mq_wait;
   output logic [N_ROB_ENTRIES-1:0]  fp_uq_wait;
   /* DEBUG: ROB-indexed PC of the last memory op scheduled into each ROB slot.
    * Written at the one-mem-op-per-cycle schedule point (t_pop_mem_uq); survives
    * squash (only overwritten when the slot is reused).  Snarfed by rob index to
    * identify a memory op that stranded its L1D r_rob_inflight bit but never
    * retired (the applu FP-wedge orphan). */
   input logic [`LG_ROB_ENTRIES-1:0] dbg_memop_idx;
   output logic [31:0] 		     dbg_memop_pc;
   
   output logic 			     uq_full;
   output logic 			     uq_next_full;
   
   input 				     uop_t uq_uop;
   input 				     uop_t uq_uop_two;
   
   input logic 				     uq_push;
   input logic 				     uq_push_two;
   
   output 	complete_t complete_bundle_1;
   output logic complete_valid_1;
   output 	complete_t complete_bundle_2;
   output logic complete_valid_2;
   /* SECOND_EXEC_PORT cheap-ALU completions (constant 0 without the knob) */
   output 	complete_t complete_bundle_3;
   output logic complete_valid_3;


   output 	mem_req_t mem_req;
   output 	logic mem_req_valid;
   input logic 	      mem_req_ack;

   
   output logic [`LG_ROB_ENTRIES-1:0] core_store_data_ptr;
   output logic 		      core_store_data_ptr_valid;
   
   
   input logic [`LG_PRF_ENTRIES-1:0] mem_rsp_dst_ptr;
   input logic 			     mem_rsp_dst_valid;
   input logic 			     mem_rsp_fp_dst;
   input logic 			     mem_rsp_fp_merge;   /* FR=0 lwc1 merge */
   input logic 			     mem_rsp_fp_hi;
   input logic [31:0]		     mem_rsp_fp_pres;
   input logic [`M_WIDTH-1:0]	     mem_rsp_load_data;
   input logic [`LG_ROB_ENTRIES-1:0] mem_rsp_rob_ptr;
   /* LSU: a completing simple load frees its entry (mem_rsp_valid & lsu_hold);
    * a block parks it with a code; a wakeup makes it issuable again */
   input logic 			     mem_rsp_valid;
   input logic 			     mem_rsp_lsu_hold;
   input logic [`LG_MEM_SCHED_ENTRIES-1:0] mem_rsp_lsu_idx;
   input logic 			     mem_blk_valid;
   input 			     blk_code_t mem_blk_code;
   input logic [(1<<`LG_MEM_SCHED_ENTRIES)-1:0] mem_blk_st;
   input logic 			     mem_wake_valid;
   input logic 			     mem_st_done_valid;
   input logic [`LG_MEM_SCHED_ENTRIES-1:0] mem_st_done_idx;
   output 			     lsu_sb_t lsu_sb;
   /* restart color: flips at every restart; stamped into each memory request */
   output logic 		     restart_color;
   /* a request of color c is between issue and the l1d (AGU stage / request FIFO) */
   output logic [1:0] 		     mem_color_pending;
   /* retirement: a plain store in the LSU becomes committable */
   input logic 			     retired_rob_ptr_valid;
   input logic 			     retired_rob_ptr_two_valid;
   input logic [`LG_ROB_ENTRIES-1:0] retired_rob_ptr;
   input logic [`LG_ROB_ENTRIES-1:0] retired_rob_ptr_two;

   /* int-domain mem writeback: an FP mem result (mem_rsp_fp_dst) writes the FP
    * PRF, not the int PRF.  int/FP physical reg numbers OVERLAP, so int-domain
    * wakeup/bypass must gate on this -- else an FP load whose FP pdst happens to
    * equal an int op's source pdst would falsely forward FP data into the int op. */
   /* PRODUCER-SIDE $zero GUARD (mem).  rf4r2w refuses to WRITE physreg 0
    * (wrptr0 != 'd0, the r0/SSNOP fix) but nothing refused to BYPASS onto it: a
    * producer with dst==0 was blocked from the register file yet would still
    * forward its result to every consumer reading $zero.  That asymmetry is the
    * hazard; the decode-side work only removed some of the readers.  Qualifying
    * the single valid signal here covers every mem forward and wakeup compare at
    * once.  Per the decode audit this is currently redundant (all 13 integer
    * loads plus SC/SCD/MFC1/DMFC1 set dst_valid=(rt!='d0)), which is the point --
    * it makes the invariant STRUCTURAL instead of resting on ~68 per-arm guards,
    * two of which were already found missing this month. */
   wire w_mem_rsp_int_valid = mem_rsp_dst_valid & ~mem_rsp_fp_dst &
			      (mem_rsp_dst_ptr != 'd0);
   

   output tlb_data_t	             tlb_entry_out;
   output logic			     tlb_entry_out_valid;
   /* declared ahead of first use (strict tools such as XSIM reject use before declaration) */
   localparam N_FCR_PRF_ENTRIES = (1<<`LG_FCR_PRF_ENTRIES);
   wire [`LG_FCR_PRF_ENTRIES-1:0] w_fpu_fcr_ptr;
   logic [`VPN2_WIDTH-1:0] n_entryhi_vpn2, r_entryhi_vpn2;
   wire w_skid_bypass;
   logic t_fp_uq_empty, t_fp_uq_full, t_fp_uq_next_full;
   logic t_push_one_fp, t_push_two_fp, t_pop_fp_uq;
   logic [N_FCR_PRF_ENTRIES-1:0] r_fcr_prf_inflight, n_fcr_prf_inflight;
   wire [63:0] w_fpu_result;
   wire        w_fpu_result_valid, w_fpu_fcr_valid;
   wire [`LG_PRF_ENTRIES-1:0]     w_fpu_dst_ptr;
   logic        r_cvt_valid;
   logic [`LG_PRF_ENTRIES-1:0] r_cvt_dst;
   logic [63:0] r_cvt_result;
   wire w_bad_seg_perms;
   logic [1:0]  r_entryhi_r, n_entryhi_r;
   logic r_sr_erl, n_sr_erl;
   logic [31:0] r_fcsr, n_fcsr;
   logic [5:0] r_wired, n_wired, r_random, n_random;
   logic [5:0] r_index, n_index;
   logic [`M_WIDTH-1:0]	n_epc, r_epc, n_badvaddr, r_badvaddr;

   /* The shadow TLB is the CP0 maintenance mirror (TLBR/TLBWI/TLBWR): a plain
    * indexed 48-entry RAM (registered read by r_index, write by r_tlb_index) --
    * NOT a CAM (TLBP matches on the dtlb instead). Force it into block RAM so it
    * costs ~1 BRAM instead of ~5904 FF/LUTRAM of fabric. 48-deep is too shallow
    * for Vivado to pick BRAM unprompted. */
   `TLB_SHADOW_RAM_STYLE tlb_stored_t r_shadow_tlb[`N_TLB_ENTRIES-1:0];
   
   
   localparam N_INT_SCHED_ENTRIES = 1<<`LG_INT_SCHED_ENTRIES;
   localparam logic [N_INT_SCHED_ENTRIES-1:0] INT_SCHED_USABLE = {N_INT_SCHED_ENTRIES{1'b1}} >> (N_INT_SCHED_ENTRIES - `INT_SCHED_ENTRIES);
   
   localparam N_MQ_ENTRIES = (1<<`LG_MQ_ENTRIES);
   localparam N_INT_PRF_ENTRIES = (1<<`LG_PRF_ENTRIES);
   localparam N_HILO_PRF_ENTRIES = (1<<`LG_HILO_PRF_ENTRIES);
   
   localparam N_UQ_ENTRIES = (1<<`LG_UQ_ENTRIES);
   localparam N_MEM_UQ_ENTRIES = (1<<`LG_MEM_UQ_ENTRIES);
   localparam N_MEM_DQ_ENTRIES = (1<<`LG_MEM_DQ_ENTRIES);
   
   logic [(`M_WIDTH*2)-1:0] r_hilo_prf[N_HILO_PRF_ENTRIES-1:0];
      
   logic [N_INT_PRF_ENTRIES-1:0]  r_prf_inflight, n_prf_inflight;
   logic [N_HILO_PRF_ENTRIES-1:0] r_hilo_inflight, n_hilo_inflight;

   /* FP register file: clustered/banked rf4r2w-style (fp_regfile, instanced below).
    * All four read ports are SYNCHRONOUS (registered inside the module): rd0/rd1 =
    * fpu operand reads (consumed one cycle later in the FP read stage); rd2 = mfc1
    * source (srcB); rd3 = FP store data (dq).  No flat r_fp_prf flop array anymore. */
   logic [`M_WIDTH-1:0] 	  w_fp_srcA, w_fp_srcB;     // fpu reads  (rd0/rd1)
   logic [`M_WIDTH-1:0] 	  w_fp_srcC;                // ENABLE_MIPS4 madd fr (rd4)
   logic [`M_WIDTH-1:0] 	  r_fp_rd_srcB, r_fp_rd_dq; // mem reads (rd2/rd3)
   logic [N_INT_PRF_ENTRIES-1:0]  r_fp_prf_inflight, n_fp_prf_inflight;

   logic 			  t_wr_int_prf, t_wr_cpr0, t_wr_cpr0_64;
   /* (D)MTC0 data staged per ROB entry at exec, committed to CP0 at retire */
   logic [`M_WIDTH-1:0] 	  r_cp0_stage_data[N_ROB_ENTRIES-1:0];
   logic [4:0] 			  r_cp0_stage_reg[N_ROB_ENTRIES-1:0];
   logic 			  r_cp0_stage_64[N_ROB_ENTRIES-1:0];
   wire 			  w_cp0_wr = retire_cp0_valid & retire_cp0_staged;
   wire [4:0] 			  w_cp0_wr_reg = r_cp0_stage_reg[retire_cp0_rob_ptr];
   wire [`M_WIDTH-1:0] 		  w_cp0_wr_data = r_cp0_stage_data[retire_cp0_rob_ptr];
   wire 			  w_cp0_wr_64 = r_cp0_stage_64[retire_cp0_rob_ptr];
   /* CP0 writers retired AND committed; a CP0 reader issues when this reaches its
    * uop.cp0_seq (the writers allocated before it) */
   logic [`LG_ROB_ENTRIES+1:0] 	  r_cp0_commit_seq;
   logic 			  t_wr_fcsr;
   logic [`M_WIDTH-1:0]		  t_csr0_val, t_csr0_64_val;
   
   logic 	t_wr_hilo;
   logic	t_overflow;
   logic	t_eret;
   logic	t_trap;
   
   logic	t_clr_erl;
   logic 	t_take_br;
   logic 	t_mispred_br;
   logic 	t_alu_valid;
      
   
   mem_req_t r_mem_q[N_MQ_ENTRIES-1:0];
   logic [`LG_MQ_ENTRIES:0] r_mq_head_ptr, n_mq_head_ptr;
   logic [`LG_MQ_ENTRIES:0] r_mq_tail_ptr, n_mq_tail_ptr;
   logic [`LG_MQ_ENTRIES:0] r_mq_next_tail_ptr, n_mq_next_tail_ptr;
   mem_req_t t_mem_tail, t_mem_head;
   logic 		    mem_q_full,mem_q_next_full, mem_q_empty;


   
   

   logic [3:0]		    r_rd_pc_idx, n_rd_pc_idx;
   logic [3:0]		    r_wr_pc_idx, n_wr_pc_idx;
   logic [7:0]		    r_pc_buf [7:0];
   logic t_push_putchar;
   
   

   logic 	t_pop_uq,t_pop_mem_uq;
   logic 	r_mem_ready;
   
   
   localparam E_BITS = `M_WIDTH-16;
   localparam HI_EBITS = `M_WIDTH-32;
   
   logic [`M_WIDTH-1:0] t_simm, t_mem_simm;
   logic [`M_WIDTH-1:0] t_result;
   logic [`M_WIDTH-1:0] t_cpr0_result;

   
   logic [(`M_WIDTH*2)-1:0] t_hilo_result;
   
   logic [`M_WIDTH-1:0] t_pc, t_pc4, t_pc8;
   logic [27:0] t_jaddr;
   logic 	t_srcs_rdy;

   
   wire [`M_WIDTH-1:0] w_srcA, w_srcB;
   wire [`M_WIDTH-1:0] w_mem_srcA, w_mem_srcB;
   wire [`M_WIDTH-1:0] w_mem_srcC;   /* ENABLE_MIPS4: indexed FP load/store index (rf port 4) */
   
   logic 	r_fwd_int_srcA, r_fwd_int_srcB;
   logic 	r_fwd_mem_srcA, r_fwd_mem_srcB;

   logic t_fwd_int_mem_srcA,t_fwd_mem_mem_srcA;
   logic r_fwd_int_mem_srcA,r_fwd_mem_mem_srcA;
   logic t_fwd_int_mem_srcC,t_fwd_mem_mem_srcC;
   logic r_fwd_int_mem_srcC,r_fwd_mem_mem_srcC;
   
   /* Dedicated forward-DATA registers, one per forward flag, captured in the
    * SAME if() that sets the flag.  ROOT-CAUSE FIX for the 2026-09-02/03 stale
    * forward (4 silicon ring captures, fwd_sel field): the flags are one-shot
    * but the old free-running result registers (since removed) were overwritten EVERY
    * cycle, so any consumer that executes later than pick+1 forwards a LATER
    * producer's value.  Capture 20260903_120637 shows it exactly: two load
    * responses one cycle apart, the bnez forwarded from MEM and received the
    * SECOND load's data (the ra value, non-zero) while its own producer had
    * written 0 -- so the never-taken __free_hook branch was taken and jr t9
    * jumped to 0.  REG_L1D_RSP moved the timing and the fault survived, which
    * proves the defect is this flag/data lifetime mismatch and not the L1D
    * response path.  With the data captured beside its flag the pair cannot
    * desynchronise, whatever the pick-to-execute delay. */
   logic [`M_WIDTH-1:0]     r_fwd_srcA_data, r_fwd_srcB_data;
   logic [`M_WIDTH-1:0]     r_fwd_mem_srcA_data;
   logic [`M_WIDTH-1:0]     r_fwd_mem_srcC_data;
   logic [(`M_WIDTH*2)-1:0] r_fwd_hilo_data;
   logic [(`M_WIDTH*2)-1:0] r_src_hilo;
   logic 	r_fwd_hilo_int, r_fwd_hilo_mul, r_fwd_hilo_div;
      
   logic [`M_WIDTH-1:0] t_srcA, t_srcB;
   logic [`M_WIDTH-1:0] t_mem_srcA;
   logic [`M_WIDTH-1:0] t_mem_srcC;
   
   
   logic [(`M_WIDTH*2)-1:0] t_src_hilo;
   logic [`M_WIDTH-1:0] t_cpr0_srcA;
   
   
   logic 	t_unimp_op;
   logic 	t_fault;
   
   logic 	t_signed_shift;
   logic [`LG_M_WIDTH-1:0] t_shift_amt;
   
   logic [31:0] t_shift_right;

   logic 	t_start_mul;
   logic 	t_mul_complete;
   logic [(`M_WIDTH*2)-1:0] t_mul_result;
   
   logic 	t_hilo_prf_ptr_val_out;
   logic [`LG_ROB_ENTRIES-1:0] t_rob_ptr_out;

   
   logic [`LG_HILO_PRF_ENTRIES-1:0] t_hilo_prf_ptr_out;
   
   logic [`MAX_LAT:0] r_wb_bitvec, n_wb_bitvec;

   /* divider */
   logic 	t_div_ready, t_signed_div, t_start_div32, t_start_div64;
   /* w_div_ok = the divider's `ready`, flopped (uni_divider div_ok): the ALU select
    * reads it instead of t_div_ready, so start_div/fp_start leave the select path.
    * w_div_start_next = an int divide enters the issue stage next cycle (r_start_int's
    * next state & the picked uop is a divide). */
   wire 	w_div_ok;
   logic 	t_div_start_next;
   logic [`LG_ROB_ENTRIES-1:0] t_div_rob_ptr_out;
   logic [(`M_WIDTH*2)-1:0] 	       t_div_result;
   logic [`LG_HILO_PRF_ENTRIES-1:0] t_div_hilo_prf_ptr_out;
   /* unified divider, FP side (uni_divider.sv).
    * t_fdiv_pop = an FP div/sqrt pops from fp_uq THIS cycle (it starts NEXT cycle) */
   logic 			    t_fdiv_pop, t_fdiv_start, t_fdiv_wb_used;
   logic 			    w_fdiv_ready, w_fdiv_complete, w_fdiv_denorm;
   logic [63:0] 		    w_fdiv_y;
   logic [4:0] 			    w_fdiv_fflags;
   logic [`LG_ROB_ENTRIES-1:0] 	    w_fdiv_rob_ptr;
   logic [`LG_PRF_ENTRIES-1:0] 	    w_fdiv_dst_ptr;
   logic 			    t_div_complete;

   logic [N_ROB_ENTRIES-1:0] 	    r_uq_wait, r_mq_wait, r_fp_uq_wait;
   /* DEBUG mem-op PC shadow, ROB-indexed (see dbg_memop_pc port). */
   logic [31:0] 		    r_memop_pc [N_ROB_ENTRIES-1:0];
   /* non mem uop queue: banked by entry parity into LUTRAM.  The two pushes go to
    * tail/tail+1 and the two reads to head/head+1, which always differ in parity, so
    * each bank needs only one write and one read port (same trick as r_rob_even/odd).
    * The queue holds full uops (~180 bits), so as flops it cost a 2-write-port data
    * mux per bit plus an 8:1 read mux; as LUTRAM it is ~0.6 LUT per bit-column. */
   localparam N_UQ_BANK = N_UQ_ENTRIES/2;
   (* ram_style = "distributed" *) uop_t r_uq_even[N_UQ_BANK];
   (* ram_style = "distributed" *) uop_t r_uq_odd[N_UQ_BANK];
   logic [`LG_UQ_ENTRIES-2:0] r_uq_even_raddr, r_uq_odd_raddr;
   logic [`LG_UQ_ENTRIES-2:0] t_uq_even_waddr, t_uq_odd_waddr;
   logic t_uq_even_we, t_uq_odd_we;
   uop_t t_uq_even_wdata, t_uq_odd_wdata;
   uop_t t_uq_even_rdata, t_uq_odd_rdata;
   uop_t uq, int_uop;
   /* ENABLE_UQ_DUAL_POP: second uq entry written into a second free entry */
   uop_t uq2;
   logic t_pop_uq2;
   logic 			    r_start_int;
   /* uq -> scheduler allocations: s1 = main ALU scheduler (first/second entry),
    * s2 = SECOND_EXEC_PORT cheap-ALU scheduler.  Without the knob s1/s1_2 are the
    * old t_pop_uq&!bypass / t_pop_uq2 and s2 is 0. */
   logic 			    t_s1_alloc, t_s1_alloc2, t_s2_alloc;
   /* uq head/next as stored; uq/uq2 are these, swapped (t_uq_swz) so that uq always
    * feeds s1 and uq2 feeds s2 when the cheap one is at the head */
   uop_t 			    t_uq_head, t_uq_next;
   logic 			    t_uq_swz;
`ifdef SECOND_EXEC_PORT
   logic 			    t_head_cheap, t_next_cheap, t_s1_ok, t_s2_ok;
   logic 			    t_sched_two, t_head_to_s2;
   logic 			    t_alu_sched2_full;
   uop_t 			    t_picked_uop2, int_uop2;
   logic 			    r_start_int2;
   logic 			    t_wr_int_prf2, t_alu_valid2;
   logic [`M_WIDTH-1:0] 	    t_result2;
   /* cheap ALU operand forwarding, flag + data captured together like r_fwd_*:
    * fwd2_* feed the cheap ALU, fwd_int2_* feed the main ALU / mem pipe from it */
   logic 			    r_fwd2_int_srcA, r_fwd2_int2_srcA, r_fwd2_mem_srcA;
   logic 			    r_fwd2_int_srcB, r_fwd2_int2_srcB, r_fwd2_mem_srcB;
   logic [`M_WIDTH-1:0] 	    r_fwd2_srcA_data, r_fwd2_srcB_data;
   logic 			    r_fwd_int2_srcA, r_fwd_int2_srcB;
   logic 			    t_fwd_int2_mem_srcA, r_fwd_int2_mem_srcA;
   logic 			    t_fwd_int2_mem_srcC, r_fwd_int2_mem_srcC;
`endif
   /* the cheap ALU's writeback as one valid/dst/data, so every wakeup and forward
    * site can name it unconditionally (constant 0 without SECOND_EXEC_PORT) */
   logic 			    w_alu2_wb;
   logic [`LG_PRF_ENTRIES-1:0] 	    w_alu2_dst;
   logic [`M_WIDTH-1:0] 	    w_alu2_result;
   
   
   
   logic 			    t_uq_read, t_uq_empty, t_uq_full, t_uq_next_full;
   logic [`LG_UQ_ENTRIES:0] 	    r_uq_head_ptr, n_uq_head_ptr;
   logic [`LG_UQ_ENTRIES:0] 	    r_uq_tail_ptr, n_uq_tail_ptr;
   logic [`LG_UQ_ENTRIES:0] 	    r_uq_next_head_ptr, n_uq_next_head_ptr;
   logic [`LG_UQ_ENTRIES:0] 	    r_uq_next_tail_ptr, n_uq_next_tail_ptr;

   /* mem uop queue */
   uop_t r_mem_uq[N_MEM_UQ_ENTRIES];
   uop_t t_mem_uq, mem_uq;
   logic 	      t_mem_uq_read, t_mem_uq_empty, t_mem_uq_full,
		      t_mem_uq_next_full;
   
   logic [`LG_MEM_UQ_ENTRIES:0]  r_mem_uq_head_ptr, n_mem_uq_head_ptr;
   logic [`LG_MEM_UQ_ENTRIES:0]  r_mem_uq_tail_ptr, n_mem_uq_tail_ptr;
   logic [`LG_MEM_UQ_ENTRIES:0] r_mem_uq_next_head_ptr, n_mem_uq_next_head_ptr;
   logic [`LG_MEM_UQ_ENTRIES:0] r_mem_uq_next_tail_ptr, n_mem_uq_next_tail_ptr;

   /* LSU: the memory scheduler (rv64core's age-matrix scheduler, extended to
    * hold loads until answered and stores until written -- see the LSU block) */
   localparam N_MEM_SCHED_ENTRIES = 1<<`LG_MEM_SCHED_ENTRIES;
   localparam logic [N_MEM_SCHED_ENTRIES-1:0] MEM_SCHED_USABLE = {N_MEM_SCHED_ENTRIES{1'b1}} >> (N_MEM_SCHED_ENTRIES - `MEM_SCHED_ENTRIES);
   uop_t r_mem_sched_uops[N_MEM_SCHED_ENTRIES-1:0];
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_valid, n_mem_sched_valid;
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_ld, n_mem_sched_ld;          /* simple load */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_st, n_mem_sched_st;          /* plain store */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_ser, n_mem_sched_ser;        /* CACHE hit op: serializing */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_old1, n_mem_sched_old1;      /* SC/SCD: a held store that issues only when oldest */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_mg, n_mem_sched_mg;          /* LWL/LWR/LDL/LDR: needs the old rt (captured) before issue */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_mv, n_mem_sched_mv;          /* MFC1/MTC1/DMFC1/DMTC1: register move, no memory ordering */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_issued, n_mem_sched_issued;  /* address pass issued */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_sd_sel, n_mem_sched_sd_sel;  /* store data read issued */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_sd_ok, n_mem_sched_sd_ok;    /* store data in the l1d */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_ret, n_mem_sched_ret;        /* store retired */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_cmt, n_mem_sched_cmt;        /* store commit issued */
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_ep, n_mem_sched_ep;          /* slot epoch (per alloc) */
   blk_code_t r_mem_sched_blk[N_MEM_SCHED_ENTRIES-1:0];
   blk_code_t n_mem_sched_blk[N_MEM_SCHED_ENTRIES-1:0];
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_blk_st[N_MEM_SCHED_ENTRIES-1:0];   /* LSU-owned block: stores waited on */
   logic [N_MEM_SCHED_ENTRIES-1:0] n_mem_sched_blk_st[N_MEM_SCHED_ENTRIES-1:0];
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_ep_snap[N_MEM_SCHED_ENTRIES-1:0];  /* epochs at issue */
   logic [N_MEM_SCHED_ENTRIES-1:0] n_mem_sched_ep_snap[N_MEM_SCHED_ENTRIES-1:0];
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_sched_matrix[N_MEM_SCHED_ENTRIES-1:0];
   logic [N_MEM_SCHED_ENTRIES-1:0] n_mem_sched_matrix[N_MEM_SCHED_ENTRIES-1:0];
   logic [N_MEM_SCHED_ENTRIES-1:0] t_mem_entry_rdy, t_mem_elig, t_mem_strict, t_mem_pending, t_mem_st_live;
   logic [N_MEM_SCHED_ENTRIES-1:0] t_mem_alloc_entry, t_mem_select_entry, t_mem_free_entry;
   logic [N_MEM_SCHED_ENTRIES-1:0] t_mem_sched_mask_valid, t_mem_survive;
   logic [N_MEM_SCHED_ENTRIES-1:0] t_mem_cmt_rdy, t_mem_sd_rdy, t_mem_st_retire, t_blk_release;
   wire [N_MEM_SCHED_ENTRIES-1:0]  w_mem_sched_oldest_ready;
   logic [`LG_MEM_SCHED_ENTRIES:0] t_mem_sched_alloc_ptr, t_mem_sched_select_ptr, t_mem_sched_pick_ptr;
   logic [`LG_MEM_SCHED_ENTRIES:0] t_mem_cmt_ptr, t_mem_sd_ptr;
   uop_t t_picked_mem_uop;
   logic 	t_mem_issue, t_mem_issue_addr, t_mem_issue_cmt;
   logic 	t_mem_uq_generic_load, t_mem_uq_plain_store, t_mem_uq_serial, t_mem_uq_old1, t_mem_uq_merge, t_mem_uq_move;
   /* the issued op, one stage on (AGU) */
   logic [`LG_MEM_SCHED_ENTRIES-1:0] r_mem_uq_lsu_idx;
   logic 	r_mem_uq_lsu_hold, r_mem_uq_commit, r_mem_uq_color;
   logic 	r_restart_color;
   logic [N_MEM_SCHED_ENTRIES-1:0] r_mem_uq_older_st, r_mem_uq_older_ep;
   /* store data capture */
   logic 	t_sd_go, r_sd_go, r_sd_fp, r_sd_fp_hi, r_sd_zero;
   logic [`LG_PRF_ENTRIES-1:0] t_sd_src;
   logic [`LG_MEM_SCHED_ENTRIES-1:0] r_sd_idx;
   logic [`LG_ROB_ENTRIES-1:0] r_sd_rob;

   
   logic             t_push_two_mem,  t_push_two_int;
   logic             t_push_one_mem,  t_push_one_int;
   
   logic 			t_flash_clear;
   always_comb
     begin
	t_flash_clear = ds_done;
     end

   always_comb
     begin
	uq_full = t_uq_full || t_mem_uq_full || t_fp_uq_full;
	uq_next_full = t_uq_next_full || t_mem_uq_next_full || t_fp_uq_next_full;
     end
   
   always_ff@(posedge clk)
     begin
	if(reset || t_flash_clear)
	  begin
	     r_uq_head_ptr <= 'd0;
	     r_uq_tail_ptr <= 'd0;
	     r_uq_next_head_ptr <= 'd1;
	     r_uq_next_tail_ptr <= 'd1;	     
	  end
	else
	  begin
	     r_uq_head_ptr <=  n_uq_head_ptr;
	     r_uq_tail_ptr <=  n_uq_tail_ptr;
	     r_uq_next_head_ptr <= n_uq_next_head_ptr;
	     r_uq_next_tail_ptr <= n_uq_next_tail_ptr;	     
	  end
     end // always_ff@ (posedge clk)

   always_ff@(posedge clk)
     begin
	if(reset  || t_flash_clear)
	  begin
	     r_mem_uq_head_ptr <= 'd0;
	     r_mem_uq_tail_ptr <= 'd0;
	     r_mem_uq_next_head_ptr <= 'd1;
	     r_mem_uq_next_tail_ptr <= 'd1;
	  end
	else
	  begin
	     r_mem_uq_head_ptr <= n_mem_uq_head_ptr;
	     r_mem_uq_tail_ptr <= n_mem_uq_tail_ptr;
	     r_mem_uq_next_head_ptr <= n_mem_uq_next_head_ptr;
	     r_mem_uq_next_tail_ptr <= n_mem_uq_next_tail_ptr;
	  end
     end // always_ff@ (posedge clk// )
   
   
   


   always_comb
     begin
	n_mem_uq_head_ptr = r_mem_uq_head_ptr;
	n_mem_uq_tail_ptr = r_mem_uq_tail_ptr;
	n_mem_uq_next_head_ptr = r_mem_uq_next_head_ptr;
	n_mem_uq_next_tail_ptr = r_mem_uq_next_tail_ptr;


	
	t_mem_uq_empty = (r_mem_uq_head_ptr == r_mem_uq_tail_ptr);
	t_mem_uq_full = (r_mem_uq_head_ptr != r_mem_uq_tail_ptr) && (r_mem_uq_head_ptr[`LG_MEM_UQ_ENTRIES-1:0] == r_mem_uq_tail_ptr[`LG_MEM_UQ_ENTRIES-1:0]);

	t_mem_uq_next_full = (r_mem_uq_head_ptr != r_mem_uq_next_tail_ptr) && 
			     (r_mem_uq_head_ptr[`LG_MEM_UQ_ENTRIES-1:0] == r_mem_uq_next_tail_ptr[`LG_MEM_UQ_ENTRIES-1:0]);

		
	t_mem_uq = r_mem_uq[r_mem_uq_head_ptr[`LG_MEM_UQ_ENTRIES-1:0]];


	t_push_two_mem = uq_push && uq_push_two && uq_uop.is_mem && uq_uop_two.is_mem;
	t_push_one_mem = ((uq_push && uq_uop.is_mem) || (uq_push_two && uq_uop_two.is_mem)) && !t_push_two_mem;

	
	/* these need work */
	if(t_push_two_mem)
	  begin
	     n_mem_uq_tail_ptr = r_mem_uq_tail_ptr + 'd2;
	     n_mem_uq_next_tail_ptr = r_mem_uq_next_tail_ptr + 'd2;

	  end
	else if(uq_push_two && uq_uop_two.is_mem || uq_push && uq_uop.is_mem)
	  begin
	     n_mem_uq_tail_ptr = r_mem_uq_tail_ptr + 'd1;
	     n_mem_uq_next_tail_ptr = r_mem_uq_next_tail_ptr + 'd1;
	  end
	
	if(t_pop_mem_uq)
	  begin
	     n_mem_uq_head_ptr = r_mem_uq_head_ptr + 'd1;
	  end
     end // always_comb

   always_ff@(posedge clk)
     begin
	mem_uq <= t_picked_mem_uop;
	r_mem_uq_lsu_idx <= t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0];
	r_mem_uq_lsu_hold <= r_mem_sched_ld[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] |
			     r_mem_sched_st[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] |
			     r_mem_sched_ser[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]];
	r_mem_uq_commit <= t_mem_issue_cmt;
	r_mem_uq_color <= r_restart_color;
	r_mem_uq_older_st <= r_mem_sched_matrix[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] & t_mem_st_live;
	r_mem_uq_older_ep <= r_mem_sched_ep;
     end

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_mq_wait <= 'd0;
	     r_uq_wait <= 'd0;
	     r_fp_uq_wait <= 'd0;
	  end
	else if(restart_complete)
	  begin
	     r_mq_wait <= 'd0;
	     r_uq_wait <= 'd0;
	     r_fp_uq_wait <= 'd0;
	  end
	else
	  begin
	     //mem port
	     if(t_push_two_mem)
	       begin
		  r_mq_wait[uq_uop_two.rob_ptr] <= 1'b1;
		  r_mq_wait[uq_uop.rob_ptr] <= 1'b1;
	       end
	     else if(t_push_one_mem)
	       begin
		  r_mq_wait[uq_uop.is_mem ? uq_uop.rob_ptr : uq_uop_two.rob_ptr] <= 1'b1; 
	       end
	     if(t_mem_issue_addr)
	       begin
		  r_mq_wait[t_picked_mem_uop.rob_ptr] <= 1'b0;
		  r_memop_pc[t_picked_mem_uop.rob_ptr] <= t_picked_mem_uop.pc[31:0];
	       end
	     /* r_mq_wait = "this op is back in the LSU and will not complete if the
	      * machine flushes now" (t_clr_mask drops its ROB inflight bit).  Only an
	      * LSU-owned block puts it back (it is re-picked, which clears the bit); a
	      * cache-owned block (BLK_MISS/BLK_ST_CONFLICT) stays in the l1d and is
	      * ANSWERED, never re-picked, so setting the bit there leaked it to the next
	      * op in the ROB slot -- a multiply then lost its inflight bit at a flush, the
	      * restart did not wait for it, and its completion landed on a new op. */
	     if(mem_rsp_valid)
	       begin
		  r_mq_wait[mem_rsp_rob_ptr] <= 1'b0;
	       end
	     if(mem_blk_valid && mem_blk_code[2])
	       begin
		  r_mq_wait[mem_rsp_rob_ptr] <= 1'b1;
	       end
	     
	     //int port
	     if(t_push_two_int)
	       begin
		  r_uq_wait[uq_uop.rob_ptr] <= 1'b1;
		  r_uq_wait[uq_uop_two.rob_ptr] <= 1'b1;
	       end
	     else if(t_push_one_int)
	       begin
		  r_uq_wait[uq_uop.is_int ? uq_uop.rob_ptr : uq_uop_two.rob_ptr] <= 1'b1; 
	       end
	     
	     if(r_start_int)
	       begin
		  r_uq_wait[int_uop.rob_ptr] <= 1'b0;
	       end
`ifdef SECOND_EXEC_PORT
	     if(r_start_int2)
	       begin
		  r_uq_wait[int_uop2.rob_ptr] <= 1'b0;
	       end
`endif

	     //fp port (mirrors mipscore r_fq_wait: track ops sitting in fp_uq so a
	     // fault-drain can flash-clear their r_rob_inflight via t_clr_mask).
	     if(t_push_two_fp)
	       begin
		  r_fp_uq_wait[uq_uop.rob_ptr] <= 1'b1;
		  r_fp_uq_wait[uq_uop_two.rob_ptr] <= 1'b1;
	       end
	     else if(t_push_one_fp)
	       begin
		  r_fp_uq_wait[uq_uop.is_fp ? uq_uop.rob_ptr : uq_uop_two.rob_ptr] <= 1'b1;
	       end
	     if(t_pop_fp_uq)
	       begin
		  r_fp_uq_wait[fp_uq.rob_ptr] <= 1'b0;
	       end

	  end // else: !if(reset)
     end // always_ff@ (posedge clk)

   
   always_ff@(posedge clk)
     begin
	if(t_push_two_mem)
	  begin
	     //$display("cycle %d : pushing mem ops for rob slots %d & %d", r_cycle, uq_uop_two.rob_ptr, uq_uop.rob_ptr);
	     r_mem_uq[r_mem_uq_next_tail_ptr[`LG_MEM_UQ_ENTRIES-1:0]] <= uq_uop_two;
	     r_mem_uq[r_mem_uq_tail_ptr[`LG_MEM_UQ_ENTRIES-1:0]] <= uq_uop;
	  end
	else if(t_push_one_mem)
	  begin
	     //$display("cycle %d : pushing mem ops for rob slots %d", r_cycle, uq_uop.rob_ptr);
	     r_mem_uq[r_mem_uq_tail_ptr[`LG_MEM_UQ_ENTRIES-1:0]] <= uq_uop.is_mem ? uq_uop : uq_uop_two;
	  end	
     end // always_ff@ (posedge clk)


   
   

   
   always_comb
     begin
	n_uq_head_ptr = r_uq_head_ptr;
	n_uq_tail_ptr = r_uq_tail_ptr;
	n_uq_next_head_ptr = r_uq_next_head_ptr;
	n_uq_next_tail_ptr = r_uq_next_tail_ptr;
	
	
	t_uq_empty = (r_uq_head_ptr == r_uq_tail_ptr);
	t_uq_full = (r_uq_head_ptr != r_uq_tail_ptr) && 
		    (r_uq_head_ptr[`LG_UQ_ENTRIES-1:0] == r_uq_tail_ptr[`LG_UQ_ENTRIES-1:0]);
	
	t_uq_next_full = (r_uq_head_ptr != r_uq_next_tail_ptr) && 
			 (r_uq_head_ptr[`LG_UQ_ENTRIES-1:0] == r_uq_next_tail_ptr[`LG_UQ_ENTRIES-1:0]);

	t_push_two_int = uq_push && uq_push_two && uq_uop.is_int && uq_uop_two.is_int;
	t_push_one_int = ((uq_push && uq_uop.is_int) || (uq_push_two && uq_uop_two.is_int)) && !t_push_two_int;
	
	t_uq_even_rdata = r_uq_even[r_uq_even_raddr];
	t_uq_odd_rdata = r_uq_odd[r_uq_odd_raddr];
	t_uq_head = r_uq_head_ptr[0] ? t_uq_odd_rdata : t_uq_even_rdata;
	t_uq_next = r_uq_head_ptr[0] ? t_uq_even_rdata : t_uq_odd_rdata;
	
	if(t_push_two_int)
	  begin	     
	     n_uq_tail_ptr = r_uq_tail_ptr + 'd2;
	     n_uq_next_tail_ptr = r_uq_next_tail_ptr + 'd2;
	  end
	else if(uq_push_two && uq_uop_two.is_int || uq_push && uq_uop.is_int)
	  begin	     
	     n_uq_tail_ptr = r_uq_tail_ptr + 'd1;
	     n_uq_next_tail_ptr = r_uq_next_tail_ptr + 'd1;
	  end

	
	if(t_pop_uq2)
	  begin
	     n_uq_head_ptr = r_uq_head_ptr + 'd2;
	     n_uq_next_head_ptr = r_uq_next_head_ptr + 'd2;
	  end
	else if(t_pop_uq)
	  begin
	     n_uq_head_ptr = r_uq_head_ptr + 'd1;
	     n_uq_next_head_ptr = r_uq_next_head_ptr + 'd1;
	  end
     end // always_comb

   /* bank write ports: a push-two writes uq_uop at tail and uq_uop_two at tail+1;
    * a push-one writes whichever of the two is the int op at tail. */
   always_comb
     begin
	t_uq_even_waddr = r_uq_tail_ptr[0] ? r_uq_next_tail_ptr[`LG_UQ_ENTRIES-1:1] : r_uq_tail_ptr[`LG_UQ_ENTRIES-1:1];
	t_uq_odd_waddr = r_uq_tail_ptr[0] ? r_uq_tail_ptr[`LG_UQ_ENTRIES-1:1] : r_uq_next_tail_ptr[`LG_UQ_ENTRIES-1:1];
	t_uq_even_we = t_push_two_int | (t_push_one_int & !r_uq_tail_ptr[0]);
	t_uq_odd_we = t_push_two_int | (t_push_one_int & r_uq_tail_ptr[0]);
	t_uq_even_wdata = ((t_push_two_int & r_uq_tail_ptr[0]) | (t_push_one_int & !uq_uop.is_int)) ? uq_uop_two : uq_uop;
	t_uq_odd_wdata = ((t_push_two_int & !r_uq_tail_ptr[0]) | (t_push_one_int & !uq_uop.is_int)) ? uq_uop_two : uq_uop;
     end // always_comb

   always_comb
     begin
	uq = t_uq_swz ? t_uq_next : t_uq_head;
	uq2 = t_uq_swz ? t_uq_head : t_uq_next;
     end

   always_ff@(posedge clk)
     begin
	if(t_uq_even_we)
	  begin
	     r_uq_even[t_uq_even_waddr] <= t_uq_even_wdata;
	  end
	if(t_uq_odd_we)
	  begin
	     r_uq_odd[t_uq_odd_waddr] <= t_uq_odd_wdata;
	  end
     end // always_ff@ (posedge clk)

   /* bank read addresses are registered from the next head pointers so the LUTRAM
    * address comes straight from a flop (no parity mux in front of the read) */
   always_ff@(posedge clk)
     begin
	if(reset || t_flash_clear)
	  begin
	     r_uq_even_raddr <= 'd0;
	     r_uq_odd_raddr <= 'd0;
	  end
	else
	  begin
	     r_uq_even_raddr <= n_uq_head_ptr[0] ? n_uq_next_head_ptr[`LG_UQ_ENTRIES-1:1] : n_uq_head_ptr[`LG_UQ_ENTRIES-1:1];
	     r_uq_odd_raddr <= n_uq_head_ptr[0] ? n_uq_head_ptr[`LG_UQ_ENTRIES-1:1] : n_uq_next_head_ptr[`LG_UQ_ENTRIES-1:1];
	  end
     end // always_ff@ (posedge clk)

`ifdef VERILATOR
   always_ff@(negedge clk)
     begin
	if(!reset)
	  begin
	     assert(r_uq_next_head_ptr == r_uq_head_ptr + 'd1);
	     assert(r_uq_next_tail_ptr == r_uq_tail_ptr + 'd1);
	     assert(r_uq_even_raddr == (r_uq_head_ptr[0] ? r_uq_next_head_ptr[`LG_UQ_ENTRIES-1:1] : r_uq_head_ptr[`LG_UQ_ENTRIES-1:1]));
	     assert(r_uq_odd_raddr == (r_uq_head_ptr[0] ? r_uq_head_ptr[`LG_UQ_ENTRIES-1:1] : r_uq_next_head_ptr[`LG_UQ_ENTRIES-1:1]));
	  end
     end
`endif
   
   /* 64-bit: as 32-bit these wrap in ~43s at 100MHz (and r_retired_insns sooner
    * under dual retire), which makes any long measurement useless.  MFC0 still
    * returns the sign-extended LOW 32 for compatibility; DMFC0 returns all 64. */
   logic [63:0]        r_cycle, r_retired_insns;
`ifdef GHOST_DEBUG
   always_ff@(negedge clk)
     begin
	if(r_start_int & ((int_uop.op == TLBWR) | (int_uop.op == TLBWI)))
	  $display("[tlbw-exec] cyc=%d pc=%x op=%s rob=%d random=%d idx=%d vpn=%x head=%d hv=%b", 
		   r_cycle, int_uop.pc, (int_uop.op == TLBWR) ? "wr" : "wi",
		   int_uop.rob_ptr, r_random, r_index, r_entryhi_vpn2, head_of_rob_ptr, head_of_rob_ptr_valid);
	if(r_tlb_entry_out_valid)
	  $display("[tlbwrite] cyc=%d idx=%d vpn=%x ds_done=%b", r_cycle, r_tlb_index, r_entryhi_vpn2, ds_done);
     end
`endif
   always_ff@(posedge clk)
     begin
	r_cycle <= reset ? 'd0 : r_cycle + 'd1;
	
     end

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_retired_insns <= 'd0;
	  end
	else if(retire_two)
	  begin
	     r_retired_insns <= r_retired_insns + 'd2;
	  end
	else if(retire) 
	  begin
	     r_retired_insns <= r_retired_insns + 'd1;
	  end
     end // always_ff@ (posedge clk)   


   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_wb_bitvec <= 'd0;
	  end
	else
	  begin
	     r_wb_bitvec <= n_wb_bitvec;
	  end
     end // always_ff@ (posedge clk)

   always_comb
     begin
	for(integer i = (`MAX_LAT-1); i > -1; i = i-1)
	  begin
	     n_wb_bitvec[i] = r_wb_bitvec[i+1];	     
	  end
	n_wb_bitvec[`DIV32_LAT] = (t_start_div32 | t_start_div64) & r_start_int;
	
	if(t_start_mul&r_start_int)
	  begin
	     n_wb_bitvec[`MUL_LAT] = 1'b1;
	  end
     end // always_comb

   
   always_comb
     begin
	/* forwarded operands come from the data captured WITH the flag (see the
	 * r_fwd_*_data declarations), never from the free-running result registers */
	t_srcA = r_fwd_int_srcA ? r_fwd_srcA_data :
		 r_fwd_mem_srcA ? r_fwd_srcA_data :
		 w_srcA;
	
	t_srcB = r_fwd_int_srcB ? r_fwd_srcB_data :
		 r_fwd_mem_srcB ? r_fwd_srcB_data :
		 w_srcB;

	t_mem_srcA = r_fwd_int_mem_srcA ? r_fwd_mem_srcA_data :
		     r_fwd_mem_mem_srcA ? r_fwd_mem_srcA_data :
		     w_mem_srcA;
`ifdef SECOND_EXEC_PORT
	/* forwarded from the cheap ALU (data captured into the same registers) */
	if(r_fwd_int2_srcA)
	  begin
	     t_srcA = r_fwd_srcA_data;
	  end
	if(r_fwd_int2_srcB)
	  begin
	     t_srcB = r_fwd_srcB_data;
	  end
	if(r_fwd_int2_mem_srcA)
	  begin
	     t_mem_srcA = r_fwd_mem_srcA_data;
	  end
`endif

	t_mem_srcC = r_fwd_int_mem_srcC ? r_fwd_mem_srcC_data :
		     r_fwd_mem_mem_srcC ? r_fwd_mem_srcC_data :
`ifdef SECOND_EXEC_PORT
		     r_fwd_int2_mem_srcC ? r_fwd_mem_srcC_data :
`endif
		     w_mem_srcC;

	
	t_src_hilo = r_fwd_hilo_int ? r_fwd_hilo_data :
		     r_fwd_hilo_mul ? r_fwd_hilo_data :
		     r_fwd_hilo_div ? r_fwd_hilo_data :
		     r_src_hilo;
     end // always_comb




   //does this scheduler entry contain a valid uop?
   logic [N_INT_SCHED_ENTRIES-1:0] r_alu_sched_valid;
   logic [`LG_INT_SCHED_ENTRIES:0] t_alu_sched_alloc_ptr;
   logic 			  t_alu_sched_full;
   /* ENABLE_SCHED_BYPASS: uq head issues straight to the ALU this cycle */
   logic 			  t_uq_bypass;
   logic [`LG_INT_SCHED_ENTRIES:0] t_alu_sched_alloc2_ptr;
   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_alloc2_entry;
   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_sched_free2;
   logic t_alu_alloc2_srcA_match,
	 t_alu_alloc2_srcB_match,
	 t_alu_alloc2_hilo_match,
	 t_alu_alloc2_fcr_match;
   
   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_alloc_entry, t_alu_select_entry;

   uop_t r_alu_sched_uops[N_INT_SCHED_ENTRIES-1:0];
   uop_t t_picked_uop;

   
   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_entry_rdy;
   /* t_alu_srcs_rdy = an entry's operand/ordering readiness (t_alu_entry_rdy without the
    * unit-availability gate); t_alu_div_req = a valid divide that is srcs-ready, i.e. the
    * int side WANTS the divider (feeds only the divider-turn flop below) */
   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_srcs_rdy, t_alu_div_req;
   /* the int and FP divides share d0, one op in flight.  r_div_turn says which side may
    * START a divide this cycle -- exclusive, so the two never collide -- and it is a flop,
    * so neither side's select waits on the other's same-cycle wakeup (the FP side's
    * t_fdiv_pop used to be in every int ALU entry's ready).  See the update after the
    * FP-queue pop logic. */
   localparam logic DIV_TURN_INT = 1'b0;
   localparam logic DIV_TURN_FP = 1'b1;
   logic r_div_turn, n_div_turn;
   logic [`LG_INT_SCHED_ENTRIES:0]  t_alu_sched_select_ptr;
   
	
   logic [N_INT_SCHED_ENTRIES-1:0] r_alu_srcA_rdy,
				   r_alu_srcB_rdy,
				   r_alu_hilo_rdy,
				   r_alu_fcr_rdy;
   /* srcC (movn/movz rt) ready, or no srcC */
   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_srcC_ok;
`ifdef ENABLE_MIPS4
   /* movn/movz: rt is only a condition, "is its physical register zero" -- one
    * flag bit per int physical register, written with every int PRF write (never
    * physreg 0, which rf4r2w does not write either: its flag stays 1), and a
    * third ready bit that wakes on the same producers as srcA/srcB.  A consumer
    * selected on a writeback match executes the next cycle, after the flag write. */
   logic [N_INT_PRF_ENTRIES-1:0]   r_prf_zero;
   logic [N_INT_SCHED_ENTRIES-1:0] r_alu_srcC_rdy, t_alu_srcC_match;
   logic 			   t_alu_alloc_srcC_match, t_alu_alloc2_srcC_match;
`endif

   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_srcA_match,
				   t_alu_srcB_match,
				   t_alu_hilo_match,
				   t_alu_fcr_match;



   logic t_alu_alloc_srcA_match,
	 t_alu_alloc_srcB_match,
	 t_alu_alloc_hilo_match,
	 t_alu_alloc_fcr_match;
   
   wire [N_INT_SCHED_ENTRIES-1:0] w_alu_sched_oldest_ready;
   
   find_lowest_set_bit#(`LG_INT_SCHED_ENTRIES) ffs_int_sched_alloc( .in(~r_alu_sched_valid & INT_SCHED_USABLE),
							      .y(t_alu_sched_alloc_ptr));

   find_lowest_set_bit#(`LG_INT_SCHED_ENTRIES) ffs_int_sched_alloc2( .in(t_alu_sched_free2),
							       .y(t_alu_sched_alloc2_ptr));

   find_lowest_set_bit#(`LG_INT_SCHED_ENTRIES) ffs_int_sched_select( .in(w_alu_sched_oldest_ready),
								.y(t_alu_sched_select_ptr));

   
   
   always_comb
     begin
	t_alu_alloc_entry = 'd0;
	t_alu_alloc2_entry = 'd0;
	t_alu_select_entry = 'd0;
	if(t_s1_alloc)
	  begin
	     t_alu_alloc_entry[t_alu_sched_alloc_ptr[`LG_INT_SCHED_ENTRIES-1:0]] = 1'b1;
	  end
	if(t_s1_alloc2)
	  begin
	     t_alu_alloc2_entry[t_alu_sched_alloc2_ptr[`LG_INT_SCHED_ENTRIES-1:0]] = 1'b1;
	  end
	if(t_alu_entry_rdy != 'd0)
	  begin
	     t_alu_select_entry[t_alu_sched_select_ptr[`LG_INT_SCHED_ENTRIES-1:0]] = 1'b1;
	  end
     end // always_comb




   always_comb
     begin
	t_picked_uop = t_uq_bypass ? uq : r_alu_sched_uops[t_alu_sched_select_ptr[`LG_INT_SCHED_ENTRIES-1:0]];
	/* r_start_int's next state (see its always_ff) and the picked uop is a divide */
	t_div_start_next = (((t_alu_entry_rdy != 'd0) | t_uq_bypass) & !ds_done) & is_div(t_picked_uop.op);
     end
   
   always_ff@(posedge clk)
     begin
	int_uop <= t_picked_uop;
     end

   /* Wide-immediate table: the ALU's 64b pc and the 48b jmp_imm (upper bits of the
    * JR/JALR predicted target) live in a ROB-indexed LUTRAM instead of riding in
    * every uop-queue and scheduler entry.  Written when the uop is pushed to the
    * issue queues; read with the picked uop's rob_ptr into r_int_pc/r_int_jmp_imm,
    * which line up with int_uop.  The two uops pushed in one cycle hold adjacent ROB
    * slots, so banking by rob_ptr[0] gives each bank one write port.  uop_t is
    * unchanged: synthesis drops the now-unread pc/jmp_imm bits from the queues. */
   localparam N_WIT_BANK = N_ROB_ENTRIES/2;
   (* ram_style = "distributed" *) logic [`M_WIDTH-1:0] r_wit_pc_even[N_WIT_BANK];
   (* ram_style = "distributed" *) logic [`M_WIDTH-1:0] r_wit_pc_odd[N_WIT_BANK];
   (* ram_style = "distributed" *) logic [`M_WIDTH-17:0] r_wit_jmp_even[N_WIT_BANK];
   (* ram_style = "distributed" *) logic [`M_WIDTH-17:0] r_wit_jmp_odd[N_WIT_BANK];
   logic [`M_WIDTH-1:0]  r_int_pc;
   logic [`M_WIDTH-17:0] r_int_jmp_imm;
   logic t_wit_even_we, t_wit_odd_we, t_wit_even_two, t_wit_odd_two;
   uop_t t_wit_even_uop, t_wit_odd_uop;
   logic [`LG_ROB_ENTRIES-2:0] t_wit_raddr;

   always_comb
     begin
	t_wit_even_two = uq_push_two & !uq_uop_two.rob_ptr[0];
	t_wit_odd_two = uq_push_two & uq_uop_two.rob_ptr[0];
	t_wit_even_we = (uq_push & !uq_uop.rob_ptr[0]) | t_wit_even_two;
	t_wit_odd_we = (uq_push & uq_uop.rob_ptr[0]) | t_wit_odd_two;
	t_wit_even_uop = t_wit_even_two ? uq_uop_two : uq_uop;
	t_wit_odd_uop = t_wit_odd_two ? uq_uop_two : uq_uop;
	t_wit_raddr = t_picked_uop.rob_ptr[`LG_ROB_ENTRIES-1:1];
     end // always_comb

   always_ff@(posedge clk)
     begin
	if(t_wit_even_we)
	  begin
	     r_wit_pc_even[t_wit_even_uop.rob_ptr[`LG_ROB_ENTRIES-1:1]] <= t_wit_even_uop.pc;
	     r_wit_jmp_even[t_wit_even_uop.rob_ptr[`LG_ROB_ENTRIES-1:1]] <= t_wit_even_uop.jmp_imm;
	  end
	if(t_wit_odd_we)
	  begin
	     r_wit_pc_odd[t_wit_odd_uop.rob_ptr[`LG_ROB_ENTRIES-1:1]] <= t_wit_odd_uop.pc;
	     r_wit_jmp_odd[t_wit_odd_uop.rob_ptr[`LG_ROB_ENTRIES-1:1]] <= t_wit_odd_uop.jmp_imm;
	  end
     end // always_ff@ (posedge clk)

   always_ff@(posedge clk)
     begin
	r_int_pc <= t_picked_uop.rob_ptr[0] ? r_wit_pc_odd[t_wit_raddr] : r_wit_pc_even[t_wit_raddr];
	r_int_jmp_imm <= t_picked_uop.rob_ptr[0] ? r_wit_jmp_odd[t_wit_raddr] : r_wit_jmp_even[t_wit_raddr];
     end // always_ff@ (posedge clk)

`ifdef VERILATOR
   always_ff@(posedge clk)
     begin
	if(!reset && uq_push && uq_push_two && (uq_uop.rob_ptr[0] == uq_uop_two.rob_ptr[0]))
	  begin
	     $display("WIT: two pushes to the same bank, rob_ptr %d and %d", uq_uop.rob_ptr, uq_uop_two.rob_ptr);
	     $stop;
	  end
	if(!reset && r_start_int && ((r_int_pc != int_uop.pc) || (r_int_jmp_imm != int_uop.jmp_imm)))
	  begin
	     $display("WIT: table mismatch at rob_ptr %d: pc %x vs %x, jmp_imm %x vs %x",
		      int_uop.rob_ptr, r_int_pc, int_uop.pc, r_int_jmp_imm, int_uop.jmp_imm);
	     $stop;
	  end
     end // always_ff@ (posedge clk)
`endif

`ifdef TOPDOWN
   /* per-uop stage stamps (see core.sv TOPDOWN): 1 = enters the ALU scheduler,
    * 2 = ALU execute starts, 3 = memory uop dispatched to address generation */
   import "DPI-C" function void topdown_uop(input int ev, input int rob_ptr);
   always_ff@(negedge clk)
     begin
	if(!reset)
	  begin
	     if(t_s1_alloc || t_uq_bypass)
	       begin
		  topdown_uop(1, {{(32-`LG_ROB_ENTRIES){1'b0}}, uq.rob_ptr});
	       end
	     if(t_s1_alloc2 || t_s2_alloc)
	       begin
		  topdown_uop(1, {{(32-`LG_ROB_ENTRIES){1'b0}}, uq2.rob_ptr});
	       end
	     if(r_start_int)
	       begin
		  topdown_uop(2, {{(32-`LG_ROB_ENTRIES){1'b0}}, int_uop.rob_ptr});
	       end
`ifdef SECOND_EXEC_PORT
	     if(r_start_int2)
	       begin
		  topdown_uop(2, {{(32-`LG_ROB_ENTRIES){1'b0}}, int_uop2.rob_ptr});
	       end
`endif
	     if(t_mem_issue_addr)
	       begin
		  topdown_uop(3, {{(32-`LG_ROB_ENTRIES){1'b0}}, t_picked_mem_uop.rob_ptr});
	       end
	  end
     end // always_ff
`endif

`ifdef PIPETRACE
   /* pipetrace stage events (letters in gen_html.cc), joined by rob index in top.cc */
   import "DPI-C" function void pt_event(input int rob_ptr, input int letter, input longint cycle);
   function int pt_rob(logic [`LG_ROB_ENTRIES-1:0] p);
      return {{(32-`LG_ROB_ENTRIES){1'b0}}, p};
   endfunction
   always_ff@(negedge clk)
     begin
	if(!reset)
	  begin
	     if(r_start_int)
	       begin
		  pt_event(pt_rob(int_uop.rob_ptr), "S", r_cycle);
	       end
`ifdef SECOND_EXEC_PORT
	     if(r_start_int2)
	       begin
		  pt_event(pt_rob(int_uop2.rob_ptr), "S", r_cycle);
	       end
`endif
	     if(t_pop_mem_uq)
	       begin
		  pt_event(pt_rob(t_mem_uq.rob_ptr), "Q", r_cycle);
	       end
	     if(t_mem_issue_addr)
	       begin
		  pt_event(pt_rob(t_picked_mem_uop.rob_ptr), "S", r_cycle);
	       end
	     if(mem_blk_valid)
	       begin
		  pt_event(pt_rob(mem_rsp_rob_ptr),
			   (mem_blk_code == BLK_MISS) ? "B" :
			   (mem_blk_code == BLK_ST_CONFLICT) ? "X" :
			   (mem_blk_code == BLK_SB_CONFLICT) ? "W" :
			   (mem_blk_code == BLK_UNCACHEABLE) ? "U" : "D", r_cycle);
	       end
	     if(mem_wake_valid && r_mem_sched_valid[mem_rsp_lsu_idx])
	       begin
		  pt_event(pt_rob(r_mem_sched_uops[mem_rsp_lsu_idx].rob_ptr), "K", r_cycle);
	       end
	     for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	       begin
		  if(t_blk_release[i] && r_mem_sched_valid[i])
		    begin
		       pt_event(pt_rob(r_mem_sched_uops[i].rob_ptr), "K", r_cycle);
		    end
	       end
	     if(r_sd_go)
	       begin
		  pt_event(pt_rob(r_sd_rob), "Z", r_cycle);
	       end
	  end
     end // always_ff@ (negedge clk)
`endif

   always_ff@(posedge clk)
     begin
	r_start_int <= reset ? 1'b0 : (((t_alu_entry_rdy != 'd0) | t_uq_bypass) & !ds_done);
     end // always_comb

   
   
   always_comb
     begin
	//allocation forwarding
	t_alu_alloc_srcA_match = uq.srcA_valid && (
						   (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == uq.srcA)) ||
						   (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == uq.srcA)) ||
						   (w_alu2_wb & (w_alu2_dst == uq.srcA))
						   );
	t_alu_alloc_srcB_match = uq.srcB_valid && (
						   (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == uq.srcB)) ||
						   (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == uq.srcB)) ||
						   (w_alu2_wb & (w_alu2_dst == uq.srcB))
						   );

	t_alu_alloc_hilo_match = uq.hilo_src_valid && (
						       (t_hilo_prf_ptr_val_out & (t_hilo_prf_ptr_out == uq.hilo_src)) ||
						       (t_div_complete && (t_div_hilo_prf_ptr_out == uq.hilo_src)) ||
						       (r_start_int && t_wr_hilo && (int_uop.hilo_dst == uq.hilo_src))
						       );
	/* FCR source (BC1x): wakes on the fpu compare writing the same FCR phys reg */
	t_alu_alloc_fcr_match = uq.fcr_src_valid &&
				(w_fpu_fcr_valid & (w_fpu_fcr_ptr == hilo_to_fcr(uq.hilo_src)));

	t_alu_alloc2_srcA_match = uq2.srcA_valid && (
						     (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == uq2.srcA)) ||
						     (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == uq2.srcA)) ||
						     (w_alu2_wb & (w_alu2_dst == uq2.srcA))
						     );
	t_alu_alloc2_srcB_match = uq2.srcB_valid && (
						     (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == uq2.srcB)) ||
						     (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == uq2.srcB)) ||
						     (w_alu2_wb & (w_alu2_dst == uq2.srcB))
						     );
	t_alu_alloc2_hilo_match = uq2.hilo_src_valid && (
							 (t_hilo_prf_ptr_val_out & (t_hilo_prf_ptr_out == uq2.hilo_src)) ||
							 (t_div_complete && (t_div_hilo_prf_ptr_out == uq2.hilo_src)) ||
							 (r_start_int && t_wr_hilo && (int_uop.hilo_dst == uq2.hilo_src))
							 );
	t_alu_alloc2_fcr_match = uq2.fcr_src_valid &&
				 (w_fpu_fcr_valid & (w_fpu_fcr_ptr == hilo_to_fcr(uq2.hilo_src)));
`ifdef ENABLE_MIPS4
	t_alu_alloc_srcC_match = uq.srcC_valid && (
						   (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == uq.srcC)) ||
						   (w_alu2_wb & (w_alu2_dst == uq.srcC)) ||
						   (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == uq.srcC))
						   );
	t_alu_alloc2_srcC_match = uq2.srcC_valid && (
						     (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == uq2.srcC)) ||
						     (w_alu2_wb & (w_alu2_dst == uq2.srcC)) ||
						     (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == uq2.srcC))
						     );
`endif

     end // always_comb
  

   logic [N_INT_SCHED_ENTRIES-1:0] t_alu_sched_mask_valid;
   logic [N_INT_SCHED_ENTRIES-1:0] r_alu_sched_matrix [N_INT_SCHED_ENTRIES-1:0];

   
   always_comb
     begin
	t_alu_sched_mask_valid = r_alu_sched_valid & (~t_alu_select_entry);
     end

   generate
      for(genvar i = 0; i < N_INT_SCHED_ENTRIES; i=i+1)
	begin
	   assign w_alu_sched_oldest_ready[i] = t_alu_entry_rdy[i] & (~(|(t_alu_entry_rdy & r_alu_sched_matrix[i])));
	   always_ff@(posedge clk)
	     begin
		if(reset || t_flash_clear)
		  begin
		     r_alu_sched_matrix[i] <= 'd0;
		  end
		else if(t_alu_alloc_entry[i])
		  begin
		     r_alu_sched_matrix[i] <= t_alu_sched_mask_valid;
		  end
		else if(t_alu_alloc2_entry[i])
		  begin
		     r_alu_sched_matrix[i] <= t_alu_sched_mask_valid | t_alu_alloc_entry;
		  end
		else if(t_alu_entry_rdy != 'd0)
		  begin
		     r_alu_sched_matrix[i] <= r_alu_sched_matrix[i] & (~t_alu_select_entry);
		  end
	     end
	end // for (genvar i = 0; i < N_INT_SCHED_ENTRIES; i=i+1)
   endgenerate

   //always_ff@(negedge clk)
   //begin
   //if(t_alu_entry_rdy != 'd0)
   //	  $display("w_alu_sched_oldest = %b, w_alu_sched_oldest_ready = %b, t_alu_entry_rdy = %b", 
   //w_alu_sched_oldest, w_alu_sched_oldest_ready, t_alu_entry_rdy);
   //end
   
   generate
      for(genvar i = 0; i < N_INT_SCHED_ENTRIES; i=i+1)
	begin
	   always_comb
	     begin
		t_alu_srcA_match[i] = r_alu_sched_uops[i].srcA_valid && (
									 (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == r_alu_sched_uops[i].srcA)) ||
									 (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == r_alu_sched_uops[i].srcA)) ||
									 (w_alu2_wb & (w_alu2_dst == r_alu_sched_uops[i].srcA))
									 );
		t_alu_srcB_match[i] = r_alu_sched_uops[i].srcB_valid && (
									 (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == r_alu_sched_uops[i].srcB)) ||
									 (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == r_alu_sched_uops[i].srcB)) ||
									 (w_alu2_wb & (w_alu2_dst == r_alu_sched_uops[i].srcB))
									 );
		
		t_alu_hilo_match[i] = r_alu_sched_uops[i].hilo_src_valid && (
									     (t_hilo_prf_ptr_val_out & (t_hilo_prf_ptr_out == r_alu_sched_uops[i].hilo_src)) ||
									     (t_div_complete && (t_div_hilo_prf_ptr_out == r_alu_sched_uops[i].hilo_src)) ||
									     (r_start_int && t_wr_hilo && (int_uop.hilo_dst == r_alu_sched_uops[i].hilo_src))
									     );
		t_alu_fcr_match[i] = r_alu_sched_uops[i].fcr_src_valid &&
				     (w_fpu_fcr_valid & (w_fpu_fcr_ptr == hilo_to_fcr(r_alu_sched_uops[i].hilo_src)));
`ifdef ENABLE_MIPS4
		t_alu_srcC_match[i] = r_alu_sched_uops[i].srcC_valid && (
									 (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == r_alu_sched_uops[i].srcC)) ||
									 (w_alu2_wb & (w_alu2_dst == r_alu_sched_uops[i].srcC)) ||
									 (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == r_alu_sched_uops[i].srcC))
									 );
		t_alu_srcC_ok[i] = t_alu_srcC_match[i] | r_alu_srcC_rdy[i];
`else
		t_alu_srcC_ok[i] = 1'b1;
`endif
	

		//is_mult(r_alu_sched_uops[i].op);
		
		t_alu_srcs_rdy[i] = (
					(t_alu_srcA_match[i] |r_alu_srcA_rdy[i]) &
					(t_alu_srcB_match[i] |r_alu_srcB_rdy[i]) &
					(t_alu_hilo_match[i] |r_alu_hilo_rdy[i]) &
					(t_alu_fcr_match[i] |r_alu_fcr_rdy[i]) &
					t_alu_srcC_ok[i] &
					(!is_cp0_rd(r_alu_sched_uops[i].op) ||
					 (r_alu_sched_uops[i].cp0_seq == r_cp0_commit_seq)) &
					(!r_alu_sched_uops[i].oldest_first ||
					 (head_of_rob_ptr_valid &&
					  (r_alu_sched_uops[i].rob_ptr == head_of_rob_ptr)) ||
					 /* Fix A sibling: an oldest_first op (e.g. mfc0) that is the
					  * REGULAR delay slot of a complete, faulted branch at the head
					  * is non-speculative (guaranteed to commit), so let it issue
					  * even though the branch -- not it -- is the head.  Without
					  * this, the branch's retire waits for the delay slot to
					  * complete while the delay slot waits to be oldest -> deadlock
					  * (IRIX boot: faulted beqz + mfc0 c0_cause delay slot). */
					 (head_of_rob_ds_committable &&
					  (r_alu_sched_uops[i].rob_ptr == next_head_of_rob_ptr))) )
`ifdef VIVT_L1D
					/* VIVT: a TLB write issues only with the L1D quiet (no miss,
					 * wrong-path or not, spans it; Murphi r9999_vivt.m FILL_GUARD=3).
					 * It is oldest_first, so nothing younger allocates meanwhile. */
					& (!((r_alu_sched_uops[i].op == TLBWI) || (r_alu_sched_uops[i].op == TLBWR)) ||
					   mem_quiet)
`endif
					;
		t_alu_div_req[i] = r_alu_sched_valid[i] & is_div(r_alu_sched_uops[i].op) & t_alu_srcs_rdy[i];
		t_alu_entry_rdy[i] = r_alu_sched_valid[i] &&
				     (is_div(r_alu_sched_uops[i].op) ?  (w_div_ok & (r_div_turn == DIV_TURN_INT)) :  (is_mult(r_alu_sched_uops[i].op) ?  !r_wb_bitvec[`MUL_LAT+2] : !r_wb_bitvec[1]))
				     ? t_alu_srcs_rdy[i] : 1'b0;
	     end // always_comb
	   
	   always_ff@(posedge clk)
	     begin
		if(reset)
		  begin
		     r_alu_srcA_rdy[i] <= 1'b0;
		     r_alu_srcB_rdy[i] <= 1'b0;
		     r_alu_hilo_rdy[i] <= 1'b0;
		     r_alu_fcr_rdy[i] <= 1'b0;
		  end
		else
		  begin
		     if(t_alu_alloc_entry[i])
		       begin //allocating to this entry
			  r_alu_srcA_rdy[i] <= uq.srcA_valid ? (!r_prf_inflight[uq.srcA] | t_alu_alloc_srcA_match) : 1'b1;
			  r_alu_srcB_rdy[i] <= uq.srcB_valid ? (!r_prf_inflight[uq.srcB] | t_alu_alloc_srcB_match) : 1'b1;
			  r_alu_hilo_rdy[i] <= uq.hilo_src_valid ? (!r_hilo_inflight[uq.hilo_src] | t_alu_alloc_hilo_match) : 1'b1;
			  r_alu_fcr_rdy[i] <= uq.fcr_src_valid ? (!r_fcr_prf_inflight[hilo_to_fcr(uq.hilo_src)] | t_alu_alloc_fcr_match) : 1'b1;
		       end
		     else if(t_alu_alloc2_entry[i])
		       begin
			  r_alu_srcA_rdy[i] <= uq2.srcA_valid ? (!r_prf_inflight[uq2.srcA] | t_alu_alloc2_srcA_match) : 1'b1;
			  r_alu_srcB_rdy[i] <= uq2.srcB_valid ? (!r_prf_inflight[uq2.srcB] | t_alu_alloc2_srcB_match) : 1'b1;
			  r_alu_hilo_rdy[i] <= uq2.hilo_src_valid ? (!r_hilo_inflight[uq2.hilo_src] | t_alu_alloc2_hilo_match) : 1'b1;
			  r_alu_fcr_rdy[i] <= uq2.fcr_src_valid ? (!r_fcr_prf_inflight[hilo_to_fcr(uq2.hilo_src)] | t_alu_alloc2_fcr_match) : 1'b1;
		       end
		     else if(t_alu_select_entry[i])
		       begin
			  r_alu_srcA_rdy[i] <= 1'b0;
			  r_alu_srcB_rdy[i] <= 1'b0;
			  r_alu_hilo_rdy[i] <= 1'b0;
			  r_alu_fcr_rdy[i] <= 1'b0;
		       end
		     else if(r_alu_sched_valid[i])
		       begin
			  r_alu_srcA_rdy[i] <= r_alu_srcA_rdy[i] | t_alu_srcA_match[i];
			  r_alu_srcB_rdy[i] <= r_alu_srcB_rdy[i] | t_alu_srcB_match[i];
			  r_alu_hilo_rdy[i] <= r_alu_hilo_rdy[i] | t_alu_hilo_match[i];
			  r_alu_fcr_rdy[i] <= r_alu_fcr_rdy[i] | t_alu_fcr_match[i];
		       end // else: !if(t_pop_uq&&(t_alu_sched_alloc_ptr == i))
		     
		  end // else: !if(reset)
	     end // always_ff@ (posedge clk)
`ifdef ENABLE_MIPS4
	   always_ff@(posedge clk)
	     begin
		if(reset)
		  begin
		     r_alu_srcC_rdy[i] <= 1'b0;
		  end
		else if(t_alu_alloc_entry[i])
		  begin
		     r_alu_srcC_rdy[i] <= uq.srcC_valid ? (!r_prf_inflight[uq.srcC] | t_alu_alloc_srcC_match) : 1'b1;
		  end
		else if(t_alu_alloc2_entry[i])
		  begin
		     r_alu_srcC_rdy[i] <= uq2.srcC_valid ? (!r_prf_inflight[uq2.srcC] | t_alu_alloc2_srcC_match) : 1'b1;
		  end
		else if(t_alu_select_entry[i])
		  begin
		     r_alu_srcC_rdy[i] <= 1'b0;
		  end
		else if(r_alu_sched_valid[i])
		  begin
		     r_alu_srcC_rdy[i] <= r_alu_srcC_rdy[i] | t_alu_srcC_match[i];
		  end
	     end // always_ff@ (posedge clk)
`endif
	end // for (genvar i = 0; i < LG_INT_SCHED_ENTRIES; i=i+1)
   endgenerate
   
   
   
   /* second free entry: any free entry other than the first allocation's */
   always_comb
     begin
	t_alu_sched_free2 = ~r_alu_sched_valid & INT_SCHED_USABLE;
	t_alu_sched_free2[t_alu_sched_alloc_ptr[`LG_INT_SCHED_ENTRIES-1:0]] = 1'b0;
     end

   always_comb
     begin
	t_pop_uq = 1'b0;
	t_uq_bypass = 1'b0;
	t_alu_sched_full = (&(r_alu_sched_valid | ~INT_SCHED_USABLE));
`ifdef ENABLE_SCHED_BYPASS
	/* An entry written into the scheduler is not selectable until the next
	 * cycle, so a uq-head uop whose operands are already ready would wait a
	 * cycle for nothing.  When no scheduler entry is ready (so oldest-ready
	 * priority is unaffected), issue the uq head directly.  Readiness is the
	 * same !inflight|alloc-match test used when the uop is written into an
	 * entry; the operand read and the r_fwd_* capture follow t_picked_uop.
	 * div/mult/oldest_first keep the normal path. */
	t_uq_bypass = !(t_flash_clear || t_uq_empty) && (t_alu_entry_rdy == 'd0) &&
		      !is_div(uq.op) && !is_mult(uq.op) && !uq.oldest_first && !r_wb_bitvec[1] &&
		      (uq.srcA_valid ? (!r_prf_inflight[uq.srcA] | t_alu_alloc_srcA_match) : 1'b1) &&
		      (uq.srcB_valid ? (!r_prf_inflight[uq.srcB] | t_alu_alloc_srcB_match) : 1'b1) &&
		      (uq.hilo_src_valid ? (!r_hilo_inflight[uq.hilo_src] | t_alu_alloc_hilo_match) : 1'b1) &&
		      (uq.fcr_src_valid ? (!r_fcr_prf_inflight[hilo_to_fcr(uq.hilo_src)] | t_alu_alloc_fcr_match) : 1'b1)
`ifdef ENABLE_MIPS4
		      && (uq.srcC_valid ? (!r_prf_inflight[uq.srcC] | t_alu_alloc_srcC_match) : 1'b1)
`endif
		      ;
`endif
	t_pop_uq = !(t_flash_clear || t_uq_empty ||t_alu_sched_full) || t_uq_bypass;
	t_pop_uq2 = 1'b0;
`ifdef ENABLE_UQ_DUAL_POP
	/* The uq pops one uop per cycle but allocation pushes up to two, so
	 * back-to-back int pairs queue here.  Pop the second uq entry into a
	 * second free scheduler entry.  Both uops were pushed in earlier cycles,
	 * so their inflight bits already reflect each other (no pair hazard). */
	t_pop_uq2 = t_pop_uq && (r_uq_next_head_ptr != r_uq_tail_ptr) && (t_alu_sched_free2 != 'd0);
`endif
	t_s1_alloc = t_pop_uq && !t_uq_bypass;
	t_s1_alloc2 = t_pop_uq2;
	t_s2_alloc = 1'b0;
	t_uq_swz = 1'b0;
`ifdef SECOND_EXEC_PORT
	/* rv64core steering: a cheap uop goes to the cheap ALU's scheduler whenever it
	 * has room; two uops pop together when one of them is cheap and each scheduler
	 * takes one (swizzled so uq -> s1, uq2 -> s2).  No bypass, no dual pop into s1. */
	t_head_cheap = is_cheap_int(t_uq_head.op);
	t_next_cheap = is_cheap_int(t_uq_next.op);
	t_s1_ok = !(t_flash_clear || t_uq_empty || t_alu_sched_full);
	t_s2_ok = !(t_flash_clear || t_uq_empty || t_alu_sched2_full);
	t_sched_two = t_s1_ok && t_s2_ok && (r_uq_next_head_ptr != r_uq_tail_ptr) &&
		      (t_head_cheap || t_next_cheap);
	t_head_to_s2 = !t_sched_two && t_s2_ok && t_head_cheap;
	t_uq_swz = (t_sched_two && t_head_cheap && !t_next_cheap) || t_head_to_s2;
	t_s1_alloc = t_sched_two || (!t_head_to_s2 && t_s1_ok);
	t_s1_alloc2 = 1'b0;
	t_s2_alloc = t_sched_two || t_head_to_s2;
	t_pop_uq = t_s1_alloc || t_s2_alloc;
	t_pop_uq2 = t_sched_two;
`endif
     end
   
   always_ff@(posedge clk)
     begin
	if(reset || t_flash_clear)
	  begin
	     r_alu_sched_valid <= 'd0;
	  end
	else
	  begin
	     if(t_s1_alloc)
	       begin
		  /* USABLE, not 1: unusable entries' valid bits are then a constant 0 */
		  r_alu_sched_valid[t_alu_sched_alloc_ptr[`LG_INT_SCHED_ENTRIES-1:0]] <= INT_SCHED_USABLE[t_alu_sched_alloc_ptr[`LG_INT_SCHED_ENTRIES-1:0]];
		  r_alu_sched_uops[t_alu_sched_alloc_ptr[`LG_INT_SCHED_ENTRIES-1:0]] <= uq;
	       end
	     if(t_s1_alloc2)
	       begin
		  r_alu_sched_valid[t_alu_sched_alloc2_ptr[`LG_INT_SCHED_ENTRIES-1:0]] <= INT_SCHED_USABLE[t_alu_sched_alloc2_ptr[`LG_INT_SCHED_ENTRIES-1:0]];
		  r_alu_sched_uops[t_alu_sched_alloc2_ptr[`LG_INT_SCHED_ENTRIES-1:0]] <= uq2;
	       end
	     if(t_alu_entry_rdy != 'd0)
	       begin
		  r_alu_sched_valid[t_alu_sched_select_ptr[`LG_INT_SCHED_ENTRIES-1:0]] <= 1'b0;
	       end
	  end // else: !if(reset)
     end

`ifdef SECOND_EXEC_PORT
   /* ==================================================================
    * SECOND_EXEC_PORT cheap ALU (rv64core's second integer port): its own
    * age-matrix scheduler fed from uq2 (see the swizzle in the uq pop logic),
    * operands on RF read ports 4/5, result on RF write port 2 and ROB completion
    * port 3.  Executes is_cheap_int ops only: single cycle, no branch, trap,
    * HI/LO, FCR or CP0, so nothing here can fault or restart.
    * ================================================================== */
   localparam N_INT_SCHED2_ENTRIES = 1<<`LG_INT_SCHED2_ENTRIES;
   uop_t r_alu_sched2_uops[N_INT_SCHED2_ENTRIES-1:0];
   logic [N_INT_SCHED2_ENTRIES-1:0] r_alu_sched2_valid;
   logic [N_INT_SCHED2_ENTRIES-1:0] r_alu2_srcA_rdy, r_alu2_srcB_rdy;
   logic [N_INT_SCHED2_ENTRIES-1:0] t_alu2_srcA_match, t_alu2_srcB_match;
   logic [N_INT_SCHED2_ENTRIES-1:0] t_alu2_entry_rdy, t_alu2_alloc_entry, t_alu2_select_entry, t_alu2_mask_valid;
   logic [N_INT_SCHED2_ENTRIES-1:0] r_alu_sched2_matrix [N_INT_SCHED2_ENTRIES-1:0];
   wire [N_INT_SCHED2_ENTRIES-1:0]  w_alu2_oldest_ready;
   logic [`LG_INT_SCHED2_ENTRIES:0] t_alu2_alloc_ptr, t_alu2_select_ptr;

   find_lowest_set_bit#(`LG_INT_SCHED2_ENTRIES) ffs_int_sched2_alloc( .in(~r_alu_sched2_valid),
								    .y(t_alu2_alloc_ptr));
   find_lowest_set_bit#(`LG_INT_SCHED2_ENTRIES) ffs_int_sched2_select( .in(w_alu2_oldest_ready),
								     .y(t_alu2_select_ptr));

   always_comb
     begin
	t_alu_sched2_full = (&r_alu_sched2_valid);
     end

   always_comb
     begin
	t_alu2_alloc_entry = 'd0;
	t_alu2_select_entry = 'd0;
	if(t_s2_alloc)
	  begin
	     t_alu2_alloc_entry[t_alu2_alloc_ptr[`LG_INT_SCHED2_ENTRIES-1:0]] = 1'b1;
	  end
	if(t_alu2_entry_rdy != 'd0)
	  begin
	     t_alu2_select_entry[t_alu2_select_ptr[`LG_INT_SCHED2_ENTRIES-1:0]] = 1'b1;
	  end
	t_alu2_mask_valid = r_alu_sched2_valid & (~t_alu2_select_entry);
	t_picked_uop2 = r_alu_sched2_uops[t_alu2_select_ptr[`LG_INT_SCHED2_ENTRIES-1:0]];
     end

   generate
      for(genvar i = 0; i < N_INT_SCHED2_ENTRIES; i=i+1)
	begin
	   assign w_alu2_oldest_ready[i] = t_alu2_entry_rdy[i] & (~(|(t_alu2_entry_rdy & r_alu_sched2_matrix[i])));
	   always_comb
	     begin
		t_alu2_srcA_match[i] = r_alu_sched2_uops[i].srcA_valid && (
									    (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == r_alu_sched2_uops[i].srcA)) ||
									    (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == r_alu_sched2_uops[i].srcA)) ||
									    (w_alu2_wb & (w_alu2_dst == r_alu_sched2_uops[i].srcA))
									    );
		t_alu2_srcB_match[i] = r_alu_sched2_uops[i].srcB_valid && (
									    (w_mem_rsp_int_valid & (mem_rsp_dst_ptr == r_alu_sched2_uops[i].srcB)) ||
									    (r_start_int && t_wr_int_prf & (int_uop.dst != 'd0) & (int_uop.dst == r_alu_sched2_uops[i].srcB)) ||
									    (w_alu2_wb & (w_alu2_dst == r_alu_sched2_uops[i].srcB))
									    );
		t_alu2_entry_rdy[i] = r_alu_sched2_valid[i] &
				      (t_alu2_srcA_match[i] | r_alu2_srcA_rdy[i]) &
				      (t_alu2_srcB_match[i] | r_alu2_srcB_rdy[i]);
	     end
	   always_ff@(posedge clk)
	     begin
		if(reset || t_flash_clear)
		  begin
		     r_alu_sched2_matrix[i] <= 'd0;
		  end
		else if(t_alu2_alloc_entry[i])
		  begin
		     r_alu_sched2_matrix[i] <= t_alu2_mask_valid;
		  end
		else if(t_alu2_entry_rdy != 'd0)
		  begin
		     r_alu_sched2_matrix[i] <= r_alu_sched2_matrix[i] & (~t_alu2_select_entry);
		  end
	     end
	   always_ff@(posedge clk)
	     begin
		if(reset)
		  begin
		     r_alu2_srcA_rdy[i] <= 1'b0;
		     r_alu2_srcB_rdy[i] <= 1'b0;
		  end
		else if(t_alu2_alloc_entry[i])
		  begin
		     r_alu2_srcA_rdy[i] <= uq2.srcA_valid ? (!r_prf_inflight[uq2.srcA] | t_alu_alloc2_srcA_match) : 1'b1;
		     r_alu2_srcB_rdy[i] <= uq2.srcB_valid ? (!r_prf_inflight[uq2.srcB] | t_alu_alloc2_srcB_match) : 1'b1;
		  end
		else if(t_alu2_select_entry[i])
		  begin
		     r_alu2_srcA_rdy[i] <= 1'b0;
		     r_alu2_srcB_rdy[i] <= 1'b0;
		  end
		else if(r_alu_sched2_valid[i])
		  begin
		     r_alu2_srcA_rdy[i] <= r_alu2_srcA_rdy[i] | t_alu2_srcA_match[i];
		     r_alu2_srcB_rdy[i] <= r_alu2_srcB_rdy[i] | t_alu2_srcB_match[i];
		  end
	     end
	end // for (genvar i = 0; i < N_INT_SCHED2_ENTRIES; i=i+1)
   endgenerate

   always_ff@(posedge clk)
     begin
	if(reset || t_flash_clear)
	  begin
	     r_alu_sched2_valid <= 'd0;
	  end
	else
	  begin
	     if(t_s2_alloc)
	       begin
		  r_alu_sched2_valid[t_alu2_alloc_ptr[`LG_INT_SCHED2_ENTRIES-1:0]] <= 1'b1;
		  r_alu_sched2_uops[t_alu2_alloc_ptr[`LG_INT_SCHED2_ENTRIES-1:0]] <= uq2;
	       end
	     if(t_alu2_entry_rdy != 'd0)
	       begin
		  r_alu_sched2_valid[t_alu2_select_ptr[`LG_INT_SCHED2_ENTRIES-1:0]] <= 1'b0;
	       end
	  end
     end

   always_ff@(posedge clk)
     begin
	int_uop2 <= t_picked_uop2;
	r_start_int2 <= reset ? 1'b0 : ((t_alu2_entry_rdy != 'd0) & !ds_done);
     end

   /* operands: RF read ports 4/5, or the value forwarded from a producer that was
    * executing when this uop was picked (flag and data captured together) */
   wire [`M_WIDTH-1:0] w_srcA2, w_srcB2;
   logic [`M_WIDTH-1:0] t_srcA2, t_srcB2;
   always_comb
     begin
	t_srcA2 = (r_fwd2_int_srcA | r_fwd2_int2_srcA | r_fwd2_mem_srcA) ? r_fwd2_srcA_data : w_srcA2;
	t_srcB2 = (r_fwd2_int_srcB | r_fwd2_int2_srcB | r_fwd2_mem_srcB) ? r_fwd2_srcB_data : w_srcB2;
     end

   always_ff@(posedge clk)
     begin
	r_fwd2_int_srcA <= r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop2.srcA == int_uop.dst);
	r_fwd2_int2_srcA <= w_alu2_wb && (t_picked_uop2.srcA == w_alu2_dst);
	r_fwd2_mem_srcA <= w_mem_rsp_int_valid && (t_picked_uop2.srcA == mem_rsp_dst_ptr);
	r_fwd2_int_srcB <= r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop2.srcB == int_uop.dst);
	r_fwd2_int2_srcB <= w_alu2_wb && (t_picked_uop2.srcB == w_alu2_dst);
	r_fwd2_mem_srcB <= w_mem_rsp_int_valid && (t_picked_uop2.srcB == mem_rsp_dst_ptr);
	if(r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop2.srcA == int_uop.dst))
	  begin
	     r_fwd2_srcA_data <= t_result;
	  end
	else if(w_alu2_wb && (t_picked_uop2.srcA == w_alu2_dst))
	  begin
	     r_fwd2_srcA_data <= t_result2;
	  end
	else if(w_mem_rsp_int_valid && (t_picked_uop2.srcA == mem_rsp_dst_ptr))
	  begin
	     r_fwd2_srcA_data <= mem_rsp_load_data[`M_WIDTH-1:0];
	  end
	if(r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop2.srcB == int_uop.dst))
	  begin
	     r_fwd2_srcB_data <= t_result;
	  end
	else if(w_alu2_wb && (t_picked_uop2.srcB == w_alu2_dst))
	  begin
	     r_fwd2_srcB_data <= t_result2;
	  end
	else if(w_mem_rsp_int_valid && (t_picked_uop2.srcB == mem_rsp_dst_ptr))
	  begin
	     r_fwd2_srcB_data <= mem_rsp_load_data[`M_WIDTH-1:0];
	  end
     end

   /* execute: the main ALU's arms for the is_cheap_int ops, renamed */
   logic t_32b_shift2, t_shift_left2, t_signed_shift2;
   logic [`LG_M_WIDTH-1:0] t_shift_amt2;
   logic [`M_WIDTH-1:0] t_simm2;
   wire [`M_WIDTH-1:0] w_shifter_out2;
   wire [63:0] w_shift_src2 = t_32b_shift2 ?
			      {{32{(t_signed_shift2 ? t_srcA2[31] : 1'b0)}}, t_srcA2[31:0]} :
			      t_srcA2;
   shift_right #(.LG_W(6))
   s2(
      .is_left(t_shift_left2),
      .is_signed(t_signed_shift2),
      .is_circular(1'b0),
      .data(w_shift_src2),
      .distance(t_shift_amt2),
      .y(w_shifter_out2)
      );
   wire [31:0] w_imm32_2 = {{16{int_uop2.imm[15]}}, int_uop2.imm};
   wire [63:0] w_imm64_2 = {{48{int_uop2.imm[15]}}, int_uop2.imm};
   wire [31:0] w_add32_2 = t_srcA2[31:0] + ((int_uop2.op == SUBU) ? (~t_srcB2[31:0] + 32'd1) :
					     (int_uop2.op == ADDIU) ? w_imm32_2 : t_srcB2[31:0]);
   wire [63:0] w_add64_2 = t_srcA2 + ((int_uop2.op == DSUBU) ? (~t_srcB2 + 64'd1) :
				      (int_uop2.op == DADDIU) ? w_imm64_2 : t_srcB2);

   always_comb
     begin
	t_result2 = 'd0;
	t_wr_int_prf2 = 1'b0;
	t_alu_valid2 = 1'b0;
	t_32b_shift2 = 1'b0;
	t_shift_left2 = 1'b0;
	t_signed_shift2 = 1'b0;
	t_shift_amt2 = 'd0;
	t_simm2 = {{E_BITS{int_uop2.imm[15]}},int_uop2.imm};
	case(int_uop2.op)
	  SLL:
	    begin
	       t_shift_left2 = 1'b1;
	       t_32b_shift2 = 1'b1;
	       t_shift_amt2 = {{(`LG_M_WIDTH-5) {1'b0}}, int_uop2.imm[4:0]};
	       t_result2 = {{HI_EBITS{w_shifter_out2[31]}}, w_shifter_out2[31:0]};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SRA:
	    begin
	       t_signed_shift2 = 1'b1;
	       t_32b_shift2 = 1'b1;
	       t_shift_amt2 = {{(`LG_M_WIDTH-5) {1'b0}}, int_uop2.imm[4:0]};
	       t_result2 = {{HI_EBITS{w_shifter_out2[31]}}, w_shifter_out2[31:0]};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SRL:
	    begin
	       t_32b_shift2 = 1'b1;
	       t_shift_amt2 = {{(`LG_M_WIDTH-5) {1'b0}}, int_uop2.imm[4:0]};
	       t_result2 = {{HI_EBITS{w_shifter_out2[31]}}, w_shifter_out2[31:0]};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SRAV:
	    begin
	       t_signed_shift2 = 1'b1;
	       t_32b_shift2 = 1'b1;
	       t_shift_amt2 = {{(`LG_M_WIDTH-5) {1'b0}}, t_srcB2[4:0]};
	       t_result2 = {{HI_EBITS{w_shifter_out2[31]}}, w_shifter_out2[31:0]};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SLLV:
	    begin
	       t_32b_shift2 = 1'b1;
	       t_shift_left2 = 1'b1;
	       t_result2 = {{HI_EBITS{w_shifter_out2[31]}}, w_shifter_out2[31:0]};
	       t_shift_amt2 = {{(`LG_M_WIDTH-5) {1'b0}}, t_srcB2[4:0]};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SRLV:
	    begin
	       t_32b_shift2 = 1'b1;
	       t_shift_amt2 = {{(`LG_M_WIDTH-5) {1'b0}}, t_srcB2[4:0]};
	       t_result2 = {{HI_EBITS{w_shifter_out2[31]}}, w_shifter_out2[31:0]};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSLL:
	    begin
	       t_shift_left2 = 1'b1;
	       t_shift_amt2 = {{(`LG_M_WIDTH-5){1'b0}}, int_uop2.imm[4:0]};
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSLL32:
	    begin
	       t_shift_left2 = 1'b1;
	       t_shift_amt2 = {1'b1, int_uop2.imm[4:0]};
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSRL:
	    begin
	       t_shift_amt2 = {{(`LG_M_WIDTH-5){1'b0}}, int_uop2.imm[4:0]};
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSRL32:
	    begin
	       t_shift_amt2 = {1'b1, int_uop2.imm[4:0]};
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSRA:
	    begin
	       t_signed_shift2 = 1'b1;
	       t_shift_amt2 = {{(`LG_M_WIDTH-5){1'b0}}, int_uop2.imm[4:0]};
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSRA32:
	    begin
	       t_signed_shift2 = 1'b1;
	       t_shift_amt2 = {1'b1, int_uop2.imm[4:0]};
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSLLV:
	    begin
	       t_shift_left2 = 1'b1;
	       t_shift_amt2 = t_srcB2[`LG_M_WIDTH-1:0];
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSRLV:
	    begin
	       t_shift_amt2 = t_srcB2[`LG_M_WIDTH-1:0];
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSRAV:
	    begin
	       t_signed_shift2 = 1'b1;
	       t_shift_amt2 = t_srcB2[`LG_M_WIDTH-1:0];
	       t_result2 = w_shifter_out2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  ADDU:
	    begin
	       t_result2 = sign_extend32(w_add32_2);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DADDU:
	    begin
	       t_result2 = w_add64_2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SUBU:
	    begin
	       t_result2 = sign_extend32(w_add32_2);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DSUBU:
	    begin
	       t_result2 = w_add64_2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  NEG:
	    begin
	       t_result2 = sign_extend32(32'd0 - t_srcA2[31:0]);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  AND:
	    begin
	       t_result2 = t_srcA2 & t_srcB2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  MOV:
	    begin
	       t_result2 = t_srcA2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  OR:
	    begin
	       t_result2 = t_srcA2 | t_srcB2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  XOR:
	    begin
	       t_result2 = t_srcA2 ^ t_srcB2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  NOR:
	    begin
	       t_result2 = ~(t_srcA2 | t_srcB2);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  NOT:
	    begin
	       t_result2 = ~t_srcA2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SLT:
	    begin
	       t_result2 = (($signed(t_srcB2) <  $signed(t_srcA2)) ? 'd1 : 'd0);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SLTU:
	    begin
	       t_result2 = (t_srcB2 <  t_srcA2) ? 'd1 : 'd0;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  MOVIU:
	    begin
	       t_result2 = {{(`M_WIDTH-16){1'b0}}, int_uop2.imm};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SNEZ:
	    begin
	       t_result2 = (t_srcA2 != 'd0) ? 'd1 : 'd0;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SGTZ:
	    begin
	       t_result2 = ($signed(t_srcA2) > $signed({`M_WIDTH{1'b0}})) ? 'd1 : 'd0;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SLTZ:
	    begin
	       t_result2 = ($signed(t_srcA2) < $signed({`M_WIDTH{1'b0}})) ? 'd1 : 'd0;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  ANDI:
	    begin
	       t_result2 = t_srcA2 & {{E_BITS{1'b0}},int_uop2.imm};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  ORI:
	    begin
	       t_result2 = t_srcA2 | {{E_BITS{1'b0}},int_uop2.imm};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  XORI:
	    begin
	       t_result2 = t_srcA2 ^ {{E_BITS{1'b0}},int_uop2.imm};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  LUI:
	    begin
	       t_result2 = sign_extend32({int_uop2.imm, 16'd0});
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  ADDIU:
	    begin
	       t_result2 = sign_extend32(w_add32_2);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  DADDIU:
	    begin
	       t_result2 = w_add64_2;
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  MOVI:
	    begin
	       t_result2 = {{HI_EBITS{t_simm2[31]}}, t_simm2[31:0]};
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SLTI:
	    begin
	       t_result2 = (($signed(t_srcA2) < $signed(t_simm2)) ? 'd1 : 'd0);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  SLTIU:
	    begin
	       t_result2 = (t_srcA2 < t_simm2 ? 'd1 : 'd0);
	       t_wr_int_prf2 = 1'b1;
	       t_alu_valid2 = 1'b1;
	    end
	  default:
	    begin
	    end
	endcase // case (int_uop2.op)
     end

   always_comb
     begin
	w_alu2_wb = r_start_int2 && t_wr_int_prf2 && (int_uop2.dst != 'd0);
	w_alu2_dst = int_uop2.dst;
	w_alu2_result = t_result2;
     end

   /* ROB completion port 3: completes only (no fault, no branch); data is for the
    * checker, the same field port 1 writes */
   complete_t t_complete_bundle_3;
   always_comb
     begin
	t_complete_bundle_3 = 'd0;
	t_complete_bundle_3.rob_ptr = int_uop2.rob_ptr;
	t_complete_bundle_3.complete = t_alu_valid2;
	t_complete_bundle_3.data = t_result2;
     end
   always_ff@(posedge clk)
     begin
	complete_valid_3 <= reset ? 1'b0 : (r_start_int2 && t_alu_valid2);
	complete_bundle_3 <= t_complete_bundle_3;
     end
`else
   always_comb
     begin
	w_alu2_wb = 1'b0;
	w_alu2_dst = 'd0;
	w_alu2_result = 'd0;
	complete_valid_3 = 1'b0;
	complete_bundle_3 = 'd0;
     end
`endif // SECOND_EXEC_PORT

   logic t_32b_shift, t_shift_left;

   wire [`M_WIDTH-1:0] w_shifter_out;
   generate
      if(`M_WIDTH == 64)
	begin
	   wire [63:0] w_shift_src = t_32b_shift ? 
				     {{32{(t_signed_shift ? t_srcA[31] : 1'b0)}}, t_srcA[31:0]} : 
				     t_srcA;   

	   shift_right #(.LG_W(6)) 
	   s0(
	      .is_left(t_shift_left),
	      .is_signed(t_signed_shift),
	      .is_circular(1'b0),
	      .data(w_shift_src), 
	      .distance(t_shift_amt),
	      .y(w_shifter_out)
	      );

	end
      else
	begin
	   shift_right #(.LG_W(5)) 
	   s0(
	      .is_left(t_shift_left),
	      .is_signed(t_signed_shift),
	      .is_circular(1'b0),
	      .data(t_srcA[31:0]), 
	      .distance(t_shift_amt),
	      .y(w_shifter_out)
	      );

	end // UNMATCHED !!
   endgenerate
   
   
   mul #(.W(`M_WIDTH)) m(
			 .clk(clk),
			 .reset(reset),
			 .is_signed(int_uop.op != MULTU && int_uop.op != DMULTU),
			 .go(t_start_mul&r_start_int),
			 .is_32b(int_uop.op == MULT || int_uop.op == MULTU),
			 .src_A(t_srcA),
			 .src_B(t_srcB),
			 .rob_ptr_in(int_uop.rob_ptr),
			 .hilo_prf_ptr_in(int_uop.hilo_dst),
			 .y(t_mul_result),
			 .complete(t_mul_complete),
			 .rob_ptr_out(t_rob_ptr_out),
			 .hilo_prf_ptr_val_out(t_hilo_prf_ptr_val_out),
			 .hilo_prf_ptr_out(t_hilo_prf_ptr_out)
	 );

   /* CLZ-accelerated divider (ported from rv64core/nu_divider). It finishes
    * early and holds the result until a HILO writeback slot is free; the other
    * two HILO writers are the multiplier (t_hilo_prf_ptr_val_out) and int->HILO
    * ops (r_start_int & t_wr_hilo). The DIV32/64_LAT reservation above is the
    * backstop that guarantees a free slot by the worst-case latency. */
   uni_divider #(.LG_W(`LG_M_WIDTH))
   d0 (
       .clk(clk),
       .reset(reset),
       /* ds_done: the delay slot (if any) has completed, so an op still in d0 is dead */
       .flush(ds_done),
       /* defer the divide's WB drain for ANY int completion, not just HILO-writing
	* ones: the divide shares the ROB completion port complete_bundle_1 with plain
	* ALU ops (r_start_int & t_alu_valid), and div wins that mux -- so draining in
	* the same cycle an ALU op completes DROPS the ALU op's completion -> its ROB
	* entry never completes -> head wedge.  (& t_wr_hilo missed plain ALU ops; this
	* restores rv64core's `r_start_int | t_mul_complete` guard.) */
       .wb_slot_used(t_hilo_prf_ptr_val_out | r_start_int),
       .is_32b(t_start_div32),
       .srcA(t_srcA),
       .srcB(t_srcB),
       .rob_ptr_in(int_uop.rob_ptr),
       .hilo_prf_ptr_in(int_uop.hilo_dst),
       .is_signed_div(t_signed_div),
       .start_div(t_start_div32 | t_start_div64),
       .start_div_next(t_div_start_next),
       .fp_start_next(t_fdiv_pop),
       .y(t_div_result),
       .rob_ptr_out(t_div_rob_ptr_out),
       .hilo_prf_ptr_out(t_div_hilo_prf_ptr_out),
       .complete(t_div_complete),
       .ready(t_div_ready),
       .div_ok(w_div_ok),
       .fp_opcode(r_fp_iss_uop.op),
       .fp_start(t_fdiv_start),
`ifdef ENABLE_MIPS4
       /* recip = 1.0 / fs: the constant dividend, fs as the divisor */
       .fp_src_a(((r_fp_iss_uop.op == SP_RECIP) || (r_fp_iss_uop.op == DP_RECIP)) ?
		 ((r_fp_iss_uop.op == DP_RECIP) ? 64'h3ff0000000000000 : 64'h000000003f800000) : w_fp_srcA),
       .fp_src_b(((r_fp_iss_uop.op == SP_RECIP) || (r_fp_iss_uop.op == DP_RECIP)) ? w_fp_srcA : w_fp_srcB),
`else
       .fp_src_a(w_fp_srcA),
       .fp_src_b(w_fp_srcB),
`endif
       .fp_rm(r_fcsr[1:0]),
       .fp_rob_ptr_in(r_fp_iss_uop.rob_ptr),
       .fp_dst_ptr_in(r_fp_iss_uop.dst),
       .fp_wb_slot_used(t_fdiv_wb_used),
       .fp_ready(w_fdiv_ready),
       .fp_complete(w_fdiv_complete),
       .fp_y(w_fdiv_y),
       .fp_fflags(w_fdiv_fflags),
       .fp_denorm(w_fdiv_denorm),
       .fp_rob_ptr_out(w_fdiv_rob_ptr),
       .fp_dst_ptr_out(w_fdiv_dst_ptr)
       );
   
   assign divide_ready = t_div_ready;
`ifdef VERILATOR
   /* div_ok must be the divider's `ready` exactly (the select's issue timing is unchanged);
    * a flush cycle is the one allowed difference, and nothing issues in it */
   always_ff@(posedge clk)
     begin
	if(!reset && !ds_done && (w_div_ok != t_div_ready))
	  begin
	     $display("exec: div_ok %b != divider ready %b", w_div_ok, t_div_ready);
	     $stop;
	  end
	/* r_div_turn is exclusive: an int and a FP divide never both start next cycle */
	if(!reset && t_div_start_next && t_fdiv_pop)
	  begin
	     $display("exec: int and FP divide picked for d0 in the same cycle (turn %b)", r_div_turn);
	     $stop;
	  end
     end
`endif




   
   always_comb
     begin
	n_mq_head_ptr = r_mq_head_ptr;
	n_mq_tail_ptr = r_mq_tail_ptr;
	n_mq_next_tail_ptr = r_mq_next_tail_ptr;
	
`ifdef ENABLE_L1D_SKID
	/* skid: enqueue a fresh request only if it was NOT bypassed-and-accepted this
	 * cycle; advance head only for requests that actually came from the FIFO. */
	if(r_mem_ready & !(w_skid_bypass & mem_req_ack))
	  begin
	     n_mq_tail_ptr = r_mq_tail_ptr + 'd1;
	     n_mq_next_tail_ptr = r_mq_next_tail_ptr + 'd1;
	  end
	if(mem_req_ack & !w_skid_bypass)
	  begin
	     n_mq_head_ptr = r_mq_head_ptr + 'd1;
	  end
`else
	if(r_mem_ready)
	  begin
	     n_mq_tail_ptr = r_mq_tail_ptr + 'd1;
	     n_mq_next_tail_ptr = r_mq_next_tail_ptr + 'd1;
	  end
	if(mem_req_ack)
	  begin
	     n_mq_head_ptr = r_mq_head_ptr + 'd1;
	  end
`endif
	
	t_mem_head = r_mem_q[r_mq_head_ptr[`LG_MQ_ENTRIES-1:0]];
	
	mem_q_empty = (r_mq_head_ptr == r_mq_tail_ptr);
	
	mem_q_full = (r_mq_head_ptr != r_mq_tail_ptr) &&
		     (r_mq_head_ptr[`LG_MQ_ENTRIES-1:0] == r_mq_tail_ptr[`LG_MQ_ENTRIES-1:0]);

	mem_q_next_full = (r_mq_head_ptr != r_mq_next_tail_ptr) &&
			  (r_mq_head_ptr[`LG_MQ_ENTRIES-1:0] == r_mq_next_tail_ptr[`LG_MQ_ENTRIES-1:0]);
	
     end // always_comb
   
   always_ff@(posedge clk)
     begin
`ifdef ENABLE_L1D_SKID
	if(r_mem_ready & !(w_skid_bypass & mem_req_ack))
	  begin
	     r_mem_q[r_mq_tail_ptr[`LG_MQ_ENTRIES-1:0]] <= t_mem_tail;
	  end
`else
	if(r_mem_ready)
	  begin
	     r_mem_q[r_mq_tail_ptr[`LG_MQ_ENTRIES-1:0]] <= t_mem_tail;
	  end
`endif
     end


   
   

   
`ifdef ENABLE_L1D_SKID
   /* bypass the FIFO when it is empty and a fresh AGU'd request is ready this
    * cycle: drive t_mem_tail straight to the L1D (which accepts combinationally
    * and registers into r_req2), saving the enqueue->dequeue cycle. */
   assign w_skid_bypass = (r_mq_head_ptr == r_mq_tail_ptr) & r_mem_ready;
   assign mem_req       = w_skid_bypass ? t_mem_tail : t_mem_head;
   assign mem_req_valid = !mem_q_empty | r_mem_ready;
`else
   assign mem_req = t_mem_head;
   assign mem_req_valid = !mem_q_empty;
`endif
   assign uq_wait = r_uq_wait;
   assign mq_wait = r_mq_wait;
   assign dbg_memop_pc = r_memop_pc[dbg_memop_idx];
   assign fp_uq_wait = r_fp_uq_wait;
   
   
   always_ff@(posedge clk)
     begin
	r_mq_head_ptr <= reset ? 'd0 : n_mq_head_ptr;
	r_mq_tail_ptr <= reset ? 'd0 : n_mq_tail_ptr;
	r_mq_next_tail_ptr <= reset ? 'd1 : n_mq_next_tail_ptr;
     end

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_prf_inflight <= 'd0;
	     r_hilo_inflight <= 'd0;
	     r_fp_prf_inflight <= 'd0;
	  end
	else
	  begin
	     r_prf_inflight <= ds_done ? 'd0 : n_prf_inflight;
	     r_hilo_inflight <= ds_done ? 'd0 : n_hilo_inflight;
	     r_fp_prf_inflight <= ds_done ? 'd0 : n_fp_prf_inflight;
	  end
     end // always_ff@ (posedge clk)

   /* FP register file -- clustered/banked (Henry Wong scheme), like the int PRF.
    * Bank by physical-ptr MSB: bank 0 (fpu-arith results, write port 0) / bank 1
    * (mem-pipe FP results = loads + mtc1, write port 1).  The free-list allocates
    * fp dsts into the bank matching their producing write port (core.sv), so the
    * MSB is meaningful.  4 synchronous read ports: rd0/rd1 = fpu operands (address
    * = combinational FP-UQ head; consumed a cycle later in the FP read stage),
    * rd2/rd3 = mem-pipe reads (mfc1 source / FP store data), aligned with mem_uq /
    * mem_dq exactly as before.  read-before-write on a same-cycle collision is a
    * non-issue: inflight pop-gating never lets a source be read the cycle it is
    * written. */
   fp_regfile #(.WIDTH(`M_WIDTH), .LG_DEPTH(`LG_PRF_ENTRIES))
   fpprf (.clk(clk),
	  .reset(reset),
	  .rdptr0(fp_uq.srcA),
	  .rdptr1(fp_uq.srcB),
	  .rdptr2(t_picked_mem_uop.srcB),
	  .rdptr3(t_sd_src),
`ifdef ENABLE_MIPS4
	  .rdptr4(fp_uq.srcC),
`else
	  .rdptr4('d0),
`endif
	  /* bank0 write port shared by fpu-arith result and single-cycle convert
	   * (mutually exclusive by r_fp_wb_bitvec) */
	  .wrptr0(w_fdiv_complete ? w_fdiv_dst_ptr : w_fpu_result_valid ? w_fpu_dst_ptr : r_cvt_dst),
	  .wrptr1(mem_rsp_dst_ptr),
	  .wen0(w_fdiv_complete | w_fpu_result_valid | r_cvt_valid),
	  .wen1(mem_rsp_dst_valid & mem_rsp_fp_dst),
	  .wr0(w_fdiv_complete ? w_fdiv_y : w_fpu_result_valid ? w_fpu_result : r_cvt_result),
	  /* FR=0 lwc1 merge: splice the loaded 32 into the fp_hi half, keep fp_pres. */
	  .wr1(mem_rsp_fp_merge
	       ? (mem_rsp_fp_hi ? {mem_rsp_load_data[31:0], mem_rsp_fp_pres}
				: {mem_rsp_fp_pres, mem_rsp_load_data[31:0]})
	       : mem_rsp_load_data),
	  .rd0(w_fp_srcA),
	  .rd1(w_fp_srcB),
	  .rd2(r_fp_rd_srcB),
	  .rd3(r_fp_rd_dq),
	  .rd4(w_fp_srcC)
	  );

   
   always_comb
     begin
	n_prf_inflight = r_prf_inflight;
	n_fp_prf_inflight = r_fp_prf_inflight;


	if(uq_push && uq_uop.dst_valid)
	  begin
	     n_prf_inflight[uq_uop.dst] = 1'b1;
	  end
	if(uq_push_two && uq_uop_two.dst_valid)
	  begin
	     n_prf_inflight[uq_uop_two.dst] = 1'b1;
	  end
	/* FP dst allocation marks the FP physical reg inflight */
	if(uq_push && uq_uop.fp_dst_valid)
	  n_fp_prf_inflight[uq_uop.dst] = 1'b1;
	if(uq_push_two && uq_uop_two.fp_dst_valid)
	  n_fp_prf_inflight[uq_uop_two.dst] = 1'b1;

	if(mem_rsp_dst_valid)
	  begin
	     if(mem_rsp_fp_dst)
	       n_fp_prf_inflight[mem_rsp_dst_ptr] = 1'b0;
	     else
	       n_prf_inflight[mem_rsp_dst_ptr] = 1'b0;
	  end
	/* the unified divider's FP result clears its FP-dst inflight bit */
	if(w_fdiv_complete)
	  n_fp_prf_inflight[w_fdiv_dst_ptr] = 1'b0;
	/* FP arithmetic result clears the FP-dst inflight bit */
	if(w_fpu_result_valid)
	  n_fp_prf_inflight[w_fpu_dst_ptr] = 1'b0;
	/* single-cycle convert result clears its FP-dst inflight bit */
	if(r_cvt_valid)
	  n_fp_prf_inflight[r_cvt_dst] = 1'b0;
	if(r_start_int && t_wr_int_prf)
	  begin
	     n_prf_inflight[int_uop.dst] = 1'b0;
	  end
`ifdef SECOND_EXEC_PORT
	if(r_start_int2 && t_wr_int_prf2)
	  begin
	     n_prf_inflight[int_uop2.dst] = 1'b0;
	  end
`endif
     end // always_comb

   // =================================================================
   // FP execution pipe (mirrors mipscore: in-order FP UQ -> fpu -> port 2)
   // =================================================================
   localparam N_FP_UQ_ENTRIES   = (1<<`LG_FP_UQ_ENTRIES);

   /* FP issue queue: a normal circular queue, issued strictly in-order (no
    * scheduler) -- exactly like mipscore.  Sources wake on r_fp_prf_inflight /
    * r_fcr_prf_inflight; the fpu is fixed-latency so FP completes 1/cycle on its
    * own ROB port (complete_bundle_2) with no shared writeback-bitvec. */
   uop_t r_fp_uq[N_FP_UQ_ENTRIES];
   uop_t fp_uq;
   logic [`LG_FP_UQ_ENTRIES:0] r_fp_uq_head_ptr, n_fp_uq_head_ptr;
   logic [`LG_FP_UQ_ENTRIES:0] r_fp_uq_tail_ptr, n_fp_uq_tail_ptr;
   logic [`LG_FP_UQ_ENTRIES:0] r_fp_uq_next_tail_ptr, n_fp_uq_next_tail_ptr;

   /* renamed FCR (FP condition-code byte) physical register file */
   logic [7:0] r_fcr_prf[N_FCR_PRF_ENTRIES-1:0];
   /* FP condition codes live ONLY here.  r_fcsr holds bits 23 and 31:25 at zero
    * and CFC1 ORs the renamed vector back in, so the two cannot drift apart --
    * which is how `ctc1 $t,$31; bc1t' came to read a stale condition code. */
   localparam [31:0] FCC_MASK = {7'h7f, 1'b0, 1'b1, 23'd0};
   function automatic logic [31:0] fcc_expand(input logic [7:0] cc);
      begin
	 fcc_expand = {cc[7:1], 1'b0, cc[0], 23'd0};
      end
   endfunction

   /* fpu outputs */
   wire [4:0]  w_fpu_fflags;
   wire        w_fpu_denorm;
   wire [`LG_ROB_ENTRIES-1:0]     w_fpu_rob_ptr;

   /* FP convert (fpu_f2i / fpu_i2f; two-stage with FP_CVT_2STAGE) -- shares the bank0
    * write port + complete_bundle_2 with the multi-cycle fpu, arbitrated by r_fp_wb_bitvec.
    * Latency from pop: convert = 2 + CVT_STAGE (read stage + 1 + CVT_STAGE), fpu =
    * FPU_LAT+1; reserve each op's writeback slot at pop, gate the head on the matching slot. */
`ifdef FP_CVT_2STAGE
   localparam CVT_STAGE = 1;
`else
   localparam CVT_STAGE = 0;
`endif
`ifdef ENABLE_MIPS4
   /* madd/msub/nmadd/nmsub: a mul pass then an add pass in fpu0 -> 2*FPU_LAT+1 from pop.
    * Its add pass re-enters fpu0's head FPU_LAT cycles after its own start, so that
    * start slot is reserved too (r_fp_st_bitvec, same dist conventions: an fpu op
    * popped now starts at dist 1, a madd's add pass at dist FPU_LAT+1). */
   localparam FP_WB_BITS = 2*`FPU_LAT + 2;
   localparam FP_ST_BITS = `FPU_LAT + 2;
   logic [FP_ST_BITS-1:0] r_fp_st_bitvec, n_fp_st_bitvec;
`else
   localparam FP_WB_BITS = `FPU_LAT + 2;
`endif
   logic [FP_WB_BITS-1:0] r_fp_wb_bitvec, n_fp_wb_bitvec;
   wire [63:0] w_f2i_out, w_i2f_out, w_f2f_out;
   wire [4:0]  w_f2i_fflags, w_i2f_fflags, w_f2f_fflags;
   wire        w_f2f_denorm;
   logic [`LG_ROB_ENTRIES-1:0] r_cvt_rob;
   logic [4:0]  r_cvt_fflags;
   logic        r_cvt_denorm;   /* CVT.S.D narrow underflow / denorm operand -> E-trap */
`ifdef FP_CVT_2STAGE
   /* convert stage 1: f2i/i2f are mid-pipe inside their modules; every other
    * single-cycle op (f2f, sign ops, FP cmov) is computed here and carried */
   logic        r_cvt1_valid;
   logic [1:0]  r_cvt1_sel;     /* 1 = f2i, 2 = i2f, 0 = the carried result */
   logic [`LG_PRF_ENTRIES-1:0] r_cvt1_dst;
   logic [`LG_ROB_ENTRIES-1:0] r_cvt1_rob;
   logic [63:0] r_cvt1_result;
   logic [4:0]  r_cvt1_fflags;
   logic        r_cvt1_denorm;
`endif
   /* head-op (fp_uq) and issue-op (r_fp_iss_uop) convert classification */
   wire w_head_is_cvt = (fp_uq.op == TRUNC_W_S) || (fp_uq.op == TRUNC_W_D) ||
			(fp_uq.op == CVT_S_W)   || (fp_uq.op == CVT_D_W)   ||
			(fp_uq.op == CVT_S_D)   || (fp_uq.op == CVT_D_S)   ||
			(fp_uq.op == CVT_W_S)   || (fp_uq.op == CVT_W_D)   ||
			(fp_uq.op == CVT_L_S)   || (fp_uq.op == CVT_L_D)   ||
			(fp_uq.op == CVT_S_L)   || (fp_uq.op == CVT_D_L);
   wire w_iss_is_f2f  = (r_fp_iss_uop.op == CVT_S_D)   || (r_fp_iss_uop.op == CVT_D_S);
   wire w_iss_is_f2i  = (r_fp_iss_uop.op == TRUNC_W_S) || (r_fp_iss_uop.op == TRUNC_W_D) ||
			(r_fp_iss_uop.op == CVT_W_S)   || (r_fp_iss_uop.op == CVT_W_D)   ||
			(r_fp_iss_uop.op == CVT_L_S)   || (r_fp_iss_uop.op == CVT_L_D);
   wire w_iss_is_i2f  = (r_fp_iss_uop.op == CVT_S_W)   || (r_fp_iss_uop.op == CVT_D_W)   ||
			(r_fp_iss_uop.op == CVT_S_L)   || (r_fp_iss_uop.op == CVT_D_L);
   wire w_iss_is_cvt  = w_iss_is_f2i | w_iss_is_i2f | w_iss_is_f2f;
   /* abs/neg/mov: single-cycle bit-twiddle, ride the same single-cycle path as
    * converts (bank0 writeback, complete at pop+3 via r_fp_wb_bitvec). */
   wire w_head_is_signop = (fp_uq.op == SP_ABS) || (fp_uq.op == DP_ABS) ||
			   (fp_uq.op == SP_NEG) || (fp_uq.op == DP_NEG) ||
			   (fp_uq.op == SP_MOV) || (fp_uq.op == DP_MOV);
   wire w_iss_is_signop  = (r_fp_iss_uop.op == SP_ABS) || (r_fp_iss_uop.op == DP_ABS) ||
			   (r_fp_iss_uop.op == SP_NEG) || (r_fp_iss_uop.op == DP_NEG) ||
			   (r_fp_iss_uop.op == SP_MOV) || (r_fp_iss_uop.op == DP_MOV);
`ifdef ENABLE_MIPS4
   wire w_head_is_fcmov = (fp_uq.op == FP_CMOV);
   wire w_iss_is_fcmov  = (r_fp_iss_uop.op == FP_CMOV);
`else
   wire w_head_is_fcmov = 1'b0;
   wire w_iss_is_fcmov  = 1'b0;
`endif
   /* convert, signop and the FP conditional moves take the two-stage convert path
    * (bitvec dist 3, fpu bypassed) */
   wire w_head_is_sc = w_head_is_cvt | w_head_is_signop | w_head_is_fcmov;
`ifdef ENABLE_MIPS4
   /* recip/rsqrt run on the divider too (uni_divider: 1.0 / fs, and its two-pass rsqrt) */
   wire w_head_is_ds = (fp_uq.op == SP_DIV) || (fp_uq.op == DP_DIV) ||
		       (fp_uq.op == SP_SQRT) || (fp_uq.op == DP_SQRT) ||
		       (fp_uq.op == SP_RECIP) || (fp_uq.op == DP_RECIP) ||
		       (fp_uq.op == SP_RSQRT) || (fp_uq.op == DP_RSQRT);
   wire w_iss_is_ds  = (r_fp_iss_uop.op == SP_DIV) || (r_fp_iss_uop.op == DP_DIV) ||
		       (r_fp_iss_uop.op == SP_SQRT) || (r_fp_iss_uop.op == DP_SQRT) ||
		       (r_fp_iss_uop.op == SP_RECIP) || (r_fp_iss_uop.op == DP_RECIP) ||
		       (r_fp_iss_uop.op == SP_RSQRT) || (r_fp_iss_uop.op == DP_RSQRT);
   wire w_head_is_madd = (fp_uq.op == SP_MADD) || (fp_uq.op == DP_MADD) ||
			 (fp_uq.op == SP_MSUB) || (fp_uq.op == DP_MSUB) ||
			 (fp_uq.op == SP_NMADD) || (fp_uq.op == DP_NMADD) ||
			 (fp_uq.op == SP_NMSUB) || (fp_uq.op == DP_NMSUB);
`else
   wire w_head_is_ds = (fp_uq.op == SP_DIV) || (fp_uq.op == DP_DIV) ||
		       (fp_uq.op == SP_SQRT) || (fp_uq.op == DP_SQRT);
   wire w_iss_is_ds  = (r_fp_iss_uop.op == SP_DIV) || (r_fp_iss_uop.op == DP_DIV) ||
		       (r_fp_iss_uop.op == SP_SQRT) || (r_fp_iss_uop.op == DP_SQRT);
   wire w_head_is_madd = 1'b0;
`endif
   /* writeback distance from pop: convert 3, fpu FPU_LAT+1, madd 2*FPU_LAT+1 */
   localparam LG_FP_WB = $clog2(FP_WB_BITS);
   wire [LG_FP_WB-1:0] w_head_wb_dist = w_head_is_sc ? LG_FP_WB'(2 + CVT_STAGE) :
				       w_head_is_madd ? LG_FP_WB'(2*`FPU_LAT+1) : LG_FP_WB'(`FPU_LAT+1);
   wire w_iss_is_sc  = w_iss_is_cvt  | w_iss_is_signop | w_iss_is_fcmov;
   /* abs.* clears the sign, neg.* flips it, mov.* copies; single zero-extends low 32 */
   wire w_signop_dbl = (r_fp_iss_uop.op == DP_ABS) || (r_fp_iss_uop.op == DP_NEG) || (r_fp_iss_uop.op == DP_MOV);
   wire w_signop_abs = (r_fp_iss_uop.op == SP_ABS) || (r_fp_iss_uop.op == DP_ABS);
   wire w_signop_neg = (r_fp_iss_uop.op == SP_NEG) || (r_fp_iss_uop.op == DP_NEG);
   wire [63:0] w_signop_out = w_signop_dbl ?
       (w_signop_abs ? {1'b0,           w_fp_srcA[62:0]} :
        w_signop_neg ? {~w_fp_srcA[63], w_fp_srcA[62:0]} : w_fp_srcA) :
       {32'd0, (w_signop_abs ? {1'b0,           w_fp_srcA[30:0]} :
                w_signop_neg ? {~w_fp_srcA[31], w_fp_srcA[30:0]} : w_fp_srcA[31:0])};

   logic t_fpu_srcA_rdy, t_fpu_srcB_rdy, t_fpu_fcr_rdy, t_fpu_srcs_rdy;
   /* registered FP read/issue stage: the cycle after a head pops, the fp_regfile
    * presents its operands (w_fp_srcA/B) and these carry the issued uop's metadata,
    * so the fpu sees registered operands + metadata together (synchronous RF read
    * costs +1 FP issue latency; inflight gating keeps it correct, no bypass). */
   uop_t       r_fp_iss_uop;
   logic       r_fp_iss_valid;
   logic [7:0] r_fp_iss_fcr;

   // ---- FP UQ pointers / full-empty / push-pop bookkeeping ----
   always_comb
     begin
	n_fp_uq_head_ptr = r_fp_uq_head_ptr;
	n_fp_uq_tail_ptr = r_fp_uq_tail_ptr;
	n_fp_uq_next_tail_ptr = r_fp_uq_next_tail_ptr;
	t_fp_uq_empty = (r_fp_uq_head_ptr == r_fp_uq_tail_ptr);
	t_fp_uq_full = (r_fp_uq_head_ptr != r_fp_uq_tail_ptr) &&
		       (r_fp_uq_head_ptr[`LG_FP_UQ_ENTRIES-1:0] == r_fp_uq_tail_ptr[`LG_FP_UQ_ENTRIES-1:0]);
	t_fp_uq_next_full = (r_fp_uq_head_ptr != r_fp_uq_next_tail_ptr) &&
			    (r_fp_uq_head_ptr[`LG_FP_UQ_ENTRIES-1:0] == r_fp_uq_next_tail_ptr[`LG_FP_UQ_ENTRIES-1:0]);
	fp_uq = r_fp_uq[r_fp_uq_head_ptr[`LG_FP_UQ_ENTRIES-1:0]];

	t_push_two_fp = uq_push && uq_push_two && uq_uop.is_fp && uq_uop_two.is_fp;
	t_push_one_fp = ((uq_push && uq_uop.is_fp) || (uq_push_two && uq_uop_two.is_fp)) && !t_push_two_fp;

	if(t_push_two_fp)
	  begin
	     n_fp_uq_tail_ptr = r_fp_uq_tail_ptr + 'd2;
	     n_fp_uq_next_tail_ptr = r_fp_uq_next_tail_ptr + 'd2;
	  end
	else if((uq_push_two && uq_uop_two.is_fp) || (uq_push && uq_uop.is_fp))
	  begin
	     n_fp_uq_tail_ptr = r_fp_uq_tail_ptr + 'd1;
	     n_fp_uq_next_tail_ptr = r_fp_uq_next_tail_ptr + 'd1;
	  end
	if(t_pop_fp_uq)
	  n_fp_uq_head_ptr = r_fp_uq_head_ptr + 'd1;
     end

   always_ff@(posedge clk)
     begin
	if(reset || t_flash_clear)
	  begin
	     r_fp_uq_head_ptr <= 'd0;
	     r_fp_uq_tail_ptr <= 'd0;
	     r_fp_uq_next_tail_ptr <= 'd1;
	  end
	else
	  begin
	     r_fp_uq_head_ptr <= n_fp_uq_head_ptr;
	     r_fp_uq_tail_ptr <= n_fp_uq_tail_ptr;
	     r_fp_uq_next_tail_ptr <= n_fp_uq_next_tail_ptr;
	  end
     end
   always_ff@(posedge clk)
     begin
	if(t_push_two_fp)
	  begin
	     r_fp_uq[r_fp_uq_tail_ptr[`LG_FP_UQ_ENTRIES-1:0]] <= uq_uop;
	     r_fp_uq[r_fp_uq_next_tail_ptr[`LG_FP_UQ_ENTRIES-1:0]] <= uq_uop_two;
	  end
	else if(t_push_one_fp)
	  r_fp_uq[r_fp_uq_tail_ptr[`LG_FP_UQ_ENTRIES-1:0]] <= uq_uop.is_fp ? uq_uop : uq_uop_two;
     end

   // ---- in-order issue: wake on source inflight bits, pop when ready ----
   always_comb
     begin
	t_fpu_srcA_rdy = fp_uq.fp_srcA_valid ? !r_fp_prf_inflight[fp_uq.srcA] : 1'b1;
	t_fpu_srcB_rdy = fp_uq.fp_srcB_valid ? !r_fp_prf_inflight[fp_uq.srcB] : 1'b1;
	t_fpu_fcr_rdy  = fp_uq.fcr_src_valid ? !r_fcr_prf_inflight[hilo_to_fcr(fp_uq.hilo_src)] : 1'b1;
	t_fpu_srcs_rdy = t_fpu_srcA_rdy && t_fpu_srcB_rdy && t_fpu_fcr_rdy;
`ifdef ENABLE_MIPS4
	/* madd's fr */
	if(fp_uq.fp_srcC_valid && r_fp_prf_inflight[fp_uq.srcC])
	  begin
	     t_fpu_srcs_rdy = 1'b0;
	  end
	/* movz/movn.fmt: GPR rt (srcC) must be written, so its zero flag is valid */
	if(fp_uq.srcC_valid && r_prf_inflight[fp_uq.srcC])
	  begin
	     t_fpu_srcs_rdy = 1'b0;
	  end
`endif
	/* writeback slot for the head op (convert=2, fpu arith/compare=FPU_LAT+1 from pop)
	 * must be free, else stall a cycle (mixed-latency shared FP writeback port). */
	/* div.s/div.d/sqrt.s/sqrt.d run on the unified divider (d0), not fpu0.
	 * Variable latency, one op in flight, shared with the INTEGER divides: the
	 * head pops only when d0 is free (w_fdiv_ready), starts from the issue stage
	 * the next cycle, and drains into the FP writeback port / complete_bundle_2
	 * in the first cycle neither fpu0 nor the convert path is using them -- so it
	 * takes no r_fp_wb_bitvec reservation. */
	t_pop_fp_uq = !t_fp_uq_empty && !t_flash_clear && t_fpu_srcs_rdy &&
		      (w_head_is_ds ? (w_fdiv_ready & (r_div_turn == DIV_TURN_FP))
				    : !r_fp_wb_bitvec[w_head_wb_dist]);
`ifdef ENABLE_MIPS4
	/* an fpu op (not convert/signop/cmov, not divider) starts fpu0 next cycle: not in
	 * the slot a madd's add pass has reserved */
	if(!w_head_is_sc && !w_head_is_ds && r_fp_st_bitvec[1])
	  begin
	     t_pop_fp_uq = 1'b0;
	  end
`endif
	t_fdiv_pop     = t_pop_fp_uq & w_head_is_ds;
	t_fdiv_start   = r_fp_iss_valid & w_iss_is_ds;
	t_fdiv_wb_used = w_fpu_result_valid | w_fpu_fcr_valid | r_cvt_valid;
     end

   /* divider turn (see r_div_turn): the side holding it keeps it while it has a srcs-ready
    * divide that has not started; it passes to the other side once that side wants the
    * divider and the holder either just started one or has none ready.  Requests are
    * READINESS, not presence: an int divide waiting on a FP divide's result (via mfc1)
    * must not hold the turn.  A collision costs the loser about a cycle; an uncontended
    * divide keeps the turn from its side's last divide, or gets it the next cycle. */
   logic t_fp_div_req;
   always_comb
     begin
	t_fp_div_req = !t_fp_uq_empty && !t_flash_clear && t_fpu_srcs_rdy && w_head_is_ds;
	n_div_turn = r_div_turn;
	if(r_div_turn == DIV_TURN_INT)
	  begin
	     if(t_fp_div_req && (t_div_start_next || (t_alu_div_req == 'd0)))
	       begin
		  n_div_turn = DIV_TURN_FP;
	       end
	  end
	else
	  begin
	     if((t_alu_div_req != 'd0) && (t_fdiv_pop || !t_fp_div_req))
	       begin
		  n_div_turn = DIV_TURN_INT;
	       end
	  end
     end // always_comb
   always_ff@(posedge clk)
     begin
	r_div_turn <= reset ? DIV_TURN_INT : n_div_turn;
     end // always_ff

   /* FP writeback reservation: shift down each cycle; on pop, reserve dist-1 (next-cycle
    * frame). gate above reads [dist]. arith/compare fpu dist=FPU_LAT+1, convert dist=3. */
   always_comb
     begin
	integer i;
	for(i = 0; i < FP_WB_BITS-1; i = i + 1)
	  n_fp_wb_bitvec[i] = r_fp_wb_bitvec[i+1];
	n_fp_wb_bitvec[FP_WB_BITS-1] = 1'b0;
	if(t_pop_fp_uq)
	  n_fp_wb_bitvec[w_head_wb_dist - LG_FP_WB'(1)] = 1'b1;
     end
`ifdef ENABLE_MIPS4
   always_comb
     begin
	integer i;
	for(i = 0; i < FP_ST_BITS-1; i = i + 1)
	  begin
	     n_fp_st_bitvec[i] = r_fp_st_bitvec[i+1];
	  end
	n_fp_st_bitvec[FP_ST_BITS-1] = 1'b0;
	if(t_pop_fp_uq && w_head_is_madd)
	  begin
	     n_fp_st_bitvec[`FPU_LAT] = 1'b1;
	  end
     end
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_fp_st_bitvec <= 'd0;
	  end
	else
	  begin
	     r_fp_st_bitvec <= n_fp_st_bitvec;
	  end
     end
`endif
   always_ff@(posedge clk)
     begin
	/* NOT flushed on t_flash_clear: an FP op already in the pipeline (popped from
	 * fp_uq) must run to completion so it clears its r_rob_inflight bit -- otherwise
	 * EXCEPTION_DRAIN (which waits for r_rob_inflight==0 with flash_clear held high
	 * the whole drain) deadlocks.  Matches mipscore (fq_wait drops the *waiting* ops;
	 * the in-flight pipe drains naturally).  fpu0's internal pipe likewise only resets. */
	if(reset)
	  r_fp_wb_bitvec <= 'd0;
	else
	  r_fp_wb_bitvec <= n_fp_wb_bitvec;
     end

   /* FP read/issue stage register: aligns with the fp_regfile rd0/rd1 latency.
    * NOT flushed on t_flash_clear -- a just-popped op must reach fpu0 and complete
    * so its r_rob_inflight clears (see r_fp_wb_bitvec note).  t_pop_fp_uq is gated by
    * !t_flash_clear, so no NEW op enters; this only lets the one caught op proceed. */
   always_ff@(posedge clk)
     begin
	if(reset)
	  r_fp_iss_valid <= 1'b0;
	else
	  r_fp_iss_valid <= t_pop_fp_uq;
     end
   always_ff@(posedge clk)
     begin
	r_fp_iss_uop <= fp_uq;
	r_fp_iss_fcr <= r_fcr_prf[hilo_to_fcr(fp_uq.hilo_src)];
     end
`ifdef ENABLE_MIPS4
   /* movz/movn.fmt condition: rt's zero flag, read with the FCC at issue */
   logic r_fp_iss_zero;
   always_ff@(posedge clk)
     begin
	r_fp_iss_zero <= r_prf_zero[fp_uq.srcC];
     end
   /* whole 64-bit register either way (the old fd is srcB): .s keeps fd's upper half */
   wire w_fcmov_cond = (r_fp_iss_uop.imm[5:4] == 2'd0) ? (r_fp_iss_fcr[r_fp_iss_uop.imm[2:0]] == r_fp_iss_uop.imm[3]) :
		       (r_fp_iss_uop.imm[5:4] == 2'd2) ? !r_fp_iss_zero : r_fp_iss_zero;
   wire [63:0] w_fcmov_out = w_fcmov_cond ? w_fp_srcA : w_fp_srcB;
`else
   wire [63:0] w_fcmov_out = 64'd0;
`endif

   fpu #(.LG_PRF_WIDTH(`LG_PRF_ENTRIES),
	 .LG_ROB_WIDTH(`LG_ROB_ENTRIES),
	 .LG_FCR_WIDTH(`LG_FCR_PRF_ENTRIES),
	 .FPU_LAT(`FPU_LAT))
   fpu0(
	.clk(clk),
	.reset(reset),
	.pc(r_fp_iss_uop.pc),
	.opcode(r_fp_iss_uop.op),
	.start(r_fp_iss_valid & ~w_iss_is_sc & ~w_iss_is_ds),   /* converts + sign-ops bypass the fpu (single-cycle path); div/sqrt -> d0 */
	.src_a(w_fp_srcA),
	.src_b(w_fp_srcB),
`ifdef ENABLE_MIPS4
	.src_c(w_fp_srcC),          /* madd fr */
`else
	.src_c({`M_WIDTH{1'b0}}),
`endif
	.src_fcr(r_fp_iss_fcr),
	.rm(r_fcsr[1:0]),   /* FCSR.RM; CTC1 serializes so this is stable per FP op */
	.rob_ptr_in(r_fp_iss_uop.rob_ptr),
	.dst_ptr_in(r_fp_iss_uop.dst),
	.fcr_ptr_in(hilo_to_fcr(r_fp_iss_uop.hilo_dst)),
	.fcr_sel(r_fp_iss_uop.imm[2:0]),
	.cmp_cond(r_fp_iss_uop.imm[6:3]),   /* C.cond predicate */
	.val(w_fpu_result_valid),
	.cmp_val(w_fpu_fcr_valid),
	.y(w_fpu_result),
	.fflags(w_fpu_fflags),
	.denorm(w_fpu_denorm),
	.rob_ptr_out(w_fpu_rob_ptr),
	.dst_ptr_out(w_fpu_dst_ptr),
	.fcr_ptr_out(w_fpu_fcr_ptr)
	);

   /* FP convert: starts on the issue-stage operand (w_fp_srcA).  FP_CVT_2STAGE: f2i/i2f
    * register mid-path (after the align / normalize shift), the result is registered
    * after that -> writes bank0 / completes at pop+3.  Otherwise combinational, the
    * result registered one cycle -> completes at pop+2.  TRUNC.W = RZ;
    * CVT.S.W/CVT.D.W use FCSR.RM.  fmt: source-double for f2i, dest-double for i2f. */
   /* TRUNC.W -> RZ; ROUND/CEIL/FLOOR.W -> fixed rm in imm[1:0]; CVT.W -> FCSR.RM
    * (imm[2]).  fmt = source-double (TRUNC_W_D / CVT_W_D). */
   wire w_f2i_src_d = (r_fp_iss_uop.op == TRUNC_W_D) || (r_fp_iss_uop.op == CVT_W_D) ||
		      (r_fp_iss_uop.op == CVT_L_D);
   wire w_f2i_dst_l = (r_fp_iss_uop.op == CVT_L_S) || (r_fp_iss_uop.op == CVT_L_D);
   wire [1:0] w_f2i_rm = ((r_fp_iss_uop.op == TRUNC_W_S) || (r_fp_iss_uop.op == TRUNC_W_D)) ? 2'b01
			 : r_fp_iss_uop.imm[2] ? r_fcsr[1:0]
			 : r_fp_iss_uop.imm[1:0];
   fpu_f2i #(.STAGE(CVT_STAGE)) f2i0(.clk(clk),
		.in(w_fp_srcA),
		.fmt(w_f2i_src_d),
		.dst_long(w_f2i_dst_l),
		.rm(w_f2i_rm),
		.out(w_f2i_out), .fflags(w_f2i_fflags));
   fpu_i2f #(.STAGE(CVT_STAGE)) i2f0(.clk(clk),
		.in(w_fp_srcA),
		.src_long((r_fp_iss_uop.op == CVT_S_L) || (r_fp_iss_uop.op == CVT_D_L)),
		.fmt((r_fp_iss_uop.op == CVT_D_W) || (r_fp_iss_uop.op == CVT_D_L)),
		.rm(r_fcsr[1:0]),
		.out(w_i2f_out), .fflags(w_i2f_fflags));
   /* FP<->FP convert: CVT.D.S widens (to_double=1, exact); CVT.S.D narrows (rounds
    * per FCSR.RM, E-trap via denorm on underflow / denorm operand). */
   fpu_f2f f2f0(.in(w_fp_srcA),
		.to_double(r_fp_iss_uop.op == CVT_D_S),
		.rm(r_fcsr[1:0]),
		.out(w_f2f_out), .denorm(w_f2f_denorm), .fflags(w_f2f_fflags));
`ifdef FP_CVT_2STAGE
   always_ff@(posedge clk)
     begin
	/* NOT flushed on t_flash_clear: a convert in flight (either stage) must complete
	 * so its r_rob_inflight clears (see r_fp_wb_bitvec note). */
	if(reset)
	  begin
	     r_cvt1_valid <= 1'b0;
	     r_cvt_valid <= 1'b0;
	  end
	else
	  begin
	     r_cvt1_valid <= r_fp_iss_valid & w_iss_is_sc;
	     r_cvt_valid <= r_cvt1_valid;
	  end
     end // always_ff
   always_ff@(posedge clk)
     begin
	/* stage 1 */
	r_cvt1_sel    <= w_iss_is_f2i ? 2'd1 : w_iss_is_i2f ? 2'd2 : 2'd0;
	r_cvt1_result <= w_iss_is_fcmov  ? w_fcmov_out :
			 w_iss_is_signop ? w_signop_out : w_f2f_out;
	r_cvt1_fflags <= w_iss_is_f2f ? w_f2f_fflags : 5'd0;
	r_cvt1_denorm <= w_iss_is_f2f ? w_f2f_denorm : 1'b0;
	r_cvt1_dst    <= r_fp_iss_uop.dst;
	r_cvt1_rob    <= r_fp_iss_uop.rob_ptr;
	/* stage 2: f2i/i2f outputs belong to the op that left stage 1 */
	r_cvt_result <= (r_cvt1_sel == 2'd1) ? w_f2i_out :
			(r_cvt1_sel == 2'd2) ? w_i2f_out : r_cvt1_result;
	r_cvt_fflags <= (r_cvt1_sel == 2'd1) ? w_f2i_fflags :
			(r_cvt1_sel == 2'd2) ? w_i2f_fflags : r_cvt1_fflags;
	r_cvt_denorm <= (r_cvt1_sel == 2'd0) ? r_cvt1_denorm : 1'b0;
	r_cvt_dst    <= r_cvt1_dst;
	r_cvt_rob    <= r_cvt1_rob;
     end // always_ff
`else // !FP_CVT_2STAGE
   always_ff@(posedge clk)
     begin
	/* NOT flushed on t_flash_clear: the single-cycle convert in flight must complete
	 * so its r_rob_inflight clears (see r_fp_wb_bitvec note). */
	if(reset)
	  begin
	     r_cvt_valid <= 1'b0;
	  end
	else
	  begin
	     r_cvt_valid <= r_fp_iss_valid & w_iss_is_sc;
	  end
     end // always_ff
   always_ff@(posedge clk)
     begin
	r_cvt_result <= w_iss_is_fcmov  ? w_fcmov_out :
			w_iss_is_signop ? w_signop_out :
			w_iss_is_f2f    ? w_f2f_out :
			w_iss_is_f2i    ? w_f2i_out : w_i2f_out;
	r_cvt_fflags <= (w_iss_is_signop | w_iss_is_fcmov) ? 5'd0 :
			w_iss_is_f2f    ? w_f2f_fflags :
			w_iss_is_f2i    ? w_f2i_fflags : w_i2f_fflags;
	r_cvt_denorm <= w_iss_is_f2f ? w_f2f_denorm : 1'b0;
	r_cvt_dst    <= r_fp_iss_uop.dst;
	r_cvt_rob    <= r_fp_iss_uop.rob_ptr;
     end // always_ff
`endif // FP_CVT_2STAGE

   /* FP exception: the single FP completion this cycle (fpu OR convert -- bitvec
    * mutually-exclusive) carries {denorm, fflags}.  An op FAULTS (R4000 FPE,
    * ExcCode 15) iff denorm (Unimplemented E, always) OR an enabled IEEE flag
    * (fflags & FCSR.Enable[11:7]).  Routed via complete_bundle_2.faulted -> the
    * ROB is_fpe bit -> ARCH_FAULT.  (convert raises no denorm.) */
   wire [4:0] w_fp_cmpl_fflags = w_fdiv_complete ? w_fdiv_fflags : (w_fpu_result_valid | w_fpu_fcr_valid) ? w_fpu_fflags : r_cvt_fflags;
   wire       w_fp_cmpl_denorm = w_fdiv_complete ? w_fdiv_denorm : (w_fpu_result_valid | w_fpu_fcr_valid) ? w_fpu_denorm : r_cvt_denorm;
   wire       w_fp_fault = w_fp_cmpl_denorm | (|(w_fp_cmpl_fflags & r_fcsr[11:7]));

   // ---- FCR PRF: inflight tracking + write ----
   always_comb
     begin
	n_fcr_prf_inflight = r_fcr_prf_inflight;
	if(uq_push && uq_uop.fcr_dst_valid)
	  n_fcr_prf_inflight[hilo_to_fcr(uq_uop.hilo_dst)] = 1'b1;
	if(uq_push_two && uq_uop_two.fcr_dst_valid)
	  n_fcr_prf_inflight[hilo_to_fcr(uq_uop_two.hilo_dst)] = 1'b1;
	if(w_fpu_fcr_valid)
	  n_fcr_prf_inflight[w_fpu_fcr_ptr] = 1'b0;
	/* CTC1 produces an FCR value from the INT pipe and must clear its own
	 * inflight bit, or every later FCR reader waits for an FP completion
	 * that never comes. */
	if(r_start_int & t_wr_fcsr)
	  n_fcr_prf_inflight[hilo_to_fcr(int_uop.hilo_dst)] = 1'b0;
     end
   always_ff@(posedge clk)
     begin
	if(reset || t_flash_clear)
	  r_fcr_prf_inflight <= 'd0;
	else
	  r_fcr_prf_inflight <= ds_done ? 'd0 : n_fcr_prf_inflight;
     end
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     for(integer i = 0; i < N_FCR_PRF_ENTRIES; i = i + 1)
	       r_fcr_prf[i] <= 8'd0;
`ifdef VERILATOR
	     /* checkpoint resume: the FCCs (FCR RAT resets to entry 0), as CTC1 packs them */
	     if(have_checkpoint() != 0)
	       begin : ckpt_fcc
		  logic [31:0] f;
		  f = loadfcsr();
		  r_fcr_prf[0] <= {f[31:25], f[23]};
	       end
`endif
	  end
	else if(w_fpu_fcr_valid)
	  r_fcr_prf[w_fpu_fcr_ptr] <= w_fpu_result[7:0];
	else if(r_start_int & t_wr_fcsr)
	  r_fcr_prf[hilo_to_fcr(int_uop.hilo_dst)] <= {t_srcA[31:25], t_srcA[23]};
     end

   // ---- FP completion -> ROB port 2 ----
   always_ff@(posedge clk)
     begin
	if(reset)
	  complete_valid_2 <= 1'b0;
	else
	  /* NOT gated by !ds_done: an in-flight FP op must be allowed to COMPLETE during
	   * EXCEPTION_DRAIN (ds_done held high the whole drain) so it clears its
	   * r_rob_inflight bit -- otherwise the drain's r_rob_inflight==0 exit never fires
	   * and the machine deadlocks.  Matches mipscore (FP complete has no ds_done gate). */
	  complete_valid_2 <= (w_fpu_result_valid || w_fpu_fcr_valid || r_cvt_valid || w_fdiv_complete);
     end
   always_ff@(posedge clk)
     begin
	/* port-2 source mux: fpu arith/compare, else the single-cycle convert.
	 * r_fp_wb_bitvec guarantees these never assert in the same cycle. */
	complete_bundle_2.rob_ptr <= w_fdiv_complete ? w_fdiv_rob_ptr : (w_fpu_result_valid || w_fpu_fcr_valid) ? w_fpu_rob_ptr : r_cvt_rob;
	complete_bundle_2.complete <= 1'b1;
	complete_bundle_2.faulted <= w_fp_fault;   /* FP exception (denorm/enabled IEEE) -> is_fpe -> ExcCode 15 */
	complete_bundle_2.restart_pc <= 'd0;
	complete_bundle_2.is_ii <= 1'b0;
	complete_bundle_2.take_br <= 1'b0;
	complete_bundle_2.overflow <= 1'b0;
	complete_bundle_2.trap <= 1'b0;
	complete_bundle_2.fp_flags <= {w_fp_cmpl_denorm, w_fp_cmpl_fflags};
	complete_bundle_2.data <= w_fdiv_complete ? w_fdiv_y : (w_fpu_result_valid || w_fpu_fcr_valid) ? w_fpu_result : r_cvt_result;
	complete_bundle_2.fwd_sel <= 2'b00;   /* FP/convert port: no int srcA mux */
	complete_bundle_2.fwd_selB <= 2'b00;
	complete_bundle_2.srcB_val <= 32'd0;
	complete_bundle_2.hi_nzA <= 1'b0;
	complete_bundle_2.hi_nzB <= 1'b0;
     end

   always_comb
     begin
	n_hilo_inflight = r_hilo_inflight;
	if(uq_push && uq_uop.hilo_dst_valid)
	  begin
	     n_hilo_inflight[uq_uop.hilo_dst] = 1'b1;
	  end
	
	if(uq_push_two && uq_uop_two.hilo_dst_valid)
	  begin
	     n_hilo_inflight[uq_uop_two.hilo_dst] = 1'b1;
	  end
	
	if(t_hilo_prf_ptr_val_out)
	  begin
	     n_hilo_inflight[t_hilo_prf_ptr_out] = 1'b0;
	  end
	if(t_div_complete)
	  begin
	     n_hilo_inflight[t_div_hilo_prf_ptr_out] = 1'b0;
	  end
	if(r_start_int && t_wr_hilo)
	  begin
	     n_hilo_inflight[int_uop.hilo_dst] = 1'b0;
	  end

     end // always_comb

   

   
`ifdef VERILATOR
   logic t_blocked_by_store;
   always_comb
     begin
	t_blocked_by_store = t_mem_uq_empty ? 1'b0 : !t_pop_mem_uq  & is_store(mem_uq.op) & 
			     !r_prf_inflight[mem_uq.srcA] &
			     !mem_q_full;
     end
   always_ff@(negedge clk)
     begin
	report_exec(t_uq_empty ? 32'd0 : 32'd1,
		    t_pop_uq ? 32'd1 : 32'd0,
		    t_mem_uq_empty ? 32'd0 : 32'd1,
		    t_pop_mem_uq ? 32'd1 : 32'd0,
		    32'd1,
		    32'd0,
		    t_uq_full ? 32'd1 : 32'd0,
		    t_mem_uq_full ? 32'd1 : 32'd0,
		    32'd0,
		    t_blocked_by_store ? 32'd1 : 32'd0,
		    {{(32-N_INT_SCHED_ENTRIES){1'b0}}, t_alu_entry_rdy}
		    );
     end
`endif //  `ifdef VERILATOR

   wire [31:0] w_s_sub32, w_c_sub32;

   wire [31:0] w_imm32 = { {16{int_uop.imm[15]}},int_uop.imm};
   csa #(.N(32)) csa0 (.a(t_srcA[31:0]),
		       .b((int_uop.op == SUBU|int_uop.op==SUB|int_uop.op==SUBCHK) ? ~t_srcB[31:0] : (((int_uop.op == ADDIU | int_uop.op == ADDI | int_uop.op == ADDICHK) ? w_imm32 : t_srcB[31:0]))), 
		       .cin((int_uop.op == SUBU|int_uop.op==SUB|int_uop.op==SUBCHK) ? 32'd1 : 32'd0), .s(w_s_sub32), .cout(w_c_sub32) );

   wire [31:0] w_add_srcA = {w_c_sub32[30:0], 1'b0};
   wire [31:0] w_add_srcB = w_s_sub32;

   wire [31:0] w_add32 = w_add_srcA + w_add_srcB;
   /* Overflow must use the SAME (forwarded) operands the adder used: t_srcA and
    * the effective addend (the immediate for ADDI/ADDIU, else t_srcB).  The raw
    * PRF reads w_srcA/w_srcB hold stale values on same-cycle forwarding. */
   wire [31:0] w_ovf_srcB = (int_uop.op == ADDIU | int_uop.op == ADDI | int_uop.op == ADDICHK) ? w_imm32 : t_srcB[31:0];
   wire	       w_add32_overflow = (w_add32[31] != w_ovf_srcB[31]) & (t_srcA[31] == w_ovf_srcB[31]);
   /* A - B overflows iff A,B differ in sign AND the result sign differs from A (the minuend). */
   wire	       w_sub32_overflow = (w_add32[31] != t_srcA[31]) & (t_srcA[31] != w_ovf_srcB[31]);

   wire [`M_WIDTH-1:0] w_add64;
   wire	       w_add64_overflow, w_sub64_overflow;

   generate
      if(`M_WIDTH==64)
	begin
	   wire [63:0] w_s_sub64, w_c_sub64;
	   wire [63:0] w_imm64 = { {48{int_uop.imm[15]}},int_uop.imm};
	   csa #(.N(64)) csa0 (.a(t_srcA),
			       .b((int_uop.op == DSUBU|int_uop.op==DSUB|int_uop.op==DSUBCHK) ? ~t_srcB : (((int_uop.op == DADDIU | int_uop.op == DADDI | int_uop.op == DADDICHK) ? w_imm64 : t_srcB))), 
			       .cin((int_uop.op == DSUBU|int_uop.op==DSUB|int_uop.op==DSUBCHK) ? 64'd1 : 64'd0), .s(w_s_sub64), .cout(w_c_sub64) );
	   
	   wire [63:0] w_add64_srcA = {w_c_sub64[62:0], 1'b0};
	   wire [63:0] w_add64_srcB = w_s_sub64;
	   assign w_add64 = w_add64_srcA + w_add64_srcB;
		   wire [63:0] w_ovf64_srcB = (int_uop.op == DADDIU | int_uop.op == DADDI | int_uop.op == DADDICHK) ? w_imm64 : t_srcB;
	   assign w_add64_overflow = (w_add64[63] != w_ovf64_srcB[63]) & (t_srcA[63] == w_ovf64_srcB[63]);
	   assign w_sub64_overflow = (w_add64[63] != t_srcA[63]) & (t_srcA[63] != w_ovf64_srcB[63]);   	   
	end
      else
	begin
	   assign w_add64 = 'd0;
	   assign w_add64_overflow = 1'b0;
	   assign w_sub64_overflow = 1'b0;
	end
   endgenerate

   logic [5:0] r_tlb_index, n_tlb_index;
   logic n_tlb_entry_out_valid, r_tlb_entry_out_valid;
   logic n_tlbr, r_tlbr;
   
   always_ff@(posedge clk)
     begin
	r_tlb_index <= reset ? 'd0 : n_tlb_index;
	/* side-effect intents from the int_uop ALU case must be qualified by the op
	 * ACTUALLY EXECUTING this cycle (r_start_int) -- int_uop is a sticky register,
	 * so the unqualified case asserts these for every idle cycle it lingers,
	 * re-latching n_tlb_index=r_random and SPRAYING one TLBWR across many TLB
	 * entries (root cause of the IRIX bad-istack TLB corruption).  The CP0-write
	 * path has the same r_start_int guard. */
	r_tlb_entry_out_valid <= reset ? 1'b0 : (r_start_int & n_tlb_entry_out_valid);
	r_tlbr <= reset ? 1'b0 : (r_start_int & n_tlbr);
     end
   
   always_comb
     begin
	t_pc = r_int_pc + zero_extend32(32'd4);  /* default restart = pc+4 */
	t_pc4 = r_int_pc + zero_extend32(32'd4);
	t_pc8 = r_int_pc + zero_extend32(32'd8);
	t_result = zero_extend32(32'd0);
	t_cpr0_result = zero_extend32(32'd0);
	t_unimp_op = 1'b0;
	t_fault = 1'b0;
	t_simm = {{E_BITS{int_uop.imm[15]}},int_uop.imm};
	t_wr_int_prf = 1'b0;
	t_wr_cpr0 = 1'b0;
	t_wr_cpr0_64 = 1'b0;
	t_wr_fcsr = 1'b0;
	t_take_br = 1'b0;
	t_mispred_br = 1'b0;
	t_jaddr = {r_int_jmp_imm[9:0],int_uop.imm,2'd0};
	t_alu_valid = 1'b0;
	t_hilo_result = 'd0;
	t_wr_hilo = 1'b0;
	t_signed_shift = 1'b0;
	t_shift_amt = 'd0;
	t_start_mul = 1'b0;
	t_signed_div = 1'b0;
	t_start_div32 = 1'b0;
	t_start_div64 = 1'b0;	
	t_overflow = 1'b0;
	t_trap = 1'b0;
	n_tlb_index = r_tlb_index;
	n_tlb_entry_out_valid = 1'b0;
	n_tlbr = 1'b0;
	t_eret = 1'b0;
	t_32b_shift = 1'b0;
	t_shift_left = 1'b0;
	
	case(int_uop.op)
	  BREAK:
	    begin
	       t_alu_valid = 1'b1;
	       t_fault = 1'b1;
	    end
	  SYSCALL:
	    begin
	       t_alu_valid = 1'b1;
	       t_fault = 1'b1;
	    end
	  SLL:
	    begin
	       //t_result = sign_extend32(t_srcA[31:0] << int_uop.imm[4:0]);
	       t_shift_left = 1'b1;
	       t_32b_shift = 1'b1;	       	       
	       t_shift_amt = {{(`LG_M_WIDTH-5) {1'b0}}, int_uop.imm[4:0]};	       
	       t_result = {{HI_EBITS{w_shifter_out[31]}}, w_shifter_out[31:0]};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SRA:
	    begin
	       t_signed_shift = 1'b1;
	       t_32b_shift = 1'b1;	       
	       t_shift_amt = {{(`LG_M_WIDTH-5) {1'b0}}, int_uop.imm[4:0]};
	       t_result = {{HI_EBITS{w_shifter_out[31]}}, w_shifter_out[31:0]};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end // case: SRA
	  SRL:
	    begin
	       t_32b_shift = 1'b1;
	       t_shift_amt = {{(`LG_M_WIDTH-5) {1'b0}}, int_uop.imm[4:0]};
	       t_result = {{HI_EBITS{w_shifter_out[31]}}, w_shifter_out[31:0]};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SRAV:
	    begin
	       t_signed_shift = 1'b1;
	       t_32b_shift = 1'b1;	       
	       t_shift_amt = {{(`LG_M_WIDTH-5) {1'b0}}, t_srcB[4:0]};
	       t_result = {{HI_EBITS{w_shifter_out[31]}}, w_shifter_out[31:0]}; 
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SLLV:
	    begin
	       t_32b_shift = 1'b1;
	       t_shift_left = 1'b1;	       
	       t_result = {{HI_EBITS{w_shifter_out[31]}}, w_shifter_out[31:0]};
	       t_shift_amt = {{(`LG_M_WIDTH-5) {1'b0}}, t_srcB[4:0]};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SRLV:
	    begin
	       t_32b_shift = 1'b1;
	       t_shift_amt = {{(`LG_M_WIDTH-5) {1'b0}}, t_srcB[4:0]};
	       t_result = {{HI_EBITS{w_shifter_out[31]}}, w_shifter_out[31:0]};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSLL:
	    begin
	       t_shift_left = 1'b1;
	       t_shift_amt = {{(`LG_M_WIDTH-5){1'b0}}, int_uop.imm[4:0]};
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSLL32:
	    begin
	       t_shift_left = 1'b1;
	       t_shift_amt = {1'b1, int_uop.imm[4:0]};
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSRL:
	    begin
	       t_shift_amt = {{(`LG_M_WIDTH-5){1'b0}}, int_uop.imm[4:0]};
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSRL32:
	    begin
	       t_shift_amt = {1'b1, int_uop.imm[4:0]};
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSRA:
	    begin
	       t_signed_shift = 1'b1;
	       t_shift_amt = {{(`LG_M_WIDTH-5){1'b0}}, int_uop.imm[4:0]};
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSRA32:
	    begin
	       t_signed_shift = 1'b1;
	       t_shift_amt = {1'b1, int_uop.imm[4:0]};
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSLLV:
	    begin
	       t_shift_left = 1'b1;
	       t_shift_amt = t_srcB[`LG_M_WIDTH-1:0];
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSRLV:
	    begin
	       t_shift_amt = t_srcB[`LG_M_WIDTH-1:0];
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSRAV:
	    begin
	       t_signed_shift = 1'b1;
	       t_shift_amt = t_srcB[`LG_M_WIDTH-1:0];
	       t_result = w_shifter_out;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  MTLO:
	    begin
	       t_hilo_result = {t_src_hilo[(2*`M_WIDTH)-1:`M_WIDTH], t_srcA[`M_WIDTH-1:0]};
	       t_wr_hilo = 1'b1;
	       t_alu_valid = 1'b1;	       
	    end
	  MTHI:
	    begin
	       t_hilo_result = {t_srcA[`M_WIDTH-1:0], t_src_hilo[`M_WIDTH-1:0] };
	       t_wr_hilo = 1'b1;
	       t_alu_valid = 1'b1;	       
	    end
	  MFLO:
	    begin
	       t_result = t_src_hilo[`M_WIDTH-1:0];
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  MFHI:
	    begin
	       t_result = t_src_hilo[(`M_WIDTH*2)-1:`M_WIDTH];
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  ADD:
	    begin
	       t_result = sign_extend32(w_add32);
	       t_overflow = w_add32_overflow;
	       t_fault = w_add32_overflow;	       	       
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  ADDU:
	    begin
	       t_result = sign_extend32(w_add32);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DADD:
	    begin
	       t_result = w_add64;
	       t_overflow = w_add64_overflow;
	       t_fault = w_add64_overflow;	       	       
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DADDU:
	    begin
	       t_result = w_add64;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSUB:
	    begin
	       t_result = w_add64;
	       t_overflow = w_sub64_overflow;
	       t_fault = w_sub64_overflow;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  MULT:
	    begin
	       t_start_mul = r_start_int&!ds_done;
	    end
	  MULTU:
	    begin
	       t_start_mul = r_start_int&!ds_done;
	    end
	  DIV:
	    begin
	       t_signed_div = 1'b1;
	       t_start_div32 = r_start_int&!ds_done;	       
	    end
	  DIVU:
	    begin
	       t_start_div32 = r_start_int&!ds_done;
	    end
	  DMULT:
	    begin
	       t_start_mul = r_start_int&!ds_done;
	    end
	  DMULTU:
	    begin
	       t_start_mul = r_start_int&!ds_done;
	    end
	  DDIV:
	    begin
	       t_signed_div = 1'b1;
	       t_start_div64 = r_start_int&!ds_done;
	    end
	  DDIVU:
	    begin
	       t_start_div64 = r_start_int&!ds_done;
	    end
	  SUB:
	    begin
	       t_result = sign_extend32(w_add32);
	       t_overflow = w_sub32_overflow;
	       t_fault = w_sub32_overflow;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SUBU:
	    begin
	       t_result = sign_extend32(w_add32);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  NEG:
	    begin
	       /* `subu rd,$0,rt' -- 0 - rt, sign-extended, one source */
	       t_result = sign_extend32(32'd0 - t_srcA[31:0]);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  NEGT:
	    begin
	       /* `sub rd,$0,rt' -- same value, but traps on the one overflowing
		* input (rt == INT_MIN); verified on silicon-model by directed test. */
	       t_result = sign_extend32(32'd0 - t_srcA[31:0]);
	       t_overflow = (t_srcA[31:0] == 32'h80000000);
	       t_fault = t_overflow;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DSUBU:
	    begin
	       t_result = w_add64;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  AND:
	    begin
	       t_result = t_srcA & t_srcB;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  MOV:
	    begin
	       t_result = t_srcA;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  OR:
	    begin
	       t_result = t_srcA | t_srcB;
	       t_wr_int_prf = 1'b1;//int_uop.dst_valid;
	       t_alu_valid = 1'b1;
	    end
	  XOR:
	    begin
	       t_result = t_srcA ^ t_srcB;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  NOR:
	    begin
	       t_result = ~(t_srcA | t_srcB);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  NOT:
	    begin
	       /* `nor rd,rs,$0' -- single source, so no physreg-0 read and only
		* one RF read port occupied. */
	       t_result = ~t_srcA;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  /* Overflow-check forms: raise the trap, write NOTHING.  Deliberately no
	   * t_result and no t_wr_int_prf -- that is the whole point, see uop.vh. */
	  ADDCHK:
	    begin
	       t_overflow = w_add32_overflow;
	       t_fault = w_add32_overflow;
	       t_alu_valid = 1'b1;
	    end
	  ADDICHK:
	    begin
	       t_overflow = w_add32_overflow;
	       t_fault = w_add32_overflow;
	       t_alu_valid = 1'b1;
	    end
	  SUBCHK:
	    begin
	       t_overflow = w_sub32_overflow;
	       t_fault = w_sub32_overflow;
	       t_alu_valid = 1'b1;
	    end
	  DADDCHK:
	    begin
	       t_overflow = w_add64_overflow;
	       t_fault = w_add64_overflow;
	       t_alu_valid = 1'b1;
	    end
	  DADDICHK:
	    begin
	       t_overflow = w_add64_overflow;
	       t_fault = w_add64_overflow;
	       t_alu_valid = 1'b1;
	    end
	  DSUBCHK:
	    begin
	       t_overflow = w_sub64_overflow;
	       t_fault = w_sub64_overflow;
	       t_alu_valid = 1'b1;
	    end
	  SLT:
	    begin
	       t_result = (($signed(t_srcB) <  $signed(t_srcA)) ? 'd1 : 'd0);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end // case: SLT
	  SLTU:
	    begin
	       t_result = (t_srcB <  t_srcA) ? 'd1 : 'd0;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end // case: SLTU
`ifdef ENABLE_MIPS4
	  MOVN:
	    begin
	       /* srcA = rs, srcB = the old rd, srcC = rt (its zero flag) */
	       t_result = r_prf_zero[int_uop.srcC] ? t_srcB : t_srcA;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end // case: MOVN
	  MOVZ:
	    begin
	       t_result = r_prf_zero[int_uop.srcC] ? t_srcA : t_srcB;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end // case: MOVZ
	  MOVCI:
	    begin
	       /* movt (imm[0]=1) / movf (imm[0]=0): the FCC bit BC1x reads */
	       t_result = (r_fcr_prf[hilo_to_fcr(int_uop.hilo_src)][int_uop.srcC[2:0]] == int_uop.imm[0]) ? t_srcA : t_srcB;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end // case: MOVCI
`endif
	  MOVIU:
	    begin
	       /* zero-extended immediate -- contrast MOVI, which sign-extends */
	       t_result = {{(`M_WIDTH-16){1'b0}}, int_uop.imm};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SNEZ:
	    begin
	       t_result = (t_srcA != 'd0) ? 'd1 : 'd0;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SGTZ:
	    begin
	       t_result = ($signed(t_srcA) > $signed({`M_WIDTH{1'b0}})) ? 'd1 : 'd0;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SLTZ:
	    begin
	       t_result = ($signed(t_srcA) < $signed({`M_WIDTH{1'b0}})) ? 'd1 : 'd0;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  BEQ:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = (t_srcA  == t_srcB);
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BEQL:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = (t_srcA  == t_srcB);
	       t_mispred_br = int_uop.br_pred != t_take_br || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BNE:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = (t_srcA  != t_srcB);
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end // case: BNE
	  /* Zero-compare branches: the compare is against a LITERAL zero, so these
	   * never read $zero through the PRF or the forwarding network.  Direction
	   * and target maths are copied verbatim from BEQ/BNE above so semantics
	   * cannot drift; only the operand source differs. */
	  BEQZ:
	    begin
	       t_take_br = (t_srcA == 'd0);
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = t_srcA;   /* log the compared operand into the retire ring */
	       t_alu_valid = 1'b1;
	    end // case: BEQZ
	  BNEZ:
	    begin
	       t_take_br = (t_srcA != 'd0);
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = t_srcA;
	       t_alu_valid = 1'b1;
	    end // case: BNEZ
	  BEQZL:
	    begin
	       /* == BEQZ, plus the branch-likely `|| !t_take_br' restart that
		* nullifies the delay slot when the branch is not taken. */
	       t_take_br = (t_srcA == 'd0);
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = t_srcA;   /* log the compared operand into the retire ring */
	       t_alu_valid = 1'b1;
	    end
	  BNEZL:
	    begin
	       t_take_br = (t_srcA != 'd0);
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = t_srcA;
	       t_alu_valid = 1'b1;
	    end
	  BRA:
	    begin
	       /* `b lbl' == `beq $0,$0': unconditionally taken, NO source operands. */
	       t_take_br = 1'b1;
	       t_mispred_br = int_uop.br_pred != 1'b1;
	       t_pc = t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0};
	       t_alu_valid = 1'b1;
	    end // case: BRA
	  BC1T:
	    begin
	       t_take_br = r_fcr_prf[hilo_to_fcr(int_uop.hilo_src)][int_uop.srcC[2:0]];
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BC1F:
	    begin
	       t_take_br = ~r_fcr_prf[hilo_to_fcr(int_uop.hilo_src)][int_uop.srcC[2:0]];
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BC1TL:
	    begin
	       t_take_br = r_fcr_prf[hilo_to_fcr(int_uop.hilo_src)][int_uop.srcC[2:0]];
	       t_mispred_br = int_uop.br_pred != t_take_br || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BC1FL:
	    begin
	       t_take_br = ~r_fcr_prf[hilo_to_fcr(int_uop.hilo_src)][int_uop.srcC[2:0]];
	       t_mispred_br = int_uop.br_pred != t_take_br || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BGEZ:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = (t_srcA[`M_WIDTH-1] == 1'b0);
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BGEZAL:
	    begin
	       t_take_br = (t_srcA[`M_WIDTH-1] == 1'b0);
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
     	       t_result = r_int_pc[`M_WIDTH-1:0] + 'd8;   /* *al: link UNCONDITIONALLY */
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end // case: BGEZAL
	  BAL:
	    begin
	       t_take_br = 1'b1;
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = r_int_pc[`M_WIDTH-1:0] + 'd8;
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  BLTZ:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = ($signed(t_srcA) < $signed({`M_WIDTH{1'b0}}));
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BLEZ:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = ($signed(t_srcA) <= $signed({`M_WIDTH{1'b0}}));
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BLEZL:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = ($signed(t_srcA) < $signed({`M_WIDTH{1'b0}})) || (t_srcA == {`M_WIDTH{1'b0}});
	       t_mispred_br = int_uop.br_pred != t_take_br || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BGTZ:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = ($signed(t_srcA) > $signed({`M_WIDTH{1'b0}}));
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;	       
	       t_alu_valid = 1'b1;
	    end
	  BNEL:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = (t_srcA  != t_srcB);
	       /* branch-likely: a not-taken BNEL must nullify its delay slot, which the
	        * `|| !t_take_br' restart does, as for every other likely form.  It was
	        * commented out since the initial import and only masked because l1i
	        * predicts every branch-likely taken (tests/except/test_likely_nullify.S). */
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BLTZL:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = $signed(t_srcA) < $signed({`M_WIDTH{1'b0}});
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BGTZL:
	    begin
	       t_result = t_srcA;  /* ring: record the compared operand (branches have no dst) */
	       t_take_br = ($signed(t_srcA) > $signed({`M_WIDTH{1'b0}}));
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BGEZL:
	    begin
	       t_take_br = ($signed(t_srcA) >= $signed({`M_WIDTH{1'b0}}));
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_alu_valid = 1'b1;
	    end
	  BLTZAL:
	    begin
	       t_take_br = ($signed(t_srcA) < $signed({`M_WIDTH{1'b0}}));
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = r_int_pc[`M_WIDTH-1:0] + 'd8;   /* *al: link UNCONDITIONALLY */
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  BLTZALL:
	    begin
	       t_take_br = ($signed(t_srcA) < $signed({`M_WIDTH{1'b0}}));
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = r_int_pc[`M_WIDTH-1:0] + 'd8;   /* *al: link UNCONDITIONALLY */
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  BGEZALL:
	    begin
	       t_take_br = (t_srcA[`M_WIDTH-1] == 1'b0);
	       t_mispred_br = (int_uop.br_pred != t_take_br) || !t_take_br;
	       t_pc = t_take_br ? (t_pc4 + {t_simm[`M_WIDTH-3:0], 2'd0}) : t_pc8;
	       t_result = r_int_pc[`M_WIDTH-1:0] + 'd8;   /* *al: link UNCONDITIONALLY */
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  // J:
	  //   begin
	  //      t_take_br = 1'b1;
	  //      t_mispred_br = int_uop.br_pred != t_take_br;
	  //      t_pc = {t_pc4[`M_WIDTH-1:28],t_jaddr};
	  //      t_alu_valid = 1'b1;
	  //      t_srcs_rdy = 1'b1;	       
	  //   end
	  JAL:
	    begin
	       t_take_br = 1'b1;
	       t_mispred_br = int_uop.br_pred != t_take_br;
	       t_pc = {t_pc4[`M_WIDTH-1:28], t_jaddr};
	       t_result = r_int_pc[`M_WIDTH-1:0] + 'd8;
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  JR:
	    begin
	       t_take_br = 1'b1;
	       t_mispred_br = (t_srcA != {r_int_jmp_imm,int_uop.imm});
	       t_pc = t_srcA;
	       t_alu_valid = 1'b1;
	    end
	  JALR:
	    begin
	       t_take_br = 1'b1;
	       t_mispred_br = (t_srcA != {r_int_jmp_imm,int_uop.imm});
	       t_pc = t_srcA;
	       t_alu_valid = 1'b1;
	       t_result = r_int_pc[`M_WIDTH-1:0] + 'd8;
	       t_wr_int_prf = 1'b1;
	    end
	  ANDI:
	    begin
	       t_result = t_srcA & {{E_BITS{1'b0}},int_uop.imm};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  ORI:
	    begin
	       t_result = t_srcA | {{E_BITS{1'b0}},int_uop.imm};	       
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  XORI:
	    begin
	       t_result = t_srcA ^ {{E_BITS{1'b0}},int_uop.imm};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  LUI:
	    begin
	       t_result = sign_extend32({int_uop.imm, 16'd0});
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  ADDI:
	    begin
	       t_result = sign_extend32(w_add32);
	       t_overflow = w_add32_overflow;
	       t_fault = w_add32_overflow;	       
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  ADDIU:
	    begin
	       t_result = sign_extend32(w_add32);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DADDI:
	    begin
	       t_result = w_add64;
	       t_overflow = w_add64_overflow;
	       t_fault = w_add64_overflow;	       
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  DADDIU:
	    begin
	       t_result = w_add64;
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  MOVI:
	    begin
	       t_result = {{HI_EBITS{t_simm[31]}}, t_simm[31:0]};
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SLTI:
	    begin
	       t_result = (($signed(t_srcA) < $signed(t_simm)) ? 'd1 : 'd0);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  SLTIU:
	    begin
	       t_result = (t_srcA < t_simm ? 'd1 : 'd0);
	       t_wr_int_prf = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  MFC0:
	    begin
	       t_result = t_csr0_val;
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  MTC0:
	    begin
	       t_wr_cpr0 = 1'b1;
	       t_alu_valid = 1'b1;
	    end // case: MTC0
	  DMFC0:
	    begin
	       t_result = t_csr0_64_val;
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  DMTC0:
	    begin
	       t_wr_cpr0 = 1'b1;
	       t_wr_cpr0_64 = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  CFC1:
	    begin
	       /* fs in srcA[4:0]: FCR0=FIR (read-only R4000 id), FCR31=FCSR */
	       t_result = (int_uop.srcA[4:0] == 5'd0) ?
			  sign_extend32(`FIR_VALUE) : /* FIR (machine.vh) */
			  sign_extend32(r_fcsr | fcc_expand(r_fcr_prf[hilo_to_fcr(int_uop.hilo_src)]));
	       t_alu_valid = 1'b1;
	       t_wr_int_prf = 1'b1;
	    end
	  CTC1:
	    begin
	       /* only FCR31 (FCSR) is writable; fs in dst */
	       t_wr_fcsr = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  ERET:
	    begin
	       t_eret = 1'b1;
	       t_alu_valid = 1'b1;
	       t_fault = 1'b1;
	       /* ERL takes precedence: error return uses ErrorEPC (not yet
		* implemented -> fall back to EPC); otherwise EPC. */
	       t_pc = r_epc;
	    end
	  /* traps: B operand is the register (srcB) or, for the immediate forms
	   * (srcB_valid=0), the sign-extended immediate. */
	  TEQ:
	    begin
	       t_trap = (t_srcA == (int_uop.srcB_valid ? t_srcB : t_simm));
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  TNE:
	    begin
	       t_trap = (t_srcA != (int_uop.srcB_valid ? t_srcB : t_simm));
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  /* zero-compare traps: compare against a LITERAL 0, no $zero read */
	  TEQZ:
	    begin
	       t_trap = (t_srcA == 'd0);
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  TNEZ:
	    begin
	       t_trap = (t_srcA != 'd0);
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  TGE:
	    begin
	       t_trap = ($signed(t_srcA) >= $signed(int_uop.srcB_valid ? t_srcB : t_simm));
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  TGEU:
	    begin
	       t_trap = (t_srcA >= (int_uop.srcB_valid ? t_srcB : t_simm));
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  TLT:
	    begin
	       t_trap = ($signed(t_srcA) < $signed(int_uop.srcB_valid ? t_srcB : t_simm));
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  TLTU:
	    begin
	       t_trap = (t_srcA < (int_uop.srcB_valid ? t_srcB : t_simm));
	       t_fault = t_trap;
	       t_alu_valid = 1'b1;
	    end
	  TLBWI:
	    begin
	       t_alu_valid = 1'b1;
	       t_fault = 1'b1;
	       n_tlb_index = r_index;
	       n_tlb_entry_out_valid = 1'b1;
	       t_pc = t_pc4;
	    end
	  TLBWR:
	    begin
	       t_alu_valid = 1'b1;
	       t_fault = 1'b1;
	       n_tlb_index = r_random;
	       n_tlb_entry_out_valid = 1'b1;
	       t_pc = t_pc4;	       
	    end
	  TLBR:
	    begin
	       t_alu_valid = 1'b1;
	       t_fault = 1'b1;
	       n_tlbr = 1'b1;
	       t_pc = t_pc4;	       
	    end
	  II:
	    begin
	       t_unimp_op = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	  CACHE_OP:
	    begin
	       /* CACHE: compute the effective address (base + signed offset) so the
		* serialize funnel can drive a per-line D flush at flush_cl_addr =
		* rob.data. No GPR writeback (CACHE has no architectural dst). */
	       t_result = t_srcA + t_simm;
	       t_alu_valid = 1'b1;
	    end
	  XFLUSH, XPG_WBINV, XPG_INV:
	    begin
	       /* injected ARM flush: nothing to compute (the core holds the page) */
	       t_alu_valid = 1'b1;
	    end
	  default:
	    begin
	       t_unimp_op = 1'b1;
	       t_alu_valid = 1'b1;
	    end
	endcase // case (int_uop.op)

	
     end // always_comb


   /* base + offset, where the offset is the index GPR for the ENABLE_MIPS4 indexed FP
    * loads/stores (decode_mips.sv COP1X: index in srcC, imm 0) and the sign-extended
    * immediate otherwise.  A 2:1 select on a registered bit in front of a two-input add:
    * a three-input (carry-save) add here cost ~2.7 ns in front of the DTLB match
    * (henry 5aa9462e, WNS +5.016 -> +2.309 at 50 MHz).  index = $0 -> srcC_valid = 0 ->
    * imm, which is 0 for these ops. */
`ifdef ENABLE_MIPS4
   wire [`M_WIDTH-1:0] w_mem_off = mem_uq.srcC_valid ? t_mem_srcC : {{E_BITS{mem_uq.imm[15]}},mem_uq.imm};
`else
   wire [`M_WIDTH-1:0] w_mem_off = {{E_BITS{mem_uq.imm[15]}},mem_uq.imm};
`endif
   wire [`M_WIDTH-1:0] w_agu = t_mem_srcA + w_mem_off;


   /* mfc1's FP source is the registered FP read r_fp_rd_srcB (aligned with mem_uq).
    * mfc1 (FP src -> address/mem-pop) gates the address pop on its FP source; FP stores
    * read the FP PRF through the store-data queue instead, so they don't gate here. */


   always_comb
     begin
	/* uq -> scheduler whenever a slot is free (rv64core) */
	t_pop_mem_uq = (!t_mem_uq_empty) && ((&(r_mem_sched_valid | ~MEM_SCHED_USABLE)) == 1'b0) && !t_flash_clear;

     end


   /* ---------------- LSU ----------------
    * Entry classes (by op at allocation):
    *   simple load (r_mem_sched_ld): held from issue until its data returns; a
    *     block parks it (code in r_mem_sched_blk) until its wake condition.
    *   plain store (r_mem_sched_st): address pass at issue (translate + fault +
    *     ROB ack; PA/mask land in the l1d store buffer), data captured separately
    *     when its source is ready, held until it retires, then committed oldest
    *     store first and freed when the l1d has written it.
    *   strict (everything else: LL/SC, SWL/SWR/SDL/SDR, LWL/LWR/LDL/LDR, CACHE,
    *     TLBP, GPR<->FPR moves): issues only when every older entry is gone and
    *     leaves at issue (today's l1d paths) -- except CACHE hit ops
    *     (r_mem_sched_ser), which are fully serializing: they also hold their
    *     entry (and so everything younger) until the l1d answers that the line
    *     op is done; the l1d admits them only at the ROB head.
    * Ordering: an entry may issue only when no older entry is "pending" (a strict
    * op, or a store whose address pass has not issued), so every older store has
    * its PA in the store buffer before a load reaches the l1d, and a load never
    * passes a strict op.  Among eligible entries the oldest issues (ALU select). */
   generate
      for(genvar i = 0; i < N_MEM_SCHED_ENTRIES; i=i+1)
	begin : mem_rdy
	   always_comb
	     begin
		t_mem_entry_rdy[i] = r_mem_sched_valid[i] && !r_mem_sched_issued[i] && (r_mem_sched_blk[i] == BLK_NONE) &&
				     (!r_mem_sched_mg[i] || r_mem_sched_sd_ok[i]) &&
				     !(mem_q_next_full||mem_q_full) && !t_flash_clear &&
				     (r_mem_sched_uops[i].srcA_valid ?
				      (!r_prf_inflight[r_mem_sched_uops[i].srcA] |
				       (r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (r_mem_sched_uops[i].srcA == int_uop.dst)) |
				       (w_alu2_wb && (r_mem_sched_uops[i].srcA == w_alu2_dst)) |
				       (w_mem_rsp_int_valid && (r_mem_sched_uops[i].srcA == mem_rsp_dst_ptr))) : 1'b1) &&
`ifdef ENABLE_MIPS4
				     /* indexed FP load/store: the index (srcC) too */
				     (r_mem_sched_uops[i].srcC_valid ?
				      (!r_prf_inflight[r_mem_sched_uops[i].srcC] |
				       (r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (r_mem_sched_uops[i].srcC == int_uop.dst)) |
				       (w_alu2_wb && (r_mem_sched_uops[i].srcC == w_alu2_dst)) |
				       (w_mem_rsp_int_valid && (r_mem_sched_uops[i].srcC == mem_rsp_dst_ptr))) : 1'b1) &&
`endif
				     ((r_mem_sched_uops[i].fp_srcB_valid && !r_mem_sched_uops[i].is_store) ?
				      !r_fp_prf_inflight[r_mem_sched_uops[i].srcB] : 1'b1);
		t_mem_elig[i] = t_mem_entry_rdy[i] &
				(r_mem_sched_mv[i] ? 1'b1 :
				 (t_mem_strict[i] | r_mem_sched_old1[i]) ? ((|r_mem_sched_matrix[i]) == 1'b0) :
				 ((|(r_mem_sched_matrix[i] & t_mem_pending)) == 1'b0));
		/* retired store, no older store still to commit, data in the l1d: commit
		 * it (commits stay in program order through the exec mem_q and the MQ,
		 * so they pipeline back to back) */
		t_mem_cmt_rdy[i] = t_mem_st_live[i] && r_mem_sched_ret[i] && r_mem_sched_sd_ok[i] && !r_mem_sched_cmt[i] &&
				   ((|(r_mem_sched_matrix[i] & t_mem_st_live & ~r_mem_sched_cmt)) == 1'b0) &&
				   !(mem_q_next_full||mem_q_full);
		/* store data source ready (read through the store-data PRF port) */
		t_mem_sd_rdy[i] = (t_mem_st_live[i] || (r_mem_sched_valid[i] && r_mem_sched_mg[i])) &&
				  !r_mem_sched_sd_sel[i] && !t_flash_clear &&
				  (r_mem_sched_uops[i].fp_srcB_valid ? !r_fp_prf_inflight[r_mem_sched_uops[i].srcB] :
				   r_mem_sched_uops[i].srcB_valid ? !r_prf_inflight[r_mem_sched_uops[i].srcB] : 1'b1);
		t_mem_st_retire[i] = t_mem_st_live[i] && r_mem_sched_issued[i] && !r_mem_sched_ret[i] &&
				     ((retired_rob_ptr_valid && (r_mem_sched_uops[i].rob_ptr == retired_rob_ptr)) ||
				      (retired_rob_ptr_two_valid && (r_mem_sched_uops[i].rob_ptr == retired_rob_ptr_two)));
		/* LSU-owned blocks release when the stores they wait on have drained (or,
		 * for BLK_SB_DATA, have their data); the wait mask drops freed slots */
		t_blk_release[i] = ((r_mem_sched_blk[i] == BLK_UNCACHEABLE) &&
				    ((head_of_rob_ptr_valid && (head_of_rob_ptr == r_mem_sched_uops[i].rob_ptr)) ||
				     (head_of_rob_ds_committable && (next_head_of_rob_ptr == r_mem_sched_uops[i].rob_ptr)))) ||
				   ((r_mem_sched_blk[i] == BLK_SB_CONFLICT) && ((r_mem_sched_blk_st[i] & ~t_mem_free_entry) == 'd0)) ||
				   ((r_mem_sched_blk[i] == BLK_SB_DATA) &&
				    ((r_mem_sched_blk_st[i] & ~t_mem_free_entry & ~r_mem_sched_sd_ok) == 'd0));
	     end // always_comb
	   assign w_mem_sched_oldest_ready[i] = t_mem_elig[i] & (~(|(t_mem_elig & r_mem_sched_matrix[i])));
	end // block: mem_rdy
   endgenerate

   find_lowest_set_bit#(`LG_MEM_SCHED_ENTRIES) ffs_mem_sched_alloc( .in(~r_mem_sched_valid & MEM_SCHED_USABLE),
								   .y(t_mem_sched_alloc_ptr));
   find_lowest_set_bit#(`LG_MEM_SCHED_ENTRIES) ffs_mem_sched_select( .in(w_mem_sched_oldest_ready),
								    .y(t_mem_sched_pick_ptr));
   find_lowest_set_bit#(`LG_MEM_SCHED_ENTRIES) ffs_mem_sched_cmt( .in(t_mem_cmt_rdy),
								      .y(t_mem_cmt_ptr));
   find_lowest_set_bit#(`LG_MEM_SCHED_ENTRIES) ffs_mem_sched_sd( .in(t_mem_sd_rdy),
								     .y(t_mem_sd_ptr));

   /* restart color (rv64core's r_restart_counter, 1 bit) */
   always_ff@(posedge clk)
     begin
	r_restart_color <= reset ? 1'b0 : (restart_complete ? !r_restart_color : r_restart_color);
     end
   assign restart_color = r_restart_color;

   /* colors still on their way to the l1d: the AGU stage and the request FIFO
    * (commits are never dead, so their color does not matter) */
   always_comb
     begin
	logic [`LG_MQ_ENTRIES:0] t_cnt, t_p;
	mem_color_pending = 2'd0;
	if(r_mem_ready && !r_mem_uq_commit)
	  begin
	     mem_color_pending[r_mem_uq_color] = 1'b1;
	  end
	t_cnt = r_mq_tail_ptr - r_mq_head_ptr;
	for(integer i = 0; i < N_MQ_ENTRIES; i = i + 1)
	  begin
	     t_p = r_mq_head_ptr + i[`LG_MQ_ENTRIES:0];
	     if((i < t_cnt) && !r_mem_q[t_p[`LG_MQ_ENTRIES-1:0]].commit)
	       begin
		  mem_color_pending[r_mem_q[t_p[`LG_MQ_ENTRIES-1:0]].restart_id] = 1'b1;
	       end
	  end
     end // always_comb

   /* entry classes (registered state only) */
   always_comb
     begin
	t_mem_strict = r_mem_sched_valid & ~r_mem_sched_ld & ~r_mem_sched_st & ~r_mem_sched_mv;
	t_mem_st_live = r_mem_sched_valid & r_mem_sched_st;
	t_mem_pending = t_mem_strict | (t_mem_st_live & ~r_mem_sched_issued);
     end // always_comb

   always_comb
     begin
	/* one issue per cycle into the mem pipe: loads/address passes first (a
	 * commit is off the critical path; when the LSU fills with retired stores
	 * nothing else is ready, so commits cannot starve) */
	t_mem_issue_addr = |w_mem_sched_oldest_ready;
	t_mem_issue_cmt = (|t_mem_cmt_rdy) & !t_mem_issue_addr;
	t_mem_issue = t_mem_issue_cmt | t_mem_issue_addr;
	t_mem_sched_select_ptr = t_mem_issue_cmt ? t_mem_cmt_ptr : t_mem_sched_pick_ptr;
	t_picked_mem_uop = r_mem_sched_uops[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]];
	/* store / merge-load data capture: the store-data PRF read port (port 3) */
	t_sd_go = |t_mem_sd_rdy;
	t_sd_src = r_mem_sched_uops[t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0]].srcB;
	t_mem_alloc_entry = 'd0;
	t_mem_select_entry = 'd0;
	if(t_pop_mem_uq)
	  begin
	     t_mem_alloc_entry[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = 1'b1;
	  end
	if(t_mem_issue)
	  begin
	     t_mem_select_entry[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = 1'b1;
	  end
	/* freed: a strict op or FP<->GPR move at issue, a simple load at its data
	 * response, a plain store when the l1d has written it */
	t_mem_free_entry = t_mem_select_entry & (t_mem_strict | r_mem_sched_mv) & ~r_mem_sched_ser & {N_MEM_SCHED_ENTRIES{t_mem_issue_addr}};
	if(mem_rsp_valid && mem_rsp_lsu_hold && (r_mem_sched_ld[mem_rsp_lsu_idx] | r_mem_sched_ser[mem_rsp_lsu_idx]))
	  begin
	     t_mem_free_entry[mem_rsp_lsu_idx] = 1'b1;
	  end
	if(mem_st_done_valid)
	  begin
	     t_mem_free_entry[mem_st_done_idx] = 1'b1;
	  end
	t_mem_free_entry = t_mem_free_entry & r_mem_sched_valid;
	t_mem_sched_mask_valid = r_mem_sched_valid & (~t_mem_free_entry);
	/* merging partial loads read memory like any load; their old-rt operand is
	 * captured into the entry's store-buffer data slot before they issue */
	t_mem_uq_merge = (t_mem_uq.op == LWL) | (t_mem_uq.op == LWR) |
			 (t_mem_uq.op == LDL) | (t_mem_uq.op == LDR);
	t_mem_uq_generic_load = (t_mem_uq.op == LW) | (t_mem_uq.op == LWU) |
				(t_mem_uq.op == LB) | (t_mem_uq.op == LBU) |
				(t_mem_uq.op == LH) | (t_mem_uq.op == LHU) |
				(t_mem_uq.op == LD) | (t_mem_uq.op == LWC1) |
				(t_mem_uq.op == LDC1) | t_mem_uq_merge;
	t_mem_uq_plain_store = is_lsu_store(t_mem_uq.op);
	t_mem_uq_serial = (t_mem_uq.op == CHWB) | (t_mem_uq.op == CHWBINV) | (t_mem_uq.op == CHINV) |
			  (t_mem_uq.op == CHBWBINV) | (t_mem_uq.op == CHBINV) | (t_mem_uq.op == CHBIDX);
	/* SC/SCD check the link on their address pass: every older op must be gone */
	t_mem_uq_old1 = (t_mem_uq.op == SC) | (t_mem_uq.op == SCD);
	/* GPR<->FPR moves only borrow the mem pipe as a cross-register-file path (MEM_MOV,
	 * echoed by the l1d with no cache access): no memory ordering either way */
	t_mem_uq_move = (t_mem_uq.op == MFC1) | (t_mem_uq.op == MTC1) |
			(t_mem_uq.op == DMFC1) | (t_mem_uq.op == DMTC1);
     end // always_comb

   /* LSU state next-values */
   always_comb
     begin
	n_mem_sched_valid = r_mem_sched_valid;
	n_mem_sched_ld = r_mem_sched_ld;
	n_mem_sched_st = r_mem_sched_st;
	n_mem_sched_ser = r_mem_sched_ser;
	n_mem_sched_old1 = r_mem_sched_old1;
	n_mem_sched_mg = r_mem_sched_mg;
	n_mem_sched_mv = r_mem_sched_mv;
	n_mem_sched_issued = r_mem_sched_issued;
	n_mem_sched_sd_sel = r_mem_sched_sd_sel;
	n_mem_sched_sd_ok = r_mem_sched_sd_ok;
	n_mem_sched_ret = r_mem_sched_ret | t_mem_st_retire;
	n_mem_sched_cmt = r_mem_sched_cmt;
	n_mem_sched_ep = r_mem_sched_ep;
	for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	  begin
	     n_mem_sched_blk[i] = t_blk_release[i] ? BLK_NONE : r_mem_sched_blk[i];
	     n_mem_sched_blk_st[i] = r_mem_sched_blk_st[i] & ~t_mem_free_entry;
	     n_mem_sched_ep_snap[i] = r_mem_sched_ep_snap[i];
	     n_mem_sched_matrix[i] = t_mem_alloc_entry[i] ? t_mem_sched_mask_valid :
				     (r_mem_sched_matrix[i] & ~t_mem_free_entry);
	  end
	if(t_pop_mem_uq)
	  begin
	     n_mem_sched_valid[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = 1'b1;
	     n_mem_sched_ld[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = t_mem_uq_generic_load;
	     n_mem_sched_st[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = t_mem_uq_plain_store;
	     n_mem_sched_ser[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = t_mem_uq_serial;
	     n_mem_sched_old1[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = t_mem_uq_old1;
	     n_mem_sched_mg[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = t_mem_uq_merge;
	     n_mem_sched_mv[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = t_mem_uq_move;
	     n_mem_sched_ep[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = !r_mem_sched_ep[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]];
	  end
	if(t_mem_issue_addr)
	  begin
	     n_mem_sched_issued[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = 1'b1;
	     n_mem_sched_ep_snap[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = r_mem_sched_ep;
	  end
	if(t_mem_issue_cmt)
	  begin
	     n_mem_sched_cmt[t_mem_sched_select_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = 1'b1;
	  end
	if(t_sd_go)
	  begin
	     n_mem_sched_sd_sel[t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] = 1'b1;
	  end
	if(r_sd_go)
	  begin
	     n_mem_sched_sd_ok[r_sd_idx] = 1'b1;
	  end
	if(mem_blk_valid)
	  begin
	     n_mem_sched_issued[mem_rsp_lsu_idx] = 1'b0;
	     n_mem_sched_blk[mem_rsp_lsu_idx] = mem_blk_code;
	     /* LSU-owned: the stores to wait on, minus any drained (or slot reused)
	      * since the l1d compared */
	     n_mem_sched_blk_st[mem_rsp_lsu_idx] = mem_blk_st & t_mem_st_live & ~t_mem_free_entry &
						   r_mem_sched_matrix[mem_rsp_lsu_idx];
	  end
	if(mem_wake_valid)
	  begin
	     n_mem_sched_blk[mem_rsp_lsu_idx] = BLK_NONE;
	  end
	for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	  begin
	     if(t_mem_free_entry[i])
	       begin
		  n_mem_sched_valid[i] = 1'b0;
		  n_mem_sched_ld[i] = 1'b0;
		  n_mem_sched_st[i] = 1'b0;
		  n_mem_sched_ser[i] = 1'b0;
		  n_mem_sched_old1[i] = 1'b0;
		  n_mem_sched_mg[i] = 1'b0;
		  n_mem_sched_mv[i] = 1'b0;
		  n_mem_sched_issued[i] = 1'b0;
		  n_mem_sched_sd_sel[i] = 1'b0;
		  n_mem_sched_sd_ok[i] = 1'b0;
		  n_mem_sched_ret[i] = 1'b0;
		  n_mem_sched_cmt[i] = 1'b0;
		  n_mem_sched_blk[i] = BLK_NONE;
		  n_mem_sched_blk_st[i] = 'd0;
	       end
	  end
	/* flush: everything speculative goes; retired stores are committed state and
	 * stay (they keep draining through the flush) */
	t_mem_survive = n_mem_sched_valid & n_mem_sched_st & n_mem_sched_ret;
	if(t_flash_clear)
	  begin
	     n_mem_sched_valid = t_mem_survive;
	     n_mem_sched_ld = 'd0;
	     n_mem_sched_ser = 'd0;
	     n_mem_sched_old1 = n_mem_sched_old1 & t_mem_survive;
	     n_mem_sched_mg = 'd0;
	     n_mem_sched_st = t_mem_survive;
	     n_mem_sched_issued = n_mem_sched_issued & t_mem_survive;
	     n_mem_sched_sd_sel = n_mem_sched_sd_sel & t_mem_survive;
	     n_mem_sched_sd_ok = n_mem_sched_sd_ok & t_mem_survive;
	     n_mem_sched_ret = n_mem_sched_ret & t_mem_survive;
	     n_mem_sched_cmt = n_mem_sched_cmt & t_mem_survive;
	     for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	       begin
		  n_mem_sched_blk[i] = BLK_NONE;
		  n_mem_sched_blk_st[i] = 'd0;
		  n_mem_sched_matrix[i] = n_mem_sched_matrix[i] & t_mem_survive;
	       end
	  end
	/* unusable slots stay invalid: a constant synthesis can see */
	n_mem_sched_valid = n_mem_sched_valid & MEM_SCHED_USABLE;
     end // always_comb

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_mem_sched_valid <= 'd0;
	     r_mem_sched_ld <= 'd0;
	     r_mem_sched_st <= 'd0;
	     r_mem_sched_ser <= 'd0;
	     r_mem_sched_old1 <= 'd0;
	     r_mem_sched_mg <= 'd0;
	     r_mem_sched_mv <= 'd0;
	     r_mem_sched_issued <= 'd0;
	     r_mem_sched_sd_sel <= 'd0;
	     r_mem_sched_sd_ok <= 'd0;
	     r_mem_sched_ret <= 'd0;
	     r_mem_sched_cmt <= 'd0;
	     r_mem_sched_ep <= 'd0;
	     for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	       begin
		  r_mem_sched_blk[i] <= BLK_NONE;
		  r_mem_sched_blk_st[i] <= 'd0;
		  r_mem_sched_ep_snap[i] <= 'd0;
		  r_mem_sched_matrix[i] <= 'd0;
	       end
	  end
	else
	  begin
	     r_mem_sched_valid <= n_mem_sched_valid;
	     r_mem_sched_ld <= n_mem_sched_ld;
	     r_mem_sched_st <= n_mem_sched_st;
	     r_mem_sched_ser <= n_mem_sched_ser;
	     r_mem_sched_old1 <= n_mem_sched_old1;
	     r_mem_sched_mg <= n_mem_sched_mg;
	     r_mem_sched_mv <= n_mem_sched_mv;
	     r_mem_sched_issued <= n_mem_sched_issued;
	     r_mem_sched_sd_sel <= n_mem_sched_sd_sel;
	     r_mem_sched_sd_ok <= n_mem_sched_sd_ok;
	     r_mem_sched_ret <= n_mem_sched_ret;
	     r_mem_sched_cmt <= n_mem_sched_cmt;
	     r_mem_sched_ep <= n_mem_sched_ep;
	     for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	       begin
		  r_mem_sched_blk[i] <= n_mem_sched_blk[i];
		  r_mem_sched_blk_st[i] <= n_mem_sched_blk_st[i];
		  r_mem_sched_ep_snap[i] <= n_mem_sched_ep_snap[i];
		  r_mem_sched_matrix[i] <= n_mem_sched_matrix[i];
	       end
	  end
     end // always_ff@ (posedge clk)

   always_ff@(posedge clk)
     begin
	if(t_pop_mem_uq)
	  begin
	     r_mem_sched_uops[t_mem_sched_alloc_ptr[`LG_MEM_SCHED_ENTRIES-1:0]] <= t_mem_uq;
	  end
     end // always_ff@ (posedge clk)

   /* store data capture: read at t (store-data PRF port), write the l1d store
    * buffer at t+1 -- which is also the ROB's store-data-complete (retire gate) */
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_sd_go <= 1'b0;
	  end
	else
	  begin
	     r_sd_go <= t_sd_go;
	  end
	r_sd_idx <= t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0];
	r_sd_fp <= r_mem_sched_uops[t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0]].fp_srcB_valid;
	r_sd_fp_hi <= r_mem_sched_uops[t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0]].jmp_imm[0];
	r_sd_zero <= !(r_mem_sched_uops[t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0]].fp_srcB_valid |
		      r_mem_sched_uops[t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0]].srcB_valid);
	r_sd_rob <= r_mem_sched_uops[t_mem_sd_ptr[`LG_MEM_SCHED_ENTRIES-1:0]].rob_ptr;
     end // always_ff@ (posedge clk)

   always_comb
     begin
	lsu_sb.live = t_mem_st_live;
	lsu_sb.epoch = r_mem_sched_ep;
	lsu_sb.data_ok = r_mem_sched_sd_ok;
	for(integer j = 0; j < N_MEM_SCHED_ENTRIES; j = j + 1)
	  begin
	     lsu_sb.matrix[j*N_MEM_SCHED_ENTRIES +: N_MEM_SCHED_ENTRIES] = r_mem_sched_matrix[j];
	  end
	lsu_sb.retired_pending = |(t_mem_st_live & r_mem_sched_ret);
	lsu_sb.data_valid = r_sd_go;
	lsu_sb.data_idx = r_sd_idx;
	/* FR=0 swc1 odd reg (fp_hi): store the HIGH 32b half (placed low for MEM_SW) */
	lsu_sb.data = r_sd_zero ? 64'd0 :
		      r_sd_fp ? (r_sd_fp_hi ? {32'd0, r_fp_rd_dq[63:32]} : r_fp_rd_dq) :
		      w_mem_srcB;
     end // always_comb

`ifdef LSU_TRACE
   always_ff@(negedge clk)
     begin
	if(mem_blk_valid)
	  begin
	     $display("[LSU] cyc=%0d blk idx=%0d code=%0d rob=%0d st=%b", r_cycle, mem_rsp_lsu_idx, mem_blk_code, mem_rsp_rob_ptr, mem_blk_st);
	  end
	if(mem_wake_valid)
	  begin
	     $display("[LSU] cyc=%0d wake idx=%0d", r_cycle, mem_rsp_lsu_idx);
	  end
	if(t_mem_issue)
	  begin
	     $display("[LSU] cyc=%0d %s idx=%0d rob=%0d pc=%x", r_cycle, t_mem_issue_cmt ? "commit" : "issue",
		      t_mem_sched_select_ptr, t_picked_mem_uop.rob_ptr, t_picked_mem_uop.pc);
	  end
	if(mem_st_done_valid)
	  begin
	     $display("[LSU] cyc=%0d st_done idx=%0d", r_cycle, mem_st_done_idx);
	  end
	if(r_sd_go)
	  begin
	     $display("[LSU] cyc=%0d sdata idx=%0d data=%x", r_cycle, r_sd_idx, lsu_sb.data);
	  end
     end // always_ff@ (negedge clk)
`endif

   //need another queue to hold store data
   
   always_comb
     begin
	/* store-data complete (the ROB's retire gate): an LSU data capture */
	core_store_data_ptr = r_sd_rob;
	core_store_data_ptr_valid = r_sd_go;
     end


   
   
   
   //always_ff@(negedge clk)
     //begin
   //if(r_dq_ready)
   //begin
   //$display("cycle %d : popping dq, rob ptr %d, src ptr %d, pc %x, tag %d", r_cycle, mem_dq.rob_ptr, mem_dq.src_ptr, mem_dq.pc, mem_dq.tag);
   //	  end
	//if(r_mem_ready)
	  //begin
	    // $display("cycle %d, popping aq , rob ptr %d, srcb ptr %d, srcB val %b", r_cycle, mem_uq.rob_ptr, mem_uq.srcB, mem_uq.srcB_valid);
	  //end
   //end

   //always_ff@(posedge clk)
   //begin
   //core_store_data <= t_core_store_data;
   //end
   
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_mem_ready <= 1'b0;
	  end
	else
	  begin
	     r_mem_ready <= t_mem_issue;
	  end
     end // always_ff@ (posedge clk)

   
   //$stop();
   //end

   wire [`M_WIDTH-1:0] w_agu_la;
   wire		       w_cached, w_mapped;
   wire [1:0]	       w_seg;
   
   mipsseg seg0 (.v_addr(w_agu),
		 .l_addr(w_agu_la),
		 .cache(w_cached),
		 .mapped(w_mapped),
		 .seg(w_seg),
		 .bad_perms(w_bad_seg_perms),
		 .erl(r_sr_erl),
		 .in_kernel_mode(in_kernel_mode),
		 .in_supervisor_mode(in_supervisor_mode),
		 .in_user_mode(in_user_mode),
		 .in_64b_kernel_mode(in_64b_kernel_mode),
		 .in_64b_supervisor_mode(in_64b_supervisor_mode),
		 .in_64b_user_mode(in_64b_user_mode));


   always_comb
     begin
	t_mem_simm = {{E_BITS{mem_uq.imm[15]}},mem_uq.imm};
	t_mem_tail.op = MEM_LW;
	t_mem_tail.addr = w_agu_la;
	t_mem_tail.rob_ptr = mem_uq.rob_ptr;
	t_mem_tail.dst_valid = 1'b0;
	t_mem_tail.fp_dst = 1'b0;
	t_mem_tail.fp_merge = 1'b0;
	t_mem_tail.fp_hi = 1'b0;
	t_mem_tail.fp_pres = 32'd0;
	t_mem_tail.dst_ptr = mem_uq.dst;
	t_mem_tail.is_store = 1'b0;
	t_mem_tail.is_atomic = 1'b0;
	t_mem_tail.data = zero_extend32(32'd0);
	t_mem_tail.bad_addr = 1'b0;
	t_mem_tail.cached = w_cached;
	t_mem_tail.mapped = w_mapped;
	t_mem_tail.pc = mem_uq.pc;   /* un-guarded for synth: store-tracer PC watchpoint */
	t_mem_tail.lsu_hold = r_mem_uq_lsu_hold;
	t_mem_tail.lsu_idx = r_mem_uq_lsu_idx;
	t_mem_tail.commit = 1'b0;
	t_mem_tail.restart_id = r_mem_uq_color;
	t_mem_tail.sc_ok = 1'b0;
	t_mem_tail.lsu_older_st = r_mem_uq_older_st;
	t_mem_tail.lsu_older_ep = r_mem_uq_older_ep;
`ifdef VERILATOR
	t_mem_tail.pc = mem_uq.pc;
	t_mem_tail.uuid = {32'd0, r_cycle[31:0]};   /* r_cycle is now 64b; uuid keeps the low 32 */
`endif	
	case(mem_uq.op)
	  CHWB:
	    begin
	       /* CACHE hit-type ops: store-classed in the req (MQ + graduation =
		* side effect at retirement), but NOT is_store() at the uop level
		* (no store data, no TLB-Mod fault). */
	       t_mem_tail.op = MEM_CHWB;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  CHWBINV:
	    begin
	       t_mem_tail.op = MEM_CHWBINV;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  CHINV:
	    begin
	       t_mem_tail.op = MEM_CHINV;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  CHBWBINV, CHBINV, CHBIDX:
	    begin
	       /* R10000 secondary-cache ops: like the CH ops, one non-speculative mem op
		* the l1d answers when its L2 request is acked; the L2 does the block */
	       t_mem_tail.op = (mem_uq.op == CHBWBINV) ? MEM_BLK_WBINV :
			       (mem_uq.op == CHBINV) ? MEM_BLK_INV : MEM_BLK_IDX;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  SB:
	    begin
	       t_mem_tail.op = MEM_SB;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;	       
	    end // case: SB
	  SH:
	    begin
	       t_mem_tail.op = MEM_SH;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_agu[0] | w_bad_seg_perms;
	    end // case: SW
	  SW:
	    begin
	       t_mem_tail.op = MEM_SW;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = (w_agu[1:0] != 2'd0) | w_bad_seg_perms;
	    end // case: SW
	  SC:
	    begin
	       t_mem_tail.op = MEM_SC;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.is_atomic = 1'b1;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.bad_addr = (w_agu[1:0] != 2'd0) | w_bad_seg_perms;		    
	    end // case: SW
	  SWR:
	    begin
	       t_mem_tail.op = MEM_SWR;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;	       
	    end // case: SW
	  SWL:
	    begin
	       t_mem_tail.op = MEM_SWL;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;	       
	    end // case: SW	  
	  LW:
	    begin
	       t_mem_tail.op = MEM_LW;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = (w_agu[1:0] != 2'd0) | w_bad_seg_perms;
	    end // case: LW
	  LWU:
	    begin
	       t_mem_tail.op = MEM_LWU;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = (w_agu[1:0] != 2'd0) | w_bad_seg_perms;
	    end
	  LWL:
	    begin
	       t_mem_tail.op = MEM_LWL;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end // case: LWL
	  LWR:
	    begin
	       t_mem_tail.op = MEM_LWR;
	       t_mem_tail.rob_ptr = mem_uq.rob_ptr;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = w_bad_seg_perms;	       
	    end // case: LWR
	  LB:
	    begin
	       t_mem_tail.op = MEM_LB;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = w_bad_seg_perms;	       
	    end
	  LBU:
	    begin
	       t_mem_tail.op = MEM_LBU;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end // case: LBU
	  LHU:
	    begin
	       t_mem_tail.op = MEM_LHU;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = w_agu[0] | w_bad_seg_perms;
	    end // case: LBU
	  LH:
	    begin
	       t_mem_tail.op = MEM_LH;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = w_agu[0] | w_bad_seg_perms;
	    end // case: LH
	  LD:
	    begin
	       t_mem_tail.op = MEM_LD;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = (w_agu[2:0] != 3'd0) | w_bad_seg_perms;
	    end
	  SD:
	    begin
	       t_mem_tail.op = MEM_SD;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = (w_agu[2:0] != 3'd0) | w_bad_seg_perms;
	    end
	  LDL:
	    begin
	       t_mem_tail.op = MEM_LDL;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  LDR:
	    begin
	       t_mem_tail.op = MEM_LDR;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  SDL:
	    begin
	       t_mem_tail.op = MEM_SDL;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  SDR:
	    begin
	       t_mem_tail.op = MEM_SDR;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = w_bad_seg_perms;
	    end
	  LL:
	    begin
	       t_mem_tail.op = MEM_LL;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = (w_agu[1:0] != 2'd0) | w_bad_seg_perms;
	       t_mem_tail.is_atomic = 1'b1;
	    end
	  LLD:
	    begin
	       t_mem_tail.op = MEM_LLD;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.bad_addr = (w_agu[2:0] != 3'd0) | w_bad_seg_perms;
	       t_mem_tail.is_atomic = 1'b1;
	    end
	  SCD:
	    begin
	       t_mem_tail.op = MEM_SCD;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.bad_addr = (w_agu[2:0] != 3'd0) | w_bad_seg_perms;
	       t_mem_tail.is_atomic = 1'b1;	       
	    end
	  TLBP:
	    begin
	       t_mem_tail.op = MEM_TLBP;
	       t_mem_tail.addr = {r_entryhi_r, {(62-`SEGBITS){1'b0}}, r_entryhi_vpn2, 13'd0};
	       t_mem_tail.mapped = 1'b1;
	    end
	  MTC1:
	    begin
	       /* GPR->FPR move.  FR=1 (no fp_srcB read): FPR = sign_extend32(GPR[31:0]).
		* FR=0 (fp_srcB = old even-reg): splice GPR[31:0] into the jmp_imm[0]-selected
		* half, preserve the other half (read-old merge, R10000 UM p.307). */
	       t_mem_tail.op = MEM_MOV;
	       t_mem_tail.addr = mem_uq.fp_srcB_valid ?
		   (mem_uq.jmp_imm[0] ? {t_mem_srcA[31:0],   r_fp_rd_srcB[31:0]}
				      : {r_fp_rd_srcB[63:32], t_mem_srcA[31:0]})
		   : {{32{t_mem_srcA[31]}}, t_mem_srcA[31:0]};
	       t_mem_tail.dst_valid = 1'b1;
	       t_mem_tail.fp_dst = 1'b1;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.mapped = 1'b0;
	       t_mem_tail.cached = 1'b1;
	    end
	  MFC1:
	    begin
	       /* FPR->GPR move: GPR[rt] = sign_extend32(selected 32b half).  jmp_imm[0]
		* picks the half: FR=1 / FR=0-even -> low 32; FR=0-odd -> high 32. */
	       t_mem_tail.op = MEM_MOV;
	       t_mem_tail.addr = mem_uq.jmp_imm[0] ? {{32{r_fp_rd_srcB[63]}}, r_fp_rd_srcB[63:32]}
						   : {{32{r_fp_rd_srcB[31]}}, r_fp_rd_srcB[31:0]};
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.fp_dst = 1'b0;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.mapped = 1'b0;
	       t_mem_tail.cached = 1'b1;
	    end
	  DMTC1:
	    begin
	       /* GPR->FPR 64-bit move: FPR[fs] = GPR[rt] (full register, no sign-ext) */
	       t_mem_tail.op = MEM_MOV;
	       t_mem_tail.addr = t_mem_srcA;
	       t_mem_tail.dst_valid = 1'b1;
	       t_mem_tail.fp_dst = 1'b1;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.mapped = 1'b0;
	       t_mem_tail.cached = 1'b1;
	    end
	  DMFC1:
	    begin
	       /* FPR->GPR 64-bit move: GPR[rt] = FPR[fs] (full register) */
	       t_mem_tail.op = MEM_MOV;
	       t_mem_tail.addr = r_fp_rd_srcB;
	       t_mem_tail.dst_valid = mem_uq.dst_valid;
	       t_mem_tail.fp_dst = 1'b0;
	       t_mem_tail.dst_ptr = mem_uq.dst;
	       t_mem_tail.mapped = 1'b0;
	       t_mem_tail.cached = 1'b1;
	    end
	  LWC1:
	    begin
	       /* FP load (word): normal L1D load, result writes the FP PRF.  FR=0
		* (fp_srcB_valid): merge the loaded 32 into the jmp_imm[0] half, preserving
		* the OTHER half (fp_pres = old even-reg half read at issue), spliced at
		* writeback. */
	       t_mem_tail.op = MEM_LW;
	       t_mem_tail.dst_valid = 1'b1;
	       t_mem_tail.fp_dst = 1'b1;
	       t_mem_tail.fp_merge = mem_uq.fp_srcB_valid;
	       t_mem_tail.fp_hi = mem_uq.jmp_imm[0];
	       t_mem_tail.fp_pres = mem_uq.jmp_imm[0] ? r_fp_rd_srcB[31:0] : r_fp_rd_srcB[63:32];
	       t_mem_tail.bad_addr = (w_agu[1:0] != 2'd0) | w_bad_seg_perms;
	    end
	  LDC1:
	    begin
	       /* FP load (dword): normal L1D load, result writes the FP PRF */
	       t_mem_tail.op = MEM_LD;
	       t_mem_tail.dst_valid = 1'b1;
	       t_mem_tail.fp_dst = 1'b1;
	       t_mem_tail.bad_addr = (w_agu[2:0] != 3'd0) | w_bad_seg_perms;
	    end
	  SWC1:
	    begin
	       /* FP store (word): store data comes from the FP PRF via the dq */
	       t_mem_tail.op = MEM_SW;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = (w_agu[1:0] != 2'd0) | w_bad_seg_perms;
	    end
	  SDC1:
	    begin
	       /* FP store (dword): store data comes from the FP PRF via the dq */
	       t_mem_tail.op = MEM_SD;
	       t_mem_tail.is_store = 1'b1;
	       t_mem_tail.dst_valid = 1'b0;
	       t_mem_tail.bad_addr = (w_agu[2:0] != 3'd0) | w_bad_seg_perms;
	    end
	  default:
	    begin
	    end
	endcase // case (mem_uq.op)
	if(r_mem_uq_commit)
	  begin
	     /* retired plain store drain: the l1d rebuilds it from its store buffer
	      * (PA, data); mark it non-faulting and cached so admission never waits
	      * on the ROB head */
	     t_mem_tail.commit = 1'b1;
	     t_mem_tail.is_store = 1'b1;
	     t_mem_tail.dst_valid = 1'b0;
	     t_mem_tail.bad_addr = 1'b0;
	     t_mem_tail.cached = 1'b1;
	     t_mem_tail.mapped = 1'b0;
	     t_mem_tail.addr = 'd0;
	  end
     end // always_comb
   


   always_comb
     begin
	t_fwd_int_mem_srcA = r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_mem_uop.srcA == int_uop.dst);
	t_fwd_mem_mem_srcA = w_mem_rsp_int_valid && (t_picked_mem_uop.srcA == mem_rsp_dst_ptr);
	t_fwd_int_mem_srcC = r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_mem_uop.srcC == int_uop.dst);
	t_fwd_mem_mem_srcC = w_mem_rsp_int_valid && (t_picked_mem_uop.srcC == mem_rsp_dst_ptr);
`ifdef SECOND_EXEC_PORT
	t_fwd_int2_mem_srcA = w_alu2_wb && (t_picked_mem_uop.srcA == w_alu2_dst);
	t_fwd_int2_mem_srcC = w_alu2_wb && (t_picked_mem_uop.srcC == w_alu2_dst);
`endif
     end
   
   always_ff@(posedge clk)
     begin
	r_fwd_int_mem_srcA <= t_fwd_int_mem_srcA;
	r_fwd_mem_mem_srcA <= t_fwd_mem_mem_srcA;
	if(t_fwd_int_mem_srcA)
	  begin
	     r_fwd_mem_srcA_data <= t_result;
	  end
	else if(t_fwd_mem_mem_srcA)
	  begin
	     r_fwd_mem_srcA_data <= mem_rsp_load_data[`M_WIDTH-1:0];
	  end
`ifdef SECOND_EXEC_PORT
	else if(t_fwd_int2_mem_srcA)
	  begin
	     r_fwd_mem_srcA_data <= w_alu2_result;
	  end
`endif
	r_fwd_int_mem_srcC <= t_fwd_int_mem_srcC;
	r_fwd_mem_mem_srcC <= t_fwd_mem_mem_srcC;
	if(t_fwd_int_mem_srcC)
	  begin
	     r_fwd_mem_srcC_data <= t_result;
	  end
	else if(t_fwd_mem_mem_srcC)
	  begin
	     r_fwd_mem_srcC_data <= mem_rsp_load_data[`M_WIDTH-1:0];
	  end
`ifdef SECOND_EXEC_PORT
	else if(t_fwd_int2_mem_srcC)
	  begin
	     r_fwd_mem_srcC_data <= w_alu2_result;
	  end
`endif
	
	r_fwd_int_srcA <= r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop.srcA == int_uop.dst);
	r_fwd_int_srcB <= r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop.srcB == int_uop.dst);
	
	r_fwd_mem_srcA <= w_mem_rsp_int_valid && (t_picked_uop.srcA == mem_rsp_dst_ptr);
	r_fwd_mem_srcB <= w_mem_rsp_int_valid && (t_picked_uop.srcB == mem_rsp_dst_ptr);

	/* capture the forwarded DATA with its flag -- int result wins if both
	 * match, mirroring the mux priority above */
	if(r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop.srcA == int_uop.dst))
	  begin
	     r_fwd_srcA_data <= t_result;
	  end
	else if(w_mem_rsp_int_valid && (t_picked_uop.srcA == mem_rsp_dst_ptr))
	  begin
	     r_fwd_srcA_data <= mem_rsp_load_data[`M_WIDTH-1:0];
	  end
	if(r_start_int && t_wr_int_prf && (int_uop.dst != 'd0) && (t_picked_uop.srcB == int_uop.dst))
	  begin
	     r_fwd_srcB_data <= t_result;
	  end
	else if(w_mem_rsp_int_valid && (t_picked_uop.srcB == mem_rsp_dst_ptr))
	  begin
	     r_fwd_srcB_data <= mem_rsp_load_data[`M_WIDTH-1:0];
	  end

	r_fwd_hilo_int <= r_start_int && t_wr_hilo && (t_picked_uop.hilo_src == int_uop.hilo_dst);
	r_fwd_hilo_mul <= t_hilo_prf_ptr_val_out && (t_picked_uop.hilo_src == t_hilo_prf_ptr_out);
	r_fwd_hilo_div <= t_div_complete && (t_picked_uop.hilo_src == t_div_hilo_prf_ptr_out);
	if(r_start_int && t_wr_hilo && (t_picked_uop.hilo_src == int_uop.hilo_dst))
	  begin
	     r_fwd_hilo_data <= t_hilo_result;
	  end
	else if(t_hilo_prf_ptr_val_out && (t_picked_uop.hilo_src == t_hilo_prf_ptr_out))
	  begin
	     r_fwd_hilo_data <= t_mul_result;
	  end
	else if(t_div_complete && (t_picked_uop.hilo_src == t_div_hilo_prf_ptr_out))
	  begin
	     r_fwd_hilo_data <= t_div_result;
	  end
`ifdef SECOND_EXEC_PORT
	/* cheap-ALU producer: a physreg has one producer, so this never races the
	 * main-ALU / load captures above for the same operand */
	r_fwd_int2_mem_srcA <= t_fwd_int2_mem_srcA;
	r_fwd_int2_mem_srcC <= t_fwd_int2_mem_srcC;
	r_fwd_int2_srcA <= w_alu2_wb && (t_picked_uop.srcA == w_alu2_dst);
	r_fwd_int2_srcB <= w_alu2_wb && (t_picked_uop.srcB == w_alu2_dst);
	if(w_alu2_wb && (t_picked_uop.srcA == w_alu2_dst))
	  begin
	     r_fwd_srcA_data <= w_alu2_result;
	  end
	if(w_alu2_wb && (t_picked_uop.srcB == w_alu2_dst))
	  begin
	     r_fwd_srcB_data <= w_alu2_result;
	  end
`endif
     end


`ifdef ENABLE_MIPS4
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_prf_zero <= '1;
	  end
	else
	  begin
	     if(r_start_int && t_wr_int_prf && (int_uop.dst != 'd0))
	       begin
		  r_prf_zero[int_uop.dst] <= (t_result == 'd0);
	       end
`ifdef SECOND_EXEC_PORT
	     if(w_alu2_wb && (w_alu2_dst != 'd0))
	       begin
		  r_prf_zero[w_alu2_dst] <= (w_alu2_result == 'd0);
	       end
`endif
	     if(mem_rsp_dst_valid & ~mem_rsp_fp_dst & (mem_rsp_dst_ptr != 'd0))
	       begin
		  r_prf_zero[mem_rsp_dst_ptr] <= (mem_rsp_load_data == 'd0);
	       end
	  end
     end // always_ff@ (posedge clk)
`endif

`ifdef SECOND_EXEC_PORT
   rf7r3w #(.WIDTH(`M_WIDTH), .LG_DEPTH(`LG_PRF_ENTRIES))
   intprf (.clk(clk),
	   .reset(reset),
	   .rdptr0(t_picked_uop.srcA),
	   .rdptr1(t_picked_uop.srcB),
	   .rdptr2(t_picked_mem_uop.srcA),
	   .rdptr3(t_sd_src),
`ifdef ENABLE_MIPS4
	   .rdptr4(t_picked_mem_uop.srcC),
`else
	   .rdptr4('d0),
`endif
	   .rdptr5(t_picked_uop2.srcA),
	   .rdptr6(t_picked_uop2.srcB),
	   .wrptr0(int_uop.dst),
	   .wrptr1(mem_rsp_dst_ptr),
	   .wrptr2(int_uop2.dst),
	   .wen0(r_start_int && t_wr_int_prf),
	   .wen1(mem_rsp_dst_valid & ~mem_rsp_fp_dst),
	   .wen2(r_start_int2 && t_wr_int_prf2),
	   .wr0(t_result),
	   .wr1(mem_rsp_load_data),
	   .wr2(t_result2),
	   .rd0(w_srcA),
	   .rd1(w_srcB),
	   .rd2(w_mem_srcA),
	   .rd3(w_mem_srcB),
	   .rd4(w_mem_srcC),
	   .rd5(w_srcA2),
	   .rd6(w_srcB2)
	   );
`else
   rf4r2w #(.WIDTH(`M_WIDTH), .LG_DEPTH(`LG_PRF_ENTRIES))
   intprf (.clk(clk),
	   .reset(reset),
	   .rdptr0(t_picked_uop.srcA),
	   .rdptr1(t_picked_uop.srcB),
	   .rdptr2(t_picked_mem_uop.srcA),
	   .rdptr3(t_sd_src),
`ifdef ENABLE_MIPS4
	   .rdptr4(t_picked_mem_uop.srcC),
`else
	   .rdptr4('d0),
`endif
	   .wrptr0(int_uop.dst),
	   .wrptr1(mem_rsp_dst_ptr),
	   .wen0(r_start_int && t_wr_int_prf),
	   .wen1(mem_rsp_dst_valid & ~mem_rsp_fp_dst),
	   .wr0(t_result),
	   .wr1(mem_rsp_load_data),
	   .rd0(w_srcA),
	   .rd1(w_srcB),
	   .rd2(w_mem_srcA),
	   .rd3(w_mem_srcB),
	   .rd4(w_mem_srcC)
	   );
`endif

   

  
   always_ff@(posedge clk)
     begin
	r_src_hilo <= r_hilo_prf[t_picked_uop.hilo_src];
	
`ifdef VERILATOR
	/* checkpoint resume: HI/LO live in phys entry 0 (the HI/LO RATs reset to 0) */
	if(reset && (have_checkpoint() != 0))
	  begin
	     r_hilo_prf[0] <= {loadhilo(1), loadhilo(0)};
	  end
	else
`endif
	if(r_start_int && t_wr_hilo)
	  begin
	     r_hilo_prf[int_uop.hilo_dst] <= t_hilo_result;
	  end
	else if(t_hilo_prf_ptr_val_out)
	  begin
	     r_hilo_prf[t_hilo_prf_ptr_out] <= t_mul_result;
	  end
	else if(t_div_complete)
	  begin
	     r_hilo_prf[t_div_hilo_prf_ptr_out] <= t_div_result;
	  end	     
     end // always_ff@ (posedge clk)

   
   
   always_comb
     begin
	n_wr_pc_idx = r_wr_pc_idx;
	n_rd_pc_idx = r_rd_pc_idx;
	/* r_start_int-gated: int_uop is a sticky register, so an ungated push fires
	 * the reg7 putchar EVERY idle cycle the mtc0 lingers (~10x when the scheduler
	 * is slow to refill) -> repeated console chars.  Same sticky-int_uop class as
	 * the TLB-spray/ERET gates (070c810); this one was missed. */
	t_push_putchar = w_cp0_wr & (w_cp0_wr_reg == 'd7);
	if(t_push_putchar)
	  begin
	     n_wr_pc_idx = r_wr_pc_idx + 'd1;
	  end
	if(putchar_fifo_pop)
	  begin
	     n_rd_pc_idx = r_rd_pc_idx + 'd1;
	  end
     end // always_comb

   always_ff@(posedge clk)
     begin
	r_wr_pc_idx <= reset ? 'd0 : n_wr_pc_idx;
	r_rd_pc_idx <= reset ? 'd0 : n_rd_pc_idx;
     end

   always_ff@(posedge clk)
     begin
	if(t_push_putchar)
	  begin
	     r_pc_buf[r_wr_pc_idx[2:0]] <= w_cp0_wr_data[7:0];
	  end
     end
   
   always_ff@(posedge clk)
     begin
	if(r_start_int & t_wr_cpr0)
	  begin
	     r_cp0_stage_data[int_uop.rob_ptr] <= t_srcA;
	     r_cp0_stage_reg[int_uop.rob_ptr] <= int_uop.dst[4:0];
	     r_cp0_stage_64[int_uop.rob_ptr] <= t_wr_cpr0_64;
	  end
     end

   always_ff@(posedge clk)
     begin
	r_cp0_commit_seq <= reset ? 'd0 : (r_cp0_commit_seq + (retire_cp0_valid ? 'd1 : 'd0));
     end

   assign putchar_fifo_out = r_pc_buf[r_rd_pc_idx[2:0]];
   assign putchar_fifo_empty = r_wr_pc_idx == r_rd_pc_idx;
   wire w_putchar_fifo_full = (r_wr_pc_idx[2:0] == r_rd_pc_idx[2:0]) & (r_wr_pc_idx[3] != r_rd_pc_idx[3]);
   assign putchar_fifo_wptr = r_wr_pc_idx;
   assign putchar_fifo_rptr = r_rd_pc_idx;

   logic [7:0]  r_entryhi_asid, n_entryhi_asid;
   logic [`ENTRYLO_PFN_WIDTH-1:0] n_entrylo0_pfn, r_entrylo0_pfn;
   logic [2:0]  n_entrylo0_c, r_entrylo0_c;
   logic n_entrylo0_d, r_entrylo0_d;
   logic n_entrylo0_v, r_entrylo0_v;
   logic n_entrylo0_g, r_entrylo0_g;
   
   logic [`ENTRYLO_PFN_WIDTH-1:0] n_entrylo1_pfn, r_entrylo1_pfn;
   logic [2:0]  n_entrylo1_c, r_entrylo1_c;
   logic n_entrylo1_d, r_entrylo1_d;
   logic n_entrylo1_v, r_entrylo1_v;
   logic n_entrylo1_g, r_entrylo1_g;
   /* EntryLo0/1 as CP0 reads them: dmfc0 the 64-bit register, mfc0 its low word */
   wire [63:0] w_entrylo0_64 = {{(64-`ENTRYLO_PFN_WIDTH-6){1'b0}}, r_entrylo0_pfn, r_entrylo0_c,
				r_entrylo0_d, r_entrylo0_v, r_entrylo0_g};
   wire [63:0] w_entrylo1_64 = {{(64-`ENTRYLO_PFN_WIDTH-6){1'b0}}, r_entrylo1_pfn, r_entrylo1_c,
				r_entrylo1_d, r_entrylo1_v, r_entrylo1_g};

   logic [8:0]  r_ptebase, n_ptebase;
   /* XContext = {PTEBase[63:SEGBITS-7], R[SEGBITS-8:SEGBITS-9], BadVPN2[SEGBITS-10:4], 0000}:
    * R4400 [63:33]/[32:31]/[30:4], R10000 [63:37]/[36:35]/[34:4] */
   logic [63:`SEGBITS-7] r_xptebase, n_xptebase;
   logic [`VPN2_WIDTH-1:0] r_badvpn2, n_badvpn2;
      
   logic [11:0]	n_pagemask, r_pagemask;
   
   assign asid = r_entryhi_asid;
   
   /* interrupt enable */
   logic r_sr_ie, n_sr_ie;
   /* interrupt mask IM[7:0] = SR[15:8] */
   logic [7:0] r_sr_im, n_sr_im;
   /* exception level */
   logic r_sr_exl, n_sr_exl;
   /* error level */

   /* FP control/status register FCR31 (FCSR). No FP arithmetic is implemented,
    * so this is a plain holding register: ctc1 writes it, cfc1 reads it. */
   
   logic	r_toggle, n_toggle;
   
   /* CP0 register 9: Count (free-running, increments each cycle) */
   logic [31:0] r_count, n_count;
   /* CP0 register 11: Compare (timer fires when Count == Compare) */
   logic [31:0] r_compare, n_compare;
   /* WatchLo/WatchHi (CP0 r18/r19): functional register interface only —
    * store/read-back, no watch-match hardware, no Watch (ExcCode 23) delivery. */
   logic [31:0] r_watchlo, n_watchlo, r_watchhi, n_watchhi;
   /* LLAddr/TagLo/TagHi (CP0 r17/r28/r29): store/read-back only (LL does not set LLAddr, the
    * index tag CACHE ops do not use TagLo/TagHi).  Windows NT's general exception handler
    * keeps k1 in LLAddr and a nested-TLB-miss flag in TagLo; with nothing behind them they
    * read Status and NT bugchecked (IRQL_NOT_LESS_OR_EQUAL on the Status value). */
   logic [31:0] r_lladdr, n_lladdr, r_taglo, n_taglo, r_taghi, n_taghi;
   /* timer interrupt pending: set when Count==Compare, cleared by MTC0 Compare */
   logic        r_timer_ip, n_timer_ip;
`ifdef TIMER_ACCEL
   /* sim-only exception-frequency crank: a free-running counter that injects an
    * EXTRA timer IRQ every `TIMER_ACCEL_PERIOD cycles, ON TOP of the calibrated
    * timer -- calibration-immune way to multiply interrupt boundaries to hunt the
    * "corrupt after an interrupt" bug in Verilator. NOT for synth. */
   logic [31:0] r_irq_accel, n_irq_accel;
`endif
   /* kernel - 00, supervisor - 01, user - 10 */
   logic [1:0] r_sr_ksu, n_sr_ksu;
   /* 64b user */
   logic       r_sr_ux, n_sr_ux;
   /* 64b supervisor */
   logic       r_sr_sx, n_sr_sx;
   /* 64b kernel */
   logic       r_sr_kx, n_sr_kx;
   /* coprocessor-0 usable (Status[28]). NOT enforced (no CpU exception modeled),
    * but stored+reported because the kernel uses CU0 as its from-user/from-kernel
    * indicator in the exception entry (handle_int "sll k0,3; bltz" extracts CU0:
    * kernel runs CU0=1, userspace CU0=0). Hardcoding it to 1 made every userspace
    * interrupt look "from kernel" -> handle_int skipped the kernel-stack switch and
    * used the user gp(=0) -> ld 32(gp) faulted on 0x20 -> TLB-refill livelock. */
   logic       r_sr_cu0, n_sr_cu0;
   /* coprocessor-1 usable (Status[29] = ST0_CU1). R/W: the kernel toggles it for
    * lazy-FPU context switching; a CP1 op with CU1=0 raises CpU (CE=1, in decode). */
   logic       r_sr_cu1, n_sr_cu1;
   /* FP register mode (Status[26] = FR). R/W: FR=1 = 32x64b regs (n32/n64);
    * FR=0 = 16 even/odd 32b pairs (o32). FR=0 arith on an odd reg -> RI (decode). */
   logic       r_sr_fr, n_sr_fr;
   /* exception vector */
   logic       r_sr_bev, n_sr_bev;
   /* tlb shutdown */
   logic       r_sr_ts, n_sr_ts;
   /* wired and random */
   /* 6-bit Random reset/wrap value (unsized `N_TLB_ENTRIES-1 trips WIDTH at 64) */
   localparam [5:0] RANDOM_MAX = 6'(`N_TLB_ENTRIES-1);
   
   logic       r_index_probe_failed, n_index_probe_failed;
   tlb_stored_t r_tlb_entry;   /* TLBR read-back: stored type (no entry field) */
`ifdef ENABLE_R10000
   /* the EntryLo PFN bits the translating TLBs do not store (ENTRYLO_PFN_WIDTH above
    * TLB_PFN_WIDTH), kept beside the shadow so tlbr returns what was written */
   localparam SHADOW_PFN_HI = `ENTRYLO_PFN_WIDTH - `TLB_PFN_WIDTH;
   logic [SHADOW_PFN_HI-1:0] r_shadow_pfn0_hi[`N_TLB_ENTRIES-1:0], r_shadow_pfn1_hi[`N_TLB_ENTRIES-1:0];
   logic [SHADOW_PFN_HI-1:0] r_tlb_entry_pfn0_hi, r_tlb_entry_pfn1_hi;
`endif
   
   
   assign exec_epc = r_epc;
   assign sr_bev = r_sr_bev;
   assign sr_exl = r_sr_exl;
   

   logic		r_exc_in_ds, n_exc_in_ds;
   logic [4:0]		r_cause, n_cause;
   logic [1:0]		r_ce, n_ce;   /* Cause.CE (coprocessor # for a CpU) */
   logic		r_ip1, r_ip0, n_ip1, n_ip0;

   always_comb
     begin
	n_exc_in_ds = r_exc_in_ds;
	n_cause = r_cause;
	n_ce = r_ce;
	n_ip0 = r_ip0;
	n_ip1 = r_ip1;

	if(core_wr_cause)
	  begin
	     n_cause = core_cause;                /* ExcCode always updates (handler needs it) */
	     n_ce = core_ce;                      /* CE = coprocessor # (1 for CP1 CpU, else 0) */
	     /* Cause.BD accompanies EPC: only update when not already in an exception
	      * (EXL==0), so a nested exception preserves the original BD.  EPC itself
	      * is gated the same way at the n_epc mux (r_sr_exl==0). */
	     if(r_sr_exl == 1'b0)
	       begin
		  n_exc_in_ds = exc_in_delay;
	       end
	  end // if (core_wr_cause)
	else if(w_cp0_wr & w_cp0_wr_reg == 'd13)
	  begin
	     n_ip0 = w_cp0_wr_data[8];
	     n_ip1 = w_cp0_wr_data[9];	     
	  end
     end

   always_comb
     begin
	n_badvaddr = r_badvaddr;
	if(core_wr_badvaddr)
	  begin
	     n_badvaddr = core_badvaddr;
	  end
     end
   
   always_comb
     begin
	n_epc = r_epc;
	if(w_cp0_wr & w_cp0_wr_reg == 'd14)
	  begin
	     n_epc = w_cp0_wr_data;
	  end
	else if(core_wr_epc & (r_sr_exl == 1'b0))
	  begin
	     n_epc = core_epc;
	  end
     end // always_comb
   
   
`ifdef EPC_TRACE
   always_ff@(posedge clk)
     if(!reset && (n_epc != r_epc))
       $display("[epc] %x -> %x  r_sr_exl=%b cwr_epc=%b mtc0epc=%b cwr_cause=%b srcA=%x",
		r_epc[31:0], n_epc[31:0], r_sr_exl, core_wr_epc,
		(w_cp0_wr & (w_cp0_wr_reg=='d14)), core_wr_cause, w_cp0_wr_data[31:0]);
`endif
   always_ff@(posedge clk)
     begin
`ifdef VERILATOR
	if(reset && (have_checkpoint() != 0)) begin : ckpt_cp0a
	   logic [31:0] c13, c5;
	   logic [63:0] c10, c4, c20, c2, c3;   /* EntryLo: the full ENTRYLO_PFN_WIDTH */
	   c13 = loadcp0(13); c2 = loadcp0_64(2); c3 = loadcp0_64(3); c5 = loadcp0(5);
	   c10 = loadcp0_64(10); c4 = loadcp0_64(4); c20 = loadcp0_64(20);
	   r_epc      <= loadcp0_64(14);
	   r_badvaddr <= loadcp0_64(8);
	   r_cause    <= c13[6:2];   r_ce <= c13[29:28];
	   r_ip0      <= c13[8];     r_ip1 <= c13[9];   r_exc_in_ds <= c13[31];
	   r_entryhi_asid <= c10[7:0]; r_entryhi_r <= c10[63:62]; r_entryhi_vpn2 <= c10[`SEGBITS-1:13];
	   r_pagemask <= c5[24:13];
	   r_entrylo0_g <= c2[0]; r_entrylo0_v <= c2[1]; r_entrylo0_d <= c2[2];
	   r_entrylo0_c <= c2[5:3]; r_entrylo0_pfn <= c2[(`ENTRYLO_PFN_WIDTH+5):6];
	   r_entrylo1_g <= c3[0]; r_entrylo1_v <= c3[1]; r_entrylo1_d <= c3[2];
	   r_entrylo1_c <= c3[5:3]; r_entrylo1_pfn <= c3[(`ENTRYLO_PFN_WIDTH+5):6];
	   r_ptebase  <= c4[31:23]; r_xptebase <= c20[63:`SEGBITS-7]; r_badvpn2 <= 'd0;
	end
	else begin
`endif
	r_epc <= reset ? 'd0 : n_epc;
	r_badvaddr <= reset ? 'd0 : n_badvaddr;
	r_cause <= reset ? 'd0 : n_cause;
	r_ce <= reset ? 2'd0 : n_ce;
	r_ip0 <= reset ? 1'b0 : n_ip0;
	r_ip1 <= reset ? 1'b0 : n_ip1;
	r_exc_in_ds <= reset ? 1'b0 : n_exc_in_ds;
	r_entryhi_asid <= reset ? 'd0 : n_entryhi_asid;
	r_entryhi_r    <= reset ? 'd0 : n_entryhi_r;
	r_entryhi_vpn2 <= reset ? 'd0 : n_entryhi_vpn2;
	r_pagemask <= reset ? 'd0 : n_pagemask;
	r_entrylo0_pfn <= reset ? 'd0 : n_entrylo0_pfn;
	r_entrylo0_c <= reset ? 'd0 : n_entrylo0_c;
	r_entrylo0_d <= reset ? 'd0 : n_entrylo0_d;
	r_entrylo0_v <= reset ? 'd0 : n_entrylo0_v;
	r_entrylo0_g <= reset ? 'd0 : n_entrylo0_g;
	r_entrylo1_pfn <= reset ? 'd0 : n_entrylo1_pfn;
	r_entrylo1_c <= reset ? 'd0 : n_entrylo1_c;
	r_entrylo1_d <= reset ? 'd0 : n_entrylo1_d;
	r_entrylo1_v <= reset ? 'd0 : n_entrylo1_v;
	r_entrylo1_g <= reset ? 'd0 : n_entrylo1_g;
	r_ptebase <= reset ? 'd0 : n_ptebase;
	r_xptebase <= reset ? 'd0 : n_xptebase;
	r_badvpn2 <= reset ? 'd0 : n_badvpn2;
`ifdef VERILATOR
	end // else: !if(reset && have_checkpoint)
`endif
     end // always_ff@ (posedge clk)

   

   always_comb
     begin
	tlb_entry_out_valid = r_tlb_entry_out_valid;
	tlb_entry_out.entry = r_tlb_index;
	tlb_entry_out.pfn0 = r_entrylo0_pfn[`PFN_WIDTH-1:0];
	tlb_entry_out.pfn1 = r_entrylo1_pfn[`PFN_WIDTH-1:0];
	tlb_entry_out.pagemask = r_pagemask;
	tlb_entry_out.asid = r_entryhi_asid;
	tlb_entry_out.r = r_entryhi_r;
	tlb_entry_out.vpn = r_entryhi_vpn2;
	
	tlb_entry_out.c0 = r_entrylo0_c;
	tlb_entry_out.c1 = r_entrylo1_c;
	tlb_entry_out.v0 = r_entrylo0_v;
	tlb_entry_out.v1 = r_entrylo1_v;	
	tlb_entry_out.d0 = r_entrylo0_d;
	tlb_entry_out.d1 = r_entrylo1_d;
	tlb_entry_out.g0 = r_entrylo0_g;
	tlb_entry_out.g1 = r_entrylo1_g;			
     end

   always_ff@(posedge clk)
     begin
	r_tlb_entry <= r_shadow_tlb[r_index];
`ifdef ENABLE_R10000
	r_tlb_entry_pfn0_hi <= r_shadow_pfn0_hi[r_index];
	r_tlb_entry_pfn1_hi <= r_shadow_pfn1_hi[r_index];
`endif
	if(r_tlb_entry_out_valid)
	  begin
`ifdef ENABLE_R10000
	     r_shadow_pfn0_hi[r_tlb_index] <= r_entrylo0_pfn[`ENTRYLO_PFN_WIDTH-1:`TLB_PFN_WIDTH];
	     r_shadow_pfn1_hi[r_tlb_index] <= r_entrylo1_pfn[`ENTRYLO_PFN_WIDTH-1:`TLB_PFN_WIDTH];
`endif
	     /* copy the stored fields (everything except the entry write-index) */
	     r_shadow_tlb[r_tlb_index].pagemask <= tlb_entry_out.pagemask;
	     r_shadow_tlb[r_tlb_index].asid     <= tlb_entry_out.asid;
	     r_shadow_tlb[r_tlb_index].r        <= tlb_entry_out.r;
	     r_shadow_tlb[r_tlb_index].vpn      <= tlb_entry_out.vpn;
	     r_shadow_tlb[r_tlb_index].pfn0     <= tlb_entry_out.pfn0[`TLB_PFN_WIDTH-1:0];
	     r_shadow_tlb[r_tlb_index].d0       <= tlb_entry_out.d0;
	     r_shadow_tlb[r_tlb_index].v0       <= tlb_entry_out.v0;
	     r_shadow_tlb[r_tlb_index].g0       <= tlb_entry_out.g0;
	     r_shadow_tlb[r_tlb_index].c0       <= tlb_entry_out.c0;
	     r_shadow_tlb[r_tlb_index].pfn1     <= tlb_entry_out.pfn1[`TLB_PFN_WIDTH-1:0];
	     r_shadow_tlb[r_tlb_index].d1       <= tlb_entry_out.d1;
	     r_shadow_tlb[r_tlb_index].v1       <= tlb_entry_out.v1;
	     r_shadow_tlb[r_tlb_index].g1       <= tlb_entry_out.g1;
	     r_shadow_tlb[r_tlb_index].c1       <= tlb_entry_out.c1;
`ifdef DUMP_TLB_WRITES
	     if(r_tlb_index == 6'd0)
	       $display("[idx0-wr t=%0t] r=%0d vpn=%h pfn0=%h v0=%b pfn1=%h v1=%b",
	                $time, tlb_entry_out.r, tlb_entry_out.vpn, tlb_entry_out.pfn0, tlb_entry_out.v0, tlb_entry_out.pfn1, tlb_entry_out.v1);
`endif
	  end
     end

   always_comb
     begin
	n_index = r_index;
	n_index_probe_failed = r_index_probe_failed;
	if(core_wr_tlbp)
	  begin
	     n_index_probe_failed = (core_tlbp_hit==1'b0);
	     n_index = core_tlbp_index;
	  end
	else if(w_cp0_wr & w_cp0_wr_reg == 'd0)
	  begin
	     n_index = w_cp0_wr_data[5:0];
	     n_index_probe_failed = w_cp0_wr_data[31];
	  end
     end

   always_ff@(posedge clk)
     begin
	r_index <= reset ? 'd0 : n_index;
	r_index_probe_failed <= reset ? 1'b0 : n_index_probe_failed;
     end
   
   always_comb
     begin
	n_entrylo0_pfn = r_entrylo0_pfn;
	n_entrylo0_c = r_entrylo0_c;
	n_entrylo0_d = r_entrylo0_d;
	n_entrylo0_v = r_entrylo0_v;
	n_entrylo0_g = r_entrylo0_g;
	if(r_tlbr)
	  begin
	     n_entrylo0_g = r_tlb_entry.g0;
	     n_entrylo0_v = r_tlb_entry.v0;
	     n_entrylo0_d = r_tlb_entry.d0;
	     n_entrylo0_c = r_tlb_entry.c0;	     
`ifdef ENABLE_R10000
	     n_entrylo0_pfn = {r_tlb_entry_pfn0_hi, r_tlb_entry.pfn0};
`else
	     n_entrylo0_pfn = {{(`PFN_WIDTH-`TLB_PFN_WIDTH){1'b0}}, r_tlb_entry.pfn0};
`endif	     
	  end
	else if(w_cp0_wr & w_cp0_wr_reg == 'd2)
	  begin
	     n_entrylo0_g = w_cp0_wr_data[0];
	     n_entrylo0_v = w_cp0_wr_data[1];
	     n_entrylo0_d = w_cp0_wr_data[2];
	     n_entrylo0_c = w_cp0_wr_data[5:3];
	     /* PFN = PA[PA_WIDTH-1:12] = EntryLo[PFN_WIDTH+5:6]; PA bits beyond
	      * PA_WIDTH (a 64b write past the 36-bit PA) are dropped (real 36-bit HW). */
	     n_entrylo0_pfn = w_cp0_wr_data[(`ENTRYLO_PFN_WIDTH+5):6];
	  end
     end

   always_comb
     begin
	n_entrylo1_pfn = r_entrylo1_pfn;
	n_entrylo1_c = r_entrylo1_c;
	n_entrylo1_d = r_entrylo1_d;
	n_entrylo1_v = r_entrylo1_v;
	n_entrylo1_g = r_entrylo1_g;
	if(r_tlbr)
	  begin
	     n_entrylo1_g = r_tlb_entry.g1;
	     n_entrylo1_v = r_tlb_entry.v1;
	     n_entrylo1_d = r_tlb_entry.d1;
	     n_entrylo1_c = r_tlb_entry.c1;	     
`ifdef ENABLE_R10000
	     n_entrylo1_pfn = {r_tlb_entry_pfn1_hi, r_tlb_entry.pfn1};
`else
	     n_entrylo1_pfn = {{(`PFN_WIDTH-`TLB_PFN_WIDTH){1'b0}}, r_tlb_entry.pfn1};
`endif	     
	  end	
	else if(w_cp0_wr & w_cp0_wr_reg == 'd3)
	  begin
	     n_entrylo1_g = w_cp0_wr_data[0];
	     n_entrylo1_v = w_cp0_wr_data[1];
	     n_entrylo1_d = w_cp0_wr_data[2];
	     n_entrylo1_c = w_cp0_wr_data[5:3];
	     n_entrylo1_pfn = w_cp0_wr_data[(`ENTRYLO_PFN_WIDTH+5):6];
	  end
     end

   always_comb
     begin
	n_badvpn2 = r_badvpn2;
	n_ptebase = r_ptebase;
	n_xptebase = r_xptebase;
	if(w_cp0_wr & w_cp0_wr_reg == 'd4)
	  begin
	     n_ptebase = w_cp0_wr_data[31:23];
	  end
	else if(w_cp0_wr & w_cp0_wr_64 & w_cp0_wr_reg == 'd20)
	  begin
	     n_xptebase = w_cp0_wr_data[63:`SEGBITS-7];
	  end
	if(save_to_tlb_regs)
	  begin
	     n_badvpn2 = core_badvaddr[`SEGBITS-1:13];
	  end
     end
   
   
   always_comb
     begin
	n_pagemask = r_pagemask;
	if(r_tlbr)
	  begin
	     n_pagemask = r_tlb_entry.pagemask;
	  end
	else if(w_cp0_wr & w_cp0_wr_reg == 'd5)
	  begin
	     n_pagemask = w_cp0_wr_data[24:13];
	  end
     end
   
   always_comb
     begin
	n_entryhi_asid = r_entryhi_asid;
	n_entryhi_r    = r_entryhi_r;
	n_entryhi_vpn2 = r_entryhi_vpn2;
	if(r_tlbr)
	  begin
	     n_entryhi_asid = r_tlb_entry.asid;
	     n_entryhi_r    = r_tlb_entry.r;
	     n_entryhi_vpn2 = r_tlb_entry.vpn;
	  end
	else if(save_to_tlb_regs)
	  begin
	     n_entryhi_r    = core_badvaddr[63:62];
	     n_entryhi_vpn2 = core_badvaddr[`SEGBITS-1:13];
	  end
	else if(w_cp0_wr & w_cp0_wr_reg == 'd10)
	  begin
	     n_entryhi_asid = w_cp0_wr_data[7:0];
	     /* Take the full VPN2 (va[39:13]) + region R (va[63:62]) from the
	      * sign-extended GPR for BOTH mtc0 and dmtc0.  The GPR already holds
	      * the full sign-extended VA, so a 32-bit mtc0 of a high kseg2/ckseg
	      * value (e.g. 0xffffffffffffa000) correctly yields R=11/VPN2[39:32]=ff
	      * -- needed so the 64b-mode TLB match (tlb.sv) hits entries written
	      * via mtc0 (IRIX tlbwired, etc.).  Zero-extending here was the companion
	      * workaround to the old low-19 loose match. In 32-bit addressing the
	      * TLB match ignores R/upper-VPN, so the extra stored bits are benign. */
	     n_entryhi_r    = w_cp0_wr_data[63:62];
	     n_entryhi_vpn2 = w_cp0_wr_data[`SEGBITS-1:13];
	  end
     end

`ifdef VERILATOR
   always_comb
     begin
	if(save_to_tlb_regs & (w_cp0_wr & w_cp0_wr_reg == 'd10))
	  begin
	     $display("attempting save to tlb regs through a fault and commit an EntryHi write in the same cycle");
	     $stop();
	  end
     end
`endif

   always_comb
     begin
	n_sr_ie = r_sr_ie;
	n_sr_exl = r_sr_exl;
	n_sr_erl = r_sr_erl;
	n_sr_ksu = r_sr_ksu;
	n_sr_ux = r_sr_ux;
	n_sr_sx = r_sr_sx;
	n_sr_kx = r_sr_kx;
	n_sr_cu0 = r_sr_cu0;
	n_sr_cu1 = r_sr_cu1;
	n_sr_fr = r_sr_fr;
	n_sr_bev = r_sr_bev;
	n_sr_ts = r_sr_ts;
	n_sr_im = r_sr_im;
	n_toggle = !r_toggle;
	/* Count increments every other cycle */
	/* single-step mode: tie Count to RETIREMENT (per retired insn) so the timer
	 * lands at the same instruction as free-run -- else Count free-runs per-cycle
	 * and races ahead during the step freeze (distorts timer-driven bugs). */
`ifdef INSN_PACED_COUNT
	/* co-sim only: force Count = retired-instruction count so the RTL's timer matches
	 * the interpreter's insn-paced Count -> CPU-freq calibration / delays / interrupt
	 * timing align for the retired-PC co-sim diff.  NEVER for silicon (real R4000 Count
	 * is cycle-paced; this is +define+INSN_PACED_COUNT in the henry co-sim build only). */
	n_count = retire_two ? (r_count + 32'd2) : (retire ? (r_count + 32'd1) : r_count);
`else
	n_count = single_step ? (retire_two ? (r_count + 32'd2) : (retire ? (r_count + 32'd1) : r_count))
	                      : (r_toggle ? (r_count + 32'd1) : r_count);
`endif
	n_compare = r_compare;
	n_watchlo = r_watchlo;
	n_watchhi = r_watchhi;
	n_lladdr = r_lladdr;
	n_taglo = r_taglo;
	n_taghi = r_taghi;
	/* CTC1: write FCSR (FCR31).  CTC1 serializes, so it never coincides with
	 * a retiring FP op's Cause/Flags update (core_fcsr_we). */
	n_fcsr = r_fcsr;
	if(r_start_int & t_wr_fcsr)
	  n_fcsr = t_srcA[31:0] & ~FCC_MASK;   /* FCC lives in r_fcr_prf */
	else if(core_fcsr_we)
	  begin
	     n_fcsr[17:12] = core_fcsr_cause6;          /* Cause = this op's exceptions */
	     n_fcsr[6:2]   = r_fcsr[6:2] | core_fcsr_flags5; /* Flags accumulate (0 on trap) */
	  end
	/* Timer IP: set when Count wraps to Compare, cleared by MTC0 Compare.
	 * A dual retire advances Count by TWO wherever Count is RETIREMENT-paced -- the
	 * insn-paced co-sim build above, and single_step mode on silicon -- so a plain
	 * equality match silently SKIPS any Compare that lands on the value the pair
	 * stepped over.  The tick is then lost until Count wraps 2^32 (~4.3e9), leaving
	 * the kernel in its idle loop with nothing left to wake it (this wedged the henny
	 * IRIX co-sim in idler/local_idle).  Match the stepped-over value too.  Free-run
	 * silicon paces Count by 1 every other cycle and cannot skip, so the extra term is
	 * gated off there and the synthesized free-run logic is unchanged. */
`ifdef INSN_PACED_COUNT
	n_timer_ip = r_timer_ip | (n_count == r_compare)
		     | (retire_two & ((r_count + 32'd1) == r_compare));
`else
	n_timer_ip = r_timer_ip | (n_count == r_compare)
		     | (single_step & retire_two & ((r_count + 32'd1) == r_compare));
`endif
`ifdef TIMER_ACCEL
	n_irq_accel = (r_irq_accel == 32'd0) ? `TIMER_ACCEL_PERIOD : (r_irq_accel - 32'd1);
	if(r_irq_accel == 32'd0)
	  n_timer_ip = n_timer_ip | 1'b1;   /* inject an extra timer IRQ */
`endif

	if(w_cp0_wr & w_cp0_wr_reg == 'd12)
	  begin
	     n_sr_ie = w_cp0_wr_data[0];
	     n_sr_exl = w_cp0_wr_data[1];
	     n_sr_erl = w_cp0_wr_data[2];
	     n_sr_ksu = w_cp0_wr_data[4:3];
	     n_sr_ux = w_cp0_wr_data[5];
	     n_sr_sx = w_cp0_wr_data[6];
	     n_sr_kx = w_cp0_wr_data[7];
	     n_sr_cu0 = w_cp0_wr_data[28];
	     n_sr_cu1 = w_cp0_wr_data[29];
	     n_sr_fr  = w_cp0_wr_data[26];
	     n_sr_bev = w_cp0_wr_data[22];
	     n_sr_ts = w_cp0_wr_data[21];
	     n_sr_im = w_cp0_wr_data[15:8];
	  end
	/* MTC0 reg 9: write Count */
	if(w_cp0_wr & w_cp0_wr_reg == 'd9)
	  begin
	     n_count = w_cp0_wr_data[31:0];
	  end
	/* MTC0 reg 18/19: WatchLo/WatchHi — functional register only (no watch hw) */
	if(w_cp0_wr & w_cp0_wr_reg == 'd18)
	  n_watchlo = w_cp0_wr_data[31:0];
	if(w_cp0_wr & w_cp0_wr_reg == 'd19)
	  n_watchhi = w_cp0_wr_data[31:0];
	/* MTC0 reg 17/28/29: LLAddr/TagLo/TagHi -- functional registers only */
	if(w_cp0_wr & w_cp0_wr_reg == 'd17)
	  begin
	     n_lladdr = w_cp0_wr_data[31:0];
	  end
	if(w_cp0_wr & w_cp0_wr_reg == 'd28)
	  begin
	     n_taglo = w_cp0_wr_data[31:0];
	  end
	if(w_cp0_wr & w_cp0_wr_reg == 'd29)
	  begin
	     n_taghi = w_cp0_wr_data[31:0];
	  end
	/* MTC0 reg 11: write Compare and clear timer IP */
	if(w_cp0_wr & w_cp0_wr_reg == 'd11)
	  begin
	     n_compare = w_cp0_wr_data[31:0];
	     n_timer_ip = 1'b0;
`ifdef TIMER_RARE
	     /* CO-SIM ONLY (never silicon): stretch the LARGE periodic scheduler tick by
	      * the TIMER_RARE fold so timer-driven context switches -- the checker's main
	      * divergence points -- become rare, letting the lockstep checker run far past
	      * the ~62M scheduler wall.  Leave short calibration intervals (get_r4k_counter
	      * ~4096) untouched so IRIX still boots. */
	     if((w_cp0_wr_data[31:0] - r_count) > 32'd100000)
	       begin
		  n_compare = r_count + ((w_cp0_wr_data[31:0] - r_count) * `TIMER_RARE);
	       end
`endif
	  end
	else if(core_wr_cause)
	  begin
	     /* normal exception entry sets EXL (not ERL); ERL is reserved
	      * for reset/NMI/cache-error. */
	     n_sr_exl = 1'b1;
	  end
	else if(r_start_int & t_eret)
	  begin
	     /* ERET: ERL takes precedence over EXL.  r_start_int-gated like the
	      * CP0 writes above: t_eret comes from the sticky int_uop case, so
	      * ungated it lingers ~15 idle cycles and re-clears EXL right after
	      * a new exception sets it (EPC overwritten -> eret-to-vector wedge). */
	     if(r_sr_erl)
	       n_sr_erl = 1'b0;
	     else
	       n_sr_exl = 1'b0;
	  end
     end // always_comb

   always@(posedge clk)
     begin
`ifdef VERILATOR
	if(reset && (have_checkpoint() != 0)) begin : ckpt_status
	   logic [31:0] s12, c6, c1;
	   s12 = loadcp0(12);  c6 = loadcp0(6);  c1 = loadcp0(1);
	   r_sr_ie  <= s12[0];   r_sr_exl <= s12[1];  r_sr_erl <= s12[2];
	   r_sr_ksu <= s12[4:3]; r_sr_ux  <= s12[5];  r_sr_sx  <= s12[6];  r_sr_kx <= s12[7];
	   r_sr_cu0 <= s12[28];  r_sr_cu1 <= s12[29]; r_sr_fr  <= s12[26]; r_sr_bev <= s12[22];
	   r_sr_ts  <= s12[21];  r_sr_im  <= s12[15:8];
	   r_wired   <= c6[5:0];     r_random <= c1[5:0];     r_count <= loadcp0(9);  r_toggle <= 1'b0;
	   r_compare <= loadcp0(11); r_fcsr   <= loadfcsr() & ~FCC_MASK;
	   r_watchlo <= loadcp0(18); r_watchhi<= loadcp0(19); r_timer_ip <= 1'b0;
	   r_lladdr <= loadcp0(17); r_taglo <= loadcp0(28); r_taghi <= loadcp0(29);
	end
	else begin
`endif
	r_sr_ie <= reset ? 'd0 : n_sr_ie;
	r_sr_exl <= reset ? 'd0 : n_sr_exl;
	r_sr_erl <= reset ? 1'b1 : n_sr_erl;
	r_sr_ksu <= reset ? 'd0 : n_sr_ksu;
	r_sr_ux <= reset ? 'd0 : n_sr_ux;
	r_sr_sx <= reset ? 'd0 : n_sr_sx;
	r_sr_kx <= reset ? 'd0 : n_sr_kx;
	r_sr_cu0 <= reset ? 1'b1 : n_sr_cu0;
	r_sr_cu1 <= reset ? 1'b0 : n_sr_cu1;
	/* FR resets to 1 (n32/n64 default; the kernel sets FR=0 per o32 process). */
	r_sr_fr  <= reset ? 1'b1 : n_sr_fr;
	r_sr_bev <= reset ? 1'b1 : n_sr_bev;
	r_sr_ts <= reset ? 1'b0 : n_sr_ts;
	r_sr_im <= reset ? 8'd0 : n_sr_im;
	r_wired <= reset ? 'd0 :  n_wired;
	r_random <= reset ? RANDOM_MAX : n_random;
	r_count  <= reset ? 32'd0 : n_count;
	r_toggle <= reset ? 1'b0 : n_toggle;
	
	r_compare <= reset ? 32'd0 : n_compare;
	r_fcsr <= reset ? 32'd0 : n_fcsr;
	r_watchlo <= reset ? 32'd0 : n_watchlo;
	r_watchhi <= reset ? 32'd0 : n_watchhi;
	r_lladdr <= reset ? 32'd0 : n_lladdr;
	r_taglo <= reset ? 32'd0 : n_taglo;
	r_taghi <= reset ? 32'd0 : n_taghi;
	r_timer_ip <= reset ? 1'b0 : n_timer_ip;
`ifdef TIMER_ACCEL
	r_irq_accel <= reset ? `TIMER_ACCEL_PERIOD : n_irq_accel;
`endif
`ifdef VERILATOR
	end // else: !if(reset && have_checkpoint)
`endif
     end

   assign cu1 = r_sr_cu1;
   assign fr  = r_sr_fr;
   assign in_kernel_mode = (r_sr_ksu=='d0) | r_sr_exl | r_sr_erl;
   assign in_supervisor_mode = (r_sr_ksu=='d1) & (r_sr_exl==1'b0) & (r_sr_erl==1'b0);
   assign in_user_mode = (r_sr_ksu=='d2) & (r_sr_exl==1'b0) & (r_sr_erl==1'b0);

   assign in_64b_user_mode = (in_user_mode) & r_sr_ux;
   assign in_64b_kernel_mode = in_kernel_mode & r_sr_kx;
   assign in_64b_supervisor_mode = in_supervisor_mode & r_sr_sx;

   /* IP[7] = timer; others not yet wired */
   logic r_ip6, r_ip5, r_ip4, r_ip3, r_ip2;

   
   always_ff@(posedge clk)
     begin
	r_ip6 <= reset ? 1'b0 : ip6;
	r_ip5 <= reset ? 1'b0 : ip5;
	r_ip4 <= reset ? 1'b0 : ip4;
	r_ip3 <= reset ? 1'b0 : ip3;
	r_ip2 <= reset ? 1'b0 : ip2;	
     end
   
   wire [7:0] w_ip = {r_timer_ip, r_ip6, r_ip5, r_ip4, r_ip3, r_ip2, r_ip1, r_ip0};
   assign cause_ip = w_ip;   /* expose IP[7:0] for co-sim ISR dispatch (free tap; w_ip already drives irq) */
   /* interrupt is pending when IE=1, EXL=0, ERL=0, and any (IP & IM) bit set */
   assign irq_pending = r_sr_ie & ~r_sr_exl & ~r_sr_erl & |(w_ip & r_sr_im);
   assign cp0_count   = r_count;
   assign cp0_random  = r_random;

   
   always_comb
     begin
	cpr0_status_reg = {
			     1'b0, /* XX */
			     1'b1, /* cu2 */
			     r_sr_cu1, /* cu1 (R/W; lazy-FPU enable) */
			     r_sr_cu0, /* cu0 (stored; kernel's from-user/kernel indicator) */
			     1'b0, /* reduced power */
			     r_sr_fr, /* FR (R/W): see the decision note at the decode FR=0 gate */
			     1'b0, /* reverse endian */
			     1'b0,  /* bit24 - must be zero */
			     1'b0,  /* bit23 - must be zero */
			     r_sr_bev,
			     r_sr_ts,
			     5'd0, /* other diagnostic bits */
			     r_sr_im, /* im field */
			     r_sr_kx, /* bit 7 */
			     r_sr_sx,
			     r_sr_ux,
			     r_sr_ksu,
			     r_sr_erl,
			     r_sr_exl,
			     r_sr_ie /* bit 0 */
			   };
     end
   
   always_comb
     begin
	t_csr0_val = sign_extend32(cpr0_status_reg);
	case(int_uop.srcA[4:0] )
	  'd0:
	    begin
	       t_csr0_val = sign_extend32({r_index_probe_failed,25'd0, r_index});
	    end
	  'd1:
	    begin
	       t_csr0_val = sign_extend32({26'd0, r_random});
	    end
	  'd2:
	    begin
	       t_csr0_val = sign_extend32(w_entrylo0_64[31:0]);
	    end
	  'd3:
	    begin
	       t_csr0_val = sign_extend32(w_entrylo1_64[31:0]);
	    end
	  'd4:
	    begin
	       t_csr0_val = sign_extend32({r_ptebase,r_badvpn2[18:0],4'd0});
	    end
	  'd5:
	    begin
	       t_csr0_val = sign_extend32({7'd0, r_pagemask, 13'd0});
	    end
	  'd6:
	    begin
	       t_csr0_val = sign_extend32({26'd0, r_wired});
	    end
	  'd7:
	    begin
	       t_csr0_val = sign_extend32({31'd0, w_putchar_fifo_full});
	    end
	  'd8:
	    begin
	       t_csr0_val = r_badvaddr;
	    end
	  'd10:
	    begin
	       t_csr0_val = sign_extend32({r_entryhi_vpn2[18:0], 5'd0, r_entryhi_asid});
	    end
	  'd12:
	    begin
	       t_csr0_val = sign_extend32(cpr0_status_reg);
	       //$display("reading cpr status reg %x", cpr0_status_reg);
	    end
	  'd9: /* Count */
	    begin
	       t_csr0_val = sign_extend32(r_count);
	    end
	  'd11: /* Compare */
	    begin
	       t_csr0_val = sign_extend32(r_compare);
	    end
	  'd13: /* cause */
	    begin
	       t_csr0_val = sign_extend32({r_exc_in_ds,
					   1'b0, /* must be zero */
					   r_ce, /* coproc field (Cause.CE) */
					   12'd0, /* must be zero */
					   w_ip, /* interrupt pending bits */
					   1'b0, /* must be zero */
					   r_cause,
					   2'd0 /* must be zero */});
	    end
	  'd14:
	    begin
	       t_csr0_val = r_epc;
	    end
	  'd18: /* WatchLo (functional register only; no watch hardware) */
	    begin
	       t_csr0_val = sign_extend32(r_watchlo);
	    end
	  'd19: /* WatchHi (functional register only; no watch hardware) */
	    begin
	       t_csr0_val = sign_extend32(r_watchhi);
	    end
	  'd17: /* LLAddr (functional register only) */
	    begin
	       t_csr0_val = sign_extend32(r_lladdr);
	    end
	  'd15: /* PRId: read-only processor id */
	    begin
	       t_csr0_val = sign_extend32(`PRID_VALUE);
	    end
	  'd16:
	    begin
	       /* Config = 0x0002e483: an R4400 (machine.vh PRId) with 16 KB I$ +
		* 16 KB D$ and 16-byte I and D lines (IB=DB=0), matching r9999's
		* LG_L1D_CL_LEN=4 L1s.  The L1I is really 32 KB 2-way; IC reports one
		* 16 KB way, which is what an index CACHE op walk needs to cover (an
		* I-side CACHE op invalidates both ways of its set).  SC (bit 17) = 1:
		* no secondary cache visible, so the kernel skips the scache probe.
		* IRIX's mlreset derives cachecolormask from the cache-size fields
		* (MAME_QUESTIONS.md Q5).
		* A CACHE op acts on the one 16-byte block containing its address;
		* IRIX on an R4400 PRId walks every cache op at a 16-byte stride
		* regardless of IB/DB (measured in interp_mips, 2026-10-10).  Was
		* 0x0002e4a3 (IB=1, a 32-byte I line r9999 does not have). */
	       t_csr0_val = sign_extend32(`CONFIG_VALUE);   /* the R10000 layout under ENABLE_R10000 */
	    end
	  'd23:
	    begin
	       t_csr0_val = sign_extend32(r_cycle[31:0]);
	    end
	  'd24:
	    begin
	       t_csr0_val = sign_extend32(r_retired_insns[31:0]);
	    end
`ifdef ENABLE_R10000
	  'd21, 'd22, 'd25, 'd26, 'd27, 'd28, 'd29:
	    begin
	       /* R10000 FrameMask, Diagnostic, PerfCount, ECC, CacheErr, TagLo, TagHi:
		* nothing behind them (the index tag/data CACHE ops are NOPs), so they read
		* 0 -- not Status, the default above (IRIX reads TagLo/TagHi after its
		* cache ops) */
	       t_csr0_val = 'd0;
	    end
`else
	  'd28: /* TagLo (functional register only) */
	    begin
	       t_csr0_val = sign_extend32(r_taglo);
	    end
	  'd29: /* TagHi (functional register only) */
	    begin
	       t_csr0_val = sign_extend32(r_taghi);
	    end
`endif
	endcase
     end

   always_comb
     begin
	t_csr0_64_val = t_csr0_val;
	case(int_uop.srcA[4:0])
	  'd2:
	    begin
	       t_csr0_64_val = w_entrylo0_64;
	    end
	  'd3:
	    begin
	       t_csr0_64_val = w_entrylo1_64;
	    end
	  'd10:
	    begin
	       t_csr0_64_val = {r_entryhi_r, {(62-`SEGBITS){1'b0}}, r_entryhi_vpn2, 5'd0, r_entryhi_asid};
	    end
	  'd20:
	    begin
	       t_csr0_64_val = {r_xptebase, r_entryhi_r, r_badvpn2, 4'd0};
	    end
	  'd23:
	    begin
	       t_csr0_64_val = r_cycle;            /* full 64b cycle count */
	    end
	  'd24:
	    begin
	       t_csr0_64_val = r_retired_insns;    /* full 64b retired count */
	    end
	endcase
     end

   
  
   always_comb
     begin
	n_random = r_random;
	n_wired = r_wired;
	/* write wired */
	if(w_cp0_wr & w_cp0_wr_reg == 'd6)
	  begin
	     n_wired = w_cp0_wr_data[5:0];
	     n_random = RANDOM_MAX;
	  end
	else if(retire)
	  begin
	     n_random = (r_random==r_wired) ? RANDOM_MAX : (r_random-'d1);
	  end
     end

   
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     complete_valid_1 <= 1'b0;
	  end
	else
	  begin
	     complete_valid_1 <= r_start_int && t_alu_valid || t_mul_complete || t_div_complete;
	  end
     end // always_ff@ (posedge clk)

   
   always_ff@(posedge clk)
     begin
	if(t_mul_complete || t_div_complete)
	  begin
	     complete_bundle_1.rob_ptr <= t_mul_complete ? t_rob_ptr_out : t_div_rob_ptr_out;
	     complete_bundle_1.complete <= 1'b1;
	     complete_bundle_1.faulted <= 1'b0;
	     complete_bundle_1.restart_pc <= 'd0;
	     complete_bundle_1.is_ii <= 1'b0;
	     complete_bundle_1.take_br <= 1'b0;
	     complete_bundle_1.overflow <= 1'b0;
	     complete_bundle_1.trap <= 1'b0;
	     complete_bundle_1.data <= t_mul_result[`M_WIDTH-1:0];
	     complete_bundle_1.fwd_sel <= 2'b00;
	     complete_bundle_1.fwd_selB <= 2'b00;
	     complete_bundle_1.srcB_val <= 32'd0;
	     complete_bundle_1.hi_nzA <= 1'b0;
	     complete_bundle_1.hi_nzB <= 1'b0;
	  end
	else
	  begin
	     complete_bundle_1.rob_ptr <= int_uop.rob_ptr;
	     complete_bundle_1.complete <= t_alu_valid;
	     complete_bundle_1.faulted <= t_mispred_br || t_unimp_op || t_fault;
	     complete_bundle_1.restart_pc <= t_pc;
	     complete_bundle_1.is_ii <= t_unimp_op;
	     complete_bundle_1.take_br <= t_take_br;
	     complete_bundle_1.overflow <= t_overflow;
	     complete_bundle_1.trap <= t_trap;	     
	     complete_bundle_1.data <= t_result;
	     /* which source fed t_srcA for this uop -- see complete_t.fwd_sel */
	     complete_bundle_1.fwd_sel <= {r_fwd_int_srcA, r_fwd_mem_srcA};
	     /* srcB operand + its mux select, same edge as take_br/data */
	     complete_bundle_1.fwd_selB <= {r_fwd_int_srcB, r_fwd_mem_srcB};
	     complete_bundle_1.srcB_val <= t_srcB[31:0];
	     complete_bundle_1.hi_nzA <= |t_srcA[`M_WIDTH-1:32];
	     complete_bundle_1.hi_nzB <= |t_srcB[`M_WIDTH-1:32];
	  end
	//(uq.rob_ptr == 'd5) ? 1'b1 : 1'b0;
     end
   

`ifdef VERILATOR
   always_ff@(negedge clk)
     begin
	if(r_start_int & (ERET == int_uop.op))
	   begin
`ifdef ERET_TRACE
	      $display("ERET to %x at cycle %d", t_pc, r_cycle);
`endif
	   end
     end
`endif


`ifdef VERILATOR
   /* ==================================================================
    * OPERAND VALUE CHECK (sim-only).
    *
    * The invariant the silicon violated, twice, on 2026-09-02:
    *   the source operand an instruction CONSUMES must equal the value most
    *   recently written to that physical register.
    *
    * Evidence (captures/CAPTURE_fault_20260902_{0940,1949}.txt): a `lw t9`
    * wrote 0 to physreg P; a `bnez t9` reading P took its branch (so it saw
    * NON-zero -- the encoding in the guest's own libc is `bne $25,$0`, so the
    * second operand is $zero and taken REQUIRES non-zero); a `jr t9` reading
    * the same P, with no intervening write, got 0 and jumped to 0.
    *
    * Why an assertion over real workloads and NOT a directed test: the fault
    * needs a long stall (ring `gap` = 20-57 cycles) to park a consumer on a
    * missing load so that wakeup collides with writeback.  Hand-building that
    * timing is far harder than letting a real boot produce it.  Why not formal:
    * PDR does not converge at 56k latches and BMC from reset cannot reach a
    * state that needs a full cache miss to set up.
    *
    * Unlike the formal harness this shadows EVERY physreg, so every executed
    * instruction is checked.  The two same-cycle write bypasses are modelled
    * explicitly -- without them a legitimately forwarded operand reads as a
    * mismatch, which is a false positive, not a bug.
    * ================================================================== */
   logic [`M_WIDTH-1:0] r_vchk_shadow [N_INT_PRF_ENTRIES-1:0];
   logic [N_INT_PRF_ENTRIES-1:0] r_vchk_valid;
   logic [`M_WIDTH-1:0] t_vchk_expect;
   integer 		vchk_i;

   wire w_vchk_wr0 = r_start_int & t_wr_int_prf & (int_uop.dst != 'd0);
   wire w_vchk_wr1 = mem_rsp_dst_valid & (~mem_rsp_fp_dst) & (mem_rsp_dst_ptr != 'd0);

   wire w_vchk_read = r_start_int & int_uop.srcA_valid & (~int_uop.fp_srcA_valid)
		    & (int_uop.srcA != 'd0) & r_vchk_valid[int_uop.srcA];

   always_comb
     begin
	/* a write landing THIS cycle is what the operand mux is supposed to
	 * forward, so it -- not the shadow -- is the correct expectation. */
	t_vchk_expect = (w_vchk_wr1 & (mem_rsp_dst_ptr == int_uop.srcA)) ? mem_rsp_load_data :
			(w_vchk_wr0 & (int_uop.dst     == int_uop.srcA)) ? t_result :
			(w_alu2_wb & (w_alu2_dst == int_uop.srcA)) ? w_alu2_result :
			r_vchk_shadow[int_uop.srcA];
     end

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_vchk_valid <= 'd0;
	  end
	else
	  begin
	     if(w_vchk_wr0)
	       begin
		  r_vchk_shadow[int_uop.dst] <= t_result;
		  r_vchk_valid[int_uop.dst]  <= 1'b1;
	       end
	     if(w_vchk_wr1)
	       begin
		  r_vchk_shadow[mem_rsp_dst_ptr] <= mem_rsp_load_data;
		  r_vchk_valid[mem_rsp_dst_ptr]  <= 1'b1;
	       end
	     if(w_alu2_wb)
	       begin
		  r_vchk_shadow[w_alu2_dst] <= w_alu2_result;
		  r_vchk_valid[w_alu2_dst]  <= 1'b1;
	       end
	     if(w_vchk_read & (t_srcA != t_vchk_expect))
	       begin
		  $display("[VALCHK] cyc=%0d pc=%x op=%0d srcA=p%0d GOT %x EXPECT %x  fwd_int=%b fwd_mem=%b",
			   r_cycle, int_uop.pc, int_uop.op, int_uop.srcA,
			   t_srcA, t_vchk_expect, r_fwd_int_srcA, r_fwd_mem_srcA);
		  $stop();
	       end
	  end
     end // always_ff

`ifdef SECOND_EXEC_PORT
   /* the same check on the cheap ALU's two operands (its forwarding is new) */
   logic [`M_WIDTH-1:0] t_vchk2_expA, t_vchk2_expB;
   always_comb
     begin
	t_vchk2_expA = (w_vchk_wr1 & (mem_rsp_dst_ptr == int_uop2.srcA)) ? mem_rsp_load_data :
		       (w_vchk_wr0 & (int_uop.dst == int_uop2.srcA)) ? t_result :
		       (w_alu2_wb & (w_alu2_dst == int_uop2.srcA)) ? w_alu2_result :
		       r_vchk_shadow[int_uop2.srcA];
	t_vchk2_expB = (w_vchk_wr1 & (mem_rsp_dst_ptr == int_uop2.srcB)) ? mem_rsp_load_data :
		       (w_vchk_wr0 & (int_uop.dst == int_uop2.srcB)) ? t_result :
		       (w_alu2_wb & (w_alu2_dst == int_uop2.srcB)) ? w_alu2_result :
		       r_vchk_shadow[int_uop2.srcB];
     end
   always_ff@(posedge clk)
     begin
	if(!reset && r_start_int2 && int_uop2.srcA_valid && (int_uop2.srcA != 'd0) &&
	   r_vchk_valid[int_uop2.srcA] && (t_srcA2 != t_vchk2_expA))
	  begin
	     $display("[VALCHK2] cyc=%0d pc=%x op=%0d srcA=p%0d GOT %x EXPECT %x  fwd int/int2/mem=%b%b%b",
		      r_cycle, int_uop2.pc, int_uop2.op, int_uop2.srcA, t_srcA2, t_vchk2_expA,
		      r_fwd2_int_srcA, r_fwd2_int2_srcA, r_fwd2_mem_srcA);
	     $stop();
	  end
	if(!reset && r_start_int2 && int_uop2.srcB_valid && (int_uop2.srcB != 'd0) &&
	   r_vchk_valid[int_uop2.srcB] && (t_srcB2 != t_vchk2_expB))
	  begin
	     $display("[VALCHK2] cyc=%0d pc=%x op=%0d srcB=p%0d GOT %x EXPECT %x  fwd int/int2/mem=%b%b%b",
		      r_cycle, int_uop2.pc, int_uop2.op, int_uop2.srcB, t_srcB2, t_vchk2_expB,
		      r_fwd2_int_srcB, r_fwd2_int2_srcB, r_fwd2_mem_srcB);
	     $stop();
	  end
     end
`endif
`endif



`ifdef VERILATOR
   /* ==================================================================
    * READER-AGREEMENT CHECK (sim-only).  dsheffie's formulation:
    *   every reader of a given physical register gets the SAME value, unless
    *   the register has been recycled (reallocated to a new producer).
    *
    * Strictly better than the value check above for this bug, because it never
    * models the WRITE path: the first reader of an allocation establishes the
    * reference and every later reader must match it.  Forwarding, bypass
    * timing and read-during-write are all irrelevant to whether two readers
    * AGREE -- which is precisely why the previous harnesses kept producing
    * false positives around same-cycle bypasses.
    *
    * This is exactly what silicon violated on 2026-09-02 (two captures):
    *   lw t9   -> physreg P
    *   bnez t9 -> reads P, branch TAKEN     => saw non-zero
    *   jr t9   -> reads P, target 0         => saw zero
    * with no write to P in between.  Physregs are written once per allocation,
    * so two readers disagreeing is impossible in a correct machine.
    *
    * Recycling: a physreg starts a new life when it is pushed as a dst.  An
    * older consumer of the previous allocation cannot still be pending at that
    * point -- the register is only freed once the overwriting instruction
    * retires, which is after every older reader has retired.
    * ================================================================== */
   logic [`M_WIDTH-1:0] r_rd_ref   [N_INT_PRF_ENTRIES-1:0];
   logic [N_INT_PRF_ENTRIES-1:0] r_rd_seen;

   wire w_rda_valid = r_start_int & int_uop.srcA_valid & (~int_uop.fp_srcA_valid)
		    & (int_uop.srcA != 'd0);

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_rd_seen <= 'd0;
	  end
	else
	  begin
	     /* recycle: a new producer claims this physreg -> drop the reference */
	     if(uq_push && uq_uop.dst_valid)
	       begin
		  r_rd_seen[uq_uop.dst] <= 1'b0;
	       end
	     if(uq_push_two && uq_uop_two.dst_valid)
	       begin
		  r_rd_seen[uq_uop_two.dst] <= 1'b0;
	       end

	     if(w_rda_valid)
	       begin
		  if(r_rd_seen[int_uop.srcA] == 1'b0)
		    begin
		       r_rd_ref[int_uop.srcA]  <= t_srcA;
		       r_rd_seen[int_uop.srcA] <= 1'b1;
		    end
		  else if(r_rd_ref[int_uop.srcA] != t_srcA)
		    begin
		       $display("[RDAGREE] cyc=%0d pc=%x op=%0d p%0d: first reader saw %x, this reader sees %x  (fwd_int=%b fwd_mem=%b)",
				r_cycle, int_uop.pc, int_uop.op, int_uop.srcA,
				r_rd_ref[int_uop.srcA], t_srcA, r_fwd_int_srcA, r_fwd_mem_srcA);
		       $stop();
		    end
	       end
	  end
     end // always_ff
`endif



`ifdef VERILATOR
   /* debug only: a retired store must commit and free its slot (the r_graduated
    * failure mode: one store retired but never freed wedges every flush/CACHE op).
    * Per-entry age since retirement, reset when the slot is freed or reallocated. */
   logic [31:0] r_dbg_ret_age [N_MEM_SCHED_ENTRIES-1:0];
   always_ff@(posedge clk)
     begin
	for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	  begin
	     if(reset || !(t_mem_st_live[i] && r_mem_sched_ret[i]))
	       begin
		  r_dbg_ret_age[i] <= 32'd0;
	       end
	     else
	       begin
		  r_dbg_ret_age[i] <= r_dbg_ret_age[i] + 32'd1;
		  if(r_dbg_ret_age[i] == 32'd200000)
		    begin
		       $display("[STUCKST] cyc=%0d lsu slot %0d rob=%0d op=%0d retired 200K cycles ago, still live: cmt=%b sd_ok=%b",
				r_cycle, i, r_mem_sched_uops[i].rob_ptr, r_mem_sched_uops[i].op, r_mem_sched_cmt[i], r_mem_sched_sd_ok[i]);
		    end
	       end
	  end
     end
`endif
`ifdef STALL_SNAP
   /* debug: where is the ROB head, and what is it waiting on */
   always_comb
     begin
	logic t_hin_alu, t_hin_mem;
	logic [2:0] t_hai, t_hmi;
	uop_t t_hu;
	t_hin_alu = 1'b0; t_hin_mem = 1'b0; t_hai = 3'd0; t_hmi = 3'd0;
	for(integer i = 0; i < N_INT_SCHED_ENTRIES; i = i + 1)
	  begin
	     if(r_alu_sched_valid[i] && (r_alu_sched_uops[i].rob_ptr == head_of_rob_ptr))
	       begin
		  t_hin_alu = 1'b1;
		  t_hai = i[2:0];
	       end
	  end
	for(integer i = 0; i < N_MEM_SCHED_ENTRIES; i = i + 1)
	  begin
	     if(r_mem_sched_valid[i] && (r_mem_sched_uops[i].rob_ptr == head_of_rob_ptr))
	       begin
		  t_hin_mem = 1'b1;
		  t_hmi = i[2:0];
	       end
	  end
	t_hu = t_hin_alu ? r_alu_sched_uops[t_hai] : r_mem_sched_uops[t_hmi];
	dbg_exec_snap = '0;
	dbg_exec_snap[31:0] = {8'hE0, t_hin_alu, t_hai, r_alu_srcA_rdy[t_hai], r_alu_srcB_rdy[t_hai],
			       t_hu.srcA_valid, t_hu.srcB_valid, t_hin_mem, t_hmi, r_mem_sched_blk[t_hmi],
			       r_mem_sched_issued[t_hmi], t_uq_empty, t_uq_full, t_mem_uq_empty, t_mem_uq_full, r_mem_ready, 3'd0};
	dbg_exec_snap[63:32] = {1'b0, t_hu.srcA[6:0], 1'b0, t_hu.srcB[6:0], 1'b0, t_hu.dst[6:0], t_hu.op[7:0]};
	dbg_exec_snap[95:64] = {{(8-N_INT_SCHED_ENTRIES){1'b0}}, r_alu_sched_valid, {(8-N_INT_SCHED_ENTRIES){1'b0}}, t_alu_entry_rdy,
				r_mem_sched_valid, r_mem_sched_issued};
	dbg_exec_snap[127:96] = {r_mem_sched_ld, r_mem_sched_st, r_mem_sched_ret, r_mem_sched_cmt};
	for(integer i = 0; i < 8; i = i + 1)
	  begin
	     dbg_exec_snap[128 + 3*i +: 3] = r_mem_sched_blk[i];
	  end
	dbg_exec_snap[159:152] = {r_prf_inflight[t_hu.srcA], r_prf_inflight[t_hu.srcB], 6'd0};
	dbg_exec_snap[191:160] = {{(8-`LG_MQ_ENTRIES-1){1'b0}}, r_mq_head_ptr, {(8-`LG_MQ_ENTRIES-1){1'b0}}, r_mq_tail_ptr, r_mem_sched_sd_ok, r_mem_sched_ser};
	dbg_exec_snap[319:192] = r_prf_inflight;
     end
`else
   assign dbg_exec_snap = '0;
`endif
`ifdef RSTWIN_TRACE   /* VERILATOR-only: per-restart completion trace (verbose) */
   /* debug only: name every port-1 completion that lands near a restart, and time
    * the flush -> restart window.  r_dbg_st_* = what last STARTED at each rob slot. */
   logic [31:0] r_dbg_st_pc [N_ROB_ENTRIES-1:0];
   logic [7:0]  r_dbg_st_op [N_ROB_ENTRIES-1:0];
   logic [31:0] r_dbg_st_ep [N_ROB_ENTRIES-1:0];
   logic [3:0]  r_dbg_since_rc;
   logic        r_dbg_dsd;
   always_ff@(posedge clk)
     begin
	if(r_start_int)
	  begin
	     r_dbg_st_pc[int_uop.rob_ptr] <= int_uop.pc[31:0];
	     r_dbg_st_op[int_uop.rob_ptr] <= int_uop.op;
	     r_dbg_st_ep[int_uop.rob_ptr] <= int_uop.clear_id;
	  end
	r_dbg_since_rc <= reset ? 4'hf : (restart_complete ? 4'd0 : ((r_dbg_since_rc == 4'hf) ? 4'hf : (r_dbg_since_rc + 4'd1)));
	r_dbg_dsd <= reset ? 1'b0 : ds_done;
     end
   always_ff@(negedge clk)
     begin
	if(!reset && ds_done && !r_dbg_dsd)
	  $display("[RSTWIN] cyc=%0d flush starts (ds_done rises), clear_cnt=%0d r_start_int=%b int_rob=%0d op=%0d", r_cycle, clear_cnt, r_start_int, int_uop.rob_ptr, int_uop.op);
	if(!reset && restart_complete)
	  $display("[RSTWIN] cyc=%0d restart completes", r_cycle);
	if(!reset && complete_valid_1 && (r_dbg_since_rc < 4'd8))
	  $display("[RSTWIN] cyc=%0d port1 completion %0d cyc after restart: rob=%0d kind=%s op=%0d pc=%x ep=%0d cur=%0d",
		   r_cycle, r_dbg_since_rc, complete_bundle_1.rob_ptr,
		   r_dbg_mulc ? "MUL" : r_dbg_divc ? "DIV" : "ALU",
		   r_dbg_st_op[complete_bundle_1.rob_ptr], r_dbg_st_pc[complete_bundle_1.rob_ptr],
		   r_dbg_st_ep[complete_bundle_1.rob_ptr], clear_cnt);
     end
   logic r_dbg_mulc, r_dbg_divc;
   always_ff@(posedge clk)
     begin
	r_dbg_mulc <= t_mul_complete;
	r_dbg_divc <= !t_mul_complete & t_div_complete;
     end
`endif
`ifdef VERILATOR
   /* debug only: r_prf_inflight is wiped while ds_done is high, so a push in that
    * cycle loses its inflight set and its consumers read the register early */
   always_ff@(negedge clk)
     begin
	if(!reset && ds_done && ((uq_push && uq_uop.dst_valid) || (uq_push_two && uq_uop_two.dst_valid)))
	  $display("[PUSHDSDONE] cyc=%0d push with dst during ds_done: rob=%0d dst=p%0d pc=%x", r_cycle,
		   uq_push ? uq_uop.rob_ptr : uq_uop_two.rob_ptr, uq_push ? uq_uop.dst : uq_uop_two.dst, uq_push ? uq_uop.pc : uq_uop_two.pc);
     end
`endif
`ifdef VERILATOR
   /* debug only: after a restart, NO state may be changed by an op from a flushed
    * epoch (uop.clear_id != clear_cnt).  Every unit that can write state is checked;
    * units that only carry a rob_ptr look the epoch up in a dispatch-time table. */
   logic [31:0] r_dbg_ep [N_ROB_ENTRIES-1:0];
   logic        r_dbg_post;     /* between restart_complete and the next flush */
   always_ff@(posedge clk)
     begin
	if(uq_push)
	  begin
	     r_dbg_ep[uq_uop.rob_ptr] <= uq_uop.clear_id;
	  end
	if(uq_push_two)
	  begin
	     r_dbg_ep[uq_uop_two.rob_ptr] <= uq_uop_two.clear_id;
	  end
	r_dbg_post <= reset ? 1'b0 : (ds_done ? 1'b0 : (restart_complete ? 1'b1 : r_dbg_post));
     end
   always_ff@(negedge clk)
     begin
	if(!reset && r_dbg_post)
	  begin
	     if(r_start_int && (int_uop.clear_id != clear_cnt) &&
		(t_wr_int_prf || t_wr_cpr0 || t_wr_hilo || n_tlb_entry_out_valid || t_mispred_br || t_alu_valid))
	       $display("[STALEEXEC] cyc=%0d ALU op=%0d pc=%x rob=%0d ep=%0d cur=%0d wr_prf=%b wr_cp0=%b wr_hilo=%b tlbw=%b mispred=%b",
			r_cycle, int_uop.op, int_uop.pc, int_uop.rob_ptr, int_uop.clear_id, clear_cnt,
			t_wr_int_prf, t_wr_cpr0, t_wr_hilo, n_tlb_entry_out_valid, t_mispred_br);
	     if(t_mul_complete && (r_dbg_ep[t_rob_ptr_out] != clear_cnt))
	       $display("[STALEEXEC] cyc=%0d MUL complete rob=%0d ep=%0d cur=%0d", r_cycle, t_rob_ptr_out, r_dbg_ep[t_rob_ptr_out], clear_cnt);
	     if(t_div_complete && (r_dbg_ep[t_div_rob_ptr_out] != clear_cnt))
	       $display("[STALEEXEC] cyc=%0d DIV complete rob=%0d ep=%0d cur=%0d", r_cycle, t_div_rob_ptr_out, r_dbg_ep[t_div_rob_ptr_out], clear_cnt);
	     if((w_fpu_result_valid || w_fpu_fcr_valid) && (r_dbg_ep[w_fpu_rob_ptr] != clear_cnt))
	       $display("[STALEEXEC] cyc=%0d FPU complete rob=%0d ep=%0d cur=%0d", r_cycle, w_fpu_rob_ptr, r_dbg_ep[w_fpu_rob_ptr], clear_cnt);
	     if(r_cvt_valid && (r_dbg_ep[r_cvt_rob] != clear_cnt))
	       $display("[STALEEXEC] cyc=%0d CVT complete rob=%0d ep=%0d cur=%0d", r_cycle, r_cvt_rob, r_dbg_ep[r_cvt_rob], clear_cnt);
	     if(w_fdiv_complete && (r_dbg_ep[w_fdiv_rob_ptr] != clear_cnt))
	       $display("[STALEEXEC] cyc=%0d FDIV complete rob=%0d ep=%0d cur=%0d", r_cycle, w_fdiv_rob_ptr, r_dbg_ep[w_fdiv_rob_ptr], clear_cnt);
	     if(r_sd_go && (r_dbg_ep[r_sd_rob] != clear_cnt))
	       $display("[STALEEXEC] cyc=%0d SD capture rob=%0d ep=%0d cur=%0d", r_cycle, r_sd_rob, r_dbg_ep[r_sd_rob], clear_cnt);
	     if(mem_rsp_valid && (r_dbg_ep[mem_rsp_rob_ptr] != clear_cnt))
	       $display("[STALEEXEC] cyc=%0d MEM rsp rob=%0d ep=%0d cur=%0d dst_valid=%b", r_cycle, mem_rsp_rob_ptr, r_dbg_ep[mem_rsp_rob_ptr], clear_cnt, mem_rsp_dst_valid);
	  end
     end
`endif
`ifdef VERILATOR
   /* the FCR pointer rides in the hilo_src/hilo_dst field (fcr_to_hilo, uop.vh) */
   initial
     begin
	if(`LG_FCR_PRF_ENTRIES > `LG_HILO_PRF_ENTRIES)
	  begin
	     $display("LG_FCR_PRF_ENTRIES (%0d) > LG_HILO_PRF_ENTRIES (%0d): the FCR pointer does not fit the hilo field", `LG_FCR_PRF_ENTRIES, `LG_HILO_PRF_ENTRIES);
	     $finish;
	  end
     end // initial
`endif
endmodule
