// Plays a pin tape into the submitted tile and prints, in every cycle, the pins and the registers of the three cells.
// The RTL and the gate netlist use this same file. Only the pins drive the design; the registers are read, never written.
`timescale 1ns/1ps
`default_nettype none
module tb;
  reg clk = 0, rst_n = 0, sof = 0, dat = 0, vld = 0;
  reg [2:0] cx = 0;                    // not a pin: only the control netlists read it, in mode 2
  integer mode = 0;                    // not a pin: only the control netlists read it
  reg  [7:0] ui = 0;
  wire [7:0] uo, uio_out, uio_oe;
  wire [7:0] uio_in = {1'b0, sof, 2'b00, vld, dat, 2'b00};
`ifdef GATES
  supply1 VPWR; supply0 VGND;
`endif
  tt_um_saltworks_ndf_c32 dut (
`ifdef GATES
    .VPWR(VPWR), .VGND(VGND),
`endif
    .ui_in(ui), .uo_out(uo), .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
    .ena(1'b1), .clk(clk), .rst_n(rst_n));

  wire [31:0] w0, w1, w2, a0, a1, a2;  // weight registers and accumulators of cells 0, 1, 2
`include "probes.vh"

  reg [6:0] mem [0:400000];
  integer i, n;
  reg [8191:0] tape;
  initial begin
    if (!$value$plusargs("mode=%d", mode)) mode = 0;
    if (!$value$plusargs("n=%d", n) || n > 400000) $fatal(1, "give +n, at most 400000");
    if (!$value$plusargs("tape=%s", tape)) $fatal(1, "give +tape");
    $readmemb(tape, mem, 0, n-1);
    for (i = 0; i < n; i = i + 1) begin
      {rst_n, sof, dat, vld, cx} = mem[i];
      ui = i * 37;                     // the processor's half gets changing data; the cells must not see it
      #27 $display("%0d %b %b %h %h %h %h %h %h", i, uio_out[7:4], uio_oe, w0, w1, w2, a0, a1, a2);
      #1 clk = 1;
      #27 clk = 0;
    end
    $finish;
  end
endmodule
