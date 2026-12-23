// Three memory hosts for the processor in tt_um_saltworks_ndf_c32, at the pins. One run: one host, one program.
//   +host=1|2|3  +prog=<hex>  +end=<bytes>  +ncmp=<comparators>  +runs=<n>
// The host drives ui_in and sof (uio_in[6]) and reads uo_out and uio_out[1:0], and nothing else of the chip.
// The bench itself loads x1 to x8 before each run, watches the program counter for the end, and reads x1 to x8.
`timescale 1ns/1ps
`default_nettype none
module tb_three_hosts;
  reg clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  wire [7:0] ui_in, uo_out, uio_out, uio_oe;
  wire       sof;
  tt_um_saltworks_ndf_c32 dut (.ui_in(ui_in), .uo_out(uo_out), .uio_in({1'b0, sof, 6'b0}), .uio_out(uio_out),
                               .uio_oe(uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

  // ---- the host -------------------------------------------------------------------------------------------------
  integer    host;
  reg [7:0]  mem [0:4095];
  reg [1:0]  phase;        // the host's own count, from reset and from its own sof
  reg [31:0] shown;        // the address bytes that this loop has shown so far
  reg        again;        // host 2: this loop is the second pass
  reg [31:0] learned;      // host 2: address bits 23 to 0, from the first pass
  reg [31:0] last;         // host 3: the address of the last fetch
  reg [31:0] here;         // host 3: the address of this fetch, as it inferred it at phase 0

  // what loops have shown up to and including this cycle: 8 bits at phase 0, 16 at 1, 24 at 2, 32 at 3
  wire [31:0] upto = phase == 0 ? {24'b0, uo_out}        : phase == 1 ? {16'b0, uo_out, shown[7:0]}
                   : phase == 2 ? {8'b0, uo_out, shown[15:0]} : {uo_out, shown[23:0]};
  // the one address from last to last + 255 that ends in the byte shown at phase 0
  wire [31:0] near = {last[31:8] + (uo_out < last[7:0] ? 24'd1 : 24'd0), uo_out};

  wire [31:0] addr = host == 1 ? upto
                   : host == 2 ? (again ? learned : upto)
                   :             (phase == 0 ? near : here);
  assign ui_in = mem[{addr[11:2], phase}];               // byte k of the word, in the cycle that shows address byte k
  assign sof   = host == 2 && rst_n && phase == 2 && !again;

  always @(posedge clk)
    if (!rst_n) begin phase <= 0; shown <= 0; again <= 0; learned <= 0; last <= 0; here <= 0; end
    else begin
      phase <= sof ? 2'd0 : phase + 2'd1;
      case (phase) 0: shown[7:0] <= uo_out; 1: shown[15:8] <= uo_out; 2: shown[23:16] <= uo_out; 3: shown[31:24] <= uo_out; endcase
      if (sof) begin again <= 1; learned <= upto; end else if (phase == 3) again <= 0;
      if (phase == 0) begin here <= near; last <= near; end
    end

  // ---- the bench ------------------------------------------------------------------------------------------------
  // the comparators, for the expected result: the first +ncmp of batcher8
  reg [5:0] net [0:23];
  initial begin
    net[0]=6'o01; net[1]=6'o32; net[2]=6'o45; net[3]=6'o76; net[4]=6'o02; net[5]=6'o13; net[6]=6'o64; net[7]=6'o75;
    net[8]=6'o01; net[9]=6'o23; net[10]=6'o54; net[11]=6'o76; net[12]=6'o04; net[13]=6'o15; net[14]=6'o26; net[15]=6'o37;
    net[16]=6'o02; net[17]=6'o13; net[18]=6'o46; net[19]=6'o57; net[20]=6'o01; net[21]=6'o23; net[22]=6'o45; net[23]=6'o67;
  end
  integer stop, ncmp, runs, seed, t, i, cycles, right, ascending, offbeat, ok, up, most;
  reg [8*200-1:0] prog;
  reg signed [31:0] v [0:7];
  reg signed [31:0] s;

  // the chip's own pins must agree with the host's count: type 01 (fetch) at phase 0, the phase at 1 to 3
  always @(negedge clk) if (rst_n && uio_out[1:0] !== (phase == 0 ? 2'b01 : phase)) offbeat = offbeat + 1;

  initial begin
    if (!$value$plusargs("host=%d", host) || !$value$plusargs("prog=%s", prog) || !$value$plusargs("end=%d", stop) ||
        !$value$plusargs("ncmp=%d", ncmp) || !$value$plusargs("runs=%d", runs)) begin $display("missing argument"); $finish; end
    $readmemh(prog, mem);
    seed = 20261222; right = 0; ascending = 0; offbeat = 0; most = 0;
    for (t = 0; t < runs; t = t + 1) begin
      rst_n = 0; repeat (3) @(posedge clk); @(negedge clk);
      for (i = 0; i < 8; i = i + 1) begin v[i] = $random(seed); dut.core.u_core.regs[i+1] = v[i]; end
      rst_n = 1; cycles = 0;
      while (dut.core.u_core.pc_r !== stop && cycles < 4000) begin @(negedge clk); cycles = cycles + 1; end
      if (cycles > most) most = cycles;
      for (i = 0; i < ncmp; i = i + 1)
        if (v[net[i][5:3]] > v[net[i][2:0]]) begin s = v[net[i][5:3]]; v[net[i][5:3]] = v[net[i][2:0]]; v[net[i][2:0]] = s; end
      ok = cycles < 4000; up = ok;
      for (i = 0; i < 8; i = i + 1) if (dut.core.u_core.regs[i+1] !== v[i]) ok = 0;
      for (i = 1; i < 8; i = i + 1) if (!($signed(dut.core.u_core.regs[i]) <= $signed(dut.core.u_core.regs[i+1]))) up = 0;
      right = right + ok; ascending = ascending + (ok && up);
    end
    $display("host %0d  right %0d of %0d  sorted %0d  most cycles %0d  phase or type off %0d", host, right, runs, ascending, most, offbeat);
    $finish;
  end
endmodule
`default_nettype wire
