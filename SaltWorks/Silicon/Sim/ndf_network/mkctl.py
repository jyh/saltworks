"""usage: mkctl.py <in.v> <out.v> <rtl|gates>. Makes the control design from the RTL cell, or from the whole gate netlist.
Only the next-state input of the weight register changes, and only in a control mode of the bench:
  mode 0  as shipped (it must score exactly as the untouched file does)
  mode 1  while a load is on, the register moves down and the new bit enters at bit 31: the load direction turned round
  mode 2  shipped direction, but bit 0 takes the bench's own word, all 32 bits, high bit first
In the shipped cell a mux m<k> holds each weight bit k (.A0 keeps it, .A1 is the next value). The .A1 of m0..m31 is re-pointed in
each cell, and nothing else."""
import re
import sys

src, dst, kind = sys.argv[1:4]
gates = kind == 'gates'
text = open(src).read()
cells = [0, 1, 2] if gates else [None]                   # the RTL has one cell module, used by every cell


def bit(c, k):                                           # the register net of weight bit k
    return f"\\cell{c}.i{k+3} " if gates else f"i{k+3}"


def new_bit(c):                                          # the serial input
    return f"\\cell{c}.i0 " if gates else "i0"


def loading(c):                                          # the load line
    return f"\\cell{c}.i1 " if gates else "i1"


def bench_word(c):
    return f"tb.cx[{c}]" if gates else "ctl_cx"


count, names, assigns = 0, [], []
for c in cells:
    for k in range(32):
        inst = rf"\\cell{c}\.m{k} " if gates else rf"\bm{k}"
        m = re.search(rf"sky130_fd_sc_hd__mux2_\d+ {inst}\s*\((.*?)\);", text, re.S)
        assert m, f"no mux for cell {c}, bit {k}"
        shipped = re.search(r"\.A1\((.*?)\)", m.group(1)).group(1)
        wire = f"ctl_{c}_{k}" if gates else f"ctl_{k}"
        turned = bit(c, k+1) if k < 31 else new_bit(c)
        word = f"({loading(c)}? {bench_word(c)} : {shipped} )" if k == 0 else f"{shipped} "
        names.append(wire)
        assigns.append(f"  assign {wire} = (tb.mode==1 && {loading(c)}) ? {turned} : (tb.mode==2) ? {word} : {shipped} ;")
        text = text[:m.start(1)] + re.sub(r"\.A1\((.*?)\)", lambda _: f".A1({wire})", m.group(1), count=1) + text[m.end(1):]
        count += 1
body = "\n".join(assigns) + "\n"
if not gates:
    body = "  wire ctl_cx = tb.cx[CTLID];   // which cell am I? the bench's word is per cell\n" + body
    text = text.replace("module mac_cell_signed_shell (", "module mac_cell_signed_shell #(parameter CTLID=3) (")
end = text.rindex("endmodule")
text = text[:end] + body + text[end:]
head = text.index(");", text.index("module ")) + 2       # declare the wires straight after the port list, before any use
text = text[:head] + "\n  wire " + ", ".join(names) + ";\n" + text[head:]
open(dst, 'w').write(text)
print(kind, "muxes re-pointed:", count)
