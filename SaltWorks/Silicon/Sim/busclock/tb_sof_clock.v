// tb_sof_clock.v: put the whole design (core32 + busadapt8, as plane32bus) into every state of the bus
// that occurs, in each phase, holding each of ten words, give it ONE clock with `sof` low and high while
// each of the ten words arrives, and print what it did, coded as SaltWorks/HDL/BusSof.lean codes it.
// Then print the core's decode of every opcode and funct3, held and arriving. It judges nothing;
// run_sof_clock.sh does. An unknown value prints an x and matches no number.
`timescale 1ns/1ps
module tb_sof_clock;
  reg clk = 0, rst_n = 1, sof = 0;
  reg [7:0] pin = 0;
  wire [7:0] addr_byte;
  wire [1:0] phase_o;
  wire retire;
  plane32bus d(.clk(clk), .rst_n(rst_n), .sof(sof), .instr_byte(pin), .addr_byte(addr_byte),
               .phase_o(phase_o), .retire(retire));

  function [31:0] word(input integer n);
    case (n)
      0: word = 32'h00000000;  // what instr_r holds after reset
      1: word = 32'h00100093;  // addi x1, x0, 1
      2: word = 32'h00000083;  // lb: the core does not run it, and it must ask for nothing
      3: word = 32'h00100023;  // sb: the same
      4: word = 32'h0000006f;  // jal
      5: word = 32'hffffffff;
      6: word = 32'h0000a083;  // lw x1, 0(x1)
      7: word = 32'hffffaf83;  // lw x31, -1(x31)
      8: word = 32'h0010a023;  // sw x1, 0(x1)
      default: word = 32'hffffaaa3;  // sw x31, -11(x31)
    endcase
  endfunction
  function [1:0] class(input [31:0] w);   // the bench's own reading: 0 plain, 1 lw, 2 sw
    class = (w[14:12] != 3'b010) ? 2'd0 : (w[6:0] == 7'b0000011) ? 2'd1 : (w[6:0] == 7'b0100011) ? 2'd2 : 2'd0;
  endfunction

  integer s, p, h, f, a, op, f3, fill, path;
  reg [3:0] st;            // {kind, beat, owed}
  reg r0, exact, beat;
  reg [31:0] w;
  task put(input [1:0] kind, input b, input o, input [1:0] ph, input [31:0] held, input [31:0] coming);
    begin
      d.u_bus.kind = kind; d.u_bus.store_beat = b; d.u_bus.fetch_owed = o; d.u_bus.phase = ph;
`ifdef HAS_LOAD_BEAT
      d.u_bus.load_beat = b;
`endif
      d.u_bus.instr_r = held; d.u_bus.in_acc = {8'h5a, coming[23:0]}; pin = coming[31:24];
    end
  endtask

  initial begin
    for (s = 0; s < 6; s = s + 1) for (p = 0; p < 4; p = p + 1) for (h = 0; h < 10; h = h + 1)
    for (f = 0; f < 2; f = f + 1) for (a = 0; a < 10; a = a + 1) begin
      case (s) 0: st = 4'b0100; 1: st = 4'b0101; 2: st = 4'b1000; 3: st = 4'b1010; 4: st = 4'b1100; default: st = 4'b1110; endcase
      clk = 0; #1;
      put(st[3:2], st[1], st[0], p[1:0], word(h), word(a)); sof = f[0]; #1;
      r0 = retire;                                              // the pin, before the edge
      clk = 1; #1;                                              // the edge
`ifdef HAS_LOAD_BEAT
      beat = (d.u_bus.kind == 2'b10) ? d.u_bus.load_beat : d.u_bus.store_beat;
`else
      beat = d.u_bus.store_beat;
`endif
      exact = d.u_bus.instr_r === ((s < 2 && p == 3) ? word(a) : word(h));
      // row, word held, sof, word that arrives : their classes, the code, instr_r is the right word to the bit
      $display("CELL %0d %0d %0d %0d : %0d %0d %0d %b", 4 * s + p, h, f, a, class(word(h)), class(word(a)),
        d.u_bus.kind + 4 * beat + 8 * d.u_bus.fetch_owed + 16 * d.u_bus.phase
          + 64 * class(d.u_bus.instr_r) + 256 * r0, exact);
    end
    sof = 0;
    for (path = 0; path < 2; path = path + 1) for (fill = 0; fill < 2; fill = fill + 1)
    for (op = 0; op < 128; op = op + 1) for (f3 = 0; f3 < 8; f3 = f3 + 1) begin
      w = {{17{fill[0]}}, f3[2:0], {5{fill[0]}}, op[6:0]};
      clk = 0; #1;
      if (path == 0) put(2'b10, 1'b0, 1'b0, 2'd0, w, ~w); else put(2'b01, 1'b0, 1'b0, 2'd3, ~w, w);
      #1 $display("DEC %0d %0d %0d %0d : %b %b", path, fill, op, f3, d.c_dmem_req, d.c_dmem_we);
    end
    $finish;
  end
endmodule
