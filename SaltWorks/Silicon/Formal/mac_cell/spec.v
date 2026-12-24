// The MAC cell of the submitted chip, as one page of Verilog: what SaltWorks/Silicon/RTL/mac_cell_signed_shell.v has to do in each clock.
// run_mac_cell.sh proves by SAT that the two agree. Written by hand on 2026-12-23, after submission, from the port map of the Lean model
// (SaltWorks/HDL/MacCell.lean: i0 is x, i1 is load, i2 is sign; i3 to i34 the weight, i35 to i66 the accumulator, bit 0 first).
module mac_cell_signed_shell (
    input wire clk,
    input wire i0, i1, i2,             // x (one bit a clock), load, sign
    input wire clr, en_acc, en_wsh,
    output wire o0, o1, o2, o3, o4, o5, o6, o7, o8, o9, o10, o11, o12, o13, o14, o15,
    output wire o16, o17, o18, o19, o20, o21, o22, o23, o24, o25, o26, o27, o28, o29, o30, o31
);
  wire x = i0, load = i1, sign = i2;
  reg [31:0] w, acc;

  // One step of the multiplication: the shifted weight is added where x is 1, and taken away in the cycle of the sign bit.
  wire [31:0] next = !x ? acc : sign ? acc - w : acc + w;

  always @(posedge clk) begin
    if (en_wsh) w <= {w[30:0], x & load};   // the weight moves up one place; while load is on, x comes in below
    if (clr) acc <= 0;                      // clear goes before the enable, and leaves the weight alone
    else if (en_acc) acc <= next;
  end

  // The outputs are the sum of this clock, whether or not it is kept.
  assign {o31, o30, o29, o28, o27, o26, o25, o24, o23, o22, o21, o20, o19, o18, o17, o16, o15, o14, o13, o12, o11, o10, o9, o8, o7, o6, o5, o4, o3, o2, o1, o0} = next;

  // The registers under the netlist's names for them, so that the two can be compared bit by bit.
  wire i3 = w[0], i4 = w[1], i5 = w[2], i6 = w[3], i7 = w[4], i8 = w[5], i9 = w[6], i10 = w[7];
  wire i11 = w[8], i12 = w[9], i13 = w[10], i14 = w[11], i15 = w[12], i16 = w[13], i17 = w[14], i18 = w[15];
  wire i19 = w[16], i20 = w[17], i21 = w[18], i22 = w[19], i23 = w[20], i24 = w[21], i25 = w[22], i26 = w[23];
  wire i27 = w[24], i28 = w[25], i29 = w[26], i30 = w[27], i31 = w[28], i32 = w[29], i33 = w[30], i34 = w[31];
  wire i35 = acc[0], i36 = acc[1], i37 = acc[2], i38 = acc[3], i39 = acc[4], i40 = acc[5], i41 = acc[6], i42 = acc[7];
  wire i43 = acc[8], i44 = acc[9], i45 = acc[10], i46 = acc[11], i47 = acc[12], i48 = acc[13], i49 = acc[14], i50 = acc[15];
  wire i51 = acc[16], i52 = acc[17], i53 = acc[18], i54 = acc[19], i55 = acc[20], i56 = acc[21], i57 = acc[22], i58 = acc[23];
  wire i59 = acc[24], i60 = acc[25], i61 = acc[26], i62 = acc[27], i63 = acc[28], i64 = acc[29], i65 = acc[30], i66 = acc[31];
endmodule
