///////////////////////////////////////////
// hwloop.sv
//
// Zero-overhead single-level hardware loop (custom-1 lp.setup), decided in the Fetch stage.
//
//   lp.setup rs1, imm   (Execute):  LpStart = pc + 4, LpEnd = pc + imm, LpCount = rs1
//   Fetch:  when PCF == LpEnd and LpCount > 1, the next fetch address is LpStart and LpCount
//           is decremented; when LpCount == 1 the fetch falls through and the loop ends.
//
// Correctness relies on the architectural restrictions of lp.setup:
//   * the body has at least 3 instructions, so LpEnd is never fetched before lp.setup has
//     written the loop registers (lp.setup in Execute <=> body instruction 2 in Fetch);
//   * the body contains no branches, jumps or trapping instructions, so a body instruction is
//     never flushed after its loop-back decision was made;
//   * while the loop is active the branch predictor is ignored (no false BTB redirects in the body).
// The loop-back decision travels with the LpEnd instruction (LoopBackE) so that the branch
// predictor's Execute-stage check accepts LpStart as the correct next PC.
///////////////////////////////////////////

module hwloop import cvw::*; #(parameter cvw_t P) (
  input  logic              clk, reset,
  input  logic              StallF, StallD, StallE, FlushD, FlushE, FlushM,
  input  logic              LpSetupE,              // lp.setup in Execute
  input  logic [P.XLEN-1:0] LpCountE,              // rs1 of lp.setup (forwarded)
  input  logic [P.XLEN-1:0] LpEndE,                // pc + imm computed by the ALU (IEUAdrE)
  input  logic [P.XLEN-1:0] LpStartE,              // pc + 4 of lp.setup (PCLinkE)
  input  logic [P.XLEN-1:0] PCF,                   // Fetch address
  output logic              LoopActiveF,           // a hardware loop is running
  output logic              LoopBackF,             // the next fetch address is LpStart
  output logic              LoopBackE,             // the Execute instruction was followed by a loop-back
  output logic [P.XLEN-1:0] LpStart                // loop-back target
);

  logic [P.XLEN-1:0] LpEnd, LpCount;
  logic              LoopHitF, LpWriteE, FetchAdvanceF, LoopBackD;

  assign LoopActiveF   = (LpCount != '0);
  assign LoopHitF      = LoopActiveF & (PCF == LpEnd);
  assign LoopBackF     = LoopHitF & (LpCount != 'd1);
  assign LpWriteE      = LpSetupE & ~StallE & ~FlushM;     // lp.setup leaves Execute and is not squashed
  assign FetchAdvanceF = ~StallF & ~FlushD;                // the Fetch instruction moves on to Decode

  always_ff @(posedge clk)
    if (reset) begin
      LpCount <= '0;
      LpStart <= '0;
      LpEnd   <= '0;
    end else if (LpWriteE) begin
      LpCount <= LpCountE;
      LpStart <= LpStartE;
      LpEnd   <= LpEndE;
    end else if (LoopHitF & FetchAdvanceF)
      LpCount <= LpCount - 'd1;                            // 1 -> 0 ends the loop

  flopenrc #(1) LoopBackDReg(clk, reset, FlushD, ~StallD, LoopBackF, LoopBackD);
  flopenrc #(1) LoopBackEReg(clk, reset, FlushE, ~StallE, LoopBackD, LoopBackE);
endmodule
