"""usage: mkprobes.py <rtl|gates>. Prints the Verilog that names the weight registers (w0..w2) and accumulators (a0..a2) for tb.v.
In the cell, nets i3..i34 are the weight register, bit 0 first, and i35..i66 the accumulator. The netlist keeps the names."""
import sys
gates = sys.argv[1] == 'gates'
for c in range(3):
    net = (lambda k: f"dut.\\cell{c}.i{k} ") if gates else (lambda k: f"dut.cell{c}.i{k}")
    print(f"  assign w{c} = {{{', '.join(net(k) for k in range(34, 2, -1))}}};")
    print(f"  assign a{c} = {{{', '.join(net(k) for k in range(66, 34, -1))}}};")
