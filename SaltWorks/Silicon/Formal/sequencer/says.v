// Two things that run_sequencer.sh asks beside the sequencer.

// 1. What follows from the page (spec.v) alone: at its first use a weight is the byte as it came, first bit highest, and 24 copies of its last bit below it.
// That is the rule of docs/ERRATUM-ndf-mac-weights-2026-12-23.md, here for every run and every byte. The same holds for the bias.
module weights(input clk, rst_n, sof, input [2:0] d, output realign, known, inv, rule);
  wire [2:0] e, k, i, r; wire [95:0] w, a, s; wire [4:0] f; wire [3:0] c;
  neural_half page(.clk(clk), .rst_n(rst_n), .sof(sof), .d(d), .e(e), .f(f), .c(c), .w(w), .a(a), .s(s));
  weight #(.B(0), .W1(3), .X1(6),  .W2(8),  .X2(11)) w0(clk, f, c, d[0], w[31:0],  k[0], i[0], r[0]);
  weight #(.B(1), .W1(4), .X1(7),  .W2(9),  .X2(12)) w1(clk, f, c, d[1], w[63:32], k[1], i[1], r[1]);
  weight #(.B(2), .W1(5), .X1(13), .W2(14), .X2(17)) w2(clk, f, c, d[2], w[95:64], k[2], i[2], r[2]);
  assign realign = !rst_n || sof, known = ^{f, c, k}, inv = f <= 22 && c <= 13 && &i, rule = &r;
endmodule
module weight #(parameter B = 0, W1 = 0, X1 = 0, W2 = 0, X2 = 0) (input clk, input [4:0] f, input [3:0] c, input d, input [31:0] w, output known, inv, rule);
  reg [7:0] b;                                                    // the byte that came last, first bit highest
  always @(posedge clk) if (c >= 6 && (f == B || f == W1 || f == W2)) b <= {b[6:0], d};
  // of a load in frame l that is first used in frame u, clock v: how many of the weight's 32 places are filled by now
  function [5:0] filled; input [4:0] f, l, u; input [3:0] c, v;
    filled = f == l && c >= 6 ? c - 6 : f == l+1 ? 8 + c : f == l+2 && c < 10 ? 22 + c : f >= l+2 && (f < u || f == u && c <= v) ? 32 : 0;
  endfunction
  wire [5:0] n = filled(f, B, B+2, c, 11) | filled(f, W1, X1, c, 6) | filled(f, W2, X2, c, 6);
  wire [31:0] whole = {b, {24{b[0]}}}, sofar = n <= 8 ? b : whole >> (32 - n);
  assign inv = (w ^ sofar) << (32 - n) == 0, known = ^{b, w};
  wire use_ = f == B+2 && c == 11 || (f == X1 || f == X2) && c == 6;
  assign rule = !use_ || w == whole;
endmodule

// 2. One frame through the submitted switch fabric (banyan_fabric.v and its twelve switches), when one of its eight ports sends and the others are silent: in clocks 6 to 13
// the port that the header names has the sender's bit, and the other seven have 0. By the timetable at most one port sends in a frame: the host's, or that of the cell whose result it is.
// Two senders in one frame are not asked.
module frame(input clk, rst_n, sof, bit_, output realign, known, start, step, sent, routed);
  wire [2:0] e; wire [95:0] w, a, s; wire [4:0] f; wire [3:0] c, cnt; wire valid; wire [7:0] dout;
  neural_half page(.clk(clk), .rst_n(rst_n), .sof(sof), .d(3'b0), .e(e), .f(f), .c(c), .w(w), .a(a), .s(s));
  reg [2:0] from, to; always @(posedge clk) begin from <= from; to <= to; end // any two ports, the same through the frame
  wire b = c >= 6 ? bit_ : !c[0] ? 1'b1 : to[2 - c[2:1]];         // the header is that of spec.v
  banyan_fabric fabric(.clk(clk), .rst_n(rst_n), .sof(sof), .din({7'b0, b} << from), .dout(dout), .cnt_o(cnt), .valid(valid));
  assign realign = !rst_n || sof, known = ^{from, to, cnt, c, f};
  assign step = cnt == c && c <= 13, start = step && c == 0;      // the fabric's own clock counter is the page's
  assign sent = !realign;                                         // no reset and no `sof` inside the frame
  assign routed = valid == (c >= 6) && (c < 6 || dout == {7'b0, b} << to);
endmodule
