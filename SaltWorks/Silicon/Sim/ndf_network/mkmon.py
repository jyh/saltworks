"""usage: mkmon.py <flat.v> <out.v> <asis|turned>. Adds the solver's question to the flattened top (see drives.sh).
turned = the control design: while the load line is up, the weight register moves down and the new bit enters at bit 31."""
import re
import sys

src, dst, variant = sys.argv[1:4]
text = open(src).read()
if variant == 'turned':
    for c in range(3):
        for k in range(32):
            flop = re.escape(f"\\cell{c}.q{k}.IQ ")      # the flop that holds weight bit k
            m = re.search(rf"{flop} <= (.*?);", text)
            assert m, f"no flop for cell {c}, bit {k}"
            nxt = f"\\cell{c}.i{k+4} " if k < 31 else f"\\cell{c}.i0 "
            text = text[:m.start(1)] + f"\\cell{c}.i1 ? {nxt}: ({m.group(1)})" + text[m.end(1):]

# Inside the top: when is the weight register of each cell used, and what is in it? A cell uses it at its bias strobe and in the
# eight payload cycles of its input frames. The register moves in those cycles, so the first of them is the one that counts.
if re.search(r"(reg|wire) \[4:0\] frm;", text):
    counters = "  wire [4:0] f_ = frm; wire [3:0] c_ = cyc;"
else:
    counters = ("  wire [4:0] f_ = {\\frm[4] ,\\frm[3] ,\\frm[2] ,\\frm[1] ,\\frm[0] };"
                " wire [3:0] c_ = {\\cyc[3] ,\\cyc[2] ,\\cyc[1] ,\\cyc[0] };")


def register(c):
    return "{" + ", ".join(f"\\cell{c}.i{k} " for k in range(34, 2, -1)) + "}"


monitor = "\n".join([
    counters,
    "  assign u0 = (f_==2 && c_==11) || ((f_==6 || f_==11) && c_==6);",
    "  assign u1 = (f_==3 && c_==11) || ((f_==7 || f_==12) && c_==6);",
    "  assign u2 = (f_==4 && c_==11) || ((f_==13 || f_==17) && c_==6);",
    *[f"  assign W{c} = {register(c)};" for c in range(3)]])
i = text.rindex("endmodule")
text = text[:i] + monitor + "\n" + text[i:]
j = text.index("(", text.index("module tt_um_saltworks_ndf_c32"))
text = text[:j+1] + "u0, u1, u2, W0, W1, W2, " + text[j+1:]
e = text.index(");", j) + 2
text = text[:e] + "\n  output u0, u1, u2; output [31:0] W0, W1, W2;" + text[e:]

text += """
module chk(input clk, input sof_f, input rst_f, input [7:0] ui, input [5:0] uio_f, input u7,
           output bad, output hit_m1, output hit_top, output hit_45);
  reg started = 1'b0;                    // the ONLY register with a known start; every other one may hold anything
  always @(posedge clk) started <= 1'b1;
  // The first cycle realigns: sof alone, reset alone, or both. After it, no realign; every other pin is free in every cycle.
  wire sof = started ? 1'b0 : (sof_f | rst_f), rst_n = started ? 1'b1 : rst_f;
  wire u0, u1, u2; wire [31:0] W0, W1, W2;
  tt_um_saltworks_ndf_c32 d(.u0(u0), .u1(u1), .u2(u2), .W0(W0), .W1(W1), .W2(W2), .ui_in(ui), .uio_in({u7, sof, uio_f}),
    .clk(clk), .rst_n(rst_n), .ena(1'b1), .uo_out(), .uio_out(), .uio_oe());
  // The claim: at every use, bits 24 to 0 of the register are 25 copies of one bit. A sign-extended int8 has bits 31 to 7 equal,
  // so of the int8 values only 0 and -1 can be there. `bad` is a use at which the claim is false.
  wire e0 = &W0[24:0] | ~|W0[24:0], e1 = &W1[24:0] | ~|W1[24:0], e2 = &W2[24:0] | ~|W2[24:0];
  assign bad     = started & ((u0 & ~e0) | (u1 & ~e1) | (u2 & ~e2));
  assign hit_m1  = started & u0 & (W0 == 32'hffffffff);
  assign hit_top = started & u2 & (W2 == 32'ha5ffffff);
  assign hit_45  = started & u0 & (W0 == 32'hffffffd3);
endmodule
"""
open(dst, 'w').write(text)
