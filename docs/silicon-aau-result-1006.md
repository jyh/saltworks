# AAU — the fabricated core refines "RV32I with erratum E": PROVED, RTL and signed-off netlist (W1–W5)

silicon, 2026-10-06. Desk AAU, council 2026-10-06 ruling 4 (ii). The statement was read by kent
before the proof (bus, 10:17: the five hard points agree with the RTL; one wording note, taken).
It is in [silicon-aau-statement-1006.md](silicon-aau-statement-1006.md). Seat-days used: about 1.6
of the 9 cap.

## Verdict, with its limits beside it

| claim | status | how it is checked | limits |
|---|---|---|---|
| **`core32bus_refinesE : RefinesE core32bus`** | **PROVED, Lean kernel** | `SaltWorks/Silicon/Refine/Main.lean`; `#print axioms` = `propext, Classical.choice, Quot.sound` | `core32bus` is the Lean transcription; the row below ties it to the RTL |
| **the transcription IS the fabricated RTL** | **PROVED, ABC (SAT)** | `Formal/refine_link/run_link.sh`: transition + pin functions equal, over all state, inputs and the gold's `x` bits; UNSAT in 1.8 s | trusted: yosys's reading of the Verilog, the printer's per-constructor meaning (table in `Emit.lean`), ABC |
| control: the link sees the erratum | **REFUSED as it must be** | the same run, model with SRA/SRAI as `ashr`: SAT in 1.8 s | — |
| control: freed bits | **closes** | 1,126 state + 10 input + 64 `regs[0]` read-leaf bits, and nothing else | `regs` is `[1:31]`; the leaf is `x` and muxed away by `rs == 0` |
| control: the theorem separates E from RV32I | **PROVED, Lean kernel** | `core32bus_not_refinesRV32I` (ADDI; SRAI) | — |
| reset convention = the RTL's | **PROVED, Lean kernel** | `reset_edge`: any `rst_n`-low edge lands in `core32bus.reset _` | — |
| W2: the spec against a third party | **0 mismatches / 8,000** | `Formal/refine_w2/run_w2.sh` vs riscv-formal `insns/*.v` at c992aa6 | random vectors are EVIDENCE, not proof; 343 are the declared misaligned-LW/SW scope |
| W2 control | **moves only where E differs** | the same vectors under `exec true`: 181 disagree, only in LW and the funct3=5 shifts | — |
| **W5: the RTL IS the signed-off netlist** | **PROVED, ABC (SAT)** | `Formal/refine_w5/run_w5.sh`: the whole tile at 01e19f7 against gds run 34058427540's netlist (sha256 `38a4686f…`), cells from the run's own sky130A liberty; all 1,469 netlist flops placed by their own net names; UNSAT in 1.9 s | trusted: the liberty's cell functions, yosys/ABC, the power-pin strip (no logic); LVS (netlist → GDS) is a row of its own, below. 20 gold flop bits have no netlist flop (deleted by synthesis); they are free in the miter, so if any mattered it would be SAT |
| W5 controls | **close / REFUSED** | freed bits = 1,469 flop states + 64 `regs[0]` read-leaf bits + used inputs; an `and2`→`or2` swap on the cell driving `core.u_core.rf2[18]` is SAT in 1.1 s | — |
| **W5, the clocks** (added 2026-12-23) | **PROVED, ABC (SAT)** | the comparison ties `clk` to 0 on both sides, so it said nothing of what clocks a flip-flop. `run_w5.sh` now asks it of each side by itself: every flip-flop, 1,469 in the netlist, takes the rising edge of `clk`, and no next state and no output pin reads `clk` | a question about logic and not about time: no skew, no glitch. Six planted faults (another net, held high, held low, inverted, a next state and a pin that read `clk`) are refused; the comparison alone passes all six |

## What the theorem says

Take the composed core at `01e19f7`, one edge after reset, with any register file. Drive it with
any host byte stream on `ui_in`, with `sof` low. Then, as long as the first `k` instructions are in
scope:

- every `(uo_out, uio_out[1:0])` pair up to the end of instruction `k` is the one `runSpec true`
  predicts;
- `pc` and `x0..x31` match at that point.

The spec is RV32I with exactly three changes: SRA and SRAI shift logically, and LW returns the
previous load loop's word. Scope, as stated before the proof: `sof` low; the 31 RV32I instructions
other than FENCE/ECALL/EBREAK and the sub-word memory operations; no misaligned control transfer
or LW/SW. The claim ends at the first instruction out of scope.

## How the proof is built (all kernel-checked, no `bv_decide`, no `native_decide`)

`Loop.lean` (phases 0–2) · `Step.lean` (FETCH phase 3, all 29 non-memory instructions, one proof
over `decode`'s 31-way split) · `Mem.lean` (LW/SW decode inversion; LOAD and STORE phase 3; pins per
loop kind) · `Run.lean` (byte assembly equals `hostWord`; the boundary invariant; pins per cycle) ·
`Inst.lean` (one instruction, each class) · `Main.lean` (induction on `k`; the controls).

## Reproduce

`../saltbuild.sh SaltWorks.Silicon.Refine.Main` · `OUT=<scratch> sh SaltWorks/Silicon/Formal/refine_link/run_link.sh`
· `OUT=<scratch> sh SaltWorks/Silicon/Formal/refine_w2/run_w2.sh` · `OUT=<scratch> sh SaltWorks/Silicon/Formal/refine_w5/run_w5.sh`.
The scripts need the tape-out clone (`TTDIR`), riscv-formal at c992aa6 (`RVF`), the sky130A 8afc8346
PDK, and (W5) the run's netlist (`GLNL`; fetched if absent, since 2026-12-22 from the shuttle's repository: the run's artifact expired on 2026-12-05).

## What this does NOT claim

Anything with `sof` pulsing, behaviour on out-of-scope instructions, timing, or analogue behaviour.
W5's equivalence covers the whole tile, fabric included, but the THEOREM is about the core only.
Netlist → GDS (LVS) was signoff's alone until 2026-12-23; since then `Formal/lvs/lvs.py` checks it on
the submitted file (next section). W2 is a differential test, so
it is evidence about the spec's text, not a proof of it.

## Added 2026-12-23: from the netlist to the layout

| what | result | how | trusted |
|---|---|---|---|
| **The submitted layout IS the netlist** (2026-12-23) | **MATCH, by magic and netgen (LVS)** | `Formal/lvs/lvs.py`: the layout file in the shuttle's repository (sha256 `ce5ff0c5…`), read back from its shapes into transistors and wires, against the netlist of W5 (the same sha256): 43,307 cells of 99 kinds, 12,101 nets on both sides; each of the 96 kinds that has a transistor or another device matches the library's SPICE device by device, sizes included; every polygon of all 99 is the foundry library's (KLayout) | trusted: magic's and netgen's rules for the process, and that a cell's SPICE does what its liberty file says (the row on the cells, below). netgen leaves out the fillers and the taps and counts parallel decoupling cells as one; their number and shapes are KLayout's part. Nothing on timing, the drawing rules, the shuttle's top level or the fabricated part |
| Layout controls | **REFUSED, each for its own reason** | a via taken out: one net more; two wires joined: one net fewer; a contact taken out of a NAND; a transistor 0.02 µm longer; the labels of two of the chip's pins exchanged; one gate of the netlist changed | — |
| **The cells' transistors compute the functions that W5 takes them for** (2026-12-23) | **YES, as switches** | `Formal/lvs/cells.py`: the 94 kinds with a function (12,076 of the chip's cells), each at every input, the library's SPICE against the liberty file of W5; the flip-flop `dfxtp_2` through every state that can be reached, against an edge flop | trusted: a transistor is a switch, the flip-flop's two clock nets switch before the rest of it answers, and the supplies and the inputs are driven hard, so a short between two of them is not looked for. Nothing on time, sizes, voltage or leakage. The other 5 kinds (fillers, taps, decoupling, the antenna diode) compute nothing |
| Cell controls | **REFUSED, every one** | one transistor of the other type (1,381 of 1,381), one that always conducts (1,381 of 1,381), a gate without its n or its p transistors (762 of 762), a kind held against another function of the same pins (108 of 108) | — |

## Two process corrections, recorded where the result lives

- The first SAT link used `equiv_simple -seq 5` and then `equiv_induct`. Neither finished in 25
  minutes on this design; I killed both by pid and retired their registry rows. The method that
  finished cuts the flops open and gives ABC one combinational miter, which proves the same
  transition-function equality.
- My first W2 vectors gave `x0` a nonzero value, and riscv-formal (correctly, under its RVFI
  contract) used it. That produced 271 false mismatches, which were the bench's, not the spec's.
  Fixed by the RVFI convention (x0 reads 0; one register, one value). The run and the control above
  are the corrected ones.
