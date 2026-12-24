#!/usr/bin/env python3
"""The question on the clock, for one side of W5 with its flip-flops cut open: clk is the clock of every flip-flop, and nothing else hangs on it.
Two copies of the module get the same state and the same inputs, clk = 0 in one and clk = 1 in the other. bad: a flip-flop's clock that is not
0 in the first and 1 in the second, or a next state or an output pin that is not the same in both. The clocks are the outputs `X.c` of yosys's
`expose -evert-dff` (it inverts the clock of a flip-flop that takes the falling edge) or `ffc_<k>` of cut_netlist.py.
Refused: a flip-flop without its clock or its next state, a clock of more than one bit, a module without a flip-flop or without its pins.
usage: clock_wrap.py cut_open.v MODULE > clkbad.v"""
import re, sys
PORT = re.compile(r'^\s*(input|output)\s*(?:\[(\d+):(\d+)\])?\s*(\\\S+|\w+)\s*;', re.M)
P = {n.lstrip('\\'): (d, int(hi) - int(lo) + 1 if hi else 1) for d, hi, lo, n in PORT.findall(open(sys.argv[1]).read())}
flops = [(n, n[:-2] + '.d', n[:-2] + '.c') for n in P if n.endswith('.q')] + [(n, 'ffd_' + n[4:], 'ffc_' + n[4:]) for n in P if re.fullmatch(r'ffq_\d+', n)]
clocks = [c for _, _, c in flops]
same = [d for _, d, _ in flops] + ['uo_out', 'uio_out', 'uio_oe']
wrong = [q for q, d, c in flops if P[q][0] != 'input' or P.get(d) != ('output', P[q][1]) or P.get(c) != ('output', 1)]
if wrong: sys.exit(f"REFUSED: {len(wrong)} flip-flops without their clock or next state, e.g. {wrong[:4]}")
if not flops or P.get('clk') != ('input', 1) or any(P.get(o) != ('output', 8) for o in same[-3:]): sys.exit("REFUSED: no flip-flop, or no clk, or not the chip's pins")
inputs = [n for n, (d, _) in P.items() if d == 'input' and n != 'clk']
nm = {n: f'p{i}' for i, n in enumerate(inputs + clocks + same)}
L = ['module clkbad(' + ', '.join(f'input wire [{P[n][1]-1}:0] {nm[n]}' for n in inputs) + ', output wire bad);']
for t in '01':
    for n in clocks + same: L.append(f'  wire [{P[n][1]-1}:0] {nm[n]}_{t};')
    L.append(f"  {sys.argv[2]} at{t} (.clk(1'b{t}), " + ', '.join([f'.\\{n} ({nm[n]})' for n in inputs] + [f'.\\{n} ({nm[n]}_{t})' for n in clocks + same]) + ');')
bad = [f'{nm[c]}_0 | ~{nm[c]}_1' for c in clocks] + [f'{nm[n]}_0 != {nm[n]}_1' for n in same]
L.append(f'  wire [{len(bad)-1}:0] mm;') # one bit for each: an OR of 3,000 terms overflows yosys's simplifier
L += [f'  assign mm[{i}] = {b};' for i, b in enumerate(bad)] + ['  assign bad = |mm;', 'endmodule']
print('\n'.join(L))
print(f"{len(flops)} clocks · {sum(P[q][1] for q, _, _ in flops)} bits of state", file=sys.stderr)
