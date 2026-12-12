///////////////////////////////////////////
// xrequant.sv
//
// Fixed-point requantization (custom-0, funct3 = 001), Memory-stage logic after the
// shared multiplier:
//   p = int32(rs1) * int32(rs2)                 (computed by mul.sv as a MUL)
//   r = sign(p) * ((|p| + 2^30) >> 31)          (round half away from zero)
//   rd = sext8(clamp(r, -127, 127))
// Matches patches/spike-xqmac-xrequant.patch (riscv/insns/xrequant.h).
///////////////////////////////////////////

module xrequant #(parameter XLEN) (
  input  logic [63:0]     ProdM,             // exact 64-bit product of the two sign-extended INT32 operands
  output logic [XLEN-1:0] XrequantResultM
);

  logic        Neg;
  logic [63:0] Mag, RoundedMag;
  logic [6:0]  SatMag;
  logic [7:0]  Result8;

  assign Neg        = ProdM[63];
  assign Mag        = Neg ? -ProdM : ProdM;                      // |p| < 2^62, no overflow
  assign RoundedMag = (Mag + 64'h0000_0000_4000_0000) >> 31;     // < 2^31
  assign SatMag     = (RoundedMag > 64'd127) ? 7'd127 : RoundedMag[6:0];
  assign Result8    = Neg ? -{1'b0, SatMag} : {1'b0, SatMag};    // symmetric range [-127, 127]
  assign XrequantResultM = {{(XLEN-8){Result8[7]}}, Result8};
endmodule
