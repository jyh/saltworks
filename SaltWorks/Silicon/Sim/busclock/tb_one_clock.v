// tb_one_clock.v: put busadapt8 into EVERY (kind, beat, fetch_owed, phase), give it ONE clock under
// every (sof, req, we), and print what it did, coded as SaltWorks/HDL/BusClockTable.lean codes it.
// It judges nothing; run_one_clock.sh compares its lines with the numbers in that file.
//
// The three buses into out_word carry three different words, so the byte on pin_out names its source,
// in each phase. An unknown value anywhere prints an x and matches no number.
`timescale 1ns/1ps
module tb_one_clock;
  reg clk = 0, rst_n = 1, sof = 0, req = 0, we = 0;
  wire [31:0] instr, rdata;
  wire [7:0] pin_out;
  wire [1:0] phase_pins;
  wire retire;
  busadapt8 d(.clk(clk), .rst_n(rst_n), .sof(sof),
    .c_imem_addr(32'h03020100), .c_dmem_addr(32'h13121110), .c_dmem_wdata(32'h23222120),
    .c_dmem_req(req), .c_dmem_we(we), .c_instr(instr), .c_dmem_rdata(rdata),
    .pin_in(8'h00), .pin_out(pin_out), .phase_pins(phase_pins), .retire(retire));

  integer k, b, o, p, s, q, w;
  reg r0, pins_ok;
  reg [7:0] byte0;
  reg beat;
  initial begin
    for (k = 0; k < 4; k = k + 1) for (b = 0; b < 2; b = b + 1) for (o = 0; o < 2; o = o + 1)
    for (s = 0; s < 2; s = s + 1) for (p = 0; p < 4; p = p + 1)
    for (q = 0; q < 2; q = q + 1) for (w = 0; w < 2; w = w + 1) begin
      clk = 0; #1;
      d.kind = k; d.fetch_owed = o; d.phase = p; d.store_beat = b;
`ifdef HAS_LOAD_BEAT
      d.load_beat = b;
`endif
      sof = s; req = q; we = w; #1;
      r0 = retire; byte0 = pin_out;                         // the outputs, before the edge
      pins_ok = (phase_pins === ((p == 0) ? k[1:0] : p[1:0])) && (byte0[3:0] === {2'b00, p[1:0]});
      clk = 1; #1;                                          // the edge
`ifdef HAS_LOAD_BEAT
      beat = (d.kind == 2'b10) ? d.load_beat : d.store_beat;
`else
      beat = d.store_beat;
`endif
      pins_ok = pins_ok && (d.phase === (s ? 2'd0 : p[1:0] + 2'd1));
      // state row · sof · phase · req · we : the code · phase, phase_pins and byte lane as they must be
      $display("CELL %0d %0d %0d %0d %0d : %0d %b", 4 * k + 2 * b + o, s, p, q, w,
               32 * byte0[7:4] + 8 * d.kind + 4 * beat + 2 * d.fetch_owed + r0, pins_ok);
    end
    $finish;
  end
endmodule
