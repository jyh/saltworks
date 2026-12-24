// The neural half of the submitted chip, as one page of Verilog: what its sequencer, its three MAC cells and their serialisers have to do in each clock.
// Written by hand on 2026-12-24, after submission, from the timetable (docs/ndf-council-example-221.md) and the design document
// (docs/ndf-top-module-design-v1.md, D4), after the submitted Verilog had been read. It says what those two ask for in a clock, but for two things
// in which the chip was made otherwise: the timetable sends the last result four times, in the frames 18 to 21, and the chip once; and it passes the sum of cell 1 on in frame 13, the
// chip at the end of frame 16, which nobody can see from outside, for the sum stands still between. It does not say what the chip was meant to compute: the loads leave a wrong weight (docs/ERRATUM-ndf-mac-weights-2026-12-23.md), and one can see that here, at (1) and (2).
//
// A run is 22 frames of 14 clocks. Clocks 0 to 5 of a frame are the header, clocks 6 to 13 carry one byte, first bit first.
// d[i] is the bit that the switch fabric hands to cell i in this clock, e[i] the bit that cell i hands to the fabric.
module neural_half (input clk, rst_n, sof, input [2:0] d, output [2:0] e,
                    output reg [4:0] f, output reg [3:0] c, output [95:0] w, a, s);
  always @(posedge clk)
    if (!rst_n || sof) begin f <= 0; c <= 0; end                 // reset and `sof` both begin a run
    else if (c != 13) c <= c + 1;
    else begin c <= 0; if (f != 22) f <= f + 1; end               // after frame 21 the half rests, in frame 22

  //      cell       frames that load   bias   frames of input   its result: frame, and the port it is sent to
  mac #(.B(0), .W1(3), .W2(8),       .X1(6),  .X2(11),      .R(13), .TO(2)) cell0 (clk, f, c, d[0], e[0], w[31:0],  a[31:0],  s[31:0]);
  mac #(.B(1), .W1(4), .W2(9),       .X1(7),  .X2(12),      .R(17), .TO(2)) cell1 (clk, f, c, d[1], e[1], w[63:32], a[63:32], s[63:32]);
  mac #(.B(2), .W1(5), .W2(14),      .X1(13), .X2(17),      .R(18), .TO(5)) cell2 (clk, f, c, d[2], e[2], w[95:64], a[95:64], s[95:64]);
endmodule

module mac #(parameter B = 0, W1 = 0, W2 = 0, X1 = 0, X2 = 0, R = 0, parameter [2:0] TO = 0)
            (input clk, input [4:0] f, input [3:0] c, input d, output e, output reg [31:0] w, a, s);
  wire byte_ = c >= 6;                                            // the clocks of a frame that carry the byte
  wire load  = byte_ && (f == B || f == W1 || f == W2);           // a bias or a weight comes in
  wire again = f == B+1 || f == W1+1 || f == W2+1                 // and for the 24 clocks after its frame
            || (c < 10 && (f == B+2 || f == W1+2 || f == W2+2));  //   its last bit is loaded again and again
  wire bias  = f == B+2 && c == 11;                               // the bias is added once
  wire mul   = byte_ && (f == X1 || f == X2);                     // an input comes in: one step of a multiplication in each clock

  wire [31:0] sum = bias ? a + w : !(mul && d) ? a : c == 13 ? a - w : a + w; // the eighth bit is the sign, and counts as minus

  always @(posedge clk) begin
    if (load)             w <= {w[30:0], d};                      // (1) the register moves UP: the first bit received ends highest,
    else if (again)       w <= {w[30:0], w[0]};                   // (2) and 24 copies of the eighth stand below the byte
    else if (bias || mul) w <= {w[30:0], 1'b0};                   // each use moves the weight up by one place
    a <= f == 0 && c == 0 ? 0 : sum;                              // a run begins with the sum at 0
    if (f == R-1 && c == 13) s <= sum[31] ? 0 : sum;              // before the result's frame: the sum, or 0 for a negative one
  end

  // The result's frame: 1, address bit 2, 1, address bit 1, 1, address bit 0, and then (3) bits 6 to 13 of s, not its low byte.
  assign e = f != R ? 0 : byte_ ? s[c] : !c[0] ? 1 : TO[2 - c[2:1]];
endmodule
