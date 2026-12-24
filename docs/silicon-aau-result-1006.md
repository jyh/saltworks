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
The rows on the layout and on the shuttle's chip: `lvs.py`, `cells.py`, `shuttle.py`, `pads.py`, `macros.py`, `frame.py`, `ring.py` and `switches.py` in `SaltWorks/Silicon/Formal/lvs/`; each says at its top what it needs, and the job `layout` of `.github/workflows/links.yml` runs the eight.

## What this does NOT claim

Anything with `sof` pulsing, behaviour on out-of-scope instructions, timing, or analogue behaviour.
W5's equivalence covers the whole tile, fabric included, but the THEOREM is about the core only.
Netlist → GDS (LVS) was signoff's alone until 2026-12-23; since then `Formal/lvs/lvs.py` checks it on
the submitted file (next section). W2 is a differential test, so
it is evidence about the spec's text, not a proof of it.

## Added 2026-12-23: from the netlist to the layout

| what | result | how | trusted |
|---|---|---|---|
| **The submitted layout IS the netlist** (2026-12-23) | **MATCH, by magic and netgen (LVS)** | `Formal/lvs/lvs.py`: the layout file in the shuttle's repository (sha256 `ce5ff0c5…`), read back from its shapes into transistors and wires, against the netlist of W5 (the same sha256): 43,307 cells of 99 kinds, 12,101 nets on both sides; each of the 96 kinds that has a transistor or another device matches the library's SPICE device by device, sizes included; every polygon of all 99 is the foundry library's (KLayout) | trusted: magic's and netgen's rules for the process (a width or a length may differ by 1 %), KLayout, which reads the file and writes it anew for magic, and that a cell's SPICE does what its liberty file says (the row on the cells, below). netgen leaves out the fillers and the taps and counts parallel decoupling cells as one; their number and shapes are KLayout's part. Nothing on timing, the drawing rules or the fabricated part; the shuttle's chip is the row on the tile, below |
| Layout controls | **REFUSED, each for its own reason** | a via taken out: one net more; two wires joined: one net fewer; a contact taken out of a NAND; a transistor 0.02 µm longer; the labels of two of the chip's pins exchanged; one gate of the netlist changed | — |
| **The cells' transistors compute the functions that W5 takes them for** (2026-12-23) | **YES, as switches** | `Formal/lvs/cells.py`: the 94 kinds with a function (12,076 of the chip's cells), each at every input, the library's SPICE against the liberty file of W5; the flip-flop `dfxtp_2` through every state that can be reached, against an edge flop | trusted: a transistor is a switch, the flip-flop's two clock nets switch before the rest of it answers, and the supplies and the inputs are driven hard, so a short between two of them is not looked for. Nothing on time, sizes, voltage or leakage. The other 5 kinds (fillers, taps, decoupling, the antenna diode) compute nothing |
| Cell controls | **REFUSED, every one** | one transistor of the other type (1,381 of 1,381), one that always conducts (1,381 of 1,381), a gate without its n or its p transistors (762 of 762), a kind held against another function of the same pins (108 of 108) | — |
| **The tile in the shuttle's chip IS the submitted one, but for decoupling cells** (2026-12-23) | **YES; 2,241 of the 22,332 `decap_3` were exchanged** | `Formal/lvs/shuttle.py`: the file of the whole chip (release `tapeout-ci2609` of the shuttle's repository, sha256 `6a186eb7…`). Tiny Tapeout's build puts a cell of its own, `newfill_3`, in the place of some `decap_3` for the foundry's rule on the density of the polysilicon: it is `decap_3` without its two gates, so the chip has fewer capacitors between the supplies there and the same logic. Which ones is no riddle: `replace_decap.py` of the same repository, run on the submitted file as the build runs it (`-p 0.1`, its fixed seed), picks the same 2,241 places. With that exchange made in the submitted file too, the two are equal on all 34 layers, labels included. The rest of the chip touches the tile at its 43 signal pins and its supplies only, no via joins a strip of metal 5 to one of the 43 wires on its way to the multiplexer, and the 43 pins are wired in order to the place of **address 46**, as the shuttle's index says | trusted: the labels of the multiplexer's pins, and the reading of its Verilog that gives the order of its ports and makes an address of a place. Which half of the chip the address names is read from where the multiplexer stands, and the spine that it hangs on is not followed. That the archive of the foundry's results in the same release holds this very file was seen once by hand (2026-12-23, by its hash), and the run of `replace_decap.py` too (2026-12-24, by two readers; with another seed 247 places are the same); the script asks neither. Nothing on the multiplexer itself, the switch of the tile's supply or the pads (the row on the pads, below), nor on the drawing rules or the fabricated part |
| Shuttle controls | **all 21 REFUSED, each by the question that it is meant for and in its words** | the tile: a wire moved by 5 nm; two labels of a cell exchanged; a NAND made a NOR; `newfill_3` in the place of an AND; `newfill_3` with a gate; the tile there twice; the tile, or the frame that holds the tiles, at twice its size. Its wires: two pins joined; a pin's wire taken out; metal 4 on nothing; a wire of metal 1; ground and supply joined; no via to the strips; a via that joins nothing; a via from a strip to a signal's wire outside the tile; a piece of fill on a wire. Its address: two ports of the multiplexer exchanged; `ena` at another place; the multiplexer's number not tied; its number tied otherwise | — |
| **At address 46 the pads of the chip ARE the pins of the tile** (2026-12-23) | **YES, by the chip's own netlists** | `Formal/lvs/pads.py`: Tiny Tapeout's netlists of the whole chip, of its multiplexer (28 of them) and of the controller, from the release that went to the foundry, put together down to the cells. A host resets the counter and gives pulses: from 0 to 1023 pulses, each of the 242 projects is on at its address in the shuttle's index and at no other. After 46 pulses each of the 18 inputs of our tile is its own pad and each of the 16 output pads is the tile's own output, none inverted, by the pinout in the multiplexer's document; each pad is set to be an input, an output or both, as that table says; each net on the way has one source that is on, a cell, a pad or a tie; the counter counts the same with `ctrl_ena` and without; the other 241 tiles get zeros and their supplies are switched off; the switch of our supply is on. The transistors of the 22 kinds of cell compute the functions used | trusted: the cells of the pads, the way from the frame's ports to them, and the switches of the supplies as their Verilog describes them. Nothing on time or on the fabricated part |
| Pad controls | **REFUSED, each by its own question** | the clock of a stage of the counter inverted; a stage that takes the state of another; a counter that needs `ctrl_ena`; the multiplexer's number tied otherwise; two wires to the tile exchanged; an input pad on one wire with another pad, and with a tie; a 4-way choice that takes another place; two drivers on, and none; an output pad set to be an input; `uio_oe` and `uio_out` exchanged; another tile that gets our clock; another tile's switched supply joined to the supply; our supply's switch on another tile's wire; supply and ground one net; each of the 336 transistors of the wrong type, and always on | — |
| **The multiplexer, the controller and the wires between the macros ARE drawn as those netlists say** (2026-12-23) | **MATCH, the two macros by magic and netgen; the wires by KLayout** | `Formal/lvs/macros.py`: the two macros, cut out of the file that went to the foundry: the multiplexer 17,802 cells and 1,063 nets, the controller 4,935 cells and 310 nets, "Circuits match uniquely" for both. `Formal/lvs/frame.py`: the metal 2 to 5 and the vias that the frame draws between its 578 macros (28 multiplexers, the controller, 242 tiles, 305 switches, two logos), made into nets and held against the netlist of the whole chip: each macro has one place in it, no wire has two names, and each of the 11,653 nets with metal is whole, those from port to port too, and reaches every pin that the netlist gives it | trusted: magic's and netgen's rules for the process, and that pins of one name are one net inside a tile or a switch. 50 pins of three tiles of other projects have no label; for these the check is only that the net ends on metal of that very tile, so two of them exchanged would pass. The insides of the switches are the last row's. Not looked at: the chip's fill away from our tile |
| Controls of the two | **REFUSED, each in its own words** | for each of the two macros: a via taken out; two wires joined; two pins exchanged; one gate of the netlist changed. For the wires: two joined; a via taken out; ground joined to supply; our tile moved by one pin; a via taken out of a wire between two ports; a via in the controller under a wire of the frame; in the netlist two pins of our tile exchanged, two tiles exchanged, an assign taken out | — |
| **The wires from the frame to the cells of the pads ARE the ring's netlist** (2026-12-23) | **MATCH, by KLayout** | `Formal/lvs/ring.py`: the metal 1 to 5 and the vias of the pad ring, with the 788 slices that carry the supplies from pad to pad, in the file that went to the foundry, made into nets and held against the public netlist of the ring (Efabless, Caravel openframe, commit `27cbe49c`): 116 macros, each with one place in it, and 1,045 nets, each whole. Each of the 44 pads serves one number k with its 26 pins: `IN` is `gpio_in[k]`, `OUT` is `gpio_out[k]`, `PAD` is `gpio[k]`, and so on | trusted: that pins of one name are one net inside a macro of the ring; the frame is not trusted to join anything. Not looked at: the insides of the pads' cells, which leg of the package a pad is bonded to |
| Its controls | **REFUSED, each in its own words** | two wires joined; a gap in a wire; the supplies' buses cut at two places; a pad mirrored; in the netlist `IN` of two pads exchanged, `OUT` and `OE_N` of one pad, two ports of the frame | — |
| **The switches of the supplies and of the analog pins ARE their schematics, and they switch** (2026-12-23) | **MATCH, by KLayout and by magic with netgen; YES, as switches** | `Formal/lvs/switches.py`: the seven kinds of the 305 switches in the frame, our tile's `tt_pg_1v8_hp_2` among them, each cut out of the file that went to the foundry, read back into transistors, plate capacitors and wires, and compared with its schematic in Tiny Tapeout's repository of the multiplexer (commit `8fbe6cd3`), every width, length and area with it. Then the transistors of the layout as switches: with `ctrl` high there is one state in which no net is pulled two ways, and it joins the tile's supply to the chip's; with `ctrl` low there is one too, and it joins the tile's supply to ground through the small transistors, or parts the two sides of an analog pin | trusted: KLayout's engine with the script's own rules for the process, or magic's and netgen's (a width or a length may differ by 1 %): the two agree; the script's own rules do not look at the implants, so of these magic and netgen speak alone; a transistor is on or off, so nothing on resistance, leakage or time. Not looked at: the eight analog switches that stand inside a tile of another project |
| Its controls | **REFUSED, each for its own reason** | the wire to the gates of the power transistor cut; supply and switched supply joined; two of its 508 fingers without their wire; one finger 0.02 µm longer; a capacitor's plate 0.3 µm shorter; the switch turned about; the via of `ctrl` taken out; a transistor under thick oxide; two supplies exchanged; in the schematic one finger fewer, a power transistor of the other kind; for magic and netgen also the implants of the two types exchanged | — |

## Two process corrections, recorded where the result lives

- The first SAT link used `equiv_simple -seq 5` and then `equiv_induct`. Neither finished in 25
  minutes on this design; I killed both by pid and retired their registry rows. The method that
  finished cuts the flops open and gives ABC one combinational miter, which proves the same
  transition-function equality.
- My first W2 vectors gave `x0` a nonzero value, and riscv-formal (correctly, under its RVFI
  contract) used it. That produced 271 false mismatches, which were the bench's, not the spec's.
  Fixed by the RVFI convention (x0 reads 0; one register, one value). The run and the control above
  are the corrected ones.
