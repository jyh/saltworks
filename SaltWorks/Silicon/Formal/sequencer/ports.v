// In the place of the switch fabric of the submitted tile: its ports, so that run_sequencer.sh can ask what the tile ties to each. What the fabric itself does is asked of the
// submitted banyan_fabric.v, in the module `frame` of says.v.
module banyan_fabric #(parameter PAYLOAD = 8) (input clk, rst_n, sof, input [7:0] din, output [7:0] dout, output [3:0] cnt_o, output valid);
  wire clk_here = clk, rst_here = rst_n, sof_here = sof; wire [7:0] din_here = din; wire [31:0] bits_here = PAYLOAD;
  wire [7:0] dout_there; wire [3:0] cnt_there; wire valid_there;
  fabric_elsewhere there(.dout(dout_there), .cnt_o(cnt_there), .valid(valid_there));
  assign dout = dout_there, cnt_o = cnt_there, valid = valid_there;
endmodule
(* blackbox *) module fabric_elsewhere(output [7:0] dout, output [3:0] cnt_o, output valid); endmodule
