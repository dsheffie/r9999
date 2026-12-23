`include "machine.vh"

module l2(clk,
	  reset,
	  state,
	  rsp_state,
	  l1i_flush_req,
	  l1d_flush_req,

	  l1i_flush_complete,
	  l1d_flush_complete,
	  
	  flush_complete,

	  //l1 -> l2
	  l1_mem_req_valid,
	  l1_mem_req_ack,
	  l1_mem_req_addr,
	  l1_mem_req_cacheable,
	  l1_mem_req_mask,
	  l1_mem_req_store_data,
	  l1_mem_req_opcode,
	  l1_mem_req_from_d,
	  l1_mem_req_colour,
	  l2_nocache,

	  //l2 -> l1
	  l1_mem_rsp_valid,
	  l1_mem_rsp_bad,
	  l1_mem_load_data,

	  //l2 -> mem
	  mem_req_ack,
	  mem_req_valid, 
	  mem_req_addr, 
	  mem_req_store_data, 
	  mem_req_opcode,
	  mem_req_mask,
	  mem_req_uncached,
	  
	  //mem -> l2
	  mem_rsp_valid,
	  mem_rsp_bad,
	  mem_rsp_load_data,

	  cache_hits,
	  cache_accesses,

	  // DMA-coherence snoop (from henry's snoop FIFO): invalidate one L2 line per request.
	  snoop_req_valid,
	  snoop_req_addr,
	  snoop_req_ack,
	  snoop_req_wbinv,
	  snoop_done,

	  // stage B: back-invalidate probe to the L1D
	  probe_req,
	  probe_addr,
	  probe_colour,
	  probe_ack,
	  probe_dirty,
	  probe_data,
	  probe_wbif,

	  // R10000 block op: invalidate the block in the L1I
	  l1i_blk_inv_req,
	  l1i_blk_inv_addr,
	  l1i_blk_inv_done
	  );

   input logic clk;
   input logic reset;
   output logic [3:0] state;
   output logic [3:0] rsp_state;
   
   input logic l1i_flush_req;
   input logic l1d_flush_req;
   input logic l1i_flush_complete;
   input logic l1d_flush_complete;
   
   output logic flush_complete;

   input logic 	l1_mem_req_valid;
   output logic l1_mem_req_ack;
   input logic [`PA_WIDTH-1:0] l1_mem_req_addr;
   input logic	      l1_mem_req_cacheable;
   /* l2_nocache (driver-set BEFORE `go`, static during a run): entirely disable the L2 as a
    * cache.  Route cacheable DATA ops (loads/stores/line-fills, opcode < MEM_INVL=24) down the
    * uncached pass-through-to-DRAM path so the L2 NEVER fills a line -> holds nothing -> no stale
    * reservoir AND no inclusivity vs the L1D.  CACHE-management ops (>=24) stay cacheable so their
    * handlers still run (find an empty L2, ack/write through).  l2_nocache=0 => normal L2.  Set
    * before-go only, so no mid-run flush needed (no lines exist to go stale). Was `ENABLE_L2_NOCACHE. */
   wire w_l2_cacheable = l1_mem_req_cacheable & (~l2_nocache | (l1_mem_req_opcode >= 6'd24));
`ifdef ENABLE_COHERENT_L1I
   wire w_ci_need = l1_mem_req_from_d && !is_blkop(l1_mem_req_opcode) &&
		    (((l1_mem_req_opcode == 6'd4) && w_l2_cacheable) ||
		     ((l1_mem_req_opcode == 6'd7) && !w_l2_cacheable));
   wire w_ci_ok = r_ci_ok && (l1_mem_req_addr[`PA_WIDTH-1:7] == r_blk_addr);
`endif
   input logic l2_nocache;
   input logic [15:0] l1_mem_req_mask;
   
   input logic [127:0] l1_mem_req_store_data;
   input logic [5:0] l1_mem_req_opcode;   /* mem_op_t; the memory side (mem_req_opcode) stays 5 bits */
   /* the granted request is the L1D's (the arbiter's address mux selects the L1D unless
    * it is in GNT_L1I) -- presence tracking only records L1D fills */
   input logic       l1_mem_req_from_d;
   /* stage C2: the L1D set colour (index bits above the page offset) the request's
    * line lives at in the VA-indexed L1D -- what pidx records */
   input logic [`L1D_N_COLOUR-1:0] l1_mem_req_colour;

   output logic        l1_mem_rsp_valid;
   output logic        l1_mem_rsp_bad;     /* uncached load answered with a bus error */
   output logic [127:0] l1_mem_load_data;
   
   input logic 	mem_req_ack;
   output logic mem_req_valid;
   output logic [`PA_WIDTH-1:0] mem_req_addr;
   output logic [127:0] mem_req_store_data;
   output logic [4:0] 	mem_req_opcode;
   output logic [15:0]	mem_req_mask;
   output logic 	mem_req_uncached;   /* this request is an uncached load/store (non-speculative) */
   
   input logic 		mem_rsp_valid;
   input logic		mem_rsp_bad;
   
   input logic [127:0] 	mem_rsp_load_data;

   output logic [63:0] cache_hits;
   output logic [63:0] cache_accesses;
   input logic 	       snoop_req_valid;
   input logic [`PA_WIDTH-1:0] snoop_req_addr;
   output logic        snoop_req_ack;
   /* snoop op: 0 = discard (MEM_SNOOP_INVL: drop the L2 copy, no writeback, no L1D
    * probe -- the DMA-in discard); 1 = WBINV: probe the L1D at pidx if pd, write any
    * dirty copy (L1D or L2) back to DRAM, invalidate.  WBINV is architecturally
    * invisible (it only evicts), so it can be injected at random as a stress. */
   input logic 	       snoop_req_wbinv;
   output logic        snoop_done;   /* pulses when a snoop has fully completed */
   /* inclusive-l2-v2 stage B: before evicting a line the L1D may hold (pd) on behalf of an
    * L1I miss, back-invalidate it in the L1D.  probe_req/probe_addr are held until
    * probe_ack; a dirty L1D copy comes back on probe_data and is what gets written back. */
   output logic 	      probe_req;
   output logic [`PA_WIDTH-1:0] probe_addr;
   output logic [`L1D_N_COLOUR-1:0] probe_colour;   /* the L1D set colour to probe (= pidx) */
   input logic 		      probe_ack;
   input logic 		      probe_dirty;
   input logic [127:0] 	      probe_data;
   /* D3: the dirty data came from the L1D's own writeback of the line, which the L1D
    * issued but this L2 has not taken yet -- it is still coming (l1d.sv PROBE_CHK) */
   input logic 		      probe_wbif;
   /* the L1I is not covered by inclusion, so a block op also invalidates the block
    * there: a pulse with the block's address on accepting it, and the L1D's answer
    * waits for the L1I's done */
   output logic 	      l1i_blk_inv_req;
   output logic [`PA_WIDTH-1:0] l1i_blk_inv_addr;
   input logic 		      l1i_blk_inv_done;
   /* declared ahead of first use (strict tools such as XSIM reject use before declaration) */
   logic [`PA_WIDTH-1:7] r_blk_addr, n_blk_addr;
   logic 		      r_probe_req, n_probe_req;
   logic [`PA_WIDTH-1:0]      r_probe_addr, n_probe_addr;
   logic [`L1D_N_COLOUR-1:0]  r_probe_colour, n_probe_colour;
   /* why the probe was sent (stats only): 0 L1I-miss eviction, 1 L1D-miss eviction of an
    * line (any colour), 2 alias on a fill, 3 alias on an INVL, 4 alias on a PGDROP,
    * 5 external WBINV snoop, 6 external DROP snoop, 7 R10000 block op, 8 uncached hit,
    * 9 coherent-L1I fill */
   logic [3:0] 		      r_probe_reason, n_probe_reason;
   logic 		      r_probed, n_probed;
   logic 		      r_probe_dirty, n_probe_dirty;
   logic [127:0] 	      r_probe_data, n_probe_data;
   assign probe_req = r_probe_req;
   assign probe_addr = r_probe_addr;
   assign probe_colour = r_probe_colour;
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_probe_req <= 1'b0;
	     r_probe_addr <= 'd0;
	     r_probe_colour <= 'd0;
	     r_probe_reason <= 'd0;
	     r_probed <= 1'b0;
	     r_probe_dirty <= 1'b0;
	     r_probe_data <= 'd0;
	  end
	else
	  begin
	     r_probe_req <= n_probe_req;
	     r_probe_addr <= n_probe_addr;
	     r_probe_colour <= n_probe_colour;
	     r_probe_reason <= n_probe_reason;
	     r_probed <= n_probed;
	     r_probe_dirty <= n_probe_dirty;
	     r_probe_data <= n_probe_data;
	  end
     end
   logic 	       r_snoop_ack, n_snoop_ack;
   assign snoop_req_ack = r_snoop_ack;
   logic 	       r_snp_wbinv, n_snp_wbinv;
   logic 	       r_snoop_done, n_snoop_done;
   assign snoop_done = r_snoop_done;
   /* D3 absorb (INCLUSIVE_L2_PROTOCOL.md "DMA coherence by L2 snoop"): a snoop's probe
    * took the L1D's dirty line out of its in-transit writeback (probe_wbif), and the
    * snoop wrote it back.  That writeback request still arrives here later; applied
    * then, it would put the line back dirty in the L2 after the DMA device wrote DRAM,
    * and the next eviction or POST WBINV would write the CPU's old data over the
    * device's.  So remember the line and, when the request comes, ack and answer it
    * without writing anything.  The L1D has one request outstanding, so one line.
    * (found by axpcore's dma_snoop_test, 2026-12-02) */
   logic 	       r_snp_absorb, n_snp_absorb;
   logic [`PA_WIDTH-1:4] r_snp_absorb_addr, n_snp_absorb_addr;
   logic 	       t_snp_absorb;
   /* R10000 block op (MEM_BLK_*): acked on arrival, then IDLE launches its eight 16-byte
    * lines one at a time and, once all eight are done and the L1I has invalidated the
    * block (r_blk_l1i_done), answers the L1D.  r_blk_cnt = the next line (8 = all
    * launched), r_blk_way = address bit 0, the index form's way select. */
   logic 	       r_blk_pend, n_blk_pend;
   logic [3:0] 	       r_blk_cnt, n_blk_cnt;
   logic 	       r_blk_l1i_req, n_blk_l1i_req;
`ifdef ENABLE_COHERENT_L1I
   /* coherent L1I: r_ci_wait = the L1I is dropping the block of the held L1D request;
    * r_ci_ok = it has (for the block in r_blk_addr), so the request may now be taken */
   logic 	       r_ci_wait, n_ci_wait;
   logic 	       r_ci_ok, n_ci_ok;
`endif
   logic 	       r_blk_l1i_done, n_blk_l1i_done;
   assign l1i_blk_inv_req = r_blk_l1i_req;
   assign l1i_blk_inv_addr = {r_blk_addr, 7'd0};
   logic [5:0] 	       r_blk_op, n_blk_op;
   logic 	       r_blk_way, n_blk_way;
   function automatic logic is_blkop(logic [5:0] op);
      begin
`ifdef ENABLE_R10000
	 is_blkop = (op == MEM_BLK_WBINV) | (op == MEM_BLK_INV) | (op == MEM_BLK_IDX);
`else
	 is_blkop = 1'b0;   /* never decoded: the sequencer synthesizes away */
`endif
      end
   endfunction
`ifdef VERILATOR
   logic [63:0]        r_snoop_hit, n_snoop_hit, r_snoop_dirty, n_snoop_dirty;
   logic [63:0]        r_pd_drop_n;   /* sim: [l2-pd-drop] print limiter */
`endif
   
   
   localparam LG_L2_LINES = `LG_L2_NUM_SETS;
   localparam L2_LINES = 1<<LG_L2_LINES;
   
   localparam TAG_BITS = `PA_WIDTH - (LG_L2_LINES + 4);
   /* L2_WAYS (machine.vh): LG_L2_LINES is the sets per way.  LG_WAYS is the width of
    * a way number, kept >= 1 so a one-way L2 still declares its counters. */
   localparam L2_WAYS = `L2_WAYS;
   localparam LG_WAYS = (L2_WAYS > 1) ? $clog2(L2_WAYS) : 1;
`ifdef L2_SEL_STAGE
   localparam SEL = (L2_WAYS > 1);
`else
   localparam SEL = 1'b0;
`endif

   logic 		t_wr_dirty, t_wr_valid;
   logic 		t_wr_d0, t_wr_tag;
   
   logic 		t_valid, t_dirty;
   logic [LG_L2_LINES-1:0] t_idx, r_idx;
   logic [TAG_BITS-1:0]	   n_tag, r_tag;
   logic [`PA_WIDTH-1:0]	   n_addr, r_addr;
   logic [`PA_WIDTH-1:0]	   n_saveaddr, r_saveaddr;
   
   logic [5:0] 		   n_opcode, r_opcode;

   logic 		   r_mem_req, n_mem_req;
   logic [4:0] 		   r_mem_opcode, n_mem_opcode;
   logic 		   r_req_ack, n_req_ack;
   
   logic 		   r_rsp_valid, n_rsp_valid;
   logic 		   r_rsp_bad, n_rsp_bad;
   logic [127:0] 	   r_rsp_data, n_rsp_data;
   logic [127:0] 	   r_store_data, n_store_data;
   logic [15:0]		   r_store_mask, n_store_mask;
   logic			   n_is_uncache, r_is_uncache;
   logic [15:0]		   n_uncache_mask, r_uncache_mask;
   
   
   logic 		   r_reload, n_reload;
   
   typedef enum logic  {
			     WAIT_FOR_FLUSH,
			     WAIT_FOR_L1_FLUSH_DONE
			     } flush_state_t;

   logic 	r_need_l1i,n_need_l1i,r_need_l1d,n_need_l1d;
   /* An L1I-only flush (the I-side CACHE op) must NOT walk every L2 line -- the
    * I-cache is read-only and the D-side already writes its lines through to DRAM,
    * so the O(L2_size) writeback walk was pure waste (dominated the boot on a large
    * L2; TIP charged 95% of cycles to the cache-op PC). r_had_l1d = did THIS flush
    * sequence involve an L1D flush (-> a real L2 writeback is needed); r_flush_skip =
    * the pending flush should complete WITHOUT the walk. */
   logic 	r_had_l1d, n_had_l1d;
   logic 	t_l2_skip_walk;
   logic 	r_flush_skip, n_flush_skip;
   logic 	t_l2_flush_req;
   
   flush_state_t n_flush_state, r_flush_state;
   
   
   typedef enum 	logic [3:0] {
				     INITIALIZE = 'd0,
				     IDLE = 'd1,
				     WAIT_FOR_RAM = 'd2,
				     CHECK_VALID_AND_TAG = 'd3,
				     CLEAN_RELOAD = 'd4,
				     DIRTY_STORE = 'd5,
				     STORE_TURNAROUND = 'd6,
				     WAIT_CLEAN_RELOAD = 'd7,
				     WAIT_STORE_IDLE = 'd8,
				     FLUSH_STORE = 'd9,
				     FLUSH_WAIT = 'd10,
				     FLUSH_TRIAGE = 'd11,
				     UNCACHE_STORE = 'd12,
				     UNCACHE_LOAD = 'd13,
				     UNCACHE_WB_TURNAROUND = 'd14,   /* was GAMEOVER (dead): mem_req gap after WB drain */
				     UNCACHE_WB_DRAIN = 'd15
				     } state_t;

   state_t n_state, r_state;


   logic 		n_flush_complete, r_flush_complete;
   logic 		r_flush_req, n_flush_req;
   logic [127:0] 	r_mem_req_store_data, n_mem_req_store_data;
   logic [63:0] 	r_cache_hits, n_cache_hits, r_cache_accesses, n_cache_accesses;

   logic		n_got_mem_rsp_valid,r_got_mem_rsp_valid;

   state_t r_rsp_state;
   assign state = r_state;
   assign rsp_state = r_rsp_state;
   
   always@(posedge clk)
     begin
	if(n_got_mem_rsp_valid & (r_got_mem_rsp_valid==1'b0))
	  begin
	     r_rsp_state <= r_state;
	  end
     end

   
   
   assign flush_complete = r_flush_complete;
   assign mem_req_addr = r_addr;
   assign mem_req_valid = r_mem_req;
   assign mem_req_opcode = r_mem_opcode;
   /* An uncached op issues only from UNCACHE_LOAD/UNCACHE_STORE (MEM_WB reuses
    * UNCACHE_STORE for a cached writeback-through).  Everything else -- fills,
    * evictions, CACHE-op writebacks -- is cached traffic, and a cached fill can be
    * for a wrong-path load, so the SoC must not raise errors on it. */
   assign mem_req_uncached = (r_state == UNCACHE_LOAD) |
			     ((r_state == UNCACHE_STORE) & (r_opcode != MEM_WB));
   assign mem_req_store_data = r_mem_req_store_data;
   assign mem_req_mask = r_store_mask;
   
   assign l1_mem_rsp_valid = r_rsp_valid;
   assign l1_mem_rsp_bad = r_rsp_bad;
   assign l1_mem_load_data = r_rsp_data;
   assign l1_mem_req_ack = r_req_ack;
   
   assign cache_hits = r_cache_hits;
   assign cache_accesses = r_cache_accesses;
   
     
   logic [127:0] 	t_d0;
      
   /* the line the state machine works on: the selected way's (see t_sel) */
   wire [127:0] 	w_d0;
   wire [TAG_BITS-1:0] 	w_tag;
   wire 		w_valid, w_dirty;

   /* L1D presence + colour per L2 line (inclusive-l2-v2 stage A).  pd = "the L1D may hold
    * this line", pidx = the L1D index colour it was filled at (the index bits above the
    * page offset).  The L1D is VA-indexed (stage C2b), so the colour comes with each
    * L1D request (mem_req_colour) and is not derivable from the PA.
    * Set on an L1D fill, cleared on an L1D writeback and on every L2 valid-bit write
    * (refill, drop, flush, init).  Conservative: a silent clean L1D eviction leaves pd set. */
   localparam L1D_IDX_STOP = `LG_L1D_CL_LEN + `LG_L1D_NUM_SETS;
   localparam N_PIDX = (L1D_IDX_STOP > `LG_PG_SZ) ? (L1D_IDX_STOP - `LG_PG_SZ) : 1;
   logic 		r_from_d, n_from_d;
   logic [`L1D_N_COLOUR-1:0] r_req_colour, n_req_colour;
   logic [N_PIDX:0] 	t_pres, w_pres;
   logic 		t_wr_pres;
   /* stage C2: the colour comes WITH the request (the L1D is VA-indexed, so it is no
    * longer a function of the PA) */
   wire [N_PIDX-1:0] 	w_req_pidx = r_req_colour;

   /* ---- L2_WAYS: one set of the line RAMs per way ----
    * Every way reads and writes t_idx; the write enables are gated by t_wr_way, so a
    * write goes to the selected way only (INITIALIZE: to all).  The state machine is
    * unchanged: it sees one line (w_d0, w_tag, w_valid, w_dirty, w_pres), the selected
    * way's, picked by t_sel (one-hot):
    *  - INITIALIZE writes every way at once;
    *  - the flush walk (FLUSH_*) visits every way of a set in turn (r_fway);
    *  - otherwise (anything through CHECK_VALID_AND_TAG, which looks up r_tag) the way
    *    that hits, else the victim (t_vict); an R10000 index-form block op
    *    (MEM_BLK_IDX) names its way with address bit 0 (r_blk_way) instead.  The first
    *    CHECK_VALID_AND_TAG cycle latches the choice (r_way) and holds it while the
    *    state machine stays there (probes) and through a miss's DIRTY_STORE ..
    *    CLEAN_RELOAD: the fill must land in the way whose line was written back, and
    *    the replacement state (updated as the miss leaves CHECK) would by then name
    *    another victim.  A miss that is not a fill (an INVL, a snoop, ..) changes
    *    nothing, so its "victim" is never written.
    * With one way t_sel is a constant and the design is the direct-mapped L2. */
   logic [127:0] 	w_d0_w[L2_WAYS-1:0];
   logic [TAG_BITS-1:0] w_tag_w[L2_WAYS-1:0];
   logic [N_PIDX:0] 	w_pres_w[L2_WAYS-1:0];
   logic [L2_WAYS-1:0] 	w_valid_w, w_dirty_w;
   logic [L2_WAYS-1:0] 	t_sel, t_wr_way, t_hitv, t_vict, t_fsel, t_blkv, t_pick;
   logic [L2_WAYS-1:0] 	r_way;
   /* L2_SEL_STAGE (machine.vh): the lookup's pick and its hit go into r_way / r_hit on
    * the first CHECK_VALID_AND_TAG cycle, which does nothing else; from the next cycle
    * only those flops drive the way muxes, the write enables and w_hit, so the N-way
    * tag compare and the 128-bit way mux sit in different cycles.  Every lookup
    * reaches CHECK through WAIT_FOR_RAM and holds t_idx (= r_idx) there, so the RAM
    * outputs stay put over the extra cycle. */
   logic 		r_hit;
   logic 		r_way_lock, n_way_lock;
   logic [LG_WAYS-1:0] 	r_fway, n_fway;
   logic [127:0] 	t_way_d0;
   logic [TAG_BITS-1:0] t_way_tag;
   logic [N_PIDX:0] 	t_way_pres;
   logic 		t_way_valid, t_way_dirty;
   genvar 		g;
   generate
      for(g = 0; g < L2_WAYS; g = g + 1)
	begin : g_way
	   reg_ram1rw #(.WIDTH(128), .LG_DEPTH(LG_L2_LINES)) data_ram0
	     (.clk(clk),
	      .addr(t_idx),
	      .wr_data(t_d0),
	      .wr_en(t_wr_d0 & t_wr_way[g]),
	      .rd_data(w_d0_w[g]));
	   reg_ram1rw #(.WIDTH(TAG_BITS), .LG_DEPTH(LG_L2_LINES)) tag_ram
	     (.clk(clk),
	      .addr(t_idx),
	      .wr_data(r_tag),
	      .wr_en(t_wr_tag & t_wr_way[g]),
	      .rd_data(w_tag_w[g]));
	   reg_ram1rw #(.WIDTH(1), .LG_DEPTH(LG_L2_LINES)) valid_ram
	     (.clk(clk),
	      .addr(t_idx),
	      .wr_data(t_valid),
	      .wr_en(t_wr_valid & t_wr_way[g]),
	      .rd_data(w_valid_w[g]));
	   reg_ram1rw #(.WIDTH(1), .LG_DEPTH(LG_L2_LINES)) dirty_ram
	     (.clk(clk),
	      .addr(t_idx),
	      .wr_data(t_dirty),
	      .wr_en(t_wr_dirty & t_wr_way[g]),
	      .rd_data(w_dirty_w[g]));
	   reg_ram1rw #(.WIDTH(N_PIDX+1), .LG_DEPTH(LG_L2_LINES)) pres_ram
	     (.clk(clk),
	      .addr(t_idx),
	      .wr_data(t_pres),
	      .wr_en(t_wr_pres & t_wr_way[g]),
	      .rd_data(w_pres_w[g]));
	end // block: g_way
`ifdef ENABLE_R10000
      /* the index-form block op names one of two ways with address bit 0 */
      if(L2_WAYS > 2)
	begin : g_blk_idx_two_ways
	   $error("ENABLE_R10000 (MEM_BLK_IDX) requires L2_WAYS <= 2");
	end
`endif
   endgenerate

   /* NRU replacement: one bit per way per set, beside the tags (read at t_idx with
    * them).  A hit or a fill sets its way's bit, clearing the others once all are set
    * (at 2 ways this is LRU); the victim is the first invalid way, else the first
    * with its bit clear. */
   logic [L2_WAYS-1:0] 	w_repl, t_repl_wdata;
   logic 		t_repl_upd, t_wr_repl;
   generate
      if(L2_WAYS > 1)
	begin : g_repl
	   reg_ram1rw #(.WIDTH(L2_WAYS), .LG_DEPTH(LG_L2_LINES)) repl_ram
	     (.clk(clk),
	      .addr(t_idx),
	      .wr_data(t_repl_wdata),
	      .wr_en(t_wr_repl),
	      .rd_data(w_repl));
	end
      else
	begin : g_no_repl
	   assign w_repl = '0;
	end
   endgenerate

   logic 		t_vfound;
   always_comb
     begin
	t_hitv = '0;
	t_fsel = '0;
	t_blkv = '0;
	for(integer i = 0; i < L2_WAYS; i = i + 1)
	  begin
	     t_hitv[i] = w_valid_w[i] && (w_tag_w[i] == r_tag);
	     t_fsel[i] = (int'(r_fway) == i);
	     t_blkv[i] = (i == int'(r_blk_way));
	  end

	/* the victim: the first invalid way, else the first not recently used */
	t_vict = '0;
	t_vfound = 1'b0;
	for(integer i = 0; i < L2_WAYS; i = i + 1)
	  begin
	     if(!t_vfound && !w_valid_w[i])
	       begin
		  t_vict[i] = 1'b1;
		  t_vfound = 1'b1;
	       end
	  end
	for(integer i = 0; i < L2_WAYS; i = i + 1)
	  begin
	     if(!t_vfound && !w_repl[i])
	       begin
		  t_vict[i] = 1'b1;
		  t_vfound = 1'b1;
	       end
	  end
	if(!t_vfound)
	  begin
	     t_vict[0] = 1'b1;   /* unreachable: NRU always leaves a bit clear */
	  end

	t_pick = (r_opcode == MEM_BLK_IDX) ? t_blkv :
		 (t_hitv != '0) ? t_hitv :
		 t_vict;
	if(L2_WAYS == 1)
	  begin
	     t_sel = '1;
	  end
	else if((r_state == FLUSH_WAIT) || (r_state == FLUSH_TRIAGE) || (r_state == FLUSH_STORE))
	  begin
	     t_sel = t_fsel;
	  end
	else if(r_way_lock || SEL)
	  begin
	     /* L2_SEL_STAGE: only the registered pick reaches the muxes */
	     t_sel = r_way;
	  end
	else
	  begin
	     t_sel = t_pick;
	  end
	t_wr_way = (r_state == INITIALIZE) ? '1 : t_sel;

	t_way_d0 = '0;
	t_way_tag = '0;
	t_way_pres = '0;
	t_way_valid = 1'b0;
	t_way_dirty = 1'b0;
	for(integer i = 0; i < L2_WAYS; i = i + 1)
	  begin
	     if(t_sel[i])
	       begin
		  t_way_d0 = t_way_d0 | w_d0_w[i];
		  t_way_tag = t_way_tag | w_tag_w[i];
		  t_way_pres = t_way_pres | w_pres_w[i];
		  t_way_valid = t_way_valid | w_valid_w[i];
		  t_way_dirty = t_way_dirty | w_dirty_w[i];
	       end
	  end

	/* NRU after a hit in, or a fill of, way t_sel */
	t_repl_wdata = w_repl | t_sel;
	if(t_repl_wdata == '1)
	  begin
	     t_repl_wdata = t_sel;
	  end
	/* INITIALIZE: every bit clear (all ways invalid anyway) */
	if(r_state == INITIALIZE)
	  begin
	     t_repl_wdata = '0;
	  end
	t_wr_repl = t_repl_upd | (r_state == INITIALIZE);
     end // always_comb
   assign w_d0 = t_way_d0;
   assign w_tag = t_way_tag;
   assign w_valid = t_way_valid;
   assign w_dirty = t_way_dirty;
   assign w_pres = t_way_pres;

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_way <= 'd0;
	     r_hit <= 1'b0;
	     r_way_lock <= 1'b0;
	     r_fway <= 'd0;
	  end
	else
	  begin
	     r_way <= r_way_lock ? r_way : t_pick;
	     r_hit <= r_way_lock ? r_hit : (t_hitv != '0);
	     r_way_lock <= n_way_lock;
	     r_fway <= n_fway;
	  end
     end // always_ff@ (posedge clk)
`ifdef VERILATOR
   always_ff@(negedge clk)
     begin
	if(!reset && (r_state == CHECK_VALID_AND_TAG) && !$onehot0(t_hitv))
	  begin
	     $display("L2: a line in two ways of set %x (hits %b)", r_idx, t_hitv);
	     $stop();
	  end
     end
   /* sim-only mirror of every way's valid, tag and presence RAMs for the PRESCHK
    * inclusion checker (core_l1d_l1i.sv), which cannot index g_way[] by a variable.
    * It takes the write a cycle late, as reg_ram1rw does, so it equals r_ram. */
   logic [L2_WAYS-1:0] 	r_dbg_wv, r_dbg_wt, r_dbg_wp;
   logic [LG_L2_LINES-1:0] r_dbg_widx;
   logic 		r_dbg_v;
   logic [TAG_BITS-1:0] r_dbg_t;
   logic [N_PIDX:0] 	r_dbg_p;
   bit 			dbg_valid [L2_WAYS][1 << LG_L2_LINES];
   logic [TAG_BITS-1:0] dbg_tag [L2_WAYS][1 << LG_L2_LINES];
   logic [N_PIDX:0] 	dbg_pres [L2_WAYS][1 << LG_L2_LINES];
   always_ff@(posedge clk)
     begin
	r_dbg_wv <= {L2_WAYS{t_wr_valid}} & t_wr_way;
	r_dbg_wt <= {L2_WAYS{t_wr_tag}} & t_wr_way;
	r_dbg_wp <= {L2_WAYS{t_wr_pres}} & t_wr_way;
	r_dbg_widx <= t_idx;
	r_dbg_v <= t_valid;
	r_dbg_t <= r_tag;
	r_dbg_p <= t_pres;
	for(integer i = 0; i < L2_WAYS; i = i + 1)
	  begin
	     if(r_dbg_wv[i])
	       begin
		  dbg_valid[i][r_dbg_widx] <= r_dbg_v;
	       end
	     if(r_dbg_wt[i])
	       begin
		  dbg_tag[i][r_dbg_widx] <= r_dbg_t;
	       end
	     if(r_dbg_wp[i])
	       begin
		  dbg_pres[i][r_dbg_widx] <= r_dbg_p;
	       end
	  end
     end // always_ff@ (posedge clk)
`endif

`ifdef VERILATOR
   /* sim-only per-index history, read by the PRESCHK inclusion checker: the last
    * valid/tag write and the last presence write of each L2 index */
   int unsigned dbg_v_cyc [1 << LG_L2_LINES];
   int 	        dbg_v_state [1 << LG_L2_LINES];
   int 	        dbg_v_op [1 << LG_L2_LINES];
   bit 	        dbg_v_oldval [1 << LG_L2_LINES];
   longint unsigned dbg_v_oldtag [1 << LG_L2_LINES];
   bit 	        dbg_v_newval [1 << LG_L2_LINES];
   longint unsigned dbg_v_newtag [1 << LG_L2_LINES];
   int 	        dbg_v_pres [1 << LG_L2_LINES];
   bit 	        dbg_v_probed [1 << LG_L2_LINES];
   bit 	        dbg_v_unc [1 << LG_L2_LINES];
   int unsigned dbg_p_cyc [1 << LG_L2_LINES];
   int 	        dbg_p_op [1 << LG_L2_LINES];
   int 	        dbg_p_val [1 << LG_L2_LINES];
`endif
   wire 		w_hit = SEL ? r_hit : (w_valid ? (r_tag == w_tag) : 1'b0);
   /* stage C2 alias (push, the R10000 PIdx scheme): an L1D request for a line the L1D
    * holds at a DIFFERENT colour -- probe that copy out first (it comes back if dirty).
    * Only for ops whose line the L1D did not supply itself: a fill (LW), an invalidate
    * (INVL) and a page drop (PGDROP); WB/SW carry the L1D's own copy (colour == pidx).
    * C2_NO_ALIAS_PROBE (sim only) is the negative control: synonyms then duplicate. */
`ifdef C2_NO_ALIAS_PROBE
   wire w_alias = 1'b0;
`else
   wire w_alias = r_from_d && !r_is_uncache && w_hit && w_pres[N_PIDX] &&
		  (w_pres[N_PIDX-1:0] != w_req_pidx) &&
		  ((r_opcode == 6'd4) || (r_opcode == MEM_INVL) || (r_opcode == MEM_PGDROP));
`endif
   /* an L1I fill of a line the L1D may hold (pd): probe it out of the L1D first, so a
    * dirty copy -- code just written with cached stores -- is what the L1I gets
    * (superdupersparc's w_ifill_pd).  The architecture wants a D writeback first; the
    * real IP24 PROM's D-Index-WB-Inv sweep is sized from Config (16 KB) and so misses
    * 3/4 of a 64 KB L1D before it runs the code it copied (tests/cache/test_smc_nowb.S). */
   wire w_ifill_pd = !r_from_d && !r_is_uncache && w_hit && w_pres[N_PIDX] && (r_opcode == 6'd4);
   wire 		w_need_wb = w_valid ? w_dirty : 1'b0;
   /* the block op's current line; the index form takes whatever line sits at the set */
   wire [`PA_WIDTH-1:0] w_blk_line = {r_blk_addr, r_blk_cnt[2:0], 4'd0};
   wire 		w_blk_hit = (r_opcode == MEM_BLK_IDX) ? w_valid : w_hit;
      
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_state <= INITIALIZE;
	     r_flush_state <= WAIT_FOR_FLUSH;
	     r_flush_complete <= 1'b0;
	     r_idx <= 'd0;
	     r_tag <= 'd0;
	     r_opcode <= 6'd0;
	     r_from_d <= 1'b0;
	     r_req_colour <= 'd0;
	     r_addr <= 'd0;
	     r_saveaddr <= 'd0;
	     r_mem_req <= 1'b0;
	     r_mem_opcode <= 5'd0;
	     r_rsp_data <= 'd0;
	     r_rsp_valid <= 1'b0;
	     r_rsp_bad <= 1'b0;
	     r_reload <= 1'b0;
	     r_req_ack <= 1'b0;
	     r_snoop_ack <= 1'b0;
	     r_snp_wbinv <= 1'b0;
	     r_snoop_done <= 1'b0;
	     r_snp_absorb <= 1'b0;
	     r_snp_absorb_addr <= 'd0;
	     r_blk_pend <= 1'b0;
	     r_blk_cnt <= 'd0;
	     r_blk_addr <= 'd0;
	     r_blk_op <= 6'd0;
	     r_blk_way <= 1'b0;
	     r_blk_l1i_req <= 1'b0;
	     r_blk_l1i_done <= 1'b0;
`ifdef ENABLE_COHERENT_L1I
	     r_ci_wait <= 1'b0;
	     r_ci_ok <= 1'b0;
`endif
`ifdef VERILATOR
	     r_snoop_hit <= 64'd0;
	     r_snoop_dirty <= 64'd0;
	     r_pd_drop_n <= 64'd0;
`endif
	     r_store_data <= 'd0;
	     r_store_mask <= 'd0;	     
	     r_is_uncache <= 1'b0;
	     r_uncache_mask <= 'd0;
	     r_flush_req <= 1'b0;
	     r_need_l1d <= 1'b0;
	     r_need_l1i <= 1'b0;
	     r_had_l1d <= 1'b0;
	     r_flush_skip <= 1'b0;
	     r_got_mem_rsp_valid <= 1'b0;
	     r_cache_hits <= 'd0;
	     r_cache_accesses <= 'd0;
	  end
	else
	  begin
	     r_state <= n_state;
	     r_flush_state <= n_flush_state;
	     r_flush_complete <= n_flush_complete;
	     r_idx <= t_idx;
	     r_tag <= n_tag;
	     r_opcode <= n_opcode;
	     r_from_d <= n_from_d;
	     r_req_colour <= n_req_colour;
	     r_addr <= n_addr;
	     r_saveaddr <= n_saveaddr;
	     r_mem_req <= n_mem_req;
	     r_mem_opcode <= n_mem_opcode;
	     r_rsp_data <= n_rsp_data;
	     r_rsp_valid <= n_rsp_valid;
	     r_rsp_bad <= n_rsp_bad;
	     r_reload <= n_reload;
	     r_req_ack <= n_req_ack;
	     r_snoop_ack <= n_snoop_ack;
	     r_snp_wbinv <= n_snp_wbinv;
	     r_snoop_done <= n_snoop_done;
	     r_snp_absorb <= n_snp_absorb;
	     r_snp_absorb_addr <= n_snp_absorb_addr;
	     r_blk_pend <= n_blk_pend;
	     r_blk_cnt <= n_blk_cnt;
	     r_blk_addr <= n_blk_addr;
	     r_blk_op <= n_blk_op;
	     r_blk_way <= n_blk_way;
	     r_blk_l1i_req <= n_blk_l1i_req;
	     r_blk_l1i_done <= n_blk_l1i_done;
`ifdef ENABLE_COHERENT_L1I
	     r_ci_wait <= n_ci_wait;
	     r_ci_ok <= n_ci_ok;
`endif
`ifdef VERILATOR
	     r_snoop_hit <= n_snoop_hit;
	     r_snoop_dirty <= n_snoop_dirty;
	     if(t_wr_valid | t_wr_tag)
	       begin
		  dbg_v_cyc[t_idx] <= r_cycle;
		  dbg_v_state[t_idx] <= int'(r_state);
		  dbg_v_op[t_idx] <= int'(r_opcode);
		  dbg_v_oldval[t_idx] <= w_valid;
		  dbg_v_oldtag[t_idx] <= longint'(w_tag);
		  dbg_v_newval[t_idx] <= t_wr_valid ? t_valid : w_valid;
		  dbg_v_newtag[t_idx] <= t_wr_tag ? longint'(r_tag) : longint'(w_tag);
		  dbg_v_pres[t_idx] <= int'(w_pres);
		  dbg_v_probed[t_idx] <= r_probed;
		  dbg_v_unc[t_idx] <= r_is_uncache;
	       end
	     if(t_wr_pres)
	       begin
		  dbg_p_cyc[t_idx] <= r_cycle;
		  dbg_p_op[t_idx] <= int'(r_opcode);
		  dbg_p_val[t_idx] <= int'(t_pres);
	       end
	     /* inclusion invariant (sim): a line the L1D may hold (pd) must not be
	      * dropped or replaced unless this op already probed it out */
	     /* MEM_WB/MEM_SW carry the L1D's own copy, which the L1D invalidated (pd is
	      * conservative), so they are exempt; so is a same-colour L1D INVL/PGDROP */
	     if(t_wr_valid && w_valid && w_pres[N_PIDX] && !r_probed &&
		(r_opcode != MEM_WB) && (r_opcode != 6'd7) &&
		/* an L1D INVL/PGDROP at the line's own colour: the L1D just looked
		 * there, so pd is merely stale (conservative) */
		!(((r_opcode == MEM_INVL) || (r_opcode == MEM_PGDROP)) && r_from_d &&
		  (w_pres[N_PIDX-1:0] == w_req_pidx)) &&
		((!t_valid && w_hit) || (t_wr_tag && (r_tag != w_tag))) && (r_pd_drop_n < 64'd40))
	       begin
		  $display("[l2-pd-drop] cyc=%0d state=%0d opcode=%0d uncache=%b idx=%x tag=%x pres=%b valid<=%b",
			   r_cycle, r_state, r_opcode, r_is_uncache, t_idx, w_tag, w_pres, t_valid);
		  r_pd_drop_n <= r_pd_drop_n + 64'd1;
	       end
	     if((r_cycle[23:0] == 24'd0) & ((r_snoop_hit != 64'd0) | (r_snoop_dirty != 64'd0)))
	       $display("[snoopstat] cyc=%0d snoop_hits=%0d dirty=%0d", r_cycle, r_snoop_hit, r_snoop_dirty);
`endif
	     r_store_data <= n_store_data;
	     r_store_mask <= n_store_mask;
	     r_is_uncache <= n_is_uncache;
	     r_uncache_mask <= n_uncache_mask;
	     r_flush_req <= n_flush_req;
	     r_need_l1i <= n_need_l1i;
	     r_need_l1d <= n_need_l1d;
	     r_had_l1d <= n_had_l1d;
	     r_flush_skip <= n_flush_skip;
	     r_got_mem_rsp_valid <= n_got_mem_rsp_valid;
	     r_cache_hits <= n_cache_hits;
	     r_cache_accesses <= n_cache_accesses;	     
	  end
     end // always_ff@ (posedge clk)

   always_ff@(posedge clk)
     begin
	r_mem_req_store_data <= n_mem_req_store_data;
     end
   
   //always_ff@(negedge clk)
   //begin
	//$display("l1i_flush_req = %b", l1i_flush_req);
	//$display("l1d_flush_req = %b", l1d_flush_req);
	
   //if((l1d_flush_complete||l1i_flush_complete) && (r_flush_state == WAIT_FOR_FLUSH)) 
   //$stop();
   //end
   
   always_comb
     begin
	n_flush_state = r_flush_state;
	n_need_l1d = r_need_l1d | l1d_flush_req;
	n_need_l1i = r_need_l1i | l1i_flush_req;
	n_had_l1d = r_had_l1d | l1d_flush_req;   /* sticky over the sequence */
	t_l2_flush_req = 1'b0;
	t_l2_skip_walk = 1'b0;
	case(r_flush_state)
	  WAIT_FOR_FLUSH:
	    begin
	       if(n_need_l1i | n_need_l1d)
		 begin
		    n_flush_state = WAIT_FOR_L1_FLUSH_DONE;
		    //$display("-> got flush req at cycle %d, n_need_l1d = %b, n_need_l1i = %b", r_cycle, n_need_l1d, n_need_l1i);
		 end
	    end
	  WAIT_FOR_L1_FLUSH_DONE:
	    begin
	       if(r_need_l1d && l1d_flush_complete)
		 begin
		    //$display("-> l1d flush complete at cycle %d", r_cycle);
		    n_need_l1d = 1'b0;
		 end
	       if(r_need_l1i && l1i_flush_complete)
		 begin
		    //$display("-> l1i flush complete at cycle %d", r_cycle);
		    n_need_l1i = 1'b0;
		 end
	       
	       if((n_need_l1d==1'b0) && (n_need_l1i==1'b0))
		 begin
		    //$display("-> firing l2 flush at cycle %d", r_cycle);
		    n_flush_state = WAIT_FOR_FLUSH;
		    t_l2_flush_req = 1'b1;
		    t_l2_skip_walk = ~n_had_l1d;   /* L1I-only -> skip the O(L2_size) walk */
		    n_had_l1d = 1'b0;              /* reset for the next sequence */
		 end
	    end
	endcase
     end // always_comb


   logic [31:0] r_cycle;
   always_ff@(posedge clk)
     begin
	r_cycle <= reset ? 'd0 : (r_cycle + 'd1);
     end

`ifdef VERILATOR
   // L2 line tracer (L2DBG): watch every boundary of the SCSI-descriptor cache
   // line 0x083e4000 -- L1D->L2 stores/writebacks in (side 0), L2 fills from DRAM
   // (side 2), and L2->DRAM evictions out (side 1).  Lets us see whether the L2
   // faithfully passes the line or corrupts it between in and out.
   import "DPI-C" function void l2_line_log(input int side,
					    input longint unsigned pa,
					    input longint unsigned d0,
					    input longint unsigned d1,
					    input int op,
					    input int mask);
   // decision log at CHECK_VALID_AND_TAG for the descriptor line: shows whether the
   // op hit, whether the held line is dirty, and its current content w_d0.
   import "DPI-C" function void l2_chk_log(input longint unsigned pa,
					   input int whit, input int wvalid, input int wdirty,
					   input int op,
					   input longint unsigned d0lo, input longint unsigned d0hi);
   reg r_l2wb_prev;
   always_ff@(posedge clk)
     begin
	r_l2wb_prev <= reset ? 1'b0 : r_mem_req;
     end
   always_ff@(negedge clk)
     begin
	if(l1_mem_req_valid & r_req_ack & (l1_mem_req_addr[31:4] == 28'h083e400))
	  begin
	     l2_line_log(0, {{(64-`PA_WIDTH){1'b0}}, l1_mem_req_addr},
			 l1_mem_req_store_data[63:0], l1_mem_req_store_data[127:64],
			 {26'd0, l1_mem_req_opcode}, {16'd0, l1_mem_req_mask});
	  end
	if(r_mem_req & ~r_l2wb_prev & (r_addr[31:4] == 28'h083e400))
	  begin
	     l2_line_log(1, {{(64-`PA_WIDTH){1'b0}}, r_addr},
			 r_mem_req_store_data[63:0], r_mem_req_store_data[127:64],
			 {27'd0, r_mem_opcode}, {16'd0, r_store_mask});
	  end
	if(mem_rsp_valid & (r_addr[31:4] == 28'h083e400))
	  begin
	     l2_line_log(2, {{(64-`PA_WIDTH){1'b0}}, r_addr},
			 mem_rsp_load_data[63:0], mem_rsp_load_data[127:64], 32'd0, 32'd0);
	  end
	if((r_state == CHECK_VALID_AND_TAG) & (r_saveaddr[31:4] == 28'h083e400))
	  begin
	     l2_chk_log({{(64-`PA_WIDTH){1'b0}}, r_saveaddr},
			{31'd0, w_hit}, {31'd0, w_valid}, {31'd0, w_dirty},
			{26'd0, r_opcode}, w_d0[63:0], w_d0[127:64]);
	  end
     end // always_ff
`endif

`ifdef VERILATOR
   /* R10000 block-op statistics (sim): ops by kind, and what their lines found in the
    * L2 -- a line hit, written back (its own dirty copy, or the L1D's via the probe),
    * or dirty data discarded by Hit Invalidate S.  Probes are [BISTAT] block_op. */
   logic [63:0] r_bs_wbinv, r_bs_inv, r_bs_idx, r_bs_hit, r_bs_wb_l2, r_bs_wb_l1d, r_bs_drop_dirty;
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_bs_wbinv <= 'd0;
	     r_bs_inv <= 'd0;
	     r_bs_idx <= 'd0;
	     r_bs_hit <= 'd0;
	     r_bs_wb_l2 <= 'd0;
	     r_bs_wb_l1d <= 'd0;
	     r_bs_drop_dirty <= 'd0;
	  end
	else
	  begin
	     if(r_blk_l1i_req)
	       begin
		  r_bs_wbinv <= r_bs_wbinv + ((r_blk_op == MEM_BLK_WBINV) ? 64'd1 : 64'd0);
		  r_bs_inv <= r_bs_inv + ((r_blk_op == MEM_BLK_INV) ? 64'd1 : 64'd0);
		  r_bs_idx <= r_bs_idx + ((r_blk_op == MEM_BLK_IDX) ? 64'd1 : 64'd0);
	       end
	     if((r_state == CHECK_VALID_AND_TAG) && is_blkop(r_opcode) && t_wr_valid)
	       begin
		  r_bs_hit <= r_bs_hit + 64'd1;
		  if(n_state == UNCACHE_WB_DRAIN)
		    begin
		       r_bs_wb_l1d <= r_bs_wb_l1d + (r_probe_dirty ? 64'd1 : 64'd0);
		       r_bs_wb_l2 <= r_bs_wb_l2 + (r_probe_dirty ? 64'd0 : 64'd1);
		    end
		  else if(w_dirty || r_probe_dirty)
		    begin
		       r_bs_drop_dirty <= r_bs_drop_dirty + 64'd1;
		    end
	       end
	  end
     end // always_ff
   final
     begin
	if((r_bs_wbinv | r_bs_inv | r_bs_idx) != 64'd0)
	  begin
	     $display("[BLKSTAT] ops: 0x17 hit-wbinv %0d, 0x13 hit-inv %0d, 0x03 index-wbinv %0d",
		      r_bs_wbinv, r_bs_inv, r_bs_idx);
	     $display("[BLKSTAT] lines: L2 hit %0d, written back %0d from the L2 + %0d from the L1D, dirty discarded (0x13) %0d",
		      r_bs_hit, r_bs_wb_l2, r_bs_wb_l1d, r_bs_drop_dirty);
	  end
     end
`endif

`ifdef PRESEVICT_LOG
   /* (sim only, opt-in: ~1M lines per 100M Linux insns) log every L2 replacement of a line
    * the L1D may still hold: after its probe (L1I miss) or at once (L1D miss -- a stale pd,
    * the L1D already gave the line up).  Clocked, so it sees settled values and fires once
    * per event. */
   always_ff@(posedge clk)
     begin
	if(!reset && (r_state == CHECK_VALID_AND_TAG) && !r_is_uncache &&
	   ((r_opcode == 6'd4) || (r_opcode == 6'd7)) && !w_hit && w_valid && w_pres[N_PIDX] &&
	   (r_from_d || r_probed))   /* once per eviction: after the probe (L1I) or at once (L1D) */
	  begin
	     $display("[PRESEVICT] cyc=%0d evict pa %x (pidx %0d) for %s req pa %x",
		      r_cycle, {w_tag, t_idx, 4'd0}, w_pres[N_PIDX-1:0],
		      r_from_d ? "L1D" : "L1I", r_saveaddr);
	  end
     end
`endif
   state_t r_last_state;
   always_ff@(posedge clk)
     begin
	r_last_state <= r_state;
     end
   always_ff@(negedge clk)
     begin
	if((r_state == IDLE) & (r_mem_req))
	  begin
	     $display("l2 protocol busted, last state %d", r_last_state);
	     `ifdef VERILATOR $stop(); `endif
	  end
     end
   

   always_comb
     begin
	n_state = r_state;
	n_flush_complete = 1'b0;
	t_wr_valid = 1'b0;
	t_wr_pres = 1'b0;
	t_pres = 'd0;
	t_wr_dirty = 1'b0;
	t_wr_d0 = 1'b0;
	t_wr_tag = 1'b0;
	
	t_idx = r_idx;
	n_tag = r_tag;
	n_opcode = r_opcode;
	n_from_d = r_from_d;
	n_req_colour = r_req_colour;
	n_addr = r_addr;
	n_saveaddr = r_saveaddr;
	
	n_req_ack = 1'b0;
	n_snoop_ack = 1'b0;
	n_snp_wbinv = r_snp_wbinv;
	n_snoop_done = 1'b0;
	t_snp_absorb = 1'b0;
	n_snp_absorb = r_snp_absorb;
	n_snp_absorb_addr = r_snp_absorb_addr;
	if(r_probe_req && probe_ack && probe_wbif && (r_opcode == MEM_SNOOP_INVL))
	  begin
	     /* set here, cleared by the IDLE arm that absorbs the request */
	     n_snp_absorb = 1'b1;
	     n_snp_absorb_addr = r_saveaddr[`PA_WIDTH-1:4];
	  end
	n_blk_pend = r_blk_pend;
	n_blk_cnt = r_blk_cnt;
	n_blk_addr = r_blk_addr;
	n_blk_op = r_blk_op;
	n_blk_way = r_blk_way;
	n_blk_l1i_req = 1'b0;
	n_blk_l1i_done = r_blk_l1i_done | l1i_blk_inv_done;
`ifdef ENABLE_COHERENT_L1I
	n_ci_wait = r_ci_wait & !l1i_blk_inv_done;
	n_ci_ok = r_ci_ok | (r_ci_wait & l1i_blk_inv_done);
`endif
	n_probe_req = r_probe_req;
	n_probe_addr = r_probe_addr;
	n_probe_colour = r_probe_colour;
	n_probe_reason = r_probe_reason;
	n_probed = r_probed;
	n_probe_dirty = r_probe_dirty;
	n_probe_data = r_probe_data;
`ifdef VERILATOR
	n_snoop_hit = r_snoop_hit;
	n_snoop_dirty = r_snoop_dirty;
`endif
	n_mem_req = r_mem_req;
	n_mem_opcode = r_mem_opcode;
		
	t_valid = 1'b0;
	t_dirty = 1'b0;

	t_d0 = mem_rsp_load_data[127:0];

	n_rsp_data = r_rsp_data;
	n_rsp_valid = 1'b0;
	n_rsp_bad = 1'b0;

	n_reload = r_reload;
	n_store_data = r_store_data;
	n_store_mask = r_store_mask;
	n_is_uncache = r_is_uncache;
	n_uncache_mask = r_uncache_mask;
	n_flush_req = r_flush_req | t_l2_flush_req;
	n_flush_skip = r_flush_skip | (t_l2_flush_req & t_l2_skip_walk);
	n_mem_req_store_data = r_mem_req_store_data;

	n_cache_hits = r_cache_hits;
	n_cache_accesses = r_cache_accesses;

	n_got_mem_rsp_valid = r_got_mem_rsp_valid | mem_rsp_valid;
	t_repl_upd = 1'b0;
	n_fway = r_fway;
	
	
	case(r_state)
	  INITIALIZE:
	    begin
	       /* the RAMs write t_idx = r_idx + 1, so set 0 is written on the LAST step, when
		* the LG_L2_LINES-bit index wraps: that wrap is what covers it */
	       t_valid = 1'b0;
	       t_dirty = 1'b0;
	       
	       t_wr_valid = 1'b1;
	       t_wr_dirty = 1'b1;
	       
	       t_idx = r_idx + 'd1;
	       if(r_idx == (L2_LINES-1))
		 begin
		    n_state = IDLE;
		    n_flush_complete = 1'b1;
		 end
	    end // case: INITIALIZE
	  IDLE:
	    begin
	       t_idx = l1_mem_req_addr[LG_L2_LINES+3:4];
	       n_tag = l1_mem_req_addr[`PA_WIDTH-1:LG_L2_LINES+4];
	       n_addr = {l1_mem_req_addr[`PA_WIDTH-1:4], 4'd0};
	       n_saveaddr = {l1_mem_req_addr[`PA_WIDTH-1:4], 4'd0};
	       n_opcode = l1_mem_req_opcode;
	       n_from_d = l1_mem_req_from_d;
	       n_req_colour = l1_mem_req_colour;
	       n_probed = 1'b0;
	       n_probe_dirty = 1'b0;
	       n_store_data = l1_mem_req_store_data;
	       n_store_mask = 16'h0;

	       //if(r_mem_req)
	       ///begin
	       //    $stop();
	       //end
	       
	       if(n_flush_req & n_flush_skip)
		 begin
		    /* L1I-only flush: nothing to write back from L2 (I-cache read-only;
		     * the D-side already wrote its lines through to DRAM). Complete the
		     * handshake WITHOUT walking every L2 line. */
		    n_flush_complete = 1'b1;
		    n_flush_req = 1'b0;
		    n_flush_skip = 1'b0;
		 end
	       else if(n_flush_req)
		 begin
		    t_idx = 'd0;
		    n_fway = 'd0;
		    n_state = FLUSH_WAIT;
		    n_store_mask = 16'hffff;
		    //$display("GOT FLUSH REQUEST at cycle %d", r_cycle);
		 end
	       else if(r_snp_absorb && l1_mem_req_valid && l1_mem_req_from_d && l1_mem_req_cacheable &&
		       ((l1_mem_req_opcode == 6'd7) || (l1_mem_req_opcode == MEM_WB)) &&
		       (l1_mem_req_addr[`PA_WIDTH-1:4] == r_snp_absorb_addr))
		 begin
		    /* D3: the L1D writeback a snoop already took the data of (r_snp_absorb):
		     * answer it as a posted write and write nothing.  WAIT_STORE_IDLE covers
		     * the cycle the arbiter still shows the request. */
		    t_snp_absorb = 1'b1;
		    n_snp_absorb = 1'b0;
		    n_req_ack = 1'b1;
		    n_rsp_valid = 1'b1;
		    n_state = WAIT_STORE_IDLE;
		 end
	       else if(snoop_req_valid)
		 begin
		    /* DMA-coherence snoop: the SCSI DMA engine wrote this line to DRAM
		     * behind the CPU caches, and IRIX can't invalidate r9999's (hidden)
		     * L2.  Synthesize a MEM_INVL so CHECK_VALID_AND_TAG drops the now-
		     * stale L2 copy (a subsequent L1 miss then refetches fresh DRAM).
		     * Priority above the L1 request; the L1 holds its req one more cycle. */
		    t_idx = snoop_req_addr[LG_L2_LINES+3:4];
		    n_tag = snoop_req_addr[`PA_WIDTH-1:LG_L2_LINES+4];
		    n_addr = {snoop_req_addr[`PA_WIDTH-1:4], 4'd0};
		    n_saveaddr = {snoop_req_addr[`PA_WIDTH-1:4], 4'd0};
		    n_opcode = MEM_SNOOP_INVL;
		    n_snoop_ack = 1'b1;
		    n_snp_wbinv = snoop_req_wbinv;
		    /* a snoop is nobody's L1 request: no requester colour, no probe yet */
		    n_from_d = 1'b0;
		    n_probed = 1'b0;
		    n_probe_dirty = 1'b0;
		    /* IDLE presents t_idx to the SYNCHRONOUS tag/valid/dirty RAMs; their
		     * output is valid only NEXT cycle.  Go through WAIT_FOR_RAM (as the
		     * CPU path does) so CHECK_VALID_AND_TAG sees w_hit/w_dirty for THIS
		     * line -- skipping it reads the prior index and invalidates the wrong
		     * line (the boot wedge). */
		    n_state = WAIT_FOR_RAM;
		 end
	       else if(r_blk_pend && r_blk_cnt[3])
		 begin
		    /* all eight lines done: answer once the L1I has the block invalidated */
		    if(r_blk_l1i_done)
		      begin
			 n_blk_pend = 1'b0;
			 n_rsp_valid = 1'b1;
		      end
		 end
	       else if(r_blk_pend)
		 begin
		    /* the next line of a block op.  The index form (0x03) names a set, not
		     * a line: the way bit stands in for the top index bit, so the kernel's
		     * sweep of both ways over half the reported size covers every set as
		     * long as Config reports at least this L2's size. */
		    t_idx = ((r_blk_op == MEM_BLK_IDX) && (L2_WAYS == 1)) ? {r_blk_way, w_blk_line[LG_L2_LINES+2:4]} :
			    w_blk_line[LG_L2_LINES+3:4];
		    n_tag = w_blk_line[`PA_WIDTH-1:LG_L2_LINES+4];
		    n_addr = w_blk_line;
		    n_saveaddr = w_blk_line;
		    n_opcode = r_blk_op;
		    n_from_d = 1'b0;
		    n_blk_cnt = r_blk_cnt + 4'd1;
		    n_state = WAIT_FOR_RAM;
		 end
`ifdef ENABLE_COHERENT_L1I
	       else if(l1_mem_req_valid && (r_ci_wait || (w_ci_need && !w_ci_ok)))
		 begin
		    /* the L1D is about to own the line (fill) or write around it (uncached
		     * store): first drop its block from the L1I, holding the request (the L1
		     * keeps it until the ack); nothing else is taken while the L1I works */
		    if(!r_ci_wait)
		      begin
			 n_blk_l1i_req = 1'b1;
			 n_blk_addr = l1_mem_req_addr[`PA_WIDTH-1:7];
			 n_ci_wait = 1'b1;
			 n_ci_ok = 1'b0;
		      end
		 end
`endif
	       else if(l1_mem_req_valid)
		 begin
`ifdef ENABLE_COHERENT_L1I
		    n_ci_ok = 1'b0;
`endif
		    if(is_blkop(l1_mem_req_opcode))
		      begin
			 /* R10000 block op: take it; the r_blk_pend arm above runs its lines */
			 n_req_ack = 1'b1;
			 n_blk_pend = 1'b1;
			 n_blk_cnt = 4'd0;
			 n_blk_l1i_req = 1'b1;
			 n_blk_l1i_done = 1'b0;
			 n_blk_addr = l1_mem_req_addr[`PA_WIDTH-1:7];
			 n_blk_way = l1_mem_req_addr[0];
			 n_blk_op = l1_mem_req_opcode;
		      end
		    else if(w_l2_cacheable == 1'b0)
		      begin
			 /* L2 inclusive of L1: always look the line up first; on an
			  * uncached hit, evict (write back if dirty) + invalidate before
			  * the uncached op so s->mem is authoritative. */
			 n_uncache_mask = l1_mem_req_mask;
			 n_store_mask = l1_mem_req_mask;
			 n_mem_opcode = l1_mem_req_opcode[4:0];   /* uncached data ops are < 24 */
			 n_mem_req_store_data = l1_mem_req_store_data;
			 n_req_ack = 1'b1;
			 n_is_uncache = 1'b1;
			 n_state = WAIT_FOR_RAM;
		      end
		    else
		      begin
			 n_req_ack = 1'b1;
			 n_state = WAIT_FOR_RAM;
			 n_rsp_valid = (l1_mem_req_opcode == 6'd7);
			 n_is_uncache = 1'b0;
			 n_cache_accesses = r_cache_accesses + 64'd1;
			 n_cache_hits = r_cache_hits + 64'd1;
		      end
		 end
	    end
	  WAIT_FOR_RAM:
	    begin
	       n_state = CHECK_VALID_AND_TAG;
	    end
	
	  CHECK_VALID_AND_TAG:
	    begin
	       //load hit
	       if(SEL && !r_way_lock)
		 begin
		    /* L2_SEL_STAGE: this cycle registers the way pick (r_way, r_hit);
		     * stay here (t_idx holds), which also sets r_way_lock */
		 end
	       else if(r_is_uncache && w_hit && w_pres[N_PIDX] && !r_probed)
		 begin
		    /* an uncached access to a line the L1D may hold (pd): probe it out first,
		     * as before any other drop -- else the L2 drops a line the L1D keeps
		     * (inclusion broken: a later block op or snoop never finds it) and a
		     * dirty L1D copy is not what the uncached op sees.  The arm below then
		     * writes back whichever copy is dirty.  Stay put until the ack. */
		    n_probe_req = 1'b1;
		    n_probe_addr = {w_tag, t_idx, 4'd0};
		    n_probe_colour = w_pres[N_PIDX-1:0];
		    n_probe_reason = 4'd8;
		    if(r_probe_req && probe_ack)
		      begin
			 n_probe_req = 1'b0;
			 n_probed = 1'b1;
			 n_probe_dirty = probe_dirty;
			 n_probe_data = probe_data;
		      end
		 end
	       else if(r_is_uncache)
		 begin
		    n_is_uncache = 1'b0;
		    if(w_hit)
		      begin
			 t_wr_valid = 1'b1; t_valid = 1'b0;
			 t_wr_dirty = 1'b1; t_dirty = 1'b0;
			 if(w_dirty || r_probe_dirty)
			   begin
			      /* a dirty L1D copy (the probe above) is the newest data */
			      n_mem_req_store_data = r_probe_dirty ? r_probe_data : w_d0;
			      n_addr = {w_tag, t_idx, 4'd0};
			      n_mem_opcode = 5'd7;
			      n_store_mask = 16'hffff;
			      n_mem_req = 1'b1;
			      n_got_mem_rsp_valid = 1'b0;
			      n_state = UNCACHE_WB_DRAIN;
			   end
			 else
			   begin
			      n_addr = r_saveaddr;
			      n_mem_opcode = r_opcode[4:0];   /* an uncached data op (< 24) */
			      n_store_mask = r_uncache_mask;
			      n_mem_req_store_data = r_store_data;
			      n_mem_req = 1'b1;
			      n_got_mem_rsp_valid = 1'b0;
			      n_state = (r_opcode == 6'd7) ? UNCACHE_STORE : UNCACHE_LOAD;
			   end
		      end
		    else
		      begin
			 n_addr = r_saveaddr;
			 n_mem_opcode = r_opcode[4:0];   /* an uncached data op (< 24) */
			 n_store_mask = r_uncache_mask;
			 n_mem_req_store_data = r_store_data;
			 n_mem_req = 1'b1;
			 n_got_mem_rsp_valid = 1'b0;
			 n_state = (r_opcode == 6'd7) ? UNCACHE_STORE : UNCACHE_LOAD;
		      end
		 end
	       else if((w_alias || w_ifill_pd) && !r_probed)
		 begin
		    /* stage C2: probe the other-colour copy (or, for an L1I fill, the L1D's
		     * copy) out of the L1D; the arms below then run with r_probed set and use
		     * r_probe_data if it was dirty.
		     * Stay in CHECK_VALID_AND_TAG (t_idx holds, so w_* stay put). */
		    n_probe_req = 1'b1;
		    n_probe_addr = {w_tag, t_idx, 4'd0};
		    n_probe_colour = w_pres[N_PIDX-1:0];
		    n_probe_reason = w_ifill_pd ? 4'd9 : (r_opcode == 6'd4) ? 4'd2 : (r_opcode == MEM_INVL) ? 4'd3 : 4'd4;
		    if(r_probe_req && probe_ack)
		      begin
			 n_probe_req = 1'b0;
			 n_probed = 1'b1;
			 n_probe_dirty = probe_dirty;
			 n_probe_data = probe_data;
		      end
		 end
	       else if(is_blkop(r_opcode))
		 begin
		    /* one line of a block op: the WBINV snoop (0x17, 0x03) or the DROP
		     * snoop (0x13) below -- probe out any L1D copy, write back a dirty
		     * line unless dropping, invalidate -- then back to IDLE for the next
		     * line (IDLE answers the L1D after the last). */
		    if(w_blk_hit && w_pres[N_PIDX] && !r_probed)
		      begin
			 n_probe_req = 1'b1;
			 n_probe_addr = {w_tag, t_idx, 4'd0};
			 n_probe_colour = w_pres[N_PIDX-1:0];
			 n_probe_reason = 4'd7;
			 if(r_probe_req && probe_ack)
			   begin
			      n_probe_req = 1'b0;
			      n_probed = 1'b1;
			      n_probe_dirty = probe_dirty;
			      n_probe_data = probe_data;
			   end
		      end
		    else if(w_blk_hit && (r_opcode != MEM_BLK_INV) && (w_dirty || r_probe_dirty))
		      begin
			 t_wr_valid = 1'b1; t_valid = 1'b0;
			 t_wr_dirty = 1'b1; t_dirty = 1'b0;
			 n_mem_req_store_data = r_probe_dirty ? r_probe_data : w_d0;
			 n_addr = {w_tag, t_idx, 4'd0};
			 n_mem_opcode = 5'd7;
			 n_store_mask = 16'hffff;
			 n_mem_req = 1'b1;
			 n_got_mem_rsp_valid = 1'b0;
			 n_state = UNCACHE_WB_DRAIN;   /* drain + turnaround, then the next line */
		      end
		    else
		      begin
			 if(w_blk_hit)
			   begin
			      t_wr_valid = 1'b1; t_valid = 1'b0;
			      t_wr_dirty = 1'b1; t_dirty = 1'b0;
			   end
			 n_state = IDLE;
		      end
		 end
	       else if(r_opcode == MEM_INVL)
		 begin
		    /* CACHE-Invalidate: drop the L2 line if present, then ack.
		     * FIX (a): if the L2 line is DIRTY, WRITE IT BACK TO DRAM FIRST.
		     * A dirty L2 line means an L1D eviction (MEM_SW) landed valid data
		     * here that never reached DRAM; a bare drop loses it (copy_page's
		     * VIPT same-set eviction + a coherence CHWBINV whose L1D line was
		     * already evicted -> plain INVL -> init SIGSEGV).  Flush w_d0 to
		     * DRAM, then ack.  Route the writeback through UNCACHE_WB_DRAIN
		     * (NOT straight to a store) so the mem_req turnaround gap runs --
		     * without it the AXI master's WAIT can't fall to IDLE and the bus
		     * DEADLOCKS on silicon (the wirepda class; henry_tb DRAM acks
		     * instantly so sim missed it).  UNCACHE_WB_TURNAROUND acks when
		     * r_opcode==MEM_INVL. */
		    if(w_hit)
		      begin
			 t_wr_valid = 1'b1; t_valid = 1'b0;
			 t_wr_dirty = 1'b1; t_dirty = 1'b0;
			 if(w_dirty || r_probe_dirty)
			   begin
			      /* a dirty other-colour L1D copy (alias probe) is the newest data */
			      n_mem_req_store_data = r_probe_dirty ? r_probe_data : w_d0;
			      n_addr = {w_tag, t_idx, 4'd0};
			      n_mem_opcode = 5'd7;
			      n_store_mask = 16'hffff;
			      n_mem_req = 1'b1;
			      n_got_mem_rsp_valid = 1'b0;
			      n_state = UNCACHE_WB_DRAIN;   /* drain+turnaround, then ack */
			   end
			 else
			   begin
			      n_state = IDLE;
			      n_rsp_valid = 1'b1;
			   end
		      end
		    else
		      begin
			 n_state = IDLE;
			 n_rsp_valid = 1'b1;
		      end
		 end
	       else if(r_opcode == MEM_PGDROP)
		 begin
		    /* injected page drop (L1D page walk, XPG_INV): the DMA deposit is in
		     * DRAM, so drop the L2 copy WITHOUT a writeback (a writeback would
		     * clobber the deposit).  Report a dirty hit in rsp_data[0]: the
		     * pre-transfer XPG_WBINV cleaned the page, so dirty here is a bug. */
		    if(w_hit)
		      begin
			 t_wr_valid = 1'b1; t_valid = 1'b0;
			 t_wr_dirty = 1'b1; t_dirty = 1'b0;
		      end
		    n_rsp_data = {127'd0, w_hit & (w_dirty | r_probe_dirty)};
		    n_state = IDLE;
		    n_rsp_valid = 1'b1;
		 end
	       else if((r_opcode == MEM_SNOOP_INVL) && r_snp_wbinv)
		 begin
		    /* WBINV snoop (inclusive L2): if the L1D may hold the line, probe it out
		     * at pidx first (rule 1 of the protocol, for an external requester);
		     * then write back whichever copy is dirty and invalidate. */
		    if(w_hit && w_pres[N_PIDX] && !r_probed)
		      begin
			 n_probe_req = 1'b1;
			 n_probe_addr = {w_tag, t_idx, 4'd0};
			 n_probe_colour = w_pres[N_PIDX-1:0];
			 n_probe_reason = 4'd5;
			 if(r_probe_req && probe_ack)
			   begin
			      n_probe_req = 1'b0;
			      n_probed = 1'b1;
			      n_probe_dirty = probe_dirty;
			      n_probe_data = probe_data;
			   end
		      end
		    else if(w_hit)
		      begin
			 t_wr_valid = 1'b1; t_valid = 1'b0;
			 t_wr_dirty = 1'b1; t_dirty = 1'b0;
			 if(w_dirty || r_probe_dirty)
			   begin
			      n_mem_req_store_data = r_probe_dirty ? r_probe_data : w_d0;
			      n_addr = {w_tag, t_idx, 4'd0};
			      n_mem_opcode = 5'd7;
			      n_store_mask = 16'hffff;
			      n_mem_req = 1'b1;
			      n_got_mem_rsp_valid = 1'b0;
			      n_state = UNCACHE_WB_DRAIN;   /* drain + turnaround, then done */
			   end
			 else
			   begin
			      n_state = IDLE;
			      n_snoop_done = 1'b1;
			   end
		      end
		    else
		      begin
			 n_state = IDLE;   /* not in the L2 -> not in the L1D (inclusion) */
			 n_snoop_done = 1'b1;
		      end
		 end
	       else if((r_opcode == MEM_SNOOP_INVL) && w_hit && w_pres[N_PIDX] && !r_probed)
		 begin
		    /* DROP snoop (the DMA-in post-drop) on a line the L1D may hold: the L2 is
		     * inclusive, so the L1D copy goes too -- probe it out at pidx; whatever
		     * comes back (even dirty) is discarded with the L2 copy below. */
		    n_probe_req = 1'b1;
		    n_probe_addr = {w_tag, t_idx, 4'd0};
		    n_probe_colour = w_pres[N_PIDX-1:0];
		    n_probe_reason = 4'd6;
		    if(r_probe_req && probe_ack)
		      begin
			 n_probe_req = 1'b0;
			 n_probed = 1'b1;
			 n_probe_dirty = probe_dirty;
			 n_probe_data = probe_data;
		      end
		 end
	       else if(r_opcode == MEM_SNOOP_INVL)
		 begin
		    /* DMA-coherence snoop discard: the SCSI DMA overwrote DRAM for this
		     * line behind the caches, and IRIX (in-order R4x00 model) never issues
		     * a CACHE op for a buffer it didn't touch -- so a speculatively-cached
		     * stale L2 copy would survive.  Drop it WITHOUT a writeback: DRAM now
		     * holds the fresh DMA data, so writing a stale L2 copy back (as MEM_INVL
		     * does) would clobber it.  A dirty stale copy is a recycled prior-owner
		     * page, never live data.  No L1 response (FIFO acked in IDLE). */
		    if(w_hit)
		      begin
			 t_wr_valid = 1'b1; t_valid = 1'b0;
			 t_wr_dirty = 1'b1; t_dirty = 1'b0;   /* no stale dirty bit left behind */
		      end
`ifdef VERILATOR
		    if(w_hit)
		      begin
			 n_snoop_hit  = r_snoop_hit  + 64'd1;
			 n_snoop_dirty = r_snoop_dirty + (w_dirty ? 64'd1 : 64'd0);
			 if(w_dirty & (r_snoop_dirty < 64'd40))
			   $display("[snoopdirty] cyc=%0d snoop_pa=%x tag=%x idx=%x d0=%x",
				    r_cycle, r_saveaddr, w_tag, t_idx, w_d0[31:0]);
		      end
`endif
		    n_state = IDLE;
		    n_snoop_done = 1'b1;
		 end
	       else if(r_opcode == MEM_WB)
		 begin
		    /* CACHE writeback-through: r_store_data is the latest (L1D dirty)
		     * line. Write it straight to DRAM; if L2 also holds the line, drop
		     * the now-stale L2 copy. Reuse UNCACHE_STORE to wait for the DRAM
		     * ack, then ack the L1. */
		    n_mem_req_store_data = r_store_data;
		    n_addr = r_saveaddr;
		    n_mem_opcode = 5'd7;
		    n_store_mask = 16'hffff;
		    n_mem_req = 1'b1;
		    if(w_hit)
		      begin
			 t_wr_valid = 1'b1; t_valid = 1'b0;
		      end
		    n_state = UNCACHE_STORE;
		 end
`ifdef ENABLE_COHERENT_L1I
	       else if(w_hit && (r_opcode == 6'd4) && !r_from_d && w_pres[N_PIDX] && !r_probed)
		 begin
		    /* coherent L1I: an L1I fill of a line the L1D may hold -- probe it out of
		     * the L1D first; a dirty copy comes back and is what the L1I gets (the
		     * arm below serves r_probe_data and keeps it here, dirty) */
		    n_probe_req = 1'b1;
		    n_probe_addr = {w_tag, t_idx, 4'd0};
		    n_probe_colour = w_pres[N_PIDX-1:0];
		    n_probe_reason = 4'd9;
		    if(r_probe_req && probe_ack)
		      begin
			 n_probe_req = 1'b0;
			 n_probed = 1'b1;
			 n_probe_dirty = probe_dirty;
			 n_probe_data = probe_data;
		      end
		 end
`endif
	       else if(w_hit)
		 begin
		    n_reload = 1'b0;
		    /* a hit promotes the line; not the hit that follows its own fill (the miss
		     * already marked it, below) */
		    t_repl_upd = !r_reload;
		    if(r_opcode == 6'd4)
		      begin
			 /* an L1D fill: record that the L1D holds the line, and where */
			 if(r_from_d)
			   begin
			      t_wr_pres = 1'b1;
			      t_pres = {1'b1, w_req_pidx};
			   end
			 else if(r_probed)
			   begin
			      /* an L1I fill whose probe (w_ifill_pd) took it out of the L1D */
			      t_wr_pres = 1'b1;
			      t_pres = 'd0;
			   end
			 n_rsp_data =  w_d0;
			 if(r_probe_dirty)
			   begin
			      /* the alias probe returned the L1D's dirty copy: it is the
			       * newest data -- serve it and keep it here, dirty */
			      n_rsp_data = r_probe_data;
			      t_d0 = r_probe_data;
			      t_wr_d0 = 1'b1;
			      t_wr_dirty = 1'b1;
			      t_dirty = 1'b1;
			   end
			 n_state = IDLE;
			 n_rsp_valid = 1'b1;
			 //n_cache_hits = r_cache_hits + 64'd1;			 
		      end
		    else if(r_opcode == 6'd7)
		      begin
			 /* an L1D writeback (victim / alias / flush): it gave the line up */
			 if(r_from_d)
			   begin
			      t_wr_pres = 1'b1;
			      t_pres = 'd0;
			   end
			 t_wr_dirty = 1'b1;
			 t_dirty = 1'b1;
			 n_state = WAIT_STORE_IDLE;
			 //n_cache_hits = r_cache_hits + 64'd1;			 
			 t_d0 = r_store_data;
			 t_wr_d0 = 1'b1;
		      end
		 end
	       else if(w_valid && w_pres[N_PIDX] && !r_probed)
		 begin
		    /* rule 1: before evicting a line the L1D may hold (pd), back-invalidate it
		     * there at pidx -- whoever caused the eviction (L1I miss, or an L1D miss at
		     * any colour: with a VA-indexed L1D the victim can sit in another set).
		     * Stay in CHECK_VALID_AND_TAG (t_idx holds, so w_* stay put) until the ack;
		     * a dirty copy comes back and is what gets written back. */
		    n_probe_req = 1'b1;
		    n_probe_addr = {w_tag, t_idx, 4'd0};
		    n_probe_colour = w_pres[N_PIDX-1:0];
		    n_probe_reason = r_from_d ? 4'd1 : 4'd0;
		    if(r_probe_req && probe_ack)
		      begin
			 n_probe_req = 1'b0;
			 n_probed = 1'b1;
			 n_probe_dirty = probe_dirty;
			 n_probe_data = probe_data;
		      end
		 end
	       else
		 begin
		    n_cache_hits = r_cache_hits - 64'd1;
		    /* the fill will install into this way (t_sel, the victim): mark it now,
		     * while the set's state is in hand; nothing else touches the set before
		     * the fill lands */
		    t_repl_upd = 1'b1;
		    /* Evict the resident line only if it is BOTH valid and dirty
		     * (w_need_wb). A bare w_dirty test wrote back lines that a prior
		     * MEM_WB left valid=0/dirty=1 (MEM_WB clears valid but not dirty,
		     * unlike MEM_INVL) -> a stale copy clobbered the SCSI-DMA descriptor
		     * in DRAM (armed {08398f80,0x40} regressed to {883e4800,0}) -> IRIX
		     * XFS panic. The CLEAN_RELOAD fill site already defends the same leak. */
		    if(w_need_wb || r_probe_dirty)
		      begin
			 /* a dirty L1D copy (returned by the probe) is newer than the L2's */
			 n_mem_req_store_data = r_probe_dirty ? r_probe_data : w_d0;
			 /* consumed: the reload re-enters CHECK_VALID_AND_TAG and HITS, and the
			  * fill arm must not mistake this victim's data for an alias copy of the
			  * line being filled (it served D's data as T's code to the L1I) */
			 n_probe_dirty = 1'b0;
			 n_addr = {w_tag, t_idx, 4'd0};
			 n_mem_opcode = 5'd7;
			 n_store_mask = 16'hffff;
			 
			 n_mem_req = 1'b1;
			 n_got_mem_rsp_valid = 1'b0;			 
			 n_state = DIRTY_STORE;			 
		      end
		    else //invalid or clean
		      begin
`ifdef VERILATOR
			 if(r_reload)
			   $stop();
`endif
			 n_reload = 1'b1;
			 n_state = CLEAN_RELOAD;
			 n_mem_opcode = 5'd4; //load
			 n_store_mask = 16'hffff;			 
			 n_mem_req = 1'b1;
			 n_got_mem_rsp_valid = 1'b0;			 
		      end
		 end
	    end // case: CHECK_VALID_AND_TAG
	  DIRTY_STORE:
	    begin
	       if(mem_req_ack)
		 begin
		    n_mem_req = 1'b0;		    
		 end
	       if(mem_rsp_valid)
		 begin
		    n_addr = r_saveaddr;
		    n_mem_opcode = 5'd4; //load
		    n_store_mask = 16'hffff;
		    n_state = STORE_TURNAROUND;
		    n_mem_req = 1'b0;		    
		 end
	    end // case: DIRTY_STORE
	  STORE_TURNAROUND:
	    begin
	       n_state = CLEAN_RELOAD;
	       n_reload = 1'b1;
	       n_mem_req = 1'b1;
	       n_got_mem_rsp_valid = 1'b0;		       
	    end
	  CLEAN_RELOAD:
	    begin
	       if(mem_req_ack)
		 begin
		    n_mem_req = 1'b0;
		 end
	       if(mem_rsp_valid)
		 begin
		    n_mem_req = 1'b0;
		    t_valid = 1'b1;
		    t_wr_valid = 1'b1;
		    /* a clean DRAM fill MUST be marked NOT-dirty: otherwise a stale
		     * dirty bit (left over from a prior invalidate/eviction that cleared
		     * valid but not dirty) rides into the reloaded line and later writes
		     * back garbage over a DMA'd buffer (the SCSI INQUIRY clobber). */
		    t_dirty = 1'b0;
		    t_wr_dirty = 1'b1;
		    t_wr_tag = 1'b1;
		    t_wr_d0 = 1'b1;
		    n_state = WAIT_CLEAN_RELOAD;
		 end
	    end // case: CLEAN_RELOAD
	  WAIT_CLEAN_RELOAD: /* need a cycle to turn around */
	    begin
	       n_state = WAIT_FOR_RAM;
	    end
	  WAIT_STORE_IDLE:
	    begin
	       n_state = IDLE;
	    end
	  FLUSH_WAIT:
	    begin
	       n_state = FLUSH_TRIAGE;
	       t_valid = 1'b0;
	       t_dirty = 1'b0;
	       t_wr_valid = 1'b1;
	       t_wr_dirty = 1'b1;
	    end
	  FLUSH_TRIAGE:
	    begin
	       //$display("r_idx = %d, w_need_wb %b", r_idx, w_need_wb);
	       
	       if(w_need_wb)
		 begin
		    n_mem_req_store_data = w_d0;
		    n_addr = {w_tag, t_idx, 4'd0};
		    n_mem_opcode = 5'd7; 
		    n_mem_req = 1'b1;
		    n_got_mem_rsp_valid = 1'b0;			 
		    n_state = FLUSH_STORE;
		 end
	       else
		 begin
		    if(int'(r_fway) != (L2_WAYS-1))
		      begin
			 /* the next way of this set */
			 n_fway = r_fway + 'd1;
			 n_state = FLUSH_WAIT;
		      end
		    else
		      begin
			 n_fway = 'd0;
			 t_idx = r_idx + 'd1;
			 if(r_idx == (L2_LINES-1))
			   begin
			      n_state = IDLE;
			      //$display("L2 flush complete at cycle %d", r_cycle);
			      n_flush_complete = 1'b1;
			      n_flush_req = 1'b0;
			   end
			 else
			   begin
			      n_state = FLUSH_WAIT;
			   end
		      end
		 end
	    end // case: FLUSH_TRIAGE
	  FLUSH_STORE:
	    begin
	       if(mem_req_ack)
		 begin
		    n_mem_req = 1'b0;		    
		 end
	       
	       if(mem_rsp_valid)
		 begin
		    n_mem_req = 1'b0;
		    if(int'(r_fway) != (L2_WAYS-1))
		      begin
			 /* the next way of this set */
			 n_fway = r_fway + 'd1;
			 n_state = FLUSH_WAIT;
		      end
		    else
		      begin
			 n_fway = 'd0;
			 t_idx = r_idx + 'd1;
			 if(r_idx == (L2_LINES-1))
			   begin
			      n_state = IDLE;
			      //$display("L2 flush complete at cycle %d", r_cycle);
			      n_flush_complete = 1'b1;
			      n_flush_req = 1'b0;
			   end
			 else
			   begin
			      n_state = FLUSH_WAIT;
			   end
		      end
		 end
	    end // case: FLUSH_STORE
	  UNCACHE_STORE:
	    begin
	       if(mem_req_ack)
		 begin
		    n_mem_req = 1'b0;
		 end	       
	       if(mem_rsp_valid)
		 begin
		    n_state = IDLE;
		    n_rsp_valid = 1'b1;
		    n_mem_req = 1'b0;		    
		 end
	    end
	  UNCACHE_LOAD:
	    begin
	       if(mem_req_ack)
		 begin
		    n_mem_req = 1'b0;
		 end	       
	       if(mem_rsp_valid)
		 begin
		    n_rsp_valid = 1'b1;
		    n_rsp_data = mem_rsp_load_data;
		    n_rsp_bad = mem_rsp_bad;      /* e.g. an MC GIO time-out: the load takes DBE */
		    n_state = IDLE;
		    n_mem_req = 1'b0;
		 end
	    end
	  UNCACHE_WB_DRAIN:
	    begin
	       if(mem_req_ack)
		 n_mem_req = 1'b0;
	       if(mem_rsp_valid)
		 begin
		    /* writeback done: drop mem_req for a turnaround cycle so the AXI
		     * master's WAIT state can fall back to IDLE before we issue the
		     * uncached store/load (it gates WAIT->IDLE on mem_req dropping).
		     * Without the gap the back-to-back req deadlocks the AXI WAIT. */
		    n_mem_req = 1'b0;
		    n_got_mem_rsp_valid = 1'b0;
		    n_state = UNCACHE_WB_TURNAROUND;
		 end
	    end
	  UNCACHE_WB_TURNAROUND:
	    begin
	       /* the mem_req turnaround gap is now satisfied. */
	       if(r_opcode == MEM_INVL)
		 begin
		    /* dirty-INVL writeback drained -- just ack the L1 (no uncached op
		     * follows the invalidate). */
		    n_state = IDLE;
		    n_rsp_valid = 1'b1;
		 end
	       else if(r_opcode == MEM_SNOOP_INVL)
		 begin
		    /* WBINV snoop writeback drained: no L1 response, signal completion */
		    n_state = IDLE;
		    n_snoop_done = 1'b1;
		 end
	       else if(is_blkop(r_opcode))
		 begin
		    /* a block op line's writeback drained: IDLE runs the next line, or answers */
		    n_state = IDLE;
		 end
	       else
		 begin
		    /* re-issue the uncached op that the dirty-evict writeback preceded */
		    n_addr = r_saveaddr;
		    n_mem_opcode = r_opcode[4:0];   /* an uncached data op (< 24) */
		    n_store_mask = r_uncache_mask;
		    n_mem_req_store_data = r_store_data;
		    n_mem_req = 1'b1;
		    n_state = (r_opcode == 6'd7) ? UNCACHE_STORE : UNCACHE_LOAD;
		 end
	    end
	  default:
	    begin
	    end
	endcase
	if(t_wr_valid && !t_wr_pres)
	  begin
	     t_wr_pres = 1'b1;
	     t_pres = 'd0;
	  end
	/* L2_WAYS: hold the way CHECK_VALID_AND_TAG picked while it stays there and
	 * through a miss's writeback and fill (see t_sel) */
	n_way_lock = ((r_state == CHECK_VALID_AND_TAG) || r_way_lock) &&
		     ((n_state == CHECK_VALID_AND_TAG) || (n_state == DIRTY_STORE) ||
		      (n_state == STORE_TURNAROUND) || (n_state == CLEAN_RELOAD));
     end // always_comb

`ifdef DESC_TRACE
   // TEMP sim-only trace: the IRIX t1/L0 INQUIRY descriptor page (PA 0x0841d000).
   // Gated behind DESC_TRACE (was always-on under VERILATOR and spammed the boot).
   always_ff @(posedge clk) begin
      if(l1_mem_req_valid & (l1_mem_req_addr[35:12] == 24'h00841d))
        $display("[desc l1->l2] op=%2d addr=%09x data=%08x", l1_mem_req_opcode,
                 l1_mem_req_addr, l1_mem_req_store_data[31:0]);
      if(mem_req_valid & (mem_req_addr[35:12] == 24'h00841d))
        $display("[desc l2->dram] op=%2d addr=%09x data=%08x", mem_req_opcode,
                 mem_req_addr, mem_req_store_data[31:0]);
   end
`endif
`ifdef VERILATOR
   /* snoop statistics (sim only): snoops taken, the L1D probes they sent, how many
    * of those came back dirty, and how many in-transit L1D writebacks were absorbed */
   logic [63:0] r_snp_n, r_snp_wbinv_n, r_snp_prb_n, r_snp_prb_dirty_n, r_snp_absorb_n;
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_snp_n <= 'd0;
	     r_snp_wbinv_n <= 'd0;
	     r_snp_prb_n <= 'd0;
	     r_snp_prb_dirty_n <= 'd0;
	     r_snp_absorb_n <= 'd0;
	  end
	else
	  begin
	     if(n_snoop_ack)
	       begin
		  r_snp_n <= r_snp_n + 'd1;
		  r_snp_wbinv_n <= r_snp_wbinv_n + (snoop_req_wbinv ? 'd1 : 'd0);
	       end
	     if(r_probe_req && probe_ack && (r_opcode == MEM_SNOOP_INVL))
	       begin
		  r_snp_prb_n <= r_snp_prb_n + 'd1;
		  r_snp_prb_dirty_n <= r_snp_prb_dirty_n + (probe_dirty ? 'd1 : 'd0);
		  if(probe_wbif && r_snp_absorb && (r_snp_absorb_addr != r_saveaddr[`PA_WIDTH-1:4]))
		    begin
		       $display("[l2snoop] ERROR cyc=%0d second in-transit writeback %x while %x is unabsorbed",
				r_cycle, r_saveaddr, {r_snp_absorb_addr, 4'd0});
		    end
	       end
	     if(t_snp_absorb)
	       begin
		  r_snp_absorb_n <= r_snp_absorb_n + 'd1;
	       end
	  end
     end // always_ff
   final
     begin
	if(r_snp_n != 'd0)
	  begin
	     $display("[l2snoop] snoops %0d (wbinv %0d), L1D probes %0d, dirty %0d, in-transit writebacks absorbed %0d",
		      r_snp_n, r_snp_wbinv_n, r_snp_prb_n, r_snp_prb_dirty_n, r_snp_absorb_n);
	  end
     end
`endif

endmodule
