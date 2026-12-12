///////////////////////////////////////////
// xqmac8.sv
//
// Packed INT8 dot product with INT32 accumulator (custom-0, funct3 = 000):
//   rd = sext32( int32(rd) + sum_{i=0..7} int8(rs1[8i+7:8i]) * int8(rs2[8i+7:8i]) )
// Matches patches/spike-xqmac-xrequant.patch (riscv/insns/xqmac8.h).
//
// Timing: the eight 8x8 signed products are formed in Execute and registered;
// the adder tree and accumulation happen in Memory, like mul.sv.
///////////////////////////////////////////

module xqmac8 #(parameter XLEN) (
  input  logic            clk, reset,
  input  logic            StallM, FlushM,
  input  logic            XqmacE,                                        // xqmac8 in Execute
  input  logic [XLEN-1:0] ForwardedSrcAE, ForwardedSrcBE, ForwardedSrcCE, // rs1, rs2, rd (accumulator)
  output logic            XqmacM,                                        // xqmac8 in Memory
  output logic [XLEN-1:0] XqmacResultM                                   // sign-extended 32-bit sum
);

  logic signed [15:0] ProdE[7:0], ProdM[7:0];   // eight int8 x int8 products
  logic        [31:0] AccE, AccM;              // accumulator: low 32 bits of rd
  logic signed [31:0] SumM;

  // Execute stage: eight signed 8x8 multipliers
  for (genvar i = 0; i < 8; i++) begin : lane
    assign ProdE[i] = $signed(ForwardedSrcAE[8*i +: 8]) * $signed(ForwardedSrcBE[8*i +: 8]);
    flopenrc #(16) ProdReg(clk, reset, FlushM, ~StallM, ProdE[i], ProdM[i]);
  end
  assign AccE = ForwardedSrcCE[31:0];
  flopenrc #(32) AccReg(clk, reset, FlushM, ~StallM, AccE, AccM);
  flopenrc #(1)  XqmacMReg(clk, reset, FlushM, ~StallM, XqmacE, XqmacM);

  // Memory stage: 8 sign-extended products + accumulator; wraps modulo 2^32
  always_comb begin
    SumM = $signed(AccM);
    for (int i = 0; i < 8; i++) SumM = SumM + 32'(ProdM[i]);
  end
  assign XqmacResultM = {{(XLEN-32){SumM[31]}}, SumM};
endmodule
