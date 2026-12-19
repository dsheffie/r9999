`include "rob.vh"
`include "machine.vh"

/* VIVT L1D binding keys: one epoch per JTLB entry (Murphi r9999_vivt.m, BUMP=1 LASTVALID).
 *
 * A line is bound to {ti, ep}; it may fast-hit only while ep == epoch[ti].  A TLB write to
 * entry e bumps epoch[e] unless it is an all-invalid placeholder or rewrites the LAST VALID
 * translation the entry held (lastv, not the current contents: IRIX writes an invalid
 * placeholder with a new VPN before the real entry -- comparing against the current entry
 * skipped a needed bump, caught by the ISS fork).  V/D/ASID are not in the key: the hit
 * reads the dtlb's per-entry ok vectors.
 *
 * Wrap: when any epoch wraps to 0, `wrap` pulses and the l1d clears every line's key-valid
 * bit (a superset of the per-entry sweep the model proved; data is untouched, the next
 * access rebinds).  `stale` covers the cycles in which the dtlb's registered ok vectors and
 * a CAM result may predate a TLB write or ASID change: no fast hit, no rebind. */
module vivt_key(clk,
		reset,
		asid,
		tlb_entry_in_valid,
		tlb_entry_in,
		rd_ti,
		rd_ep,
		cap_ti,
		cap_ep,
		rd2_ti,
		rd2_ep,
		wrap,
		stale);
   parameter EP_BITS = 10;
   parameter BUG_NOBUMP = 0;   /* sim control for one instance: the checker must fire */
   input logic clk;
   input logic reset;
   input logic [7:0] asid;
   input logic tlb_entry_in_valid;
   input tlb_data_t tlb_entry_in;
   input logic [5:0] rd_ti;
   output logic [EP_BITS-1:0] rd_ep;
   input logic [5:0] cap_ti;
   output logic [EP_BITS-1:0] cap_ep;
   /* a third read port: the l1i checks two ways' keys and captures a rebind's epoch in
    * one cycle (the l1d ties it off) */
   input logic [5:0] rd2_ti;
   output logic [EP_BITS-1:0] rd2_ep;
   output logic wrap;
   output logic stale;

   localparam N = `N_TLB_ENTRIES;

   /* the translation part of an entry: everything but V and D */
   typedef struct packed {
      logic [11:0] pagemask;
      logic [7:0]  asid;
      logic [1:0]  r;
      logic [`VPN2_WIDTH-1:0] vpn;
      logic 	   g;
      logic [`PFN_WIDTH-1:0] pfn0;
      logic [2:0]  c0;
      logic [`PFN_WIDTH-1:0] pfn1;
      logic [2:0]  c1;
   } xl_t;

   /* distributed RAM: no reset.  An entry's epoch starts anywhere (every key-valid bit is
    * clear at reset); r_has gates the lastv compare until the first valid write. */
   logic [EP_BITS-1:0] r_epoch[N-1:0];
   xl_t r_lastv[N-1:0];
   logic [N-1:0] r_has;
   logic [7:0] r_asid;
   logic [2:0] r_stale_sr;
   logic r_wrap;

   xl_t t_xl;
   logic t_bump;
   logic [EP_BITS-1:0] t_next_ep;

   always_comb
     begin
	t_xl.pagemask = tlb_entry_in.pagemask;
	t_xl.asid = tlb_entry_in.asid;
	t_xl.r = tlb_entry_in.r;
	t_xl.vpn = tlb_entry_in.vpn;
	t_xl.g = tlb_entry_in.g0 & tlb_entry_in.g1;
	t_xl.pfn0 = tlb_entry_in.pfn0;
	t_xl.c0 = tlb_entry_in.c0;
	t_xl.pfn1 = tlb_entry_in.pfn1;
	t_xl.c1 = tlb_entry_in.c1;
	t_bump = tlb_entry_in_valid && (tlb_entry_in.v0 || tlb_entry_in.v1) &&
		 !(r_has[tlb_entry_in.entry] && (r_lastv[tlb_entry_in.entry] == t_xl));
`ifdef VIVT_BUG_NOBUMP
	t_bump = 1'b0;   /* sim control: the checker must fire */
`endif
	if(BUG_NOBUMP != 0)
	  begin
	     t_bump = 1'b0;
	  end
	t_next_ep = r_epoch[tlb_entry_in.entry] + 'd1;
     end // always_comb

   always_ff@(posedge clk)
     begin
	if(t_bump)
	  begin
	     r_epoch[tlb_entry_in.entry] <= t_next_ep;
	     r_lastv[tlb_entry_in.entry] <= t_xl;
	  end
     end // always_ff

   always_ff@(posedge clk)
     begin
	if(reset)
	  begin
	     r_has <= '0;
	     r_wrap <= 1'b0;
	     r_stale_sr <= 3'b111;
	  end
	else
	  begin
	     if(t_bump)
	       begin
		  r_has[tlb_entry_in.entry] <= 1'b1;
	       end
	     r_wrap <= t_bump && (t_next_ep == 'd0);
	     /* the dtlb registers its ok vectors one cycle after r_tlb/asid change, and a CAM
	      * result is a cycle behind its request: three quiet cycles cover both */
	     r_stale_sr <= {r_stale_sr[1:0], tlb_entry_in_valid || (asid != r_asid)};
	  end
	r_asid <= asid;
     end // always_ff

   assign rd_ep = r_epoch[rd_ti];
   assign cap_ep = r_epoch[cap_ti];
   assign rd2_ep = r_epoch[rd2_ti];
   assign wrap = r_wrap;
   assign stale = (|r_stale_sr) || tlb_entry_in_valid || (asid != r_asid);

endmodule // vivt_key
