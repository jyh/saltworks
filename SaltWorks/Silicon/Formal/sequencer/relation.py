"""relation.py FOLDER: writes both.v and expose.ys, for run_sequencer.sh.
both.v sets the submitted tile, with its switch fabric and its CPU cut away, beside the page (spec.v), and says how the registers of the two stand to each other (`rel`).
expose.ys brings the registers of the submitted cells and serialisers out under the names that they have in the submitted files.
Nobody has to believe `rel`: run_sequencer.sh asks that a start brings it about, that each clock keeps it, and that under it the outputs are the same."""
import pathlib, sys
def bits(cell, lo, hi): return "{" + ", ".join(f"\\{cell}.i{k} " for k in range(hi, lo - 1, -1)) + "}"
def three(lo, hi): return "{" + ", ".join(bits(f"cell{c}", lo, hi) for c in (2, 1, 0)) + "}"
regs = [(f"cell{c}", k) for c in range(3) for k in range(3, 67)] + [(f"ser{c}", k) for c in range(3) for k in range(33, 65)]
decl = "\n".join(f"  wire \\{c}.i{k} ;" for c, k in regs)
conn = ",\n    ".join(f".\\{c}.i{k} (\\{c}.i{k} )" for c, k in regs)
out = pathlib.Path(sys.argv[1])
(out / "both.v").write_text(f"""module both(input clk, rst_n, sof, input [7:0] ui, input [6:0] uio, input ena, input [7:0] fo, input [5:0] other,
            output realign, known, first, rel, same);
{decl}
  wire [4:0] frm, ext0, ext1, ext2; wire [3:0] cyc; wire sh0, sh1, sh2; wire [7:0] fi, uo, oe; wire [31:0] fbits; wire fclk, frst, fsof;
  tt_um_saltworks_ndf_c32 chip(.clk(clk), .rst_n(rst_n), .ena(ena), .ui_in(ui), .uio_in({{uio[6], sof, uio[5:0]}}), .uo_out(), .uio_out(uo), .uio_oe(oe),
    .\\fab.dout_there (fo), .\\fab.cnt_there (other[3:0]), .\\fab.valid_there (other[4]), .retire_o(other[5]),
    .\\fab.clk_here (fclk), .\\fab.rst_here (frst), .\\fab.sof_here (fsof), .\\fab.din_here (fi), .\\fab.bits_here (fbits), .frm(frm), .cyc(cyc), .ext0(ext0), .ext1(ext1), .ext2(ext2), .sh0(sh0), .sh1(sh1), .sh2(sh2),
    {conn});
  wire [4:0] f; wire [3:0] c; wire [95:0] w, a, s; wire [2:0] e;
  neural_half page(.clk(clk), .rst_n(rst_n), .sof(sof), .d(fo[2:0]), .e(e), .f(f), .c(c), .w(w), .a(a), .s(s));
  wire [95:0] W = {three(3, 34)};     // the submitted cells' weights and sums
  wire [95:0] A = {three(35, 66)};
  wire [31:0] S0 = {bits('ser0', 33, 64)}; // and what their serialisers hold
  wire [31:0] S1 = {bits('ser1', 33, 64)};
  wire [31:0] S2 = {bits('ser2', 33, 64)};
  // how many of the 24 clocks that load a weight's last bit again are left, by the page's clock alone
  function [4:0] left; input [4:0] f, b; input [3:0] c; left = f == b+1 ? 5'd24-c : f == b+2 && c < 10 ? 5'd10-c : 5'd0; endfunction
  wire [4:0] l0 = left(f,0,c) | left(f,3,c) | left(f,8,c), l1 = left(f,1,c) | left(f,4,c) | left(f,9,c), l2 = left(f,2,c) | left(f,5,c) | left(f,14,c);
  assign realign = !rst_n || sof;
  assign known = ^{{W, A, S0, S1, S2, frm, cyc, ext0, ext1, ext2, sh0, sh1, sh2, f, c, w, a, s}}; // 0 or 1, and no x, if each register holds a 0 or a 1
  assign rel = f <= 22 && c <= 13 && frm == f && cyc == c && ext0 == l0 && ext1 == l1 && ext2 == l2
    && (l0 == 0 || sh0 == w[0]) && (l1 == 0 || sh1 == w[32]) && (l2 == 0 || sh2 == w[64]) && W == w && A == a
    && (f != 13 || S0 == s[31:0] >> c) && (f != 17 || S1 == s[63:32] >> c) && (f != 18 || S2 == s[95:64] >> c);
  assign first = rel || W != w || A != a; // the page promises nothing of a weight or a sum before a load and a clear, so its own may be taken to be the chip's
  // what stands at the ports of the fabric: the bits of the three cells are the page's, port 4 is the host's pin, the other four are silent, and its clock, reset and `sof` are the
  // tile's, and a frame has eight bits. And the host reads port 5, with the fabric's word that a frame's byte is there on two pins: these three pins are outputs, its own and `sof` inputs
  assign same = fi == {{3'b000, uio[2], 1'b0, e}} && fclk == clk && frst == rst_n && fsof == sof && fbits == 8
    && {{oe[7:4], oe[2]}} == 5'b10110 && uo[4] == fo[5] && uo[5] == other[4] && uo[7] == other[4];
endmodule
""")
wires = " ".join(f"w:{c}.i{k}" for c, k in regs)
(out / "expose.ys").write_text(f"select -assert-count {len(regs)} {wires}\nexpose {wires} w:frm w:cyc w:ext0 w:ext1 w:ext2 w:sh0 w:sh1 w:sh2\n")
