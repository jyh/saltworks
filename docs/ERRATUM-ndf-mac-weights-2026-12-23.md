# ERRATUM — the MAC cells of the submitted chip: int8 weights do not load, and results lose their low bits, 2026-12-23

**Part:** `tt_um_saltworks_ndf_c32` on the Tiny Tapeout shuttle TTSKY26c. The same erratum is in the chip's own datasheet
(`docs/info.md` in [`jyh/tt-neural-dataflow-fabric`](https://github.com/jyh/tt-neural-dataflow-fabric)); the text below, up to the
section "Which text was wrong", is taken from it, and only the pointers are adapted. File names and line numbers under `src/` are those of that repository. The erratum on the
RISC-V core is a separate one: [`ERRATUM-core32-2026-10-05.md`](ERRATUM-core32-2026-10-05.md).

*Added after submission. It describes the submitted design (commit `01e19f7`) and changes nothing in it.*

**The three cells do not compute the 2-2-1 network that the timetable was built for.** Of the 256 int8
weights, two load as themselves: 0 and −1. A result frame carries bits 6 to 13 of the accumulator, not its
low byte. A host can still use the cells to test the sign of a weighted sum, as described below.

**What a weight becomes.** The cell's 32-bit weight register takes each new bit at bit 0 and moves the others
up by one. The sequencer loads the eight bits of a packet, then loads the last of them 24 times more. That
leaves:

| register bit | holds |
|---|---|
| 31 | the first bit received |
| 30, 29, 28, 27, 26, 25, 24 | the second to the eighth, in that order |
| 23 to 0 | 24 copies of the eighth |

A sign-extended int8 needs its value in bits 0 to 7 and copies of its sign above them. Neither order of
sending gives that, except for 0 and −1:

| weight | register wanted | sent low bit first | sent high bit first |
|---|---|---|---|
| 0 | `00000000` | `00000000` | `00000000` |
| −1 | `ffffffff` | `ffffffff` | `ffffffff` |
| 1 | `00000001` | `80000000` | `01ffffff` |
| 2 | `00000002` | `40000000` | `02000000` |
| 5 | `00000005` | `a0000000` | `05ffffff` |
| 127 | `0000007f` | `fe000000` | `7fffffff` |
| −2 | `fffffffe` | `7fffffff` | `fe000000` |
| −128 | `ffffff80` | `01ffffff` | `80000000` |

Sent high bit first, an even weight *w* becomes *w* · 2²⁴, and an odd one becomes (*w* + 1) · 2²⁴ − 1. A
bias is loaded in the same way, so it changes in the same way.

**What a result frame carries.** A serialiser copies the accumulator at the end of the frame before its own,
with 0 in place of a negative value, and then moves one bit out in every cycle. The six header cycles use up
bits 0 to 5. The eight payload bits are bits 6 to 13, lowest first.

| cause | in the submitted source |
|---|---|
| the register moves up from bit 0 | `src/mac_cell_signed_shell.v`: `ns0` is the new bit and `ns1` is bit 0 |
| the 24 extra bits come after the value | `src/tt_um_saltworks_ndf_c32.v` lines 94–126 |
| the serialiser starts with the header | `src/tt_um_saltworks_ndf_c32.v` lines 147–149 and 450–452 |

The cell alone loads a full 32-bit word correctly when it receives the high bit first. The fault is between
the cell and the sequencer.

**What a host can still use.** The products are in accumulator bits 24 to 31, and a result frame carries bits
6 to 13. So no choice of weight, bit order or extra packet puts the product of an input and a weight, other
than 0 or −1, into a frame. The sign of the accumulator does reach the frame. Send an odd bias *B* and even
weights *W1* and *W2* high bit first, and the inputs *x1* and *x2* low bit first. If the sum
*B* + *W1*·*x1* + *W2*·*x2* is from −128 to 127, the result byte is `ff` when the sum is positive and `00`
when it is negative. (The sum is odd, so it is never 0.) Outside that range the answer can be wrong.

Only cell 2's result leaves the chip. To see the answer of cell 0 at the edge, give cell 2 the bias −1 and the
weights −2 and 0, high bit first; for cell 1, the bias −1 and the weights 0 and −2. With weights and biases of 0 and
−1 only, the edge always gives `00`.

Cell 2 reads `ff` as −1, so it can test the sign of a weighted sum of the answers of cells 0 and 1. The three cells then form a
small threshold network. With biases −1, −3 and −1, weights 2 and 2 for cell 0 and for cell 1, and weights
−2 and 4 for cell 2, the edge gives the exclusive or of two inputs that are 0 or 1. A host can also find
*W1*·*x1* + *W2*·*x2* itself, by repeating the run with other biases: seven runs find any value from −126 to
126.

**What was checked.** The submitted RTL was simulated, with behavioural models of the six sky130 cells that it
uses. Packets went in through the pins; the accumulators were read inside the simulation.

- All 256 weight bytes gave the register contents in the table.
- In 600 networks of random bytes, every accumulator and every result byte was the one that this section
  describes.
- Random packets in the frames that neither the host nor a cell uses changed nothing, in 200 of 200 runs.
- The threshold rule held in 600 of 600 cases, the exclusive or in its 4 cases, and the search found 40 of
  40 values.
- In 80 networks with random values from −40 to 40, none of the 160 accumulators of cells 0 and 1 held its
  intended sum. With a model of the cell whose load moves down instead of up, all 160 did.

The signed-off gate netlist was simulated too, with the PDK's own cell models, by a second bench that was written
separately, from the timetable. It ran 256 networks through the pins, on the RTL and on the netlist. On both, 18 of
2,304 weight and bias loads were right, all of them 0 or −1, and none of the 512 accumulators of cells 0 and 1 was.
On both, every result frame carried bits 6 to 13 of the accumulator. With the load direction in the cell turned round,
all 2,304 loads and all 512 accumulators were right. The threshold rule was run through the pins on both as well:
768 of 768 results and the four cases of the exclusive or. The search for a sum was simulated on the RTL only; by arithmetic from
the register rule it finds each of the 127 values in at most seven runs.

A solver was asked for any way to load another weight, on the RTL and on the netlist: from any state of the
registers, after one realign (`sof` or reset), with every other pin free in every cycle. There is none. Whenever a
weight is used, bits 0 to 24 of its register are copies of one bit, so of the int8 weights only 0 and −1 can be there.
A second method, a simulation of the netlist in which everything outside is unknown, gives the same.
The state after power-up and before the first realign is not covered. These are simulations and proofs about the logic,
without delays. There is no chip to measure yet. The second bench, with the solver's question,
is published in [`SaltWorks/Silicon/Sim/ndf_network/`](../SaltWorks/Silicon/Sim/ndf_network/).
The others are not. The table follows from the source lines named above and can be checked by hand.

The Lean theorem about the cell (`scellSeq_computes_signed_mac`, in [`SaltWorks/HDL/MacBridge.lean`](../SaltWorks/HDL/MacBridge.lean)) and the SAT run on its
combinational core ([`docs/ledger-tools/equiv_spec.sh`](ledger-tools/equiv_spec.sh)) stay true as stated. The theorem starts with the
weight already in its register. The SAT run's specification says that the register moves up. Neither covers
the sequencer.

Added 2026-12-24: a check of its own covers it now. [`run_sequencer.sh`](../SaltWorks/Silicon/Formal/sequencer/run_sequencer.sh) holds the submitted sequencer, in every
state after a reset or a `sof` and for every input, to [a page of Verilog](../SaltWorks/Silicon/Formal/sequencer/spec.v), and shows that the rule above follows from that page: at its first use a weight
is the byte as it came, first bit highest, and 24 copies of its last bit.

## Which text was wrong, and why no check saw it

The design document is wrong: [`ndf-top-module-design-v1.md`](ndf-top-module-design-v1.md), D4(f) and D4(h). It has the shell add 24 copies of the sign
after eight value bits that are sent low bit first, and says that the register then holds `bitsOf W`. For a register that moves up, the sign must come
first and the value high bit first. The sequencer does what the document says.

The public pages said too much as well. The chip's README, its datasheet and its `info.yaml` said that the signed accumulation is proved "for the drive
schedule the design specifies". That schedule includes the loading, and the theorem begins after it. Two files here still say "ONE int8 frame" in a comment:
[`docs/hdl-tools/gen_ndf_wrapper.py`](hdl-tools/gen_ndf_wrapper.py), the generator of the top module, and
[`docs/drafts/tt_um_saltworks_ndf_draft.v`](drafts/tt_um_saltworks_ndf_draft.v), an early draft of it. The frame has eight bits, but they are not the int8 result.

One network sent through the pins and compared with arithmetic shows both faults. Nobody had run one before the submission. Until 2026-12-22 every bench
that drives this design through its top module held the packet pin low: the chip's `test/`, `SaltWorks/Silicon/Sim/gl_ndf/` (on the earlier top module) and
`SaltWorks/Silicon/Sim/conformance/` (written after the submission). The proofs of the routes stop at the cell's port. The theorem about the cell's arithmetic begins after
the load, and the theorems about its gating cover one cycle. The SAT run on the cell covers one clock cycle, and the SAT check of the whole tile compares two
copies that have the same fault. The document's own table of obligations (D9) has no row for the loaded value, and no row that asks for a network's result to be
compared with arithmetic. Its row V10 asks for the route of each round. The six routes were proved on 2026-08-10
([`A0Routes221.lean`](../SaltWorks/Silicon/Equiv/A0Routes221.lean)), and they say nothing about what a cell does with the bits.
