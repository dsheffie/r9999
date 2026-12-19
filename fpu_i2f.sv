// Unified integer -> float convert.
//   src_long : 0 = source is i32 (low 32 bits, signed), 1 = source is i64
//   fmt      : 0 = dest f32, 1 = dest f64 (in the low 32 bits when f32)
//   rm[1:0]  : 0=RN 1=RZ 2=RP(+inf) 3=RM(-inf)
// Covers CVT.S.W / CVT.D.W / CVT.S.L / CVT.D.L. Only Inexact (I) can be raised
// (int magnitudes never overflow the float exponent range).

module fpu_i2f(clk, in, src_long, fmt, rm, out, fflags);
   /* STAGE=1: a register after the normalize shift; out/fflags follow the inputs by
    * one cycle.  STAGE=0 (the formal proofs' default): combinational, clk unused. */
   parameter STAGE = 0;
   input  logic        clk;
   input  logic [63:0] in;
   input  logic        src_long;
   input  logic        fmt;
   input  logic [1:0]  rm;
   output logic [63:0] out;
   output logic [4:0]  fflags;       // {V,Z,O,U,I}

   // ---- source sign + magnitude (64-bit) ----
   wire 	 sign = src_long ? in[63] : in[31];
   wire [63:0] 	 neg_l = ~in + 64'd1;
   wire [31:0] 	 neg_w = ~in[31:0] + 32'd1;
   wire [63:0] 	 mag = src_long ? (in[63] ? neg_l : in)
		                : (in[31] ? {32'd0, neg_w} : {32'd0, in[31:0]});
   wire 	 is_zero = (mag == 64'd0);

   // ---- normalize: leading-1 index = unbiased exponent ----
   // MUST be the HIGHEST set bit.  This was find_lowest_set_bit, but that shared
   // helper was flipped from MSB- to LSB-priority for the o32 TLB-Modify fix, which
   // silently broke i2f for non-power-of-2 magnitudes (e.g. cvt.d.w 116 -> 4.0).
   // Highest set bit index = 63 - clz.  (fpu_add uses count_leading_zeros the same way.)
   wire [6:0] 	 w_clz;                // 0..64
   count_leading_zeros #(.LG_N(6)) z0 (.in(mag), .y(w_clz));
   wire [6:0] 	 ffs = 7'd63 - w_clz;
   wire [63:0] 	 shifted1 = mag << (7'd64 - ffs);   // leading 1 -> bit 64 (out)

   // ---- pipeline cut: everything below sees the normalized magnitude ----
   localparam CW = 64 + 7 + 1 + 1 + 1 + 2;
   wire [CW-1:0] w_c1 = {shifted1, ffs, sign, is_zero, fmt, rm};
   logic [CW-1:0] r_c1;
   always_ff@(posedge clk)
     begin
	r_c1 <= w_c1;
     end
   wire [CW-1:0] w_c2 = (STAGE != 0) ? r_c1 : w_c1;
   wire [63:0] 	 shifted = w_c2[CW-1:CW-64];
   wire [6:0] 	 ffs2    = w_c2[11:5];
   wire 	 sign2   = w_c2[4];
   wire 	 is_zero2 = w_c2[3];
   wire 	 fmt2    = w_c2[2];
   wire [1:0] 	 rm2     = w_c2[1:0];

   // ---- rounding (fmt-dependent fraction width) ----
   // f64: frac=[63:12] guard=[11] sticky=|[10:0]; f32: frac=[63:41] g=[40] s=|[39:0]
   wire [51:0] 	frac_d = shifted[63:12];
   wire 	g_d = shifted[11], s_d = |shifted[10:0], lsb_d = shifted[12];
   wire [22:0] 	frac_s = shifted[63:41];
   wire 	g_s = shifted[40], s_s = |shifted[39:0], lsb_s = shifted[41];

   wire [51:0] 	frac = fmt2 ? frac_d : {29'd0, frac_s};
   wire 	w_g = fmt2 ? g_d : g_s;
   wire 	w_s = fmt2 ? s_d : s_s;
   wire 	w_lsb = fmt2 ? lsb_d : lsb_s;
   wire 	w_inexact = w_g | w_s;
   wire 	w_round_up =
		(rm2 == 2'd0) ? (w_g & (w_s | w_lsb)) :
		(rm2 == 2'd1) ? 1'b0 :
		(rm2 == 2'd2) ? (~sign2 & w_inexact) :
		                ( sign2 & w_inexact);

   // round the (fmt-width) fraction; carry rolls into the exponent
   wire [52:0] 	frac_rnd = {1'b0, frac} + {52'd0, w_round_up};   // 53-bit, but for f32 only low 23 used
   // for f32 the carry-out is at bit 23, for f64 at bit 52
   wire 	carry_d = frac_rnd[52];
   wire 	carry_s = frac_rnd[23];
   wire 	w_carry = fmt2 ? carry_d : carry_s;

   // ---- exponent ----
   wire [11:0] 	bias = fmt2 ? 12'd1023 : 12'd127;
   wire [11:0] 	exp = bias + {5'd0, ffs2} + {11'd0, w_carry};

   // ---- pack ----
   wire [51:0] 	out_frac_d = frac_rnd[51:0];
   wire [22:0] 	out_frac_s = frac_rnd[22:0];
   wire [63:0] 	out_d = {sign2, exp[10:0], out_frac_d};
   wire [63:0] 	out_s = {32'd0, sign2, exp[7:0], out_frac_s};
   wire [63:0] 	val = fmt2 ? out_d : out_s;

   assign out    = is_zero2 ? 64'd0 : val;
   assign fflags = {1'b0, 1'b0, 1'b0, 1'b0, ~is_zero2 & w_inexact};

endmodule // fpu_i2f
