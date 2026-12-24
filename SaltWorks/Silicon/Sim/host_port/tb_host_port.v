// The submitted chip (its Verilog, or with GATES its signed-off netlist), its memory host (Formal/host_link/rv32i_port.v) and a memory of 16 KiB. bench.py makes the programs and judges what is printed:
// one line for each transfer on the port, `T <clock> <mem_instr> <address> <strobes> <data>`, with the clock in which its request began, and
// `E <clock> <broken>` at the end, where `broken` counts the clocks in which a request did not stand until its answer, or was neither 0 nor 1.
`default_nettype none
`timescale 1ns/1ps
module tb;
  reg clk = 0, rst_chip = 0, rst_host = 0, sof = 0;
  always #5 clk = ~clk;
  wire [7:0] ui, uo, uio, oe;
  wire v, ins, look;
  wire [31:0] a, wd;
  wire [3:0] ws;
  reg rdy = 0;
  reg [31:0] q = 0;
`ifdef GATES                                               // the netlist has power pins
  wire vpwr = 1'b1, vgnd = 1'b0;
`endif
  tt_um_saltworks_ndf_c32 chip (
`ifdef GATES
    .VPWR(vpwr), .VGND(vgnd),
`endif
    .ui_in(ui), .uo_out(uo), .uio_in({1'b0, sof, 6'b0}), .uio_out(uio), .uio_oe(oe), .ena(1'b1), .clk(clk), .rst_n(rst_chip));
  rv32i_port host (.clk(clk), .rst_n(rst_host), .uo(uo), .uio(uio[1:0]), .ui(ui), .mem_valid(v), .mem_instr(ins), .mem_ready(rdy),
                   .mem_addr(a), .mem_wdata(wd), .mem_wstrb(ws), .mem_rdata(q), .at_look(look));

  reg [31:0] m [0:4095];
  reg [1023:0] f;
  reg [31:0] s;                                            // the waits: a generator of our own, the same in every simulator
  reg [31:0] z;                                            // and one more: `ready` while nobody asks, high or low at random
  integer late, waits, sofat, max, i, n = 0, w = 0, began = 0, broken = 0, over = 0;
  reg held = 0;
  wire [68:0] now = {ins, ws, a, wd & {32{ws != 0}}};       // what goes with the request; the data of a read are nothing
  reg [68:0] was;
  task draw; begin s = s * 32'd1103515245 + 32'd12345; w = s[30:16] % (waits + 1); end endtask

  // the answer is set in the middle of a clock and taken at its end; at any other time the data are junk
  always @(negedge clk) begin
    z = z * 32'd1103515245 + 32'd12345;
    rdy = v === 1'b1 ? w == 0 : z[16];
    q = v === 1'b1 && rdy && ws == 0 ? m[a[13:2]] : 32'hDEADBEEF;
    if (v === 1'b1 && w != 0) w = w - 1;
  end
  always @(posedge clk) begin
    if (held && {v, now} !== {1'b1, was}) broken = broken + 1;
    if (v !== 1'b0 && v !== 1'b1) broken = broken + 1;     // from the first clock on, in reset too
    if (!held) began = n;
    held = v === 1'b1 && !rdy; was = now;
    if (v === 1'b1 && rdy) begin
      $display("T %0d %b %h %h %h %0d", began, ins, a, ws, wd, n);
      for (i = 0; i < 4; i = i + 1) if (ws[i]) m[a[13:2]][8*i +: 8] = wd[8*i +: 8];
      if (ws != 0 && a == 32'h3ffc) over = 1;
      draw;
    end
  end
  initial begin
    if (!$value$plusargs("f=%s", f) || !$value$plusargs("late=%d", late) || !$value$plusargs("waits=%d", waits) || !$value$plusargs("sof=%d", sofat)
        || !$value$plusargs("max=%d", max) || !$value$plusargs("seed=%d", s)) begin $display("a word is missing"); $finish(0); end
    $readmemh(f, m); z = ~s; draw;
    repeat (6) @(posedge clk);
    #1;
    if (late >= 0) begin rst_chip = 1; repeat (late) @(posedge clk); #1; rst_host = 1; end
    else begin rst_host = 1; repeat (-late) @(posedge clk); #1; rst_chip = 1; end
    for (n = 1; n < max && !over; n = n + 1) begin @(posedge clk); #1; sof = n == sofat; end
    $display("E %0d %0d", n, broken);
    $finish(0);
  end
endmodule
