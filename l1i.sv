`include "machine.vh"
`include "rob.vh"
`include "uop.vh"

`ifdef VERILATOR
import "DPI-C" function void record_fetch(int push1, int push2, int push3, int push4,
					  longint pc0, longint pc1, longint pc2, longint pc3,
					  int bubble, int fq_full);

`endif





module compute_pht_idx(pc, idx);
   input logic [`M_WIDTH-1:0] pc;
   output logic [`LG_PHT_SZ-1:0]   idx;

   /* the PHT is the PC-indexed bimodal (history goes to the tagged tables), indexed
    * per 16B LINE (bit 4 up): the entry holds a counter for each of the 4 slots */
   assign idx = pc[`LG_PHT_SZ+3:4];
   
endmodule

module l1i(clk,
	   state,
	   asid,
	   reset,
	   in_kernel_mode,
	   in_supervisor_mode,
	   in_user_mode,
	   in_64b_kernel_mode,
	   in_64b_supervisor_mode,
	   in_64b_user_mode,
	   flush_req,
	   flush_complete,
	   flush_line_req,
	   flush_line_idx,
	   flush_line_complete,
	   blk_inv_req,
	   blk_inv_addr,
	   blk_inv_done,
	   restart_pc,
	   dbg_arch_hist,
	   dbg_spec_hist,
	   restart_valid,
	   restart_ack,
	   retire_valid,
	   retired_call,
	   retired_ret,
	   retire_reg_ptr,
	   retire_reg_data,
	   retire_reg_valid,
	   branch_pc_valid,
	   branch_pc,
	   branch_target,
	   branch_is_indirect,
	   took_branch,
	   branch_fault,
	   branch_bpu_idx,
	   
	   insn,
	   insn_valid,
	   insn_ack,
	   
	   insn_two,
	   insn_valid_two,
	   insn_ack_two,
	   
	   //output to the memory system
	   mem_req_ack,
	   mem_req_valid,
	   mem_req_addr,
	   mem_req_opcode,
	   mem_req_cacheable,
	   mem_req_mask,
	   //reply from memory system
	   mem_rsp_valid,
	   mem_rsp_load_data,
	   cache_accesses,
	   cache_hits,
	   // I-side TLB entry write port (shared with D-side)
	   tlb_entry_in_valid,
	   tlb_entry_in
	   );

   input logic clk;
   output logic [3:0] state;
   input logic [7:0]  asid;
   
   input logic reset;
   input logic			in_kernel_mode;
   input logic			in_supervisor_mode;
   input logic			in_user_mode;
   input logic			in_64b_kernel_mode;
   input logic			in_64b_supervisor_mode;
   input logic			in_64b_user_mode;
   
   input logic 	      flush_req;
   output logic       flush_complete;
   /* per-line invalidate (I-side CACHE ops): clear both ways of one set, instead of
    * the whole-cache flush above.  Separate handshake, so the L1/L2 flush sequencers
    * never see it. */
   input logic 	      flush_line_req;
   input logic [`LG_L1I_NUM_SETS-1:0] flush_line_idx;
   output logic       flush_line_complete;
   /* R10000 block op, from the L2: clear the 128-byte block's 8 sets at every colour
    * (the kernel may name the block by an address of another colour) in the
    * background -- through the valid arrays' write port, giving way to fills and to a
    * flush -- while fetch carries on.  blk_inv_done pulses when all are clear. */
   input logic 	      blk_inv_req;
   input logic [`PA_WIDTH-1:0] blk_inv_addr;
   output logic       blk_inv_done;
   //restart signals
   input logic [`M_WIDTH-1:0] restart_pc;
   /* Global history, read back over the existing trace-index debug port.
    * ARCH is the RETIRED history (updated at branch retirement); SPEC is the
    * speculative copy the PHT is actually indexed with.  Dumping BOTH lets a
    * capture test whether speculative history was correctly restored after a
    * squash (n_spec_gbl_hist = n_arch_gbl_hist) -- if it was not, later
    * predictions index the wrong PHT entry, which no per-instruction pht_idx
    * can reveal. */
   output logic [63:0]        dbg_arch_hist;
   output logic [63:0]        dbg_spec_hist;
   input logic 	      restart_valid;
   output logic       restart_ack;
   //return stack signals
   input logic 			retire_valid;
   input logic 			retired_call;
   input logic 			retired_ret;

   input logic [4:0] 		retire_reg_ptr;
   input logic [`M_WIDTH-1:0]	retire_reg_data;
   input logic 			retire_reg_valid;

   input logic 			branch_pc_valid;
   input logic [`M_WIDTH-1:0] 		branch_pc;
   input logic [`M_WIDTH-1:0] 		branch_target;      /* retiring indirect jump's target */
   input logic 				branch_is_indirect;
   
   input logic 			took_branch;
   input logic 			branch_fault;
   
   input logic [`LG_BPU_TBL_SZ-1:0] branch_bpu_idx;

   
   output insn_fetch_t insn;
   output logic insn_valid;
   input logic 	insn_ack;
   
   output 	insn_fetch_t insn_two;
   output logic insn_valid_two;
   input logic 	insn_ack_two;

   input logic 	mem_req_ack;
   output logic mem_req_valid;
   
   localparam L1I_NUM_SETS = 1 << `LG_L1I_NUM_SETS;
   localparam L1I_CL_LEN = 1 << `LG_L1D_CL_LEN;
   localparam L1I_CL_LEN_BITS = 1 << (`LG_L1D_CL_LEN + 3);
   localparam LG_WORDS_PER_CL = `LG_L1D_CL_LEN - 2;
   localparam WORDS_PER_CL = 1<<LG_WORDS_PER_CL;
   localparam IDX_START = `LG_L1D_CL_LEN;
   localparam IDX_STOP  = `LG_L1D_CL_LEN + `LG_L1I_NUM_SETS;
   /* VIPT alias handling (mirrors l1d): take the tag down to LG_PG_SZ so it CARRIES
    * the alias bits VA[12..] that the index uses but translation changes.  Cache <=
    * page (IDX_STOP<=LG_PG_SZ): TAG_LSB==IDX_STOP -> identical to the old tag (no-op).
    * Cache > page: the widened tag makes an aliased VA-indexed fetch MISS, and the
    * fill is VA-indexed (r_miss_pc, below) so the reload re-lookup finds it.  Read-only
    * cache: a synonym just makes a harmless duplicate line at the other index -- no
    * writeback / physical-retry needed (unlike l1d's dirty case). */
   localparam TAG_LSB = (IDX_STOP < `LG_PG_SZ) ? IDX_STOP : `LG_PG_SZ;
   localparam LG_ALIAS_BITS = IDX_STOP - TAG_LSB;   // == max(0, IDX_STOP - LG_PG_SZ)
   localparam N_TAG_BITS = `PA_WIDTH - TAG_LSB;
   localparam WORD_START = 2;
   localparam WORD_STOP = WORD_START+LG_WORDS_PER_CL;
   localparam N_FQ_ENTRIES = 1 << `LG_FQ_ENTRIES;
   localparam RETURN_STACK_ENTRIES = 1 << `LG_RET_STACK_ENTRIES;
   localparam PHT_ENTRIES = 1 << `LG_PHT_SZ;
   localparam BTB_ENTRIES = 1 << `LG_BTB_SZ;

   output logic [(`PA_WIDTH-1):0] mem_req_addr;
   output logic [5:0] 			  mem_req_opcode;
   output logic				  mem_req_cacheable;
   output logic [15:0]			  mem_req_mask;
   
   input logic 				  mem_rsp_valid;
   input logic [L1I_CL_LEN_BITS-1:0] 	  mem_rsp_load_data;
   output logic [63:0] 			  cache_accesses;
   output logic [63:0] 			  cache_hits;
   input logic 				  tlb_entry_in_valid;
   input 				  tlb_data_t tlb_entry_in;
      
   logic [N_TAG_BITS-1:0] 		  t_cache_tag, r_cache_tag, r_tag_out0, r_tag_out1;

   logic 				  r_pht_update;
   /* PHT entry holds FOUR packed 2-bit counters, one per instruction slot in the
    * 16B line (rv64core l1i_2way parity).  Previously one 2-bit counter indexed at
    * 8-byte granularity, so ADJACENT instructions aliased onto the same counter --
    * and, more importantly, only the first slot's prediction was consulted when
    * forming a fetch group, so a not-taken branch anywhere in the line truncated
    * it.  LG_PHT_SZ drops 16->14 to keep total storage identical (2^14 x 8 bits ==
    * 2^16 x 2 bits = 128Kbit); the bits-per-predicted-branch is unchanged at 2. */
   logic [7:0] 				  r_pht_out_vec, r_pht_update_out;
   logic [1:0] 				  t_pht_out;
   logic [7:0] 				  t_pht_val_vec;
   logic [1:0] 				  t_pht_val;
   logic 				  t_do_pht_wr;
   /* per-slot "is a predicted-TAKEN control transfer" */
   logic 				  t_tcb0, t_tcb1, t_tcb2, t_tcb3;
   logic [1:0] 				  r_pht_update_slot;
   logic [1:0] 				  t_pht_old;
   
   logic [`LG_PHT_SZ-1:0] 		  n_pht_idx,r_pht_idx;
   logic [`LG_PHT_SZ-1:0] 		  r_pht_update_idx;
   logic [`LG_PHT_SZ-1:0] 		  t_retire_pht_idx;
   /* branch-predictor update state kept in the front end: every pushed fetch group
    * writes its PHT index here and its insns carry only r_bpu_idx (rv64core 291b0cb).
    * At retire the core hands back branch_bpu_idx and the PHT index is looked up. */
   localparam N_BPU_TBL = 1 << `LG_BPU_TBL_SZ;
   logic [`LG_PHT_SZ-1:0] 		  r_bpu_tbl[N_BPU_TBL-1:0];
   logic [`LG_BPU_TBL_SZ-1:0] 		  r_bpu_idx;
   logic 				  t_bpu_alloc;
   /* per-slot predicted direction: the bimodal/gshare counter MSBs, with the tagged
    * table's slot overridden on a hit */
   wire  [3:0] 				  w_pred_vec;
   /* tagged table entry: [16] valid, [15:7] tag, [6:5] slot, [4:2] 3b ctr, [1:0] useful */
   localparam T1_W = 1 + `TAGE_TAG_W + 2 + 3 + 2;
   localparam N_T1 = 1 << `LG_TAGE_SZ;
   logic [`LG_TAGE_SZ-1:0] 		  t_t1_n_idx, r_t1_idx;
   logic [`TAGE_TAG_W-1:0] 		  t_t1_n_tag, r_t1_tag;
   logic [T1_W-1:0] 			  r_t1_out;
   wire  				  w_t1_hit;
   /* per fetch group, in the front end */
   logic [`LG_TAGE_SZ-1:0] 		  r_bpu_t1_idx[N_BPU_TBL-1:0];
   logic [`TAGE_TAG_W-1:0] 		  r_bpu_t1_tag[N_BPU_TBL-1:0];
   logic 				  r_bpu_t1_hit[N_BPU_TBL-1:0];
   logic [T1_W-1:0] 			  r_bpu_t1_ent[N_BPU_TBL-1:0];
   /* retire stage (aligned with r_pht_update_out) */
   logic [`LG_TAGE_SZ-1:0] 		  r_t1u_idx;
   logic [`TAGE_TAG_W-1:0] 		  r_t1u_tag;
   logic 				  r_t1u_hit;
   logic [T1_W-1:0] 			  r_t1u_ent;
   logic 				  t_t1_provider, t_t1_wr;
   logic [T1_W-1:0] 			  t_t1_wr_data;
   logic [2:0] 				  t_t1_ctr;
   logic [1:0] 				  t_t1_u;
   /* T2: same geometry, long (48b) history */
   logic [`LG_TAGE_SZ-1:0] 		  t_t2_n_idx, r_t2_idx;
   logic [`TAGE_TAG_W-1:0] 		  t_t2_n_tag, r_t2_tag;
   logic [T1_W-1:0] 			  r_t2_out;
   wire  				  w_t2_hit;
   logic [`LG_TAGE_SZ-1:0] 		  r_bpu_t2_idx[N_BPU_TBL-1:0];
   logic [`TAGE_TAG_W-1:0] 		  r_bpu_t2_tag[N_BPU_TBL-1:0];
   logic 				  r_bpu_t2_hit[N_BPU_TBL-1:0];
   logic [T1_W-1:0] 			  r_bpu_t2_ent[N_BPU_TBL-1:0];
   logic [`LG_TAGE_SZ-1:0] 		  r_t2u_idx;
   logic [`TAGE_TAG_W-1:0] 		  r_t2u_tag;
   logic 				  r_t2u_hit;
   logic [T1_W-1:0] 			  r_t2u_ent;
   logic 				  t_t2_provider, t_t2_wr;
   logic [T1_W-1:0] 			  t_t2_wr_data;
   logic [2:0] 				  t_t2_ctr;
   logic [1:0] 				  t_t2_u;
   logic 				  t_prov_pred, t_alt_pred, t_t1_free, t_t2_free;
   
   logic 				  r_take_br;
   
   logic [(`M_WIDTH-1):0] 		  r_btb[BTB_ENTRIES-1:0];
   logic [BTB_ENTRIES-1:0] 		  r_btb_valid;
   
   
   logic [(4*WORDS_PER_CL)-1:0] 	  r_jump_out0, r_jump_out1, t_jump_out;
   
   logic [`LG_L1I_NUM_SETS-1:0] 	    t_cache_idx, r_cache_idx;   
   logic [L1I_CL_LEN_BITS-1:0] 		    r_array_out0, r_array_out1, t_array_out;
   logic 				    r_mem_req_valid, n_mem_req_valid;
   logic [(`PA_WIDTH-1):0] r_mem_req_addr, n_mem_req_addr;
   logic				    r_mem_req_cacheable,n_mem_req_cacheable;
   
   

   /* 2-wide fetch queue in two banks: entry i lives in bank i[0] at row i>>1.  The
    * (at most two) pushes per cycle and the two decode reads are always consecutive
    * entries, so each bank sees one write and one read per cycle (1W1R -> LUTRAM). */
   localparam N_FQ_ROWS = N_FQ_ENTRIES/2;
   insn_fetch_t r_fq_b0[N_FQ_ROWS-1:0];
   insn_fetch_t r_fq_b1[N_FQ_ROWS-1:0];
   
   logic [`LG_FQ_ENTRIES:0] r_fq_head_ptr, n_fq_head_ptr;
   logic [`LG_FQ_ENTRIES:0] r_fq_next_head_ptr, n_fq_next_head_ptr;
   logic [`LG_FQ_ENTRIES:0] r_fq_next_tail_ptr, n_fq_next_tail_ptr;
   
   logic [`LG_FQ_ENTRIES:0] r_fq_tail_ptr, n_fq_tail_ptr;
   logic 		    r_resteer_bubble, n_resteer_bubble;
   /* micro-ITLB always-miss: set for the single cycle after WAIT_FOR_TLB primes the
    * JTLB, marking that the registered itlb outputs are valid for r_cache_pc. */
   logic 		    r_itlb_ready, n_itlb_ready;
   /* WAIT_FOR_TLB dwell counter: hold the (fixed-latency) JTLB lookup for the extra
    * cycle the 2-cycle CAM split needs before pa/hit are valid for r_miss_pc. */
   logic [1:0] 		    r_tlb_wait, n_tlb_wait;
   
   
   logic 		    fq_full, fq_next_empty, fq_empty;
   logic 		    fq_full2;
   
   
   logic [(`M_WIDTH-1):0]   r_spec_return_stack [RETURN_STACK_ENTRIES-1:0];
   logic [(`M_WIDTH-1):0]   r_arch_return_stack [RETURN_STACK_ENTRIES-1:0];
   logic [`LG_RET_STACK_ENTRIES-1:0] n_arch_rs_tos, r_arch_rs_tos;
   logic [`LG_RET_STACK_ENTRIES-1:0] n_spec_rs_tos, r_spec_rs_tos, t_next_spec_rs_tos;   
   
   logic [`GBL_HIST_LEN-1:0] 	     n_arch_gbl_hist, r_arch_gbl_hist;
   logic [`GBL_HIST_LEN-1:0] 	     n_spec_gbl_hist, r_spec_gbl_hist;
   assign dbg_arch_hist = {{(64-`GBL_HIST_LEN){1'b0}}, r_arch_gbl_hist};
   assign dbg_spec_hist = {{(64-`GBL_HIST_LEN){1'b0}}, r_spec_gbl_hist};

   logic [`GBL_HIST_LEN-1:0] 	     r_last_spec_gbl_hist;
   

   logic [LG_WORDS_PER_CL-1:0] 	     t_insn_idx;
   
   logic [63:0] 			 n_cache_accesses, r_cache_accesses;
   logic [63:0] 			 n_cache_hits, r_cache_hits;
   
function logic [31:0] select_cl32(logic [L1I_CL_LEN_BITS-1:0] cl, logic[LG_WORDS_PER_CL-1:0] pos);
   logic [31:0] 			 w32;
   case(pos)
     2'd0:
       w32 = cl[31:0];
     2'd1:
       w32 = cl[63:32];
     2'd2:
       w32 = cl[95:64];
     2'd3:
       w32 = cl[127:96];
   endcase // case (pos)
   return w32;
endfunction

function logic [3:0] select_pd(logic [15:0] cl, logic[LG_WORDS_PER_CL-1:0] pos);
   logic [3:0] j;
   case(pos)
     2'd0:
       j = cl[3:0];
     2'd1:
       j = cl[7:4];
     2'd2:
       j = cl[11:8];
     2'd3:
       j = cl[15:12];
   endcase // case (pos)
   return j;
endfunction

   
   typedef enum logic [3:0] {INITIALIZE = 'd0,
			     IDLE = 'd1,
                             ACTIVE = 'd2,
                             INJECT_RELOAD = 'd3,
			     RELOAD_TURNAROUND = 'd4,
                             FLUSH_CACHE = 'd5,
			     WAIT_FOR_NOT_FULL = 'd6,
			     INIT_PHT = 'd7,
			     WAIT_FOR_TLB = 'd8,
			     /* an uncached fill is used once, then dropped: see
			      * NC_TURNAROUND below */
			     NC_TURNAROUND = 'd9,
			     NC_USE = 'd10,
			     NC_REREAD = 'd11
			    } state_t;
   
   logic [(`M_WIDTH-1):0] r_pc, n_pc, r_miss_pc, n_miss_pc;
   logic [(`M_WIDTH-1):0] r_cache_pc, n_cache_pc;
   logic [(`M_WIDTH-1):0] r_btb_pc;
   /* BTB: PC-indexed last target, the default indirect predictor; its index is recorded
    * per fetch group so retire trains the entry it predicted from */
   logic [`LG_BTB_SZ-1:0] t_btb_n_idx, r_btb_idx;
   logic [`LG_BTB_SZ-1:0] r_bpu_btb_idx[N_BPU_TBL-1:0];
   /* mini-ITTAGE: one tagged table {valid, tag, 2b conf, target} indexed by pc ^ global
    * history; on a tag hit it overrides the BTB for an indirect jump.  Allocated only when
    * the BTB mispredicts, so monomorphic jumps stay in the BTB.  Blind-written at retire
    * from the fetch-group metadata, like the TAGE tables. */
   localparam ITT_W = 1 + `ITT_TAG_W + 2 + `M_WIDTH;
   logic [`LG_ITT_SZ-1:0] t_itt_n_idx, r_itt_idx;
   logic [`ITT_TAG_W-1:0] t_itt_n_tag, r_itt_tag;
   logic [ITT_W-1:0] 	  r_itt_out, t_itt_wr_data;
   logic 		  t_itt_hit, t_itt_wr;
   logic [`LG_ITT_SZ-1:0] r_bpu_itt_idx[N_BPU_TBL-1:0];
   logic [`ITT_TAG_W-1:0] r_bpu_itt_tag[N_BPU_TBL-1:0];
   logic 		  r_bpu_itt_hit[N_BPU_TBL-1:0];
   logic [ITT_W-1:0] 	  r_bpu_itt_ent[N_BPU_TBL-1:0];   /* the slot as read at fetch */
   logic [`LG_ITT_SZ-1:0] t_ittu_idx;
   logic [`ITT_TAG_W-1:0] t_ittu_tag;
   logic 		  t_ittu_hit;
   logic [1:0] 		  t_ittu_conf;
   logic [ITT_W-1:0] 	  t_ittu_ent;

   wire [`M_WIDTH-1:0]		  w_la_pc;
   logic [`M_WIDTH-1:0]		  r_la_pc, r_tlb_pc;
   wire [`PA_WIDTH-1:0] w_tlb_pc;
   wire [1:0]		  w_seg;
   
   
   wire	       w_cached, w_mapped;
   wire	       w_bad_perms;   /* mipsseg i-side AdEL (access-level / VA out-of-range) */
   reg	       r_cached, r_mapped;
   reg	       r_bad_va;      /* registered w_bad_perms, aligned with r_mapped/r_cache_pc */
   
   
   
   state_t n_state, r_state;
   assign state = r_state;
   
   logic 		  r_restart_req, n_restart_req;
   logic 		  r_restart_ack, n_restart_ack;
   logic 		  r_req, n_req;
   logic 		  r_valid_out0, r_valid_out1;
   /* L1I way select / replacement: r_lru_out = the set's LRU way (read with the arrays),
    * r_fill_way = the way the outstanding reload writes */
   logic 		  r_lru_out, r_fill_way, n_fill_way;
   logic 		  t_lru_wr, t_lru_val;
   logic [`LG_L1I_NUM_SETS-1:0] t_lru_idx;
   logic 		  t_miss, t_hit;
   /* the access counters: a lookup that starts a fill, or a hit that pushes */
   logic 		  t_cnt_acc, t_cnt_hit;
   logic 		  t_push_insn, t_push_insn2;
   
   logic 		  t_clear_fq;
   logic 		  r_flush_req, n_flush_req;
   logic 		  r_flush_complete, n_flush_complete;
   logic 		  r_fline_req, n_fline_req;      /* a per-line invalidate is pending */
   logic [`LG_L1I_NUM_SETS-1:0] r_fline_idx, n_fline_idx;
   logic 		  r_fline_one, n_fline_one;      /* FLUSH_CACHE clears just one set */
   logic 		  r_fline_complete, n_fline_complete;
   logic 		  n_delay_slot, r_delay_slot;
   logic 		  t_take_br, t_is_cflow;
   logic 		  t_update_spec_hist;
   
   logic [31:0] 	  t_insn_data, t_insn_data2;
   logic [`M_WIDTH-1:0]   t_simm;
   logic 		  t_is_call, t_is_ret;
   logic [2:0] 		  t_branch_cnt;
   logic [4:0] 		  t_branch_marker, t_spec_branch_marker;
   logic [2:0] 		  t_first_branch;
   /* branch pair: a predicted-taken direct branch in slot 1 of the fetch group is
    * pushed together with the insn before it; its delay slot is fetched next */
   logic [3:0] 		  t_gb_pd1;
   logic 		  t_gb_ok1;
   logic 		  t_gb_take1;
   logic [`M_WIDTH-1:0]   t_gb_pc1, t_gb_target1;
   logic [`M_WIDTH-1:0]   t_gb_simm1;

   logic 		  t_init_pht;
   logic [`LG_PHT_SZ-1:0] r_init_pht_idx, n_init_pht_idx;
   

   
   //always_ff@(negedge clk)
   //begin
   //$display("r_cache_pc = %x, t_branch_locs = %b, t_insn_idx = %d, t_branch_marker = %b, first_branch = %d",
   //r_cache_pc,t_branch_locs, t_insn_idx, t_branch_marker, t_first_branch);
   //end
   
   
   localparam SEXT = `M_WIDTH-16;
   insn_fetch_t t_insn, t_insn2;
   logic [3:0] t_pd, r_pd;

   
   logic [63:0] 	  r_cycle;
   always_ff@(posedge clk)
     begin
	r_cycle <= reset ? 'd0 : r_cycle + 'd1;
     end


   assign flush_complete = r_flush_complete;
   assign flush_line_complete = r_fline_complete;

   localparam BINV_CNT_BITS = LG_ALIAS_BITS + 3;   /* {colour, line in the block} */
   logic 		  r_binv_busy, n_binv_busy;
   logic [BINV_CNT_BITS-1:0] r_binv_cnt, n_binv_cnt;
   logic [`LG_PG_SZ-8:0]  r_binv_off, n_binv_off;   /* the block's offset in the page */
   logic 		  r_binv_done;
   logic 		  t_binv_fire;
   logic [31:0] 	  t_binv_va;
   assign blk_inv_done = r_binv_done;
   always_comb
     begin
	/* the set of {colour, block offset, line}: a VA with those bits, indexed as fetch does */
	t_binv_va = {{(32-`LG_PG_SZ){1'b0}}, r_binv_off, r_binv_cnt[2:0], 4'd0} |
		    (({{(32-BINV_CNT_BITS){1'b0}}, r_binv_cnt} >> 3) << `LG_PG_SZ);
	t_binv_fire = r_binv_busy && !mem_rsp_valid && (r_state != FLUSH_CACHE) && (r_state != NC_USE);
	n_binv_busy = r_binv_busy;
	n_binv_cnt = r_binv_cnt;
	n_binv_off = r_binv_off;
	if(blk_inv_req)
	  begin
	     n_binv_busy = 1'b1;
	     n_binv_cnt = 'd0;
	     n_binv_off = blk_inv_addr[`LG_PG_SZ-1:7];
	  end
	else if(t_binv_fire)
	  begin
	     n_binv_cnt = r_binv_cnt + 'd1;
	     n_binv_busy = (r_binv_cnt != {BINV_CNT_BITS{1'b1}});
	  end
     end // always_comb
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_binv_busy <= 1'b0;
	     r_binv_cnt <= 'd0;
	     r_binv_off <= 'd0;
	     r_binv_done <= 1'b0;
	  end
	else
	  begin
	     r_binv_busy <= n_binv_busy;
	     r_binv_cnt <= n_binv_cnt;
	     r_binv_off <= n_binv_off;
	     r_binv_done <= t_binv_fire && (r_binv_cnt == {BINV_CNT_BITS{1'b1}});
	  end
     end // always_ff
   
`ifdef VERILATOR
   /* NC_USE owns the valid arrays' write port: no fill can be outstanding */
   always_ff@(posedge clk)
     begin
	if((r_state == NC_USE) && mem_rsp_valid)
	  begin
	     $display("l1i: fill response in NC_USE");
	     $stop;
	  end
     end
`endif
   assign insn_valid = !fq_empty;
   assign insn_valid_two = !(fq_next_empty || fq_empty);

   
   assign restart_ack = r_restart_ack;

   assign mem_req_valid = r_mem_req_valid;
   assign mem_req_addr = r_mem_req_addr;
   assign mem_req_opcode = MEM_LW;
   assign mem_req_cacheable = r_mem_req_cacheable;
   assign mem_req_mask = 16'hffff;
   
   assign cache_hits = r_cache_hits;
   assign cache_accesses = r_cache_accesses;
   
   always_comb
     begin
	n_fq_tail_ptr = r_fq_tail_ptr;
	n_fq_head_ptr = r_fq_head_ptr;
	n_fq_next_head_ptr = r_fq_next_head_ptr;
	n_fq_next_tail_ptr = r_fq_next_tail_ptr;
	
	fq_empty = (r_fq_head_ptr == r_fq_tail_ptr);
	fq_next_empty = (r_fq_next_head_ptr == r_fq_tail_ptr);
	
	fq_full = (r_fq_head_ptr != r_fq_tail_ptr) &&
		  (r_fq_head_ptr[`LG_FQ_ENTRIES-1:0] == r_fq_tail_ptr[`LG_FQ_ENTRIES-1:0]);
	
	fq_full2 = (r_fq_head_ptr != r_fq_next_tail_ptr) &&
		   (r_fq_head_ptr[`LG_FQ_ENTRIES-1:0] == r_fq_next_tail_ptr[`LG_FQ_ENTRIES-1:0]) || fq_full;
	
	/* head and next_head are consecutive entries, so they sit in opposite banks */
	insn = r_fq_head_ptr[0] ? r_fq_b1[r_fq_head_ptr[`LG_FQ_ENTRIES-1:1]] :
	       r_fq_b0[r_fq_head_ptr[`LG_FQ_ENTRIES-1:1]];
	insn_two = r_fq_next_head_ptr[0] ? r_fq_b1[r_fq_next_head_ptr[`LG_FQ_ENTRIES-1:1]] :
		   r_fq_b0[r_fq_next_head_ptr[`LG_FQ_ENTRIES-1:1]];

	if(t_push_insn2)
	  begin
	     n_fq_tail_ptr = r_fq_tail_ptr + 'd2;
	     n_fq_next_tail_ptr = r_fq_next_tail_ptr + 'd2;
	  end
	else if(t_push_insn)
	  begin
	     n_fq_tail_ptr = r_fq_tail_ptr + 'd1;
	     n_fq_next_tail_ptr = r_fq_next_tail_ptr + 'd1;
	  end
	
	if(insn_ack && !insn_ack_two)
	  begin
	     n_fq_head_ptr = r_fq_head_ptr + 'd1;
	     n_fq_next_head_ptr = r_fq_next_head_ptr + 'd1;
	  end
	else if(insn_ack && insn_ack_two)
	  begin
	     n_fq_head_ptr = r_fq_head_ptr + 'd2;
	     n_fq_next_head_ptr = r_fq_next_head_ptr + 'd2;
	  end
     end // always_comb

   /* bank write port: the tail entry goes to bank tail[0]; a second push goes to
    * the other bank at next_tail's row */
   logic 		  t_fq_wr0, t_fq_wr1;
   logic [`LG_FQ_ENTRIES-2:0] t_fq_wr_row0, t_fq_wr_row1;
   insn_fetch_t t_fq_wr_data0, t_fq_wr_data1;
   always_comb
     begin
	t_fq_wr0 = 1'b0;
	t_fq_wr1 = 1'b0;
	t_fq_wr_row0 = r_fq_tail_ptr[`LG_FQ_ENTRIES-1:1];
	t_fq_wr_row1 = r_fq_tail_ptr[`LG_FQ_ENTRIES-1:1];
	t_fq_wr_data0 = t_insn;
	t_fq_wr_data1 = t_insn;
	if(t_push_insn | t_push_insn2)
	  begin
	     if(r_fq_tail_ptr[0])
	       begin
		  t_fq_wr1 = 1'b1;
		  t_fq_wr_row1 = r_fq_tail_ptr[`LG_FQ_ENTRIES-1:1];
		  t_fq_wr_data1 = t_insn;
		  t_fq_wr0 = t_push_insn2;
		  t_fq_wr_row0 = r_fq_next_tail_ptr[`LG_FQ_ENTRIES-1:1];
		  t_fq_wr_data0 = t_insn2;
	       end
	     else
	       begin
		  t_fq_wr0 = 1'b1;
		  t_fq_wr_row0 = r_fq_tail_ptr[`LG_FQ_ENTRIES-1:1];
		  t_fq_wr_data0 = t_insn;
		  t_fq_wr1 = t_push_insn2;
		  t_fq_wr_row1 = r_fq_next_tail_ptr[`LG_FQ_ENTRIES-1:1];
		  t_fq_wr_data1 = t_insn2;
	       end
	  end
     end // always_comb

   always_ff@(posedge clk)
     begin
	if(t_fq_wr0)
	  begin
	     r_fq_b0[t_fq_wr_row0] <= t_fq_wr_data0;
	  end
	if(t_fq_wr1)
	  begin
	     r_fq_b1[t_fq_wr_row1] <= t_fq_wr_data1;
	  end
     end // always_ff@ (posedge clk)

   /* mini-ITTAGE lookup + retire update.  Entry layout: [ITT_W-1] valid,
    * [ITT_W-2 -: ITT_TAG_W] tag, [M_WIDTH+1:M_WIDTH] conf, [M_WIDTH-1:0] target. */
   always_comb
     begin
	t_itt_hit = r_itt_out[ITT_W-1] && (r_itt_out[ITT_W-2:`M_WIDTH+2] == r_itt_tag);
	t_ittu_idx = r_bpu_itt_idx[branch_bpu_idx];
	t_ittu_tag = r_bpu_itt_tag[branch_bpu_idx];
	t_ittu_hit = r_bpu_itt_hit[branch_bpu_idx];
	t_ittu_ent = r_bpu_itt_ent[branch_bpu_idx];
	t_ittu_conf = t_ittu_ent[`M_WIDTH+1:`M_WIDTH];
	t_itt_wr = 1'b0;
	t_itt_wr_data = {1'b1, t_ittu_tag, t_ittu_conf, branch_target};
	if(t_init_pht)
	  begin
	     t_itt_wr = 1'b1;
	     t_itt_wr_data = 'd0;
	  end
	else if(branch_pc_valid && branch_is_indirect)
	  begin
	     if(t_ittu_hit)
	       begin
		  /* the ITT provided: confirm, or weaken and finally replace the target */
		  t_itt_wr = 1'b1;
		  if(!branch_fault)
		    begin
		       t_itt_wr_data = {1'b1, t_ittu_tag, (t_ittu_conf == 2'd3) ? 2'd3 : t_ittu_conf + 2'd1, branch_target};
		    end
		  else if(t_ittu_conf != 2'd0)
		    begin
		       t_itt_wr_data = {t_ittu_ent[ITT_W-1:`M_WIDTH+2], t_ittu_conf - 2'd1, t_ittu_ent[`M_WIDTH-1:0]};
		    end
		  else
		    begin
		       t_itt_wr_data = {1'b1, t_ittu_tag, 2'd0, branch_target};
		    end
	       end
	     else if(branch_fault)
	       begin
		  /* the BTB provided and missed: allocate here (if the slot is free), else age it */
		  t_itt_wr = 1'b1;
		  t_itt_wr_data = (!t_ittu_ent[ITT_W-1] || (t_ittu_conf == 2'd0)) ?
				  {1'b1, t_ittu_tag, 2'd0, branch_target} :
				  {t_ittu_ent[ITT_W-1:`M_WIDTH+2], t_ittu_conf - 2'd1, t_ittu_ent[`M_WIDTH-1:0]};
	       end
	  end
     end

   ram1r1w #(.WIDTH(ITT_W), .LG_DEPTH(`LG_ITT_SZ)) itt
     (
      .clk(clk),
      .rd_addr(t_itt_n_idx),
      .wr_addr(t_init_pht ? r_init_pht_idx[`LG_ITT_SZ-1:0] : t_ittu_idx),
      .wr_data(t_itt_wr_data),
      .wr_en(t_itt_wr),
      .rd_data(r_itt_out)
      );

   always_ff@(posedge clk)
     begin
	if(reset) 
	  begin
	     r_btb_valid <= 'd0;
	  end
	else if(branch_pc_valid && branch_is_indirect)
	  begin
	     r_btb_valid[r_bpu_btb_idx[branch_bpu_idx]] <= 1'b1;
	  end
     end // always_ff@ (posedge clk)

   
   always_ff@(posedge clk)
     begin
	/* train on every retired indirect jump (not just at a mispredict's restart),
	 * at the index its fetch group looked up */
	if(branch_pc_valid && branch_is_indirect)
	  begin
	     r_btb[r_bpu_btb_idx[branch_bpu_idx]] <= branch_target;
	  end	
     end // always_ff@ (posedge clk)

   always_ff@(posedge clk)
     begin
	/* cold/invalid entry -> POISON, not zero: see BTB_POISON_PC in machine.vh */
	r_btb_pc <= reset ? `BTB_POISON_PC : 
		    r_btb_valid[t_btb_n_idx] ? r_btb[t_btb_n_idx] : `BTB_POISON_PC;
	r_btb_idx <= t_btb_n_idx;
	r_itt_idx <= t_itt_n_idx;
	r_itt_tag <= t_itt_n_tag;
	
     end


   mipsseg seg0 (
		 .v_addr(n_cache_pc),
		 .l_addr(w_la_pc),
		 .cache(w_cached),
		 .mapped(w_mapped),
		 .seg(w_seg),
		 .bad_perms(w_bad_perms),    /* i-side AdEL: harvested below into r_bad_va */
		 .erl(1'b0),                 /* TODO: ERL kuseg fetch (unmapped) is not wired to the I-side */
		 .in_kernel_mode(in_kernel_mode),
		 .in_supervisor_mode(in_supervisor_mode),
		 .in_user_mode(in_user_mode),
		 .in_64b_kernel_mode(in_64b_kernel_mode),
		 .in_64b_supervisor_mode(in_64b_supervisor_mode),
		 .in_64b_user_mode(in_64b_user_mode)
		 );

   /* I-side TLB: translates kuseg/kseg2 fetch addresses */
   wire [`PA_WIDTH-1:0] w_itlb_pa;
   wire 		w_itlb_hit;
   wire 		w_itlb_valid;   /* V bit of matched page */

   /* micro-ITLB fast path: combinational lookup (w_ufast_*, aligned to w_la_pc =
    * seg(n_cache_pc)), registered to r_ufast_* to line up with r_cache_pc/r_mapped
    * one stage later.  install_en re-loads the micro-TLB from the 48-way when a
    * prime lands a hit (r_itlb_ready & w_itlb_hit). */
   wire 		w_ufast_hit, w_ufast_valid;
   wire [`PA_WIDTH-1:0] w_ufast_pa;
   logic 		r_ufast_hit, r_ufast_valid;
   logic [`PA_WIDTH-1:0] r_ufast_pa;
   wire 		w_itlb_install = r_itlb_ready & w_itlb_hit;

   wire [5:0] 		w_itlb_index;
   wire 		w_itlb_odd;
   wire [`N_TLB_ENTRIES-1:0] w_itlb_okv0, w_itlb_okv1;
   itlb u_itlb (
		       .clk(clk),
		       .reset(reset),
		       .asid(asid),
`ifdef VIVT_L1I
		       /* VIVT: the JTLB serves only the slow path, so it looks up the
			* REGISTERED fetch address (off the next-PC -> mipsseg recurrence);
			* WAIT_FOR_TLB's dwell still covers the extra cycle (see there) */
		       .active(r_mapped),
		       .req(1'b1),
		       .va(r_la_pc),
`else
		       .active(w_mapped),
		       .req(1'b1),
		       .va(w_la_pc),
`endif
		       .pa(w_itlb_pa),
		       .hit(w_itlb_hit),
		       .hit_index(w_itlb_index),
		       .dirty(),
		       .valid(w_itlb_valid),
		       .cache_attr(),     /* i-side cacheability unused (i-fetch cached) */
		       .out_of_range(),   /* i-side address-error: TODO (d-side first) */
		       .tlb_entry_in_valid(tlb_entry_in_valid),
		       .tlb_entry_in(tlb_entry_in),
`ifdef VIVT_L1I
		       .install_en(1'b0),   /* VIVT: no micro-ITLB (never installs, prunes away) */
`else
		       .install_en(w_itlb_install),
`endif
		       .ufast_hit(w_ufast_hit),
		       .ufast_pa(w_ufast_pa),
		       .ufast_valid(w_ufast_valid),
		       .odd(w_itlb_odd),
		       .okv0(w_itlb_okv0),
		       .okv1(w_itlb_okv1)
		       );

   always@(posedge clk)
     begin
	r_tlb_pc <= reset ? 'd0 : w_la_pc;
	r_la_pc <= reset ? 'd0 : w_la_pc;
	r_cached <= reset ? 1'b0 : w_cached;
	r_mapped <= reset ? 1'b0 : w_mapped;
	r_bad_va <= reset ? 1'b0 : w_bad_perms;
     end

   /* register the micro-TLB lookup one stage so it aligns with r_cache_pc/r_mapped */
   always_ff@(posedge clk)
     begin
	r_ufast_hit   <= reset ? 1'b0 : w_ufast_hit;
	r_ufast_valid <= reset ? 1'b0 : w_ufast_valid;
	r_ufast_pa    <= reset ? 'd0  : w_ufast_pa;
     end

`ifdef VIVT_L1I
   /* ---------------- VIVT L1I ----------------
    * Each way also holds {vtag, ti, odd, ep} (iv_tag) and a key-valid bit (r_ikv).  A
    * MAPPED fetch hits when the line is valid and key-valid, the VA tag matches, and the
    * key is current (ep == epoch[ti], entry ti still valid for this ASID), with no TLB
    * write or ASID change in flight (stale).  The way is picked by the VA tag compare
    * alone -- only it sits on the way-mux path; the key just gates the hit.  Two VA-tag
    * matches in one set can only be a stale and a current binding of one VA (a current
    * key names the line's PA, and a set never holds a PA twice): way 1 wins, and a stale
    * way 1 just misses.  An UNMAPPED fetch keeps the PA-tag compare (its PA is r_la_pc,
    * a flop).
    *
    * A mapped VIVT miss takes WAIT_FOR_TLB (the JTLB, now looking up the registered
    * fetch address) and the consume after it runs the PA-tag compare as before; a PA hit
    * there REBINDS the way (vtag + the key, read in that cycle), a PA miss captures the
    * key and its fill installs it.  Kill-on-write (Murphi FILL_GUARD=2; the L1I has one
    * miss in flight): the key is dropped -- rebind skipped, fill installed key-invalid --
    * if any TLB write landed since the WAIT began (r_iv_tlbw, held through the fill) or is
    * in the stale window, so a key always matches the translation the JTLB gave and no
    * fetch-side quiesce is needed (the D side keeps its drain, dsheffie 12-17). */
   localparam IV_VT_BITS = 2 + `SEGBITS - `LG_PG_SZ;
`ifdef VIVT_EP_BITS
   localparam IV_EP_BITS = `VIVT_EP_BITS;   /* sim: tiny epochs to exercise the wrap */
`else
   localparam IV_EP_BITS = 10;
`endif
   typedef struct packed {
      logic [IV_VT_BITS-1:0] vt;
      logic [5:0] 	     ti;
      logic 		     odd;
      logic [IV_EP_BITS-1:0] ep;
   } iv_t;

   iv_t r_iv_out0, r_iv_out1, t_iv_wr;
   logic t_iv_rebind, t_iv_wr0, t_iv_wr1;
   logic [L1I_NUM_SETS-1:0] r_ikv0, r_ikv1;
   logic r_ikv_out0, r_ikv_out1;
   logic r_iv_fillconf;   /* the array read raced a fill to its set: outputs are old */
   logic r_iv_tlbw;       /* a TLB write since this WAIT_FOR_TLB began */
   iv_t r_iv_fill, n_iv_fill;           /* the key a mapped miss captured for its fill */
   logic r_iv_fill_ok, n_iv_fill_ok;
   logic t_iv_fill_kv;                  /* the fill installs its key */
   iv_t t_iv_wdata;
   logic [`LG_L1I_NUM_SETS-1:0] t_iv_widx;
   logic t_iv_we0, t_iv_we1;
   wire [IV_EP_BITS-1:0] w_iv_ep0, w_iv_ep1, w_iv_ep_cap;
   wire w_iv_wrap, w_iv_stale;
   wire [IV_VT_BITS-1:0] w_iv_vt = {r_cache_pc[63:62], r_cache_pc[`SEGBITS-1:`LG_PG_SZ]};

`ifdef VIVT_BUG_NOBUMP_I
   localparam IV_BUG_NOBUMP = 1;   /* sim control: the I-side checker must fire */
`else
   localparam IV_BUG_NOBUMP = 0;
`endif
   vivt_key #(.EP_BITS(IV_EP_BITS), .BUG_NOBUMP(IV_BUG_NOBUMP)) ikey
     (
      .clk(clk),
      .reset(reset),
      .asid(asid),
      .tlb_entry_in_valid(tlb_entry_in_valid),
      .tlb_entry_in(tlb_entry_in),
      .rd_ti(r_iv_out0.ti),
      .rd_ep(w_iv_ep0),
      .cap_ti(r_iv_out1.ti),
      .cap_ep(w_iv_ep1),
      .rd2_ti(w_itlb_index),
      .rd2_ep(w_iv_ep_cap),
      .wrap(w_iv_wrap),
      .stale(w_iv_stale)
      );

   ram1r1w #(.WIDTH($bits(iv_t)), .LG_DEPTH(`LG_L1I_NUM_SETS)) iv_tag0
     (
      .clk(clk),
      .rd_addr(t_cache_idx),
      .wr_addr(t_iv_widx),
      .wr_data(t_iv_wdata),
      .wr_en(t_iv_we0),
      .rd_data(r_iv_out0)
      );

   ram1r1w #(.WIDTH($bits(iv_t)), .LG_DEPTH(`LG_L1I_NUM_SETS)) iv_tag1
     (
      .clk(clk),
      .rd_addr(t_cache_idx),
      .wr_addr(t_iv_widx),
      .wr_data(t_iv_wdata),
      .wr_en(t_iv_we1),
      .rd_data(r_iv_out1)
      );

   always_ff@(posedge clk)
     begin
	if(reset || w_iv_wrap)
	  begin
	     r_ikv0 <= '0;
	     r_ikv1 <= '0;
	  end
	else
	  begin
	     if(t_iv_wr0)
	       begin
		  r_ikv0[r_cache_idx] <= 1'b1;
	       end
	     if(t_iv_wr1)
	       begin
		  r_ikv1[r_cache_idx] <= 1'b1;
	       end
	     /* a fill replaces the line: its key is the miss's, if it survived */
	     if(mem_rsp_valid && !r_fill_way)
	       begin
		  r_ikv0[r_miss_pc[IDX_STOP-1:IDX_START]] <= t_iv_fill_kv;
	       end
	     if(mem_rsp_valid && r_fill_way)
	       begin
		  r_ikv1[r_miss_pc[IDX_STOP-1:IDX_START]] <= t_iv_fill_kv;
	       end
	  end
	r_ikv_out0 <= r_ikv0[t_cache_idx];
	r_ikv_out1 <= r_ikv1[t_cache_idx];
	r_iv_fillconf <= mem_rsp_valid && (r_miss_pc[IDX_STOP-1:IDX_START] == t_cache_idx);
	r_iv_fill <= n_iv_fill;
	r_iv_fill_ok <= reset ? 1'b0 : n_iv_fill_ok;
	r_iv_tlbw <= reset ? 1'b0 :
		     ((r_state != WAIT_FOR_TLB) && (n_state == WAIT_FOR_TLB)) ? 1'b0 :
		     (r_iv_tlbw | tlb_entry_in_valid);
     end // always_ff

   logic w_iv_vtm0, w_iv_vtm1, w_iv_kok0, w_iv_kok1, w_iv_hit;
   always_comb
     begin
	w_iv_vtm0 = r_valid_out0 && r_ikv_out0 && (r_iv_out0.vt == w_iv_vt);
	w_iv_vtm1 = r_valid_out1 && r_ikv_out1 && (r_iv_out1.vt == w_iv_vt);
	w_iv_kok0 = (r_iv_out0.ep == w_iv_ep0) &&
		    (r_iv_out0.odd ? w_itlb_okv1[r_iv_out0.ti] : w_itlb_okv0[r_iv_out0.ti]);
	w_iv_kok1 = (r_iv_out1.ep == w_iv_ep1) &&
		    (r_iv_out1.odd ? w_itlb_okv1[r_iv_out1.ti] : w_itlb_okv0[r_iv_out1.ti]);
	w_iv_hit = r_mapped && !r_bad_va && !w_iv_stale && !r_iv_fillconf &&
		   (w_iv_vtm1 ? w_iv_kok1 : (w_iv_vtm0 && w_iv_kok0));
     end // always_comb

   /* NC_USE: an uncached fill is consumed once, then dropped, and it carries no key.  A
    * mapped one is translated by its own miss (r_mem_req_addr; a miss is sent only on a
    * valid JTLB hit) while no TLB write has landed since that lookup -- going back to
    * WAIT_FOR_TLB would drop the line and refetch it forever. */
   wire 		w_nc_xl = (r_state == NC_USE) && !r_iv_tlbw && !w_iv_stale;
   /* the JTLB result is valid only on the consume after WAIT_FOR_TLB (r_itlb_ready) */
   wire 		w_xl_rdy = r_itlb_ready || w_nc_xl;
   wire 		w_eff_hit   = r_itlb_ready ? w_itlb_hit : (w_nc_xl || w_iv_hit);
   wire 		w_eff_valid = r_itlb_ready ? w_itlb_valid : 1'b1;
   assign w_tlb_pc = !r_mapped ? r_la_pc[`PA_WIDTH-1:0] :
		     (r_state == NC_USE) ? {r_mem_req_addr[`PA_WIDTH-1:`LG_L1D_CL_LEN], r_la_pc[`LG_L1D_CL_LEN-1:0]} :
		     w_itlb_pa;

   wire w_conv0 = r_valid_out0 & (r_tag_out0 == w_tlb_pc[(`PA_WIDTH-1):TAG_LSB]);
   wire w_conv1 = r_valid_out1 & (r_tag_out1 == w_tlb_pc[(`PA_WIDTH-1):TAG_LSB]);
   wire w_ivpath = r_mapped && !w_xl_rdy;
   wire w_sel1 = w_ivpath ? w_iv_vtm1 : w_conv1;
   wire w_hit0 = w_ivpath ? (w_iv_hit && !w_iv_vtm1) : w_conv0;
   wire w_hit1 = w_ivpath ? (w_iv_hit && w_iv_vtm1) : w_conv1;

   always_comb
     begin
	t_iv_wr.vt = w_iv_vt;
	t_iv_wr.ti = w_itlb_index;
	t_iv_wr.odd = w_itlb_odd;
	t_iv_wr.ep = w_iv_ep_cap;
	/* rebind: the slow-path consume found the line by its PA */
	t_iv_rebind = (r_state == ACTIVE) && r_req && r_mapped && r_itlb_ready &&
		      w_itlb_hit && w_itlb_valid && !r_bad_va &&
		      !w_iv_stale && !r_iv_tlbw && !r_iv_fillconf;
	t_iv_wr0 = t_iv_rebind && w_conv0 && !w_conv1;
	t_iv_wr1 = t_iv_rebind && w_conv1;
	/* a slow-path PA miss captures the key for its fill (ACTIVE's t_miss arm starts the
	 * fill exactly when this consume misses) */
	n_iv_fill = r_iv_fill;
	n_iv_fill_ok = r_iv_fill_ok;
	if((r_state == ACTIVE) && t_miss)
	  begin
	     n_iv_fill = t_iv_wr;
	     n_iv_fill_ok = t_iv_rebind && r_cached;
	  end
	t_iv_fill_kv = r_iv_fill_ok && r_mem_req_cacheable && !r_iv_tlbw && !tlb_entry_in_valid &&
		       !w_iv_stale;
	/* one write port: a rebind (ACTIVE) and a fill (INJECT_RELOAD) never share a cycle */
	t_iv_wdata = mem_rsp_valid ? r_iv_fill : t_iv_wr;
	t_iv_widx = mem_rsp_valid ? r_miss_pc[IDX_STOP-1:IDX_START] : r_cache_idx;
	t_iv_we0 = mem_rsp_valid ? !r_fill_way : t_iv_wr0;
	t_iv_we1 = mem_rsp_valid ? r_fill_way : t_iv_wr1;
     end // always_comb

`ifdef VERILATOR
   /* sim-only reference: a 1-cycle CAM on the old timing (seg(n_cache_pc)), aligned with
    * r_cache_pc, checks every VIVT fast hit: same PA line, translation present and valid */
   wire [`PA_WIDTH-1:0] w_ichk_pa;
   wire w_ichk_hit, w_ichk_valid;
   tlb itlb_chk (
	     .clk(clk),
	     .reset(reset),
	     .asid(asid),
	     .active(w_mapped),
	     .req(1'b1),
	     .va(w_la_pc),
	     .pa(w_ichk_pa),
	     .hit(w_ichk_hit),
	     .hit_index(),
	     .dirty(),
	     .valid(w_ichk_valid),
	     .cache_attr(),
	     .out_of_range(),
	     .tlb_entry_in_valid(tlb_entry_in_valid),
	     .tlb_entry_in(tlb_entry_in),
	     .odd(),
	     .okv0(),
	     .okv1(),
	     .okd0(),
	     .okd1()
	     );
   longint unsigned r_iv_fast, r_iv_slow, r_iv_rebinds, r_iv_wraps, r_iv_viol;
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_iv_fast <= 0;
	     r_iv_slow <= 0;
	     r_iv_rebinds <= 0;
	     r_iv_wraps <= 0;
	     r_iv_viol <= 0;
	  end
	else
	  begin
	     if((r_state == ACTIVE) && t_hit && w_ivpath)
	       begin
		  r_iv_fast <= r_iv_fast + 1;
		  if(!(w_ichk_hit && w_ichk_valid &&
		       (w_ichk_pa[`PA_WIDTH-1:TAG_LSB] == (w_iv_vtm1 ? r_tag_out1 : r_tag_out0))))
		    begin
		       r_iv_viol <= r_iv_viol + 1;
		       $display("VIVT-I-VIOLATION cyc=%0d pc=%x chk_pa=%x tag0=%x tag1=%x sel1=%b hit=%b v=%b",
				r_cycle, r_cache_pc, w_ichk_pa, r_tag_out0, r_tag_out1, w_iv_vtm1,
				w_ichk_hit, w_ichk_valid);
		    end
	       end
	     if((r_state != WAIT_FOR_TLB) && (n_state == WAIT_FOR_TLB))
	       begin
		  r_iv_slow <= r_iv_slow + 1;
	       end
	     if(t_iv_wr0 || t_iv_wr1)
	       begin
		  r_iv_rebinds <= r_iv_rebinds + 1;
	       end
	     if(w_iv_wrap)
	       begin
		  r_iv_wraps <= r_iv_wraps + 1;
	       end
	  end
     end // always_ff
   final
     begin
	$display("VIVT-I: fast %0d slow %0d rebind %0d wraps %0d VIOLATIONS %0d",
		 r_iv_fast, r_iv_slow, r_iv_rebinds, r_iv_wraps, r_iv_viol);
     end
`endif // VERILATOR
`else // !VIVT_L1I
   /* effective (source-agnostic) itlb result: a micro-TLB hit short-circuits the
    * 48-way so the consume/fault logic below is oblivious to which supplied the PA. */
   wire 		w_eff_hit   = w_itlb_hit | r_ufast_hit;
   wire 		w_eff_valid = r_ufast_hit ? r_ufast_valid : w_itlb_valid;
   wire [`PA_WIDTH-1:0] w_eff_pa = r_ufast_hit ? r_ufast_pa : w_itlb_pa;

   /* For mapped (kuseg) addresses use TLB-translated PA; unmapped uses mipsseg output directly */
   assign w_tlb_pc = (r_mapped && w_eff_hit) ? w_eff_pa : r_la_pc[`PA_WIDTH-1:0];
   
   wire w_hit0 = r_valid_out0 & (r_tag_out0 == w_tlb_pc[(`PA_WIDTH-1):TAG_LSB]);
   wire w_hit1 = r_valid_out1 & (r_tag_out1 == w_tlb_pc[(`PA_WIDTH-1):TAG_LSB]);
   wire w_sel1 = w_hit1;
`endif // VIVT_L1I
   always_comb
     begin
	t_array_out = w_sel1 ? r_array_out1 : r_array_out0;
	t_jump_out = w_sel1 ? r_jump_out1 : r_jump_out0;
     end
   //always@(negedge clk)
   //begin
   //if(r_req)
   //begin
   //$display("w_tlb_pc %x, hit %b, r_cache_tag %x",
   //w_tlb_pc[31:IDX_STOP], w_hit, r_cache_tag);
   //
   //
   //end
   //end
   always_comb
     begin
	n_pc = r_pc;
	n_miss_pc = r_miss_pc;
	n_fill_way = r_fill_way;
	n_cache_pc = 'd0;
	n_state = r_state;
	n_restart_ack = 1'b0;
	n_flush_req = r_flush_req | flush_req;
	n_fline_req = r_fline_req | flush_line_req;
	n_fline_idx = flush_line_req ? flush_line_idx : r_fline_idx;
	n_fline_one = r_fline_one;
	n_fline_complete = 1'b0;
	n_flush_complete = 1'b0;
	n_delay_slot = r_delay_slot;
	t_cache_idx = 'd0;
	t_cache_tag = 'd0;
	n_req = 1'b0;
	t_cnt_acc = 1'b0;
	t_cnt_hit = 1'b0;
	n_mem_req_valid = 1'b0;
	n_mem_req_addr = r_mem_req_addr;
	n_mem_req_cacheable = r_mem_req_cacheable;
	
	n_resteer_bubble = 1'b0;
	n_itlb_ready = 1'b0;   /* 1 only for the cycle after WAIT_FOR_TLB primes */
	n_tlb_wait = r_tlb_wait;
	t_next_spec_rs_tos = r_spec_rs_tos+'d1;
	n_restart_req = restart_valid | r_restart_req;

	/* I-TLB fault: mapped address with no TLB entry (refill) or V=0 (invalid).
	 * In these cases suppress normal cache hit/miss — the pipeline will take
	 * an ITLB exception instead of trying to fetch from memory. */
	if(r_mapped && !(w_eff_hit && w_eff_valid))
	  begin
	     t_miss = 1'b0;
	     t_hit  = 1'b0;
	  end
	else
	  begin
	     t_miss = r_req & !(w_hit0 | w_hit1);
	     t_hit  = r_req & (w_hit0 | w_hit1);
	  end

	t_insn_idx = r_cache_pc[WORD_STOP-1:WORD_START];
	
	t_pd = select_pd(t_jump_out, t_insn_idx);

	t_insn_data  = select_cl32(t_array_out, t_insn_idx);
	t_insn_data2 = select_cl32(t_array_out, t_insn_idx + 2'd1);


	t_branch_marker = {1'b1,
			   select_pd(t_jump_out, 'd3) != 4'd0,
                           select_pd(t_jump_out, 'd2) != 4'd0,
                           select_pd(t_jump_out, 'd1) != 4'd0,
                           select_pd(t_jump_out, 'd0) != 4'd0
                           } >> t_insn_idx;

	/* the 2-bit counter for the instruction actually being fetched */
	/* only the MSB (the direction) is consumed; the LSB stays the bimodal's */
	t_pht_out = (t_insn_idx == 2'd0) ? {w_pred_vec[0], r_pht_out_vec[0]} :
		    (t_insn_idx == 2'd1) ? {w_pred_vec[1], r_pht_out_vec[2]} :
		    (t_insn_idx == 2'd2) ? {w_pred_vec[2], r_pht_out_vec[4]} :
		    {w_pred_vec[3], r_pht_out_vec[6]};

	/* Predicted-TAKEN per slot: a conditional branch (pd==1) predicted not-taken
	 * does NOT end the fetch group, and neither does a non-branch.  This is the
	 * whole point -- the old marker used (pd != 0), so ~7-8% of instructions
	 * (not-taken conditional branches) truncated a group for no reason. */
	t_tcb0 = ~((((select_pd(t_jump_out, 'd0) == 4'd1) & ~w_pred_vec[0]) |
		    (select_pd(t_jump_out, 'd0) == 4'd0)));
	t_tcb1 = ~((((select_pd(t_jump_out, 'd1) == 4'd1) & ~w_pred_vec[1]) |
		    (select_pd(t_jump_out, 'd1) == 4'd0)));
	t_tcb2 = ~((((select_pd(t_jump_out, 'd2) == 4'd1) & ~w_pred_vec[2]) |
		    (select_pd(t_jump_out, 'd2) == 4'd0)));
	t_tcb3 = ~((((select_pd(t_jump_out, 'd3) == 4'd1) & ~w_pred_vec[3]) |
		    (select_pd(t_jump_out, 'd3) == 4'd0)));

	t_spec_branch_marker = ({1'b1, t_tcb3, t_tcb2, t_tcb1, t_tcb0} >> t_insn_idx);

	
	t_first_branch = 'd7;
	casez(t_spec_branch_marker)
	  5'b????1:
	    t_first_branch = 'd0;
	  5'b???10:
	    t_first_branch = 'd1;
	  5'b??100:
	    t_first_branch = 'd2;
	  5'b?1000:
	    t_first_branch = 'd3;
	  5'b10000:
	    t_first_branch = 'd4;
	  default:
	    t_first_branch = 'd7;
	endcase

	/* branch pair: the first predicted-taken insn is slot 1 (relative to
	 * t_insn_idx) and is a direct branch -- conditional (1, predicted taken by
	 * the same counter t_tcb* used), likely (2), j (3), b (8).  Calls (5/9)
	 * push the return stack with their own pc and BTB/return targets (4/6/7)
	 * are looked up for the head slot, so those keep the branch-alone path.
	 * [slot 0, branch] are pushed together; the delay slot (next 16B line when
	 * idx == 2) is fetched sequentially next cycle, then the target. */
	t_gb_pd1 = select_pd(t_jump_out, t_insn_idx + 2'd1);
	t_gb_pc1 = r_cache_pc + 'd4;
	t_gb_simm1 = {{SEXT{t_insn_data2[15]}},t_insn_data2[15:0]};
	t_gb_target1 = (t_gb_pd1 == 4'd3) ? {t_gb_pc1[`M_WIDTH-1:28], t_insn_data2[25:0], 2'd0} :
		       ((t_gb_pc1 + 'd4) + {t_gb_simm1[`M_WIDTH-3:0], 2'd0});
	t_gb_ok1 = (t_first_branch == 'd1) && (t_insn_idx <= 2'd2) && !fq_full2 &&
		   ((t_gb_pd1 == 4'd1) || (t_gb_pd1 == 4'd2) || (t_gb_pd1 == 4'd3) || (t_gb_pd1 == 4'd8));

	t_branch_cnt = {2'd0, select_pd(t_jump_out, 'd0) != 4'd0} +
		       {2'd0, select_pd(t_jump_out, 'd1) != 4'd0} +
		       {2'd0, select_pd(t_jump_out, 'd2) != 4'd0} +
		       {2'd0, select_pd(t_jump_out, 'd3) != 4'd0};
	
		
	t_simm = {{SEXT{t_insn_data[15]}},t_insn_data[15:0]};
	t_clear_fq = 1'b0;
	t_push_insn = 1'b0;
	t_push_insn2 = 1'b0;
	t_take_br = 1'b0;
	t_is_cflow = 1'b0;
	t_gb_take1 = 1'b0;
	t_update_spec_hist = 1'b0;
	t_is_call = 1'b0;
	t_is_ret = 1'b0;
	t_init_pht = 1'b0;
	n_init_pht_idx = r_init_pht_idx;
	
	case(r_state)
	  INITIALIZE:
	    begin
	       n_state = INIT_PHT;
	    end
	  INIT_PHT:
	    begin
	       t_init_pht = 1'b1;
	       n_init_pht_idx = r_init_pht_idx + 'd1;
	       if(r_init_pht_idx == (PHT_ENTRIES-1))
		 begin
		    n_state = FLUSH_CACHE;	       
		    t_cache_idx = 0;
		 end
	    end
	  IDLE:
	    begin
	       if(n_restart_req)
		 begin
		    n_restart_ack = 1'b1;
		    n_restart_req = 1'b0;
		    n_pc = restart_pc;
		    n_state = ACTIVE;
		    t_clear_fq = 1'b1;
		 end
	    end	  
	  ACTIVE, NC_USE:
	    begin
	       t_cache_idx = r_pc[IDX_STOP-1:IDX_START];
	       t_cache_tag = r_pc[(`PA_WIDTH-1):TAG_LSB];
	       /* accessed with this address */
	       n_cache_pc = r_pc;
	       n_req = 1'b1;
	       n_pc = r_pc + 'd4;
	       if(r_resteer_bubble)
		 begin
		    //do nothing?
		 end
	       else if(n_flush_req)
		 begin
		    n_flush_req = 1'b0;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = 0;
		 end
	       else if(n_fline_req)
		 begin
		    n_fline_req = 1'b0;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = n_fline_idx;
		    n_fline_one = 1'b1;
		 end
	       else if(n_restart_req)
		 begin
		    n_restart_ack = 1'b1;
		    n_restart_req = 1'b0;
		    n_delay_slot = 1'b0;
		    n_pc = restart_pc;
		    n_req = 1'b0;
		    n_state = ACTIVE;
		    t_clear_fq = 1'b1;
		 end // if (n_restart_req)
`ifdef VIVT_L1I
	       else if(r_req && r_mapped && !w_xl_rdy && !w_iv_hit)
`else
	       else if(r_req && r_mapped && !r_itlb_ready && !r_ufast_hit)
`endif
		 begin
		    /* MICRO-ITLB always-miss: this mapped fetch's translation is not yet
		     * primed.  Go prime the (2-cycle) JTLB in WAIT_FOR_TLB, holding
		     * va = r_cache_pc's translation.  r_pc (may be a branch target for a
		     * delay-slot fetch) is preserved so the fetch stream resumes correctly.
		     * On return r_itlb_ready=1 and the normal consume runs with the now-
		     * valid registered itlb outputs. */
		    n_pc = r_pc;
		    n_miss_pc = r_cache_pc;
		    n_tlb_wait = 2'd0;
		    n_state = WAIT_FOR_TLB;
		 end
	       else if(r_req && r_cache_pc[1:0] != 2'b00 && !fq_full)
		 begin
		    t_push_insn = 1'b1;
		    n_pc = r_cache_pc + 'd4;
		 end
	       else if(r_req && r_cache_pc[1:0] != 2'b00 && fq_full)
		 begin
		    n_pc = r_pc;
		    n_miss_pc = r_cache_pc;
		    n_state = WAIT_FOR_NOT_FULL;
		 end
	       else if(r_req && r_mapped && !(w_eff_hit && w_eff_valid) && !fq_full)
		 begin
		    t_push_insn = 1'b1;
		    n_pc = r_cache_pc + 'd4;
		 end
	       else if(r_req && r_mapped && !(w_eff_hit && w_eff_valid) && fq_full)
		 begin
		    n_pc = r_pc;
		    n_miss_pc = r_cache_pc;
		    n_state = WAIT_FOR_NOT_FULL;
		 end
	       else if(t_miss)
		 begin
		    t_cnt_acc = 1'b1;
		    n_state = INJECT_RELOAD;
		    n_mem_req_addr = {w_tlb_pc[`PA_WIDTH-1:`LG_L1D_CL_LEN],
				      {`LG_L1D_CL_LEN{1'b0}}};
		    n_mem_req_cacheable = r_cached;
		    n_mem_req_valid = 1'b1;
		    n_miss_pc = r_cache_pc;
		    n_pc = r_pc;
		    /* victim: an invalid way first, else the set's LRU way */
		    n_fill_way = !r_valid_out0 ? 1'b0 : !r_valid_out1 ? 1'b1 : r_lru_out;
		 end
	       else if(t_hit && !fq_full)
		 begin
		    t_cnt_acc = 1'b1;
		    t_cnt_hit = 1'b1;
		    t_update_spec_hist = (t_pd != 4'd0);
		    if(t_pd == 4'd5 || t_pd == 4'd3)
		      begin
			 t_is_cflow = 1'b1;
			 n_delay_slot = 1'b1;
			 t_take_br = 1'b1;
			 t_is_call = (t_pd == 4'd5);
			 //if(t_is_call) $display("predict jal at %x will return to %x",
			 //r_cache_pc, r_cache_pc+'d8);
			 n_pc = {r_cache_pc[`M_WIDTH-1:28], t_insn_data[25:0], 2'd0};
		      end
		    else if(t_pd == 4'd8)
		      begin
			 t_is_cflow = 1'b1;			 
			 n_delay_slot = 1'b1;
			 t_take_br = 1'b1;
			 n_pc = ((r_cache_pc + 'd4) + {t_simm[`M_WIDTH-3:0], 2'd0});
		      end
		    else if(t_pd == 4'd2)
		      begin
			 //$display("decoded likely branch @ %x", r_cache_pc);
			 //treat as always taken for simplicity
			 t_is_cflow = 1'b1;			 
			 n_delay_slot = 1'b1;
			 t_take_br = 1'b1;
			 n_pc = ((r_cache_pc + 'd4) + {t_simm[`M_WIDTH-3:0], 2'd0});
		      end
		    else if(t_pd == 4'd9)
		      begin
			 /* REGIMM branch-and-link: rt 16 BLTZAL / 17 BGEZAL / 18 BLTZALL /
			  * 19 BGEZALL.  The rs==$zero shortcut below means "this is the
			  * unconditional-call idiom, always taken" -- but that is only true
			  * for the BGEZ-flavours (rs>=0).  For the BLTZ-flavours rs<0 is
			  * NEVER true when rs==$zero, so predicting them taken would be
			  * exactly backwards.  rt bit0 (insn[16]) selects: 1 = BGEZ-type,
			  * 0 = BLTZ-type. */
			 if(t_pht_out[1] || (t_insn_data[16] && t_insn_data[25:21] == 5'd0))
			   begin
			      t_is_cflow = 1'b1;
			      n_delay_slot = 1'b1;			      
			      n_pc = ((r_cache_pc + 'd4) + {t_simm[`M_WIDTH-3:0], 2'd0});
			      t_is_call = 1'b1;
			      t_take_br = 1'b1;
			      //$display("some flavor of branch and link, predicting target %x", n_pc);
			   end
		      end
		    else if(t_pd == 4'd1 && t_pht_out[1])
		      begin
			 t_is_cflow = 1'b1;			 
			 n_delay_slot = 1'b1;
			 t_take_br = 1'b1;
			 n_pc = ((r_cache_pc + 'd4) + {t_simm[`M_WIDTH-3:0], 2'd0});
			 //if(t_insn_idx != 'd3 && !fq_full2)
			 //begin
			 //t_push_insn2 = 1'b1;
			 //n_resteer_bubble = 1'b1;
			 //n_delay_slot = 1'b0;
			 // end
		      end
		    else if(t_pd == 4'd7)
		      begin
			 t_is_cflow = 1'b1;
			 t_is_ret = 1'b1;
			 n_delay_slot = 1'b1;
			 t_take_br = 1'b1;
			 n_pc = r_spec_return_stack[t_next_spec_rs_tos];
		      end // if (t_pd == 4'd7)
		    else if(t_pd == 4'd4 || t_pd == 4'd6)
		      begin
			 t_is_cflow = 1'b1;			 
			 n_delay_slot = 1'b1;
			 t_take_br = 1'b1;
			 t_is_call = (t_pd == 4'd6);
			 n_pc = t_itt_hit ? r_itt_out[`M_WIDTH-1:0] : r_btb_pc;
			 //$display("predicted target for %x is %x", r_cache_pc, n_pc);			 
		      end
		    
		    if(r_delay_slot)
		      begin
			 n_delay_slot = 1'b0;
		      end
		    
		    //initial push multiple logic
		    if(!(t_is_cflow || r_delay_slot))
		      begin
			 /* the array was read sequentially this cycle, so the target
			  * costs one resteer bubble (vs. two single-insn cycles for
			  * the branch and its delay slot on the branch-alone path) */
			 if(t_gb_ok1)
			   begin
			      /* [slot 0, taken branch]: fetch the delay slot next, then the
			       * target (r_pc), exactly as the branch-alone path does */
			      t_push_insn2 = 1'b1;
			      t_gb_take1 = 1'b1;
			      t_update_spec_hist = 1'b1;
			      n_delay_slot = 1'b1;
			      n_cache_pc = r_cache_pc + 'd8;
			      t_cache_tag = n_cache_pc[(`PA_WIDTH-1):TAG_LSB];
			      n_pc = t_gb_target1;
			      if(t_insn_idx == 2'd2)
				begin
				   t_cache_idx = r_cache_idx + 'd1;
				end
			   end
			 else if(t_first_branch >= 'd2 && !fq_full2)
			   begin
			      /* two sequential insns (no predicted-taken cflow among them);
			       * idx <= 2 here since the 16B line end bounds t_first_branch */
			      t_push_insn2 = 1'b1;
			      /* a branch can sit in either slot (never both : no branch in
			       * a delay slot); it is predicted not taken, shift in its 0 */
			      t_update_spec_hist = (t_pd != 4'd0) | (select_pd(t_jump_out, t_insn_idx + 2'd1) != 4'd0);
			      n_cache_pc = r_cache_pc + 'd8;
			      t_cache_tag = n_cache_pc[(`PA_WIDTH-1):TAG_LSB];
			      n_pc = r_cache_pc + 'd12;
			      if(t_insn_idx == 2'd2)
				begin
				   t_cache_idx = r_cache_idx + 'd1;
				end
			   end
			 else
			   begin
			      t_push_insn = 1'b1;
			   end
		      end // if (!(t_is_cflow || r_delay_slot))
		    //else if(t_is_cflow && !r_delay_slot && t_insn_idx != 'd3 && !fq_full2)
		    //begin
		    //branch delay slot is on the same cacheline
		    //end
		    else
		      begin
			 t_push_insn = 1'b1;
		      end
		 end // if (t_hit && !fq_full)
	       else if(t_hit && fq_full)
		 begin
		    //$display("full insn queue at cycle %d", r_cycle);
		    n_pc = r_pc;
		    n_miss_pc = r_cache_pc;
		    n_state = WAIT_FOR_NOT_FULL;
		 end
	    end
	  INJECT_RELOAD:
	    begin
	       if(mem_rsp_valid)
		 begin
		    n_state = r_mem_req_cacheable ? RELOAD_TURNAROUND : NC_TURNAROUND;
		 end
	    end
	  /* An uncached fill (kseg1, or a TLB page that is not cacheable) is used
	   * once, then dropped.  The L2 does not hold an uncached line, so it has no
	   * record that the L1I does, and no later store or CACHE op on the line need
	   * find it -- software writes code through kseg1 and runs it there with no
	   * Hit_Invalidate_I, since uncached is uncached.  Found on the SPARC fork:
	   * NetBSD's bootxx, run uncached, memcpy's /boot over itself and /boot ran
	   * bootxx's stale lines.
	   *   NC_TURNAROUND  read the line (as RELOAD_TURNAROUND), always on to NC_USE:
	   *                  a pending restart/flush is NC_USE's to handle, so the
	   *                  line cannot be left valid behind it
	   *   NC_USE         ACTIVE's lookup (its arm, below), which uses the array
	   *                  outputs read in NC_TURNAROUND, while the same cycle clears
	   *                  the fill's way (r_fill_way at r_miss_pc's set; no fill is
	   *                  outstanding and block invalidates wait, so the valid
	   *                  arrays' write port is free).  Then wherever ACTIVE would
	   *                  go -- through NC_REREAD if that is ACTIVE
	   *   NC_REREAD      redo NC_USE's array read (it may have collided with the
	   *                  clear), holding the fetch pipeline, then ACTIVE
	   * A loop in uncached code refetches each line, as an uncached fetch must. */
	  NC_TURNAROUND:
	    begin
	       t_cache_idx = r_miss_pc[IDX_STOP-1:IDX_START];
	       t_cache_tag = r_miss_pc[(`PA_WIDTH-1):TAG_LSB];
	       n_cache_pc = r_miss_pc;
	       n_req = 1'b1;
	       n_state = NC_USE;
	    end
	  NC_REREAD:
	    begin
	       t_cache_idx = r_cache_pc[IDX_STOP-1:IDX_START];
	       t_cache_tag = r_cache_pc[(`PA_WIDTH-1):TAG_LSB];
	       n_cache_pc = r_cache_pc;
	       n_req = r_req;
	       n_resteer_bubble = r_resteer_bubble;
	       n_state = ACTIVE;
	    end
	  RELOAD_TURNAROUND:
	    begin
	       t_cache_idx = r_miss_pc[IDX_STOP-1:IDX_START];
	       t_cache_tag = r_miss_pc[(`PA_WIDTH-1):TAG_LSB];
	       if(n_flush_req)
		 begin
		    n_flush_req = 1'b0;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = 0;
		 end
	       else if(n_fline_req)
		 begin
		    n_fline_req = 1'b0;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = n_fline_idx;
		    n_fline_one = 1'b1;
		 end
	       else if(n_restart_req)
		 begin
		    n_restart_ack = 1'b1;
		    n_restart_req = 1'b0;
		    n_delay_slot = 1'b0;
		    n_pc = restart_pc;
		    n_req = 1'b0;
		    n_state = ACTIVE;
		    t_clear_fq = 1'b1;
		 end // if (n_restart_req)
	       else if(!fq_full)
		 begin
		    /* accessed with this address */
		    n_cache_pc = r_miss_pc;
		    n_req = 1'b1;
		    n_state = ACTIVE;
		 end
	    end
	  FLUSH_CACHE:
	    begin
	       if(r_fline_one)
		 begin
		    /* per-line invalidate: this cycle cleared set r_cache_idx (both ways) */
		    n_fline_one = 1'b0;
		    n_fline_complete = 1'b1;
		    n_state = IDLE;
		 end
	       else if(r_cache_idx == (L1I_NUM_SETS-1))
		 begin
		    //$display("REQ FLUSHING COMPLETE at %d", r_cycle);
		    n_flush_complete = 1'b1;
		    n_state = IDLE;
		 end
	       t_cache_idx = r_cache_idx + 'd1;
	    end
	  WAIT_FOR_NOT_FULL:
	    begin
	       t_cache_idx = r_miss_pc[IDX_STOP-1:IDX_START];
	       t_cache_tag = r_miss_pc[(`PA_WIDTH-1):TAG_LSB];
	       n_cache_pc = r_miss_pc;
	       if(!fq_full)
		 begin
		    n_req = 1'b1;
		    n_state = ACTIVE;
		 end
	       else if(n_flush_req)
		 begin
		    n_flush_req = 1'b0;
		    //n_flush_complete = 1'b1;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = 0;		    
		 end
	       else if(n_fline_req)
		 begin
		    n_fline_req = 1'b0;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = n_fline_idx;
		    n_fline_one = 1'b1;
		 end
	       else if(n_restart_req)
		 begin
		    n_restart_ack = 1'b1;
		    n_restart_req = 1'b0;
		    n_delay_slot = 1'b0;
		    n_pc = restart_pc;
		    n_req = 1'b0;
		    n_state = ACTIVE;
		    t_clear_fq = 1'b1;
		 end // if (n_restart_req)
	    end
	  WAIT_FOR_TLB:
	    begin
	       /* MICRO-ITLB always-miss prime: re-present r_miss_pc so the itlb holds
	        * va = its translation for the 2 cycles the JTLB CAM needs; hold r_pc
	        * (the post-fetch PC / branch target).  When the JTLB has settled
	        * (!w_itlb_busy) return to ACTIVE with r_itlb_ready=1 so the normal
	        * consume runs against the now-valid registered itlb outputs. */
	       t_cache_idx = r_miss_pc[IDX_STOP-1:IDX_START];
	       t_cache_tag = r_miss_pc[(`PA_WIDTH-1):TAG_LSB];
	       n_cache_pc = r_miss_pc;
	       n_pc = r_pc;
	       n_req = 1'b1;
	       if(n_flush_req)
		 begin
		    n_flush_req = 1'b0;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = 0;
		 end
	       else if(n_fline_req)
		 begin
		    n_fline_req = 1'b0;
		    t_clear_fq = 1'b1;
		    n_state = FLUSH_CACHE;
		    t_cache_idx = n_fline_idx;
		    n_fline_one = 1'b1;
		 end
	       else if(n_restart_req)
		 begin
		    n_restart_ack = 1'b1;
		    n_restart_req = 1'b0;
		    n_delay_slot = 1'b0;
		    n_pc = restart_pc;
		    n_req = 1'b0;
		    n_state = ACTIVE;
		    t_clear_fq = 1'b1;
		 end
	       else if(r_tlb_wait == 2'd2)
		 begin
		    /* JTLB has had its 2 settle cycles with va held -> pa/hit valid for
		     * r_miss_pc; hand back to ACTIVE with r_itlb_ready=1 to consume it. */
		    n_itlb_ready = 1'b1;
		    n_state = ACTIVE;
		 end
	       else
		 begin
		    n_tlb_wait = r_tlb_wait + 2'd1;
		 end
	    end
	  default:
	    begin
	    end
	endcase // case (r_state)
	/* NC_USE ran ACTIVE's arm: where ACTIVE would carry on fetching (it stays,
	 * n_state == r_state, or a restart names ACTIVE), redo the array read first */
	if((r_state == NC_USE) && ((n_state == NC_USE) || (n_state == ACTIVE)))
	  begin
	     n_state = NC_REREAD;
	  end
     end // always_comb

   always_comb
     begin
	n_cache_accesses = r_cache_accesses;
	n_cache_hits = r_cache_hits;	
	if(t_cnt_hit)
	  begin
	     n_cache_hits = r_cache_hits + 'd1;
	  end
	if(t_cnt_acc)
	  begin
	     n_cache_accesses = r_cache_accesses + 'd1;
	  end
     end
   
   always_comb
     begin
	t_insn.data = t_insn_data;
	t_insn.misaligned  = r_req & (r_cache_pc[1:0] != 2'b00);
	t_insn.tlb_miss    = r_mapped & r_req & !w_eff_hit & (r_cache_pc[1:0] == 2'b00);
	t_insn.tlb_invalid = r_mapped & r_req &  w_eff_hit & !w_eff_valid;
	t_insn.bad_va      = r_req & r_bad_va;   /* AdEL; decode prioritizes over tlb_miss */
	t_insn.pc = r_cache_pc;
	t_insn.pred_target = n_pc;
	t_insn.pred = t_take_br;
	t_insn.bpu_idx = r_bpu_idx;
	t_insn.is_branch = (t_pd != 4'd0);
`ifdef	ENABLE_CYCLE_ACCOUNTING
	t_insn.fetch_cycle = r_cycle;
`endif
	t_insn2.data = t_insn_data2;
	t_insn2.misaligned = 1'b0;
	t_insn2.tlb_miss = 1'b0;
	t_insn2.tlb_invalid = 1'b0;
	t_insn2.bad_va = 1'b0;
	t_insn2.pc = r_cache_pc + 'd4;
	t_insn2.pred_target = t_gb_take1 ? n_pc : 'd0;
	t_insn2.pred = t_gb_take1;
	/* same 16B line as slot 0 -> SAME PHT entry (the slot is disambiguated at
	 * retire by branch_pc[3:2]).  Was 'd0: harmless while the fetch group
	 * truncated at any branch (slots 2-4 could never BE branches), but with
	 * predicted-taken grouping they can, and they then trained entry 0 -- 2.85
	 * -> 18.8 mispredicts/kiloinsn. */
	t_insn2.bpu_idx = r_bpu_idx;
	t_insn2.is_branch = (select_pd(t_jump_out, t_insn_idx + 2'd1) != 4'd0);
`ifdef	ENABLE_CYCLE_ACCOUNTING
	t_insn2.fetch_cycle = r_cycle;
`endif
     end // always_comb
   
   logic t_wr_valid_ram_en0, t_wr_valid_ram_en1, t_valid_ram_value;
   logic [`LG_L1I_NUM_SETS-1:0] t_valid_ram_idx;

   
   compute_pht_idx cpi0 (.pc(n_cache_pc), .idx(n_pht_idx));

   /* the prediction reads only flops.  wires, not an always_comb: an event-driven sim
    * (XSIM) ping-ponged a shared always_comb with the fetch block that reads it.
    * the longest matching history (t2) wins its slot, then t1, then the PHT */
   assign w_t1_hit = r_t1_out[16] && (r_t1_out[15:7] == r_t1_tag);
   assign w_t2_hit = r_t2_out[16] && (r_t2_out[15:7] == r_t2_tag);
   assign w_pred_vec[0] = (w_t2_hit && (r_t2_out[6:5] == 2'd0)) ? r_t2_out[4] :
			  (w_t1_hit && (r_t1_out[6:5] == 2'd0)) ? r_t1_out[4] :
			  r_pht_out_vec[1];
   assign w_pred_vec[1] = (w_t2_hit && (r_t2_out[6:5] == 2'd1)) ? r_t2_out[4] :
			  (w_t1_hit && (r_t1_out[6:5] == 2'd1)) ? r_t1_out[4] :
			  r_pht_out_vec[3];
   assign w_pred_vec[2] = (w_t2_hit && (r_t2_out[6:5] == 2'd2)) ? r_t2_out[4] :
			  (w_t1_hit && (r_t1_out[6:5] == 2'd2)) ? r_t1_out[4] :
			  r_pht_out_vec[5];
   assign w_pred_vec[3] = (w_t2_hit && (r_t2_out[6:5] == 2'd3)) ? r_t2_out[4] :
			  (w_t1_hit && (r_t1_out[6:5] == 2'd3)) ? r_t1_out[4] :
			  r_pht_out_vec[7];

   always_comb
     begin
	/* tagged table: index/tag from the same pc + history the PHT index uses, so the
	 * registered read lines up with r_cache_pc.  Fold is written for 16b history,
	 * 10b index, 9b tag. */
	t_t1_n_idx = n_cache_pc[`LG_TAGE_SZ+3:4] ^ r_spec_gbl_hist[9:0] ^ {4'd0, r_spec_gbl_hist[15:10]};
	t_btb_n_idx = n_cache_pc[(`LG_BTB_SZ+1):2];
	/* mini-ITTAGE: word pc ^ the newest 16 history bits (as T1), separate tag fold */
	t_itt_n_idx = n_cache_pc[`LG_ITT_SZ+1:2] ^ r_spec_gbl_hist[7:0] ^ r_spec_gbl_hist[15:8];
	t_itt_n_tag = n_cache_pc[`LG_ITT_SZ+`ITT_TAG_W+1:`LG_ITT_SZ+2] ^ r_spec_gbl_hist[15:7] ^ {r_spec_gbl_hist[6:0], 2'd0};
	t_t1_n_tag = n_cache_pc[`LG_TAGE_SZ+`TAGE_TAG_W+3:`LG_TAGE_SZ+4] ^ r_spec_gbl_hist[15:7] ^
		     {r_spec_gbl_hist[6:0], 2'd0};
	/* T2 folds all 48 history bits (5 index chunks, 6 tag chunks, offset) */
	t_t2_n_idx = n_cache_pc[`LG_TAGE_SZ+3:4] ^ r_spec_gbl_hist[9:0] ^ r_spec_gbl_hist[19:10] ^
		     r_spec_gbl_hist[29:20] ^ r_spec_gbl_hist[39:30] ^ {2'd0, r_spec_gbl_hist[47:40]};
	t_t2_n_tag = n_cache_pc[`LG_TAGE_SZ+`TAGE_TAG_W+3:`LG_TAGE_SZ+4] ^ r_spec_gbl_hist[47:39] ^
		     r_spec_gbl_hist[38:30] ^ r_spec_gbl_hist[29:21] ^ r_spec_gbl_hist[20:12] ^
		     r_spec_gbl_hist[11:3] ^ {r_spec_gbl_hist[2:0], 6'd0};
     end

   

   always_comb
     begin
	t_retire_pht_idx = r_bpu_tbl[branch_bpu_idx];
     end

   
   always_comb
     begin
	/* NC_USE clears the uncached fill's way (NC_TURNAROUND above) */
	t_wr_valid_ram_en0 = (mem_rsp_valid && !r_fill_way) || r_state == FLUSH_CACHE || t_binv_fire ||
			     (r_state == NC_USE && !r_fill_way);
	t_wr_valid_ram_en1 = (mem_rsp_valid && r_fill_way) || r_state == FLUSH_CACHE || t_binv_fire ||
			     (r_state == NC_USE && r_fill_way);
	t_valid_ram_value = (r_state != FLUSH_CACHE) && !t_binv_fire && (r_state != NC_USE);
	t_valid_ram_idx = mem_rsp_valid ? r_miss_pc[IDX_STOP-1:IDX_START] :
			  (r_state == NC_USE) ? r_miss_pc[IDX_STOP-1:IDX_START] :
			  t_binv_fire ? t_binv_va[IDX_STOP-1:IDX_START] : r_cache_idx;
     end

      
     // always_ff@(negedge clk)
     //   begin
     // 	  if((t_push_insn | t_push_insn2 | t_push_insn3 | t_push_insn4) && (t_pd != 'd0))
     // 	    begin
     // 	       $display("spec %x : cycle %d n_pht_idx = %d, hist = %b, pred = %b",
     // 			t_insn.pc, r_cycle, t_insn.pht_idx, r_last_spec_gbl_hist, t_insn.pred);
     // 	    end
     // 	  if(branch_pc_valid)
     // 	    begin
     // 	       $display("arch %x : cycle %d n_pht_idx = %d, hist = %b, took branch %b, mispred %b, comp_pht %d", 
     // 			branch_pc, r_cycle, branch_pht_idx, n_arch_gbl_hist, took_branch, branch_fault, t_retire_pht_idx);
     // 	    end
     //   end
   
   always_comb
     begin
	/* read-modify-write: the retiring branch updates only ITS 2-bit field and the
	 * other three counters in the entry are written back unchanged. */
	t_pht_old = (r_pht_update_slot == 2'd0) ? r_pht_update_out[1:0] :
		    (r_pht_update_slot == 2'd1) ? r_pht_update_out[3:2] :
		    (r_pht_update_slot == 2'd2) ? r_pht_update_out[5:4] :
		    r_pht_update_out[7:6];
	t_pht_val = t_pht_old;
	t_do_pht_wr = r_pht_update;

	case(t_pht_old)
	  2'd0:
	    begin
	       if(r_take_br)
		 begin
		    t_pht_val =  2'd1;
		 end
	       else
		 begin
		    t_do_pht_wr = 1'b0;
		 end
	    end
	  2'd1:
	    begin
	       t_pht_val = r_take_br ? 2'd2 : 2'd0;
	    end
	  2'd2:
	    begin
	       t_pht_val = r_take_br ? 2'd3 : 2'd1;
	    end
	  2'd3:
	    begin
	       if(!r_take_br)
		 begin
		    t_pht_val = 2'd2;
		 end
	       else
		 begin
		    t_do_pht_wr = 1'b0;
		 end
	    end
	endcase // case (t_pht_old)

	/* splice the updated counter back into its slot, leaving the other three */
	t_pht_val_vec = (r_pht_update_slot == 2'd0) ? {r_pht_update_out[7:2], t_pht_val} :
			(r_pht_update_slot == 2'd1) ? {r_pht_update_out[7:4], t_pht_val, r_pht_update_out[1:0]} :
			(r_pht_update_slot == 2'd2) ? {r_pht_update_out[7:6], t_pht_val, r_pht_update_out[3:0]} :
			{t_pht_val, r_pht_update_out[5:0]};
	/* tagged-table update, from the fetch-time copies of the entries (blind writes:
	 * no read at retire).  Provider = the longest table that hit for this branch's
	 * slot (T2, then T1), else the bimodal; alt = the next shorter one.  Only the
	 * provider trains.  A provider mispredict allocates in the first longer table
	 * whose entry is free (!valid || u == 0), else ages every longer candidate. */
	t_t2_provider = r_t2u_hit && (r_t2u_ent[6:5] == r_pht_update_slot);
	t_t1_provider = !t_t2_provider && r_t1u_hit && (r_t1u_ent[6:5] == r_pht_update_slot);
	t_t1_free = !r_t1u_ent[16] || (r_t1u_ent[1:0] == 2'd0);
	t_t2_free = !r_t2u_ent[16] || (r_t2u_ent[1:0] == 2'd0);
	t_prov_pred = t_t2_provider ? r_t2u_ent[4] : t_t1_provider ? r_t1u_ent[4] : t_pht_old[1];
	t_alt_pred = (t_t2_provider && r_t1u_hit && (r_t1u_ent[6:5] == r_pht_update_slot)) ? r_t1u_ent[4] :
		     t_pht_old[1];
	t_t1_ctr = r_t1u_ent[4:2];
	t_t1_u = r_t1u_ent[1:0];
	t_t2_ctr = r_t2u_ent[4:2];
	t_t2_u = r_t2u_ent[1:0];
	t_t1_wr = 1'b0;
	t_t2_wr = 1'b0;
	t_t1_wr_data = r_t1u_ent;
	t_t2_wr_data = r_t2u_ent;
	if(t_init_pht)
	  begin
	     t_t1_wr = 1'b1;
	     t_t1_wr_data = 'd0;
	     t_t2_wr = 1'b1;
	     t_t2_wr_data = 'd0;
	  end
	else if(r_pht_update)
	  begin
	     /* train the provider */
	     if(t_t2_provider)
	       begin
		  t_do_pht_wr = 1'b0;
		  t_t2_ctr = r_take_br ? ((t_t2_ctr == 3'd7) ? 3'd7 : t_t2_ctr + 3'd1) :
			     ((t_t2_ctr == 3'd0) ? 3'd0 : t_t2_ctr - 3'd1);
		  if((t_prov_pred == r_take_br) && (t_prov_pred != t_alt_pred) && (t_t2_u != 2'd3))
		    begin
		       t_t2_u = t_t2_u + 2'd1;
		    end
		  t_t2_wr = 1'b1;
		  t_t2_wr_data = {1'b1, r_t2u_ent[15:7], r_t2u_ent[6:5], t_t2_ctr, t_t2_u};
	       end
	     else if(t_t1_provider)
	       begin
		  t_do_pht_wr = 1'b0;
		  t_t1_ctr = r_take_br ? ((t_t1_ctr == 3'd7) ? 3'd7 : t_t1_ctr + 3'd1) :
			     ((t_t1_ctr == 3'd0) ? 3'd0 : t_t1_ctr - 3'd1);
		  if((t_prov_pred == r_take_br) && (t_prov_pred != t_alt_pred) && (t_t1_u != 2'd3))
		    begin
		       t_t1_u = t_t1_u + 2'd1;
		    end
		  t_t1_wr = 1'b1;
		  t_t1_wr_data = {1'b1, r_t1u_ent[15:7], r_t1u_ent[6:5], t_t1_ctr, t_t1_u};
	       end
	     /* provider mispredicted: allocate in a longer table */
	     if(t_prov_pred != r_take_br)
	       begin
		  if(!t_t2_provider && !t_t1_provider)
		    begin
		       /* bimodal provided: candidates T1 then T2 */
		       if(t_t1_free)
			 begin
			    t_t1_wr = 1'b1;
			    t_t1_wr_data = {1'b1, r_t1u_tag, r_pht_update_slot, r_take_br ? 3'd4 : 3'd3, 2'd0};
			 end
		       else if(t_t2_free)
			 begin
			    t_t2_wr = 1'b1;
			    t_t2_wr_data = {1'b1, r_t2u_tag, r_pht_update_slot, r_take_br ? 3'd4 : 3'd3, 2'd0};
			 end
		       else
			 begin
			    t_t1_wr = 1'b1;
			    t_t1_wr_data = {r_t1u_ent[16:2], r_t1u_ent[1:0] - 2'd1};
			    t_t2_wr = 1'b1;
			    t_t2_wr_data = {r_t2u_ent[16:2], r_t2u_ent[1:0] - 2'd1};
			 end
		    end
		  else if(t_t1_provider)
		    begin
		       /* T1 provided: the only longer candidate is T2 */
		       t_t2_wr = 1'b1;
		       if(t_t2_free)
			 begin
			    t_t2_wr_data = {1'b1, r_t2u_tag, r_pht_update_slot, r_take_br ? 3'd4 : 3'd3, 2'd0};
			 end
		       else
			 begin
			    t_t2_wr_data = {r_t2u_ent[16:2], r_t2u_ent[1:0] - 2'd1};
			 end
		    end
	       end
	  end
     end
   
   always_comb
     begin
	t_bpu_alloc = t_push_insn | t_push_insn2;
     end

   always_ff@(posedge clk)
     begin
	if(t_bpu_alloc)
	  begin
	     r_bpu_tbl[r_bpu_idx] <= r_pht_idx;
	     r_bpu_btb_idx[r_bpu_idx] <= r_btb_idx;
	     r_bpu_itt_idx[r_bpu_idx] <= r_itt_idx;
	     r_bpu_itt_tag[r_bpu_idx] <= r_itt_tag;
	     r_bpu_itt_hit[r_bpu_idx] <= t_itt_hit;
	     r_bpu_itt_ent[r_bpu_idx] <= r_itt_out;
	     r_bpu_t1_idx[r_bpu_idx] <= r_t1_idx;
	     r_bpu_t1_tag[r_bpu_idx] <= r_t1_tag;
	     r_bpu_t1_hit[r_bpu_idx] <= w_t1_hit;
	     r_bpu_t1_ent[r_bpu_idx] <= r_t1_out;
	     r_bpu_t2_idx[r_bpu_idx] <= r_t2_idx;
	     r_bpu_t2_tag[r_bpu_idx] <= r_t2_tag;
	     r_bpu_t2_hit[r_bpu_idx] <= w_t2_hit;
	     r_bpu_t2_ent[r_bpu_idx] <= r_t2_out;
	  end
     end

   always_ff@(posedge clk)
     begin
	r_t1_idx <= t_t1_n_idx;
	r_t1_tag <= t_t1_n_tag;
	r_t1u_idx <= r_bpu_t1_idx[branch_bpu_idx];
	r_t1u_tag <= r_bpu_t1_tag[branch_bpu_idx];
	r_t1u_hit <= r_bpu_t1_hit[branch_bpu_idx];
	r_t1u_ent <= r_bpu_t1_ent[branch_bpu_idx];
	r_t2_idx <= t_t2_n_idx;
	r_t2_tag <= t_t2_n_tag;
	r_t2u_idx <= r_bpu_t2_idx[branch_bpu_idx];
	r_t2u_tag <= r_bpu_t2_tag[branch_bpu_idx];
	r_t2u_hit <= r_bpu_t2_hit[branch_bpu_idx];
	r_t2u_ent <= r_bpu_t2_ent[branch_bpu_idx];
     end

   ram1r1w #(.WIDTH(T1_W), .LG_DEPTH(`LG_TAGE_SZ)) t1
     (
      .clk(clk),
      .rd_addr(t_t1_n_idx),
      .wr_addr(t_init_pht ? r_init_pht_idx[`LG_TAGE_SZ-1:0] : r_t1u_idx),
      .wr_data(t_t1_wr_data),
      .wr_en(t_t1_wr),
      .rd_data(r_t1_out)
      );

   ram1r1w #(.WIDTH(T1_W), .LG_DEPTH(`LG_TAGE_SZ)) t2
     (
      .clk(clk),
      .rd_addr(t_t2_n_idx),
      .wr_addr(t_init_pht ? r_init_pht_idx[`LG_TAGE_SZ-1:0] : r_t2u_idx),
      .wr_data(t_t2_wr_data),
      .wr_en(t_t2_wr),
      .rd_data(r_t2_out)
      );

   always_ff@(posedge clk)
     begin
	r_bpu_idx <= reset ? 'd0 : (t_bpu_alloc ? r_bpu_idx + 'd1 : r_bpu_idx);
     end

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_pht_idx <= 'd0;
	     r_last_spec_gbl_hist <= 'd0;
	     r_pht_update <= 1'b0;
	     r_pht_update_idx <= 'd0;
	     r_pht_update_slot <= 2'd0;
	     r_take_br <= 1'b0;
	     r_pd <= 'd0;
	  end
	else
	  begin
	     r_pht_idx <= n_pht_idx;
	     r_last_spec_gbl_hist <= r_spec_gbl_hist;
	     r_pht_update <= branch_pc_valid;
	     r_pht_update_idx <= t_retire_pht_idx;
	     /* which of the 4 packed counters this retiring branch owns */
	     r_pht_update_slot <= branch_pc[3:2];
	     r_take_br <= took_branch;
	     r_pd <= t_pd;
	  end
     end // always_ff@

`ifdef TOPDOWN
   /* per-cycle fetch group size and why the group ended (top.cc topdown_fetch):
    * 0 full 2, 1 cut at the 16B line end, 2 cut before a predicted-taken cflow,
    * 3 the cflow insn alone, 4 its delay slot alone, 5 fetch queue full,
    * 6 resteer bubble, 7 miss/tlb/other state, 8 restart/flush redirect,
    * 9 branch pair: [insn, predicted-taken direct branch] */
   import "DPI-C" function void topdown_fetch(input int npush, input int why, input int fq_cnt);
   logic [3:0] t_td_why;
   logic [2:0] t_td_n;
   always_comb
     begin
	t_td_n = t_push_insn2 ? 3'd2 : t_push_insn ? 3'd1 : 3'd0;
	t_td_why = 4'd7;
	if((r_state != ACTIVE) && (r_state != NC_USE))
	  begin
	     t_td_why = 4'd7;
	  end
	else if(r_resteer_bubble)
	  begin
	     t_td_why = 4'd6;
	  end
	else if(t_clear_fq)
	  begin
	     t_td_why = 4'd8;
	  end
	else if(!t_hit)
	  begin
	     t_td_why = 4'd7;
	  end
	else if(fq_full)
	  begin
	     t_td_why = 4'd5;
	  end
	else if(r_delay_slot)
	  begin
	     t_td_why = 4'd4;
	  end
	else if(t_is_cflow)
	  begin
	     t_td_why = 4'd3;
	  end
	else if(t_gb_take1)
	  begin
	     t_td_why = 4'd9;
	  end
	else if(t_td_n == 3'd2)
	  begin
	     t_td_why = 4'd0;
	  end
	else if({1'b0, t_td_n} < {1'b0, t_first_branch})
	  begin
	     t_td_why = 4'd5;
	  end
	else if(({1'b0, t_first_branch} + {2'b0, t_insn_idx}) == 4'd4)
	  begin
	     t_td_why = 4'd1;
	  end
	else
	  begin
	     t_td_why = 4'd2;
	  end
     end // always_comb
   always_ff@(negedge clk)
     begin
	if(!reset)
	  begin
	     topdown_fetch({29'd0, t_td_n}, {28'd0, t_td_why},
			   {{(31-`LG_FQ_ENTRIES){1'b0}}, r_fq_tail_ptr - r_fq_head_ptr});
	  end
     end
`endif

`ifdef VERILATOR
   /* sim-only check: the spec history a fetch group's predictor lookup used must
    * equal the arch history (before its own shift) when its branch retires */
   logic [15:0] r_bpu_hist[N_BPU_TBL-1:0];
   longint r_hist_chk, r_hist_bad;
   always_ff@(posedge clk)
     begin
	if(t_bpu_alloc)
	  begin
	     r_bpu_hist[r_bpu_idx] <= r_last_spec_gbl_hist[15:0];
	  end
	if(reset)
	  begin
	     r_hist_chk <= 0;
	     r_hist_bad <= 0;
	  end
	else if(branch_pc_valid)
	  begin
	     r_hist_chk <= r_hist_chk + 1;
	     r_hist_bad <= r_hist_bad + ((r_bpu_hist[branch_bpu_idx] != r_arch_gbl_hist[15:0]) ? 1 : 0);
	  end
     end // always_ff@ (posedge clk)
   final
     begin
	$display("HISTCHK branches %0d hist_wrong %0d", r_hist_chk, r_hist_bad);
     end

   localparam ZP = (64-`M_WIDTH);   
   always_ff@(negedge clk)
     begin
	//$display("%b %b %b %b", t_push_insn, t_push_insn2, t_push_insn3, t_push_insn4);
	record_fetch(t_push_insn ? 32'd1 : 32'd0,
		     t_push_insn2 ? 32'd1 : 32'd0,
		     32'd0,
		     32'd0,
		     {{ZP{1'b0}}, t_insn.pc},
		     {{ZP{1'b0}}, t_insn2.pc},
		     64'd0,
		     64'd0,
		     r_resteer_bubble ? 32'd1 : 32'd0,
		     fq_full ? 32'd1 : 32'd0);
	
	
     end
`endif
	  

   ram2r1w #(.WIDTH(8), .LG_DEPTH(`LG_PHT_SZ) ) pht
     (
      .clk(clk),
      .rd_addr0(n_pht_idx),
      .rd_addr1(t_retire_pht_idx),
      .wr_addr(t_init_pht ? r_init_pht_idx : r_pht_update_idx),
      .wr_data(t_init_pht ? 8'b01010101 : t_pht_val_vec),
      .wr_en(t_init_pht || t_do_pht_wr),
      .rd_data0(r_pht_out_vec),
      .rd_data1(r_pht_update_out)
      );
         
   wire [3:0] w_pd0, w_pd1, w_pd2, w_pd3;
   predecode pd0 (.insn_(mem_rsp_load_data[31:0]),   .pd(w_pd0));
   predecode pd1 (.insn_(mem_rsp_load_data[63:32]),  .pd(w_pd1));
   predecode pd2 (.insn_(mem_rsp_load_data[95:64]),  .pd(w_pd2));
   predecode pd3 (.insn_(mem_rsp_load_data[127:96]), .pd(w_pd3));   
   
   
   ram1r1w #(.WIDTH(1), .LG_DEPTH(`LG_L1I_NUM_SETS))
   valid_array0 (
	   .clk(clk),
	   .rd_addr(t_cache_idx),
	   .wr_addr(t_valid_ram_idx),
	   .wr_data(t_valid_ram_value),
	   .wr_en(t_wr_valid_ram_en0),
	   .rd_data(r_valid_out0)
	   );

   
   ram1r1w #(.WIDTH(N_TAG_BITS), .LG_DEPTH(`LG_L1I_NUM_SETS))
   tag_array0 (
	   .clk(clk),
	   .rd_addr(t_cache_idx),
	   .wr_addr(r_miss_pc[IDX_STOP-1:IDX_START]),
	   .wr_data(r_mem_req_addr[`PA_WIDTH-1:TAG_LSB]),
	   .wr_en(mem_rsp_valid && !r_fill_way),
	   .rd_data(r_tag_out0)
	   );
   
   ram1r1w #(.WIDTH(L1I_CL_LEN_BITS), .LG_DEPTH(`LG_L1I_NUM_SETS)) 
   insn_array0 (
	   .clk(clk),
	   .rd_addr(t_cache_idx),
	   .wr_addr(r_miss_pc[IDX_STOP-1:IDX_START]),
	   .wr_data({bswap32(mem_rsp_load_data[127:96]),
		     bswap32(mem_rsp_load_data[95:64]),
		     bswap32(mem_rsp_load_data[63:32]), 
		     bswap32(mem_rsp_load_data[31:0])}),
	   .wr_en(mem_rsp_valid && !r_fill_way),
	   .rd_data(r_array_out0)
	   );

   ram1r1w #(.WIDTH(4*WORDS_PER_CL), .LG_DEPTH(`LG_L1I_NUM_SETS))
   pd_data0 (
	    .clk(clk),
	    .rd_addr(t_cache_idx),
	    .wr_addr(r_miss_pc[IDX_STOP-1:IDX_START]),
	    .wr_data({w_pd3,w_pd2,w_pd1,w_pd0}),
	    .wr_en(mem_rsp_valid && !r_fill_way),
	    .rd_data(r_jump_out0)
	    );

   ram1r1w #(.WIDTH(1), .LG_DEPTH(`LG_L1I_NUM_SETS))
   valid_array1 (
	   .clk(clk),
	   .rd_addr(t_cache_idx),
	   .wr_addr(t_valid_ram_idx),
	   .wr_data(t_valid_ram_value),
	   .wr_en(t_wr_valid_ram_en1),
	   .rd_data(r_valid_out1)
	   );

   
   ram1r1w #(.WIDTH(N_TAG_BITS), .LG_DEPTH(`LG_L1I_NUM_SETS))
   tag_array1 (
	   .clk(clk),
	   .rd_addr(t_cache_idx),
	   .wr_addr(r_miss_pc[IDX_STOP-1:IDX_START]),
	   .wr_data(r_mem_req_addr[`PA_WIDTH-1:TAG_LSB]),
	   .wr_en(mem_rsp_valid && r_fill_way),
	   .rd_data(r_tag_out1)
	   );
   
   ram1r1w #(.WIDTH(L1I_CL_LEN_BITS), .LG_DEPTH(`LG_L1I_NUM_SETS)) 
   insn_array1 (
	   .clk(clk),
	   .rd_addr(t_cache_idx),
	   .wr_addr(r_miss_pc[IDX_STOP-1:IDX_START]),
	   .wr_data({bswap32(mem_rsp_load_data[127:96]),
		     bswap32(mem_rsp_load_data[95:64]),
		     bswap32(mem_rsp_load_data[63:32]), 
		     bswap32(mem_rsp_load_data[31:0])}),
	   .wr_en(mem_rsp_valid && r_fill_way),
	   .rd_data(r_array_out1)
	   );

   ram1r1w #(.WIDTH(4*WORDS_PER_CL), .LG_DEPTH(`LG_L1I_NUM_SETS))
   pd_data1 (
	    .clk(clk),
	    .rd_addr(t_cache_idx),
	    .wr_addr(r_miss_pc[IDX_STOP-1:IDX_START]),
	    .wr_data({w_pd3,w_pd2,w_pd1,w_pd0}),
	    .wr_en(mem_rsp_valid && r_fill_way),
	    .rd_data(r_jump_out1)
	    );

   /* 1 bit/set LRU: the way NOT used most recently; a hit marks the other way, a fill
    * marks the way that was not filled */
   always_comb
     begin
	t_lru_wr = 1'b0;
	t_lru_val = 1'b0;
	t_lru_idx = r_cache_idx;
	if(mem_rsp_valid)
	  begin
	     t_lru_wr = 1'b1;
	     t_lru_val = !r_fill_way;
	     t_lru_idx = r_miss_pc[IDX_STOP-1:IDX_START];
	  end
	else if(t_hit)
	  begin
	     t_lru_wr = 1'b1;
	     t_lru_val = w_hit0;
	     t_lru_idx = r_cache_idx;
	  end
     end

   ram1r1w #(.WIDTH(1), .LG_DEPTH(`LG_L1I_NUM_SETS))
   lru_array (
	   .clk(clk),
	   .rd_addr(t_cache_idx),
	   .wr_addr(t_lru_idx),
	   .wr_data(t_lru_val),
	   .wr_en(t_lru_wr),
	   .rd_data(r_lru_out)
	   );
	    
	     
   always_comb
     begin
	n_spec_rs_tos = r_spec_rs_tos;
	if(n_restart_ack)
	  begin
	     /* n_arch, not r_arch: the retire of the mispredicted branch itself
	      * (retired_call/ret, flopped in core) arrives the same cycle as
	      * restart_valid, so r_arch_* is one push/pop stale here.  Mirrors
	      * the n_arch_gbl_hist restore below. */
	     n_spec_rs_tos = n_arch_rs_tos;
	  end
	else if(t_is_call)
	  begin
	     n_spec_rs_tos = r_spec_rs_tos - 'd1;
	  end
	else if(t_is_ret)
	  begin
	     n_spec_rs_tos = r_spec_rs_tos + 'd1;
	  end
     end

   always_ff@(posedge clk)
     begin
	if(t_is_call)
	  begin
	     r_spec_return_stack[r_spec_rs_tos] <= r_cache_pc + 'd8;
	  end
	else if(n_restart_ack)
	  begin
	     r_spec_return_stack <= r_arch_return_stack;
	     /* the mispredicted call's own arch push lands this same cycle */
	     if(retire_reg_valid && retire_valid && retired_call)
	       begin
		  r_spec_return_stack[r_arch_rs_tos] <= retire_reg_data;
	       end
	  end
     end // always_ff@ (posedge clk)
   
   always_ff@(posedge clk)
     begin
	if(retire_reg_valid && retire_valid && retired_call)
	  begin
	     r_arch_return_stack[r_arch_rs_tos] <= retire_reg_data;
	  end
     end
   always_comb
     begin
	n_arch_rs_tos = r_arch_rs_tos;
	if(retire_valid && retired_call)
	  begin
	     n_arch_rs_tos = r_arch_rs_tos - 'd1;
	  end
	else if(retire_valid && retired_ret)
	  begin
	     n_arch_rs_tos = r_arch_rs_tos + 'd1;
	  end
     end

   always_comb
     begin
	n_spec_gbl_hist = r_spec_gbl_hist;
	if(n_restart_ack)
	  begin
	     n_spec_gbl_hist = n_arch_gbl_hist;
	  end
	else if(t_update_spec_hist)
	  begin
	     n_spec_gbl_hist = {r_spec_gbl_hist[`GBL_HIST_LEN-2:0], t_take_br | t_gb_take1};
	  end
     end // always_comb

   // always_ff@(negedge clk)
   //   begin
   // 	if(n_restart_ack)
   // 	  begin
   // 	     $display("fix = %b, r_cycle %d", n_spec_gbl_hist, r_cycle);
   // 	  end
	
   // 	if(t_update_spec_hist)
   // 	  begin
   // 	     $display("take_br = %b, cycle %d", t_take_br, r_cycle);
   // 	     $display("old = %b", r_spec_gbl_hist);
   // 	     $display("new = %b", n_spec_gbl_hist);
	     
   // 	  end
   //   end
      


   always_comb
     begin
	n_arch_gbl_hist = r_arch_gbl_hist;
	if(branch_pc_valid)
	  begin
	     n_arch_gbl_hist = {r_arch_gbl_hist[`GBL_HIST_LEN-2:0], took_branch};
	  end
     end
   
   

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_state <= INITIALIZE;
	     r_init_pht_idx <= 'd0;
	     r_pc <= 'd0;
	     r_miss_pc <= 'd0;
	     r_fill_way <= 1'b0;
	     r_cache_pc <= 'd0;
	     r_restart_ack <= 1'b0;
	     r_cache_idx <= 'd0;
	     r_cache_tag <= 'd0;
	     r_req <= 1'b0;
	     r_mem_req_valid <= 1'b0;
	     r_mem_req_addr <= 'd0;
	     r_mem_req_cacheable <= 1'b0;	     
	     r_fq_head_ptr <= 'd0;
	     r_fq_next_head_ptr <= 'd1;
	     r_fq_next_tail_ptr <= 'd1;
	     r_fq_tail_ptr <= 'd0;
	     r_restart_req <= 1'b0;
	     r_flush_req <= 1'b0;
	     r_flush_complete <= 1'b0;
	     r_fline_req <= 1'b0;
	     r_fline_idx <= 'd0;
	     r_fline_one <= 1'b0;
	     r_fline_complete <= 1'b0;
	     r_delay_slot <= 1'b0;
	     r_spec_rs_tos <= RETURN_STACK_ENTRIES-1;
	     r_arch_rs_tos <= RETURN_STACK_ENTRIES-1;
	     r_arch_gbl_hist <= 'd0;
	     r_spec_gbl_hist <= 'd0;
	     r_cache_hits <= 'd0;
	     r_cache_accesses <= 'd0;
	     r_resteer_bubble <= 1'b0;
	     r_itlb_ready <= 1'b0;
	     r_tlb_wait <= 2'd0;
	  end
	else
	  begin
	     r_state <= n_state;
	     r_init_pht_idx <= n_init_pht_idx;
	     r_pc <= n_pc;
	     r_miss_pc <= n_miss_pc;
	     r_fill_way <= n_fill_way;
	     r_cache_pc <= n_cache_pc;
	     r_restart_ack <= n_restart_ack;
	     r_cache_idx <= t_cache_idx;
	     r_cache_tag <= t_cache_tag;	     
	     r_req <= n_req;
	     r_mem_req_valid <= n_mem_req_valid;
	     r_mem_req_addr <= n_mem_req_addr;
	     r_mem_req_cacheable <= n_mem_req_cacheable;
	     r_fq_head_ptr <= t_clear_fq ? 'd0 : n_fq_head_ptr;
	     r_fq_next_head_ptr <= t_clear_fq ? 'd1 : n_fq_next_head_ptr;
	     r_fq_next_tail_ptr <= t_clear_fq ? 'd1 : n_fq_next_tail_ptr;
	     r_fq_tail_ptr <= t_clear_fq ? 'd0 : n_fq_tail_ptr;
	     r_restart_req <= n_restart_req;
	     r_flush_req <= n_flush_req;
	     r_flush_complete <= n_flush_complete;
	     r_fline_req <= n_fline_req;
	     r_fline_idx <= n_fline_idx;
	     r_fline_one <= n_fline_one;
	     r_fline_complete <= n_fline_complete;
	     r_delay_slot <= n_delay_slot;
	     r_spec_rs_tos <= n_spec_rs_tos;
	     r_arch_rs_tos <= n_arch_rs_tos;
	     r_arch_gbl_hist <= n_arch_gbl_hist;
	     r_spec_gbl_hist <= n_spec_gbl_hist;
	     r_cache_hits <= n_cache_hits;
	     r_cache_accesses <= n_cache_accesses;
	     r_resteer_bubble <= n_resteer_bubble;
	     r_itlb_ready <= n_itlb_ready;
	     r_tlb_wait <= n_tlb_wait;	     
	  end
     end
   
endmodule
