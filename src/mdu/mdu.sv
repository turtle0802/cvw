///////////////////////////////////////////
// mdu.sv
//
// Written:  David Harris David_Harris@hmc.edu 9 January 2021
// Modified: James Stine, Rose Thompson
//
// Purpose: Multiply/divide unit (M extension).
//
// Documentation: RISC-V System on Chip Design
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

module mdu import cvw::*; #(parameter cvw_t P) (
  input  logic              clk, reset,
  input  logic              StallM, StallW,
  input  logic              FlushE, FlushM, FlushW,
  input  logic [P.XLEN-1:0] ForwardedSrcAE, ForwardedSrcBE, // inputs A and B from IEU forwarding mux output
  input  logic [P.XLEN-1:0] ForwardedSrcCE,                 // xqmac8 accumulator (rd) from IEU forwarding mux
  input  logic              XqmacE, XrequantE,              // custom-0 xqmac8 / xrequant
  input  logic [2:0]        Funct3E, Funct3M,               // type of MDU operation
  input  logic              IntDivE, W64E,                  // Integer division/remainder, and W-type instructions
  input  logic              MDUActiveE,                     // Mul/Div instruction being executed
  output logic [P.XLEN-1:0] MDUResultW,                     // multiply/divide result
  output logic              DivBusyE                        // busy signal to stall pipeline in Execute stage
);

  logic [P.XLEN*2-1:0]      ProdM;                          // double-width product from mul
  logic [P.XLEN-1:0]        QuotM, RemM;                    // quotient and remainder from divider
  logic [P.XLEN-1:0]        PrelimResultM;                  // selected result before W truncation
  logic [P.XLEN-1:0]        MDUResultM;                     // result after W truncation
  logic                     W64M;                           // W-type instruction
  logic [P.XLEN-1:0]        MulSrcAE, MulSrcBE;             // multiplier operands (sign-extended low words for xrequant)
  logic [2:0]               MulFunct3E;                     // multiplier operation (xrequant uses MUL)
  logic                     XqmacM, XrequantM;              // custom instructions in Memory stage
  logic [P.XLEN-1:0]        XqmacResultM, XrequantResultM;  // custom instruction results

  // Multiplier
  // xrequant reuses the multiplier: int32(rs1) * int32(rs2) as a MUL of the sign-extended low words.
  // |product| < 2^62, so the low XLEN bits of the MUL result are the exact 64-bit product.
  if (P.XREQUANT_SUPPORTED) begin : mulsrc
    assign MulSrcAE   = XrequantE ? {{(P.XLEN-32){ForwardedSrcAE[31]}}, ForwardedSrcAE[31:0]} : ForwardedSrcAE;
    assign MulSrcBE   = XrequantE ? {{(P.XLEN-32){ForwardedSrcBE[31]}}, ForwardedSrcBE[31:0]} : ForwardedSrcBE;
    assign MulFunct3E = XrequantE ? 3'b000 : Funct3E;
  end else begin : mulsrc
    assign MulSrcAE   = ForwardedSrcAE;
    assign MulSrcBE   = ForwardedSrcBE;
    assign MulFunct3E = Funct3E;
  end
  mul #(P.XLEN) mul(.clk, .reset, .StallM, .FlushM, .ForwardedSrcAE(MulSrcAE), .ForwardedSrcBE(MulSrcBE), .Funct3E(MulFunct3E), .ProdM);

  // Packed INT8 dot product: products in Execute, accumulate in Memory (same E/M split as mul)
  if (P.XQMAC_SUPPORTED) begin : xqmac
    xqmac8 #(P.XLEN) xqmac8(.clk, .reset, .StallM, .FlushM, .XqmacE, .ForwardedSrcAE, .ForwardedSrcBE, .ForwardedSrcCE,
      .XqmacM, .XqmacResultM);
  end else begin : noxqmac
    assign XqmacM = 1'b0;
    assign XqmacResultM = '0;
  end

  // Requantization: round half away from zero of ProdM / 2^31, saturate to [-127, 127]
  if (P.XREQUANT_SUPPORTED) begin : xrequant
    flopenrc #(1) XrequantMReg(clk, reset, FlushM, ~StallM, XrequantE, XrequantM);
    xrequant #(P.XLEN) xrequant(.ProdM(ProdM[63:0]), .XrequantResultM);
  end else begin : noxrequant
    assign XrequantM = 1'b0;
    assign XrequantResultM = '0;
  end

  // Divider
  // Start a divide when a new division instruction is received and the divider isn't already busy or finishing
  // When IDIV_ON_FPU is set, use the FPU divider instead
  // In ZMMUL, with M_SUPPORTED = 0, omit the divider
  if ((P.IDIV_ON_FPU & P.F_SUPPORTED) | (!P.M_SUPPORTED)) begin : nodiv
    assign QuotM = '0;
    assign RemM = '0;
    assign DivBusyE = 1'b0;
  end else begin : div
    div #(P) div(.clk, .reset, .StallM, .FlushE, .DivSignedE(~Funct3E[0]), .W64E, .IntDivE,
        .ForwardedSrcAE, .ForwardedSrcBE, .DivBusyE, .QuotM, .RemM);
  end

  // Result multiplexer
  // For ZMMUL, QuotM and RemM are tied to 0, so the mux automatically simplifies
  always_comb
    case (Funct3M)
      3'b000: PrelimResultM = ProdM[P.XLEN-1:0];          // mul
      3'b001: PrelimResultM = ProdM[P.XLEN*2-1:P.XLEN];   // mulh
      3'b010: PrelimResultM = ProdM[P.XLEN*2-1:P.XLEN];   // mulhsu
      3'b011: PrelimResultM = ProdM[P.XLEN*2-1:P.XLEN];   // mulhu
      3'b100: PrelimResultM = QuotM;                      // div
      3'b101: PrelimResultM = QuotM;                      // divu
      3'b110: PrelimResultM = RemM;                       // rem
      3'b111: PrelimResultM = RemM;                       // remu
    endcase

  // Handle sign extension for W-type instructions
  flopenrc #(1) W64MReg(clk, reset, FlushM, ~StallM, W64E, W64M);
  if (P.XLEN == 64) begin : resmux // RV64 has W-type instructions
    assign MDUResultM = XqmacM    ? XqmacResultM :
                        XrequantM ? XrequantResultM :
                        W64M ? {{32{PrelimResultM[31]}}, PrelimResultM[31:0]} : PrelimResultM;
  end else begin : resmux // RV32 has no W-type instructions
    assign MDUResultM = PrelimResultM;
  end

  // Writeback stage pipeline register
  flopenrc #(P.XLEN) MDUResultWReg(clk, reset, FlushW, ~StallW, MDUResultM, MDUResultW);
endmodule // mdu
