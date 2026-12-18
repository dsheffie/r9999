`include "rob.vh"
`include "machine.vh"

`ifdef VERILATOR
/* checkpoint resume: seed the 48-entry CAM from the ISS TLB at reset. have_checkpoint
 * is also imported in exec.sv, so alias it to a distinct SV name here (one compilation
 * unit -> no duplicate-declaration). */
import "DPI-C" have_checkpoint = function int have_ckpt_t();
import "DPI-C" function longint loadtlb(input int entry, input int field);
`endif

module tlb(clk,
	   reset,
	   asid,	   

	   active,
	   req,
	   va,
	   pa,
	   hit,
	   hit_index,
	   dirty,
	   valid,
	   cache_attr,
	   out_of_range,
	   tlb_entry_in_valid,
	   tlb_entry_in,
	   odd,
	   okv0,
	   okv1,
	   okd0,
	   okd1);
   
   input logic clk;
   input logic reset;
   input [7:0] asid;
   

   input logic active;
   input logic req;

   input logic [`M_WIDTH-1:0] va;
   output logic [`PA_WIDTH-1:0] pa;
   
   output logic	       hit;
   output logic [5:0]  hit_index;
   
   output logic	       dirty;
   output logic	       valid;
   /* matched page's cacheability (EntryLo C[5:3], MIPS CCA): the consumer treats
    * CCA_CACHED (machine.vh: CCA 3, and 4/5 under ENABLE_R10000) as cached, the rest uncached. */
   output logic [2:0]  cache_attr;
   /* PA out-of-range is now enforced BY CONSTRUCTION: pfn is PFN_WIDTH = PA_WIDTH-12
    * bits, so PA = {pfn, va[11:0]} is exactly PA_WIDTH and can never exceed MAX_PA.
    * Kept (tied 0) for the consumer's port; the l1d bad_addr-from-oor path is dead. */
   output logic	       out_of_range;

   input logic	       tlb_entry_in_valid;
   input 	       tlb_data_t tlb_entry_in;

   /* VIVT L1D (vivt_key.sv): which half of the matched pair this VA selects, and per-entry
    * "a fast hit through this entry may proceed" vectors, registered from the current
    * entries + ASID (written & (ASID match | G) & V, and & D for stores).  One cycle behind
    * a TLB write or ASID change -- the consumer blocks fast hits across that (vivt_key
    * stale). */
   output logic        odd;
   output logic [`N_TLB_ENTRIES-1:0] okv0, okv1, okd0, okd1;
   
   /* bits 39 down to 12 */

   parameter	       ISIDE = 0;
   localparam	       N = `N_TLB_ENTRIES;
   
   localparam	       LG_N = $clog2(N);
   localparam	       NN = 1 << LG_N;
   

   
   wire [NN-1:0]	       w_hits4k, w_hits64k, w_hits2m, w_hits1g;
   wire [NN-1:0]	       w_hits;


   tlb_stored_t r_tlb[N-1:0];   /* stored type: no `entry` (the array index IS the entry) */
   /* per-slot "written by TLBWR/TLBWI" bit: a slot is matchable once software has
    * written it, NOT when (v0|v1).  Using v0|v1 in the match wrongly excluded a
    * refill-installed both-pages-invalid entry (page-not-present), so the retry
    * re-refilled forever instead of taking TLB-Invalid -> do_page_fault (the
    * userspace demand-paging livelock).  reset clears it so unwritten slots never
    * match; the selected page's v0/v1 still drives `valid` (the Invalid exception). */
   logic [N-1:0] r_tlb_written;
   integer ri;

   wire [NN-1:0]	       w_addr_space_match;
   wire [NN-1:0]	       w_hit8k;

   /* Reset the per-entry valid bits so a power-up/soft-reset TLB holds no
    * matchable entries (rv64core resets r_valid the same way).  Without this,
    * un-reset entries can be selected by the 19-bit VPN match below. */
   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
`ifdef VERILATOR
	     if(have_ckpt_t() != 0)
	       begin : ckpt_tlb
		  logic [63:0] ehi, elo0, elo1, pm;
		  for(ri = 0; ri < N; ri = ri + 1)
		    begin
		       ehi  = loadtlb(ri, 0);  elo0 = loadtlb(ri, 1);
		       elo1 = loadtlb(ri, 2);  pm   = loadtlb(ri, 3);
		       r_tlb_written[ri] <= 1'b1;
		       r_tlb[ri].pagemask <= pm[11:0];
		       r_tlb[ri].asid     <= ehi[7:0];
		       r_tlb[ri].r        <= ehi[63:62];
		       r_tlb[ri].vpn      <= ehi[`SEGBITS-1:13];
		       r_tlb[ri].g0       <= elo0[0];  r_tlb[ri].v0 <= elo0[1];
		       r_tlb[ri].d0       <= elo0[2];  r_tlb[ri].c0 <= elo0[5:3];
		       r_tlb[ri].pfn0     <= elo0[(`TLB_PFN_WIDTH+5):6];
		       r_tlb[ri].g1       <= elo1[0];  r_tlb[ri].v1 <= elo1[1];
		       r_tlb[ri].d1       <= elo1[2];  r_tlb[ri].c1 <= elo1[5:3];
		       r_tlb[ri].pfn1     <= elo1[(`TLB_PFN_WIDTH+5):6];
		    end
	       end
	     else
	       begin
`endif
	     r_tlb_written <= '0;
	     for(ri = 0; ri < N; ri = ri + 1)
	       begin
		  r_tlb[ri].v0 <= 1'b0;
		  r_tlb[ri].v1 <= 1'b0;
	       end
`ifdef VERILATOR
	       end
`endif
	  end
	else if(tlb_entry_in_valid)
	  begin
	     r_tlb_written[tlb_entry_in.entry] <= 1'b1;
	     /* copy the stored fields (everything except the entry write-index) */
	     r_tlb[tlb_entry_in.entry].pagemask <= tlb_entry_in.pagemask;
	     r_tlb[tlb_entry_in.entry].asid     <= tlb_entry_in.asid;
	     r_tlb[tlb_entry_in.entry].r        <= tlb_entry_in.r;
	     r_tlb[tlb_entry_in.entry].vpn      <= tlb_entry_in.vpn;
	     r_tlb[tlb_entry_in.entry].pfn0     <= tlb_entry_in.pfn0[`TLB_PFN_WIDTH-1:0];
	     r_tlb[tlb_entry_in.entry].d0       <= tlb_entry_in.d0;
	     r_tlb[tlb_entry_in.entry].v0       <= tlb_entry_in.v0;
	     r_tlb[tlb_entry_in.entry].g0       <= tlb_entry_in.g0;
	     r_tlb[tlb_entry_in.entry].c0       <= tlb_entry_in.c0;
	     r_tlb[tlb_entry_in.entry].pfn1     <= tlb_entry_in.pfn1[`TLB_PFN_WIDTH-1:0];
	     r_tlb[tlb_entry_in.entry].d1       <= tlb_entry_in.d1;
	     r_tlb[tlb_entry_in.entry].v1       <= tlb_entry_in.v1;
	     r_tlb[tlb_entry_in.entry].g1       <= tlb_entry_in.g1;
	     r_tlb[tlb_entry_in.entry].c1       <= tlb_entry_in.c1;
	  end
     end
   
   wire [LG_N:0]	       w_idx;
   generate
      for(genvar i = N; i < NN; i=i+1)
	begin
	   assign w_addr_space_match[i] = 1'b0;
	   assign w_hit8k[i] = 1'b0;
	   assign w_hits[i] = 1'b0;
	end
   endgenerate
   
   
   generate
      for(genvar i = 0; i < N; i=i+1)
	begin : hits
	   assign w_addr_space_match[i] = (r_tlb[i].asid == asid) | (r_tlb[i].g0 & r_tlb[i].g1);
	   /* Sail tlbEntryMatch / tlbSearch (sail-cheri-mips mips/mips_tlb.sail):
	    * UNCONDITIONAL full match -- r = va[63:62], vpn2 = va[39:13], and the
	    * entry hits iff (r == entryR) & (vpn2 == entryVPN).  No mode switch and R
	    * is ALWAYS compared (the spec has no 32-bit low-19 shortcut).  exec.sv
	    * writes EntryHi.R/VPN2 from the full GPR (also per Sail MTC0), so this is
	    * self-consistent.  Validated: Sail-aligned interp_mips boots IRIX clean
	    * with identical EntryHi storage.  (The old KX-gated low-19 arm aliased the
	    * kptbl walk -- which runs at KX=0 -- causing the intermittent tlbmiss panic.) */
	   /* Variable page size (R4000 PageMask): mask off the VPN2 bits that fall
	    * inside the page.  pagemask[11:0] = PageMask[24:13]; a set bit means the
	    * corresponding VA bit (va[13+j]) is part of the page and must NOT be
	    * compared.  vpn[26:12]=va[39:25] is always compared; vpn[11:0]=va[24:13]
	    * is compared only where pagemask==0.  pagemask==0 (4K) -> full compare,
	    * identical to the old behavior (no 4K-path regression). */
	   assign w_hit8k[i] = (((r_tlb[i].vpn ^ va[`SEGBITS-1:13]) & {{(`VPN2_WIDTH-12){1'b1}}, ~r_tlb[i].pagemask[11:0]}) == 'd0) & (r_tlb[i].r == va[63:62]);
	   /* Match a slot once it has been WRITTEN by software (TLBWR/TLBWI), not when
	    * (v0|v1).  An entry whose pages are both invalid (a refill for a not-yet-
	    * present page) must still match so the access takes TLB-Invalid ->
	    * do_page_fault; the old (v0|v1) guard excluded it and the refill looped
	    * forever.  Reset clears r_tlb_written so unwritten slots never match.  The
	    * selected page's own v0/v1 still drives `valid` (the Invalid exception). */
	   assign w_hits[i] = w_addr_space_match[i] & w_hit8k[i] & r_tlb_written[i];
	end
   endgenerate
   
   
   //wire [63:0] w_pa_sel = 
   //(r_pgsize[w_idx[LG_N-1:0]] == 2'd0) ? {r_pa_data[w_idx[LG_N-1:0]][51:18], va[29:0]} :
   //	       (r_pgsize[w_idx[LG_N-1:0]] == 2'd1) ? {r_pa_data[w_idx[LG_N-1:0]][51:9], va[20:0]} :
   //	       (r_pgsize[w_idx[LG_N-1:0]] == 2'd2) ? {r_pa_data[w_idx[LG_N-1:0]], va[11:0]} :
   //	       {r_pa_data[w_idx[LG_N-1:0]][51:4], va[15:0]};
	       
	       	          
   find_lowest_set_bit#(.LG_N(LG_N))
   ffs(.in(w_hits),
       .y(w_idx));

   wire [LG_N-1:0]     w_hit_idx = w_idx[LG_N-1:0];
   /* Variable page size (R4000 PageMask), ported from rv64core's discrete-pgsize
    * TLB.  Map the selected entry's pagemask -> a size index 0..6
    * (4K/16K/64K/256K/1M/4M/16M).  Both the even/odd page-pair select bit and the
    * PA offset width scale with the size, using FIXED bit-slices + a mux (no
    * variable shifts) so it stays off the TLB critical path.  4K (pagemask==0)
    * collapses to the old {pfn, va[11:0]}. */
   wire [11:0]         w_pm      = r_tlb[w_hit_idx].pagemask;
   wire [2:0]          w_pgsz    = (w_pm==12'h000) ? 3'd0 : (w_pm==12'h003) ? 3'd1 :
                                   (w_pm==12'h00f) ? 3'd2 : (w_pm==12'h03f) ? 3'd3 :
                                   (w_pm==12'h0ff) ? 3'd4 : (w_pm==12'h3ff) ? 3'd5 : 3'd6;
   /* even/odd select = VA bit just above the single-page offset (bit 12+2k) */
   wire                w_odd     = (w_pgsz==3'd0) ? va[12] : (w_pgsz==3'd1) ? va[14] :
                                   (w_pgsz==3'd2) ? va[16] : (w_pgsz==3'd3) ? va[18] :
                                   (w_pgsz==3'd4) ? va[20] : (w_pgsz==3'd5) ? va[22] : va[24];
   wire [`PFN_WIDTH-1:0] w_pfn   = {{(`PFN_WIDTH-`TLB_PFN_WIDTH){1'b0}}, (w_odd ? r_tlb[w_hit_idx].pfn1 : r_tlb[w_hit_idx].pfn0)};
   wire                w_dirty   = w_odd ? r_tlb[w_hit_idx].d1   : r_tlb[w_hit_idx].d0;
   wire                w_valid   = w_odd ? r_tlb[w_hit_idx].v1   : r_tlb[w_hit_idx].v0;
   wire [2:0]          w_cache   = w_odd ? r_tlb[w_hit_idx].c1   : r_tlb[w_hit_idx].c0;
   /* PA = {pfn high bits, VA page offset}; offset width scales with page size.
    * Each case is exactly PA_WIDTH bits (PFN_WIDTH = PA_WIDTH-12). */
   wire [`PA_WIDTH-1:0] w_pa4k   =
        (w_pgsz==3'd0) ? {w_pfn,                  va[11:0]} :  /* 4K   */
        (w_pgsz==3'd1) ? {w_pfn[`PFN_WIDTH-1:2],  va[13:0]} :  /* 16K  */
        (w_pgsz==3'd2) ? {w_pfn[`PFN_WIDTH-1:4],  va[15:0]} :  /* 64K  */
        (w_pgsz==3'd3) ? {w_pfn[`PFN_WIDTH-1:6],  va[17:0]} :  /* 256K */
        (w_pgsz==3'd4) ? {w_pfn[`PFN_WIDTH-1:8],  va[19:0]} :  /* 1M   */
        (w_pgsz==3'd5) ? {w_pfn[`PFN_WIDTH-1:10], va[21:0]} :  /* 4M   */
                         {w_pfn[`PFN_WIDTH-1:12], va[23:0]};   /* 16M  */

   always_ff@(posedge clk)
     begin
	for(integer k = 0; k < N; k = k + 1)
	  begin
	     okv0[k] <= r_tlb_written[k] & w_addr_space_match[k] & r_tlb[k].v0;
	     okv1[k] <= r_tlb_written[k] & w_addr_space_match[k] & r_tlb[k].v1;
	     okd0[k] <= r_tlb_written[k] & w_addr_space_match[k] & r_tlb[k].v0 & r_tlb[k].d0;
	     okd1[k] <= r_tlb_written[k] & w_addr_space_match[k] & r_tlb[k].v1 & r_tlb[k].d1;
	  end
     end // always_ff

   always_ff@(posedge clk)
     begin
	hit     <= reset ? 1'b0 : (active ? (req & |w_hits) : 1'b1);
	hit_index <= reset ? 'd0 : w_hit_idx;
	dirty   <= reset ? 1'b0 : (active ? w_dirty : 1'b1);
	valid <= reset ? 1'b0 : (active ? w_valid : 1'b1);
	/* unmapped (active=0) cacheability is decided by segment, not the TLB;
	 * default to CCA==3 (cached) -- the l1d consumer ignores it when unmapped. */
	cache_attr <= reset ? 3'd3 : (active ? w_cache : 3'd3);
	pa      <= active ? w_pa4k : va[`PA_WIDTH-1:0];
	odd     <= w_odd;
	/* PA can't exceed MAX_PA now (pfn is exactly PA_WIDTH-12 wide) -> always 0 */
	out_of_range <= 1'b0;
     end


   

endmodule
   
   
