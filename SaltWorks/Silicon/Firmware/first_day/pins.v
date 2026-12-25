`timescale 1ns/1ps
// the tile's pins, moved by lines on the standard input: ui_in uio_in clk rst_n, in hex; after each line the outputs, when all has settled
module pins;
  reg [7:0] ui = 0, uio = 0; reg clk = 0, rst_n = 0; wire [7:0] uo, uo2, oe; integer n;
  tt_um_saltworks_ndf_c32 dut (.ui_in(ui), .uo_out(uo), .uio_in(uio), .uio_out(uo2), .uio_oe(oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
  reg [7:0] a, b; reg c, d;
  initial begin
    n = $fscanf(32'h8000_0000, "%h %h %h %h", a, b, c, d);
    while (n == 4) begin
      ui = a; uio = b; rst_n = d; #10 clk = c; #40 $display("PINS %h %h %h", uo, uo2, oe); $fflush;
      n = $fscanf(32'h8000_0000, "%h %h %h %h", a, b, c, d);
    end
    $finish;
  end
endmodule
