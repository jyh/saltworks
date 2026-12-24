# From the Lean theorem to the chip: each step, and how to see it checked

The theorem `core32bus_refinesE` is about a CPU written in Lean. What the foundry got is a file of shapes. Between the two stand the steps below.
The first is a theorem, which Lean checks. Each of the others is checked by a program in this repository, on the files that were
really submitted and, from step 5 on, on the file of the chip and the netlists that Tiny Tapeout released with it, and each program is also given copies with a fault put in on purpose, which it must refuse. You need no tools of your own to look: the checks run on GitHub's machines, in the workflows
[Lean](https://github.com/jyh/saltworks/actions/workflows/lean.yml) and
[Links](https://github.com/jyh/saltworks/actions/workflows/links.yml). Anyone can see there which steps were green; to read their logs you have to be signed in to GitHub, with any account.

A green step says that two things agree. It does not say that either is right. The CPU does three instructions
wrong, SRA, SRAI and LW ([the erratum](ERRATUM-core32-2026-10-05.md)), and the theorem has these three errors written into what it states.
And the sequencer, the part of our tile that feeds the three multiply-and-add (MAC) cells beside the CPU, loads most weights wrong ([the other erratum](ERRATUM-ndf-mac-weights-2026-12-23.md)); no step here would show that. A check beside the chain holds the sequencer to a page that has this error written into it too.

## The words

- **The chip** is Tiny Tapeout's shuttle TTSKY26c: some 240 small designs of different people on one die, with switches and a multiplexer between them. Here the word means the
  file of that die which went to the foundry. Nobody has a made chip yet.
- **Our tile** is one of these designs. It holds the CPU, three MAC cells with their sequencer, and a switch fabric. A host outside the chip selects one tile at a time by its address; ours is 46.
- **The signed-off netlist** is the list of library cells and wires that the build flow made of our Verilog and passed as final.
- **The frame** is the part of the chip inside the ring of pads: all tiles, the multiplexer (28 copies of one block), the controller that takes the address, the supply switches, and the wires between them.
- **Rules for the process**, in the last column, are the rules by which a tool reads shapes as transistors and wires. They are not the drawing rules of the foundry (widths, distances).

## The chain

Steps 1 and 2 are about the CPU. From step 3 on the whole tile is carried: the CPU's three files and five more, which no earlier step
speaks of. Otherwise each step begins where the one before it ends. A letter in the last column points to the second table.

| | From | to | How | Where, and how long | What it believes |
|---|---|---|---|---|---|
| 1 | the 31 instructions of RV32I that the CPU has, with its three errors written in | the CPU as a Lean design, `core32bus` | a theorem, [`core32bus_refinesE`](../SaltWorks/Silicon/Refine/Main.lean) | Lean; the whole tree, about 47 min | Lean's kernel and the three axioms that nearly all of Lean's mathematics uses; that the statement says what you think it says ([the page on it](silicon-aau-statement-1006.md)) |
| 2 | that Lean design | the three Verilog files of the CPU and its bus, as submitted | a SAT solver, over every state and every input: [`run_link.sh`](../SaltWorks/Silicon/Formal/refine_link/run_link.sh) | Links, job `chip`; 2 to 3 min | the program that prints the Lean design as Verilog; yosys's reading of Verilog; the solver (A) |
| 3 | the eight Verilog files of our whole tile, those three among them | the signed-off netlist of the tile, 43,307 cells of the foundry's library | the same, and the clock of every flip-flop: [`run_w5.sh`](../SaltWorks/Silicon/Formal/refine_w5/run_w5.sh) | Links, `chip`; 2 min | yosys; the solver (A); the library's file that says what each kind of cell computes, and for the flip-flop six lines of Verilog of ours, [`dfxtp_model.v`](../SaltWorks/Silicon/Formal/refine_w5/dfxtp_model.v) (both: B) |
| 4 | that netlist | the layout file of the tile, as submitted | its shapes read back into transistors and wires: [`lvs.py`](../SaltWorks/Silicon/Formal/lvs/lvs.py), with magic, netgen and KLayout | Links, `layout`; 2 min | the tools' rules for the process, which let a width or a length differ by 1 % |
| 5 | that layout file | the tile at address 46 in the file of the chip | shape by shape on all 34 layers: [`shuttle.py`](../SaltWorks/Silicon/Formal/lvs/shuttle.py) | Links, `layout`; 3 to 5 min | the labels of the multiplexer's pins; the order of its ports, which the script has as a list; that the multiplexer's place tells its half of the chip, one bit of the address: the wires that make this bit are followed in step 6, not here |
| 6 | the pins of that tile | the 44 ports of the frame, one for each pad, when a host selects address 46 | each wire followed through the netlists that Tiny Tapeout released with the chip: [`pads.py`](../SaltWorks/Silicon/Formal/lvs/pads.py) | Links, `layout`; 20 s | that the chip is drawn as those netlists say (C); that a supply switch does what its name says (D) |
| 7 | the ports of the frame | the cells of the 44 pads, 26 signals at each | the wires of the ring of pads held against its public netlist: [`ring.py`](../SaltWorks/Silicon/Formal/lvs/ring.py), with KLayout | Links, `layout`; 40 s | that pins of one name are one net inside a cell of the ring |

Four of these beliefs are looked at by programs of their own:

| | What is believed | in step | How it is checked | Where, and how long | What that believes |
|---|---|---|---|---|---|
| A | the solver's answers | 2, 3 | each question is solved again, and the solver writes down its proof; a checker that is itself proved right in Lean goes through it: [`run_certificate.sh`](../SaltWorks/Silicon/Formal/certificate/run_certificate.sh) | Links, `chip`; half a minute | Lean's compiler; that the question put to the solver was the right one |
| B | what each kind of cell in the tile computes | 3 | every input tried on its transistors, as the library lists them and step 4 finds them in the layout, each taken as a switch: [`cells.py`](../SaltWorks/Silicon/Formal/lvs/cells.py) | Links, `layout`; seconds | that a transistor is a switch |
| C | that the multiplexer, the controller and the frame are drawn as their netlists say | 6 | the multiplexer and the controller as in step 4: [`macros.py`](../SaltWorks/Silicon/Formal/lvs/macros.py); the wires between the frame's 578 blocks: [`frame.py`](../SaltWorks/Silicon/Formal/lvs/frame.py), with KLayout | Links, `layout`; 3 to 4 min | the tools' rules for the process; that pins of one name are one net inside a tile or a switch |
| D | that a supply switch turns a tile on and off | 6 | the seven kinds of switch read back into transistors, held against their public schematics, and tried as in B: [`switches.py`](../SaltWorks/Silicon/Formal/lvs/switches.py) | Links, `layout`; half a minute | the rules for the process, in KLayout's form and in that of magic and netgen; that a transistor is a switch |

Three of the seven steps are not plain equalities.
- **Step 1** holds under conditions: the reset pin `rst_n` is low for one clock edge at the start and high from then on; the pin `sof`, which sets the count of the bus cycle back to 0, stays low; and every
  instruction is one of the 31, with aligned addresses.
- **Step 4** lets a width or a length differ by 1 %.
- **Step 5** found a change: Tiny Tapeout's build exchanged 2,241 of the tile's 22,332 decoupling cells, which are capacitors between the supplies and no logic, for cells without a gate.
  They are the ones that Tiny Tapeout's public script picks when it is run on our file. The tile has fewer such capacitors for it; no step asks what that does to its supplies.

## Where the chain ends

- **The made chip.** Nothing here looks at silicon. The shuttle expects its chips on 2027-03-11.
- **Time.** Each step takes it that a signal reaches its flip-flop before the next clock. Whether it does is added up beside the chain, in the next section, by delays that a tool worked out.
- **The drawing rules** (widths, distances) say whether the shapes can be made, not what they compute, so they are no step of the chain.
  [`rules.py`](../SaltWorks/Silicon/Formal/lvs/rules.py) (Links, `layout`; 1 to 2 min) asks the submitted file the 268 rules of the KLayout deck that Tiny Tapeout's own check runs on every tile, and it
  keeps them all. That check runs magic's rules too, which nothing here asks. Not all of the 268 have something to measure here: they read 88 layers, and this tile draws on 20;
  high voltage, plate capacitors and metal 5 are among those it does not use. Among others, how far poly reaches past a transistor, how far an n-well reaches round a diffusion, latch-up, and how even the metal is are not among the 268,
  and nothing here asks them. The foundry's own rules are not public; for those there is the word of the foundry.
  How much charge a long wire gathers while it is made is not among the 268 either. [`antennas.py`](../SaltWorks/Silicon/Formal/lvs/antennas.py) (Links, `layout`; a minute) asks that by the foundry's public table:
  no net of the tile is above its limit, and the nearest is at 0.90 of it. Without the diffusions of the 129 diode cells that the flow put in, 12 nets would be. The wires at the tile's pins go on in the chip, to one multiplexer.
  [`pins.py`](../SaltWorks/Silicon/Formal/lvs/pins.py) (Links, `layout`; a minute or less) follows the 43 signal wires and asks the layer on which the two are joined, metal 4:
  on metal 4 no net is above its limit, and the nearest is at 0.37 of it. This asks our tile and the wires at its pins, on metal 4 alone.
  The multiplexer behind the pins is not part of the claim: we have read it separately, and that reading is not published yet.
- **The rest of the chip, and its package.** Nobody has looked here inside the cells of the pads, which come from the foundry and from Efabless, the maker of the ring. Of the other projects' tiles only the
  wires that end at them are seen, and of the filler shapes, which only even out the metal, no more than what lies at our tile. Which leg of the package a pad is tied to is in no file of the chip.
  [`legs.py`](../SaltWorks/Silicon/Formal/lvs/legs.py) (Links, `layout`; seconds) holds Tiny Tapeout's list of the legs against the bonding diagram that Efabless drew for this ring in 2021: they agree at all 64.
  Which diagram the packager of this shuttle was given is not public, as far as we found.
- **The rest of our tile.** Step 1 is about the CPU. The switch fabric, the MAC cells and their sequencer are in steps 3 to 7 only, which say that they are on the chip as we wrote them.
  Two checks beside the chain say what they do. Each holds the submitted files to one page of Verilog, by a SAT solver, over every input and every state that a reset can lead to.
  [`run_mac_cell.sh`](../SaltWorks/Silicon/Formal/mac_cell/run_mac_cell.sh) (Links, `chip`; 3 s) takes one MAC cell.
  [`run_sequencer.sh`](../SaltWorks/Silicon/Formal/sequencer/run_sequencer.sh) (Links, `chip`; 2 to 3 min) takes what stands around the three cells: when a weight is loaded, a bias added, an
  input multiplied, and when and where a result is sent. It also asks that the switch fabric carries a frame from any one port to any one port while the others are silent.
  [Its page](../SaltWorks/Silicon/Formal/sequencer/spec.v) was written after submission, from the design document, and shows in three places what the chip does wrong with weights and results. That the three cells
  together compute a network, no check says; [the erratum](ERRATUM-ndf-mac-weights-2026-12-23.md) says what they can still do.

## Beside the chain: when the pins change, when a host may read them, and whether the tile is in time

[`times.py`](../SaltWorks/Silicon/Formal/lvs/times.py) (Links, job `layout`; under 1 min) adds up the delays from the clock's pad through the chip and our tile to each pad, and from
each input's pad to the flip-flops, in the nine corners that the chip's flow asks: how fast the transistors came out, how hot, what supply, what wires. Three of the nine, in ns, at the pads:

| | slowest (100 C, 1.60 V) | typical (25 C, 1.80 V) | fastest (-40 C, 1.95 V) |
|---|---|---|---|
| `uo_out` begins to change after the clock's rising edge, with 5 pF at the pad | 21.6 | 12.3 | 7.2 |
| `uo_out` stands after that edge, with 50 pF at the pad | **59.1** | 32.9 | 21.1 |
| `uo_out` follows a change of `ui_in[0]` in the same clock, 50 pF | 47.2 | 26.6 | 17.1 |
| `ui_in[0]` must stand before the edge | 23.9 | 11.7 | 7.1 |
| `uio_in[2]`, the slowest of the inputs, must stand before the edge | 34.9 | 16.2 | 10.0 |
| an input must stay after the edge, the longest | 1.6 | 0.8 | 0.4 |

The tile was built for a clock of 55 ns. In the slowest corner `uo_out` stands 4.1 ns after the next edge, so a host that reads at that edge is not safe there; in the typical corner it has 22 ns left.
A read is right in all nine corners only between 59.1 and 62.2 ns, that is 4.1 to 7.2 ns after the next edge, and the host's own needs must fit in between. To wait for the falling edge after that one is too late in all nine.

Inside the tile the same delays say whether each signal is at its flip-flop in time. From flip-flop to flip-flop it is, for all 1,469 and in all nine corners: it stands at least 15.6 ns before the next
edge and stays at least 0.4 ns after this one, beyond what the flip-flop needs itself. The signals that come from the pins are in the table. The flow kept a record of the submission, which is in the
[shuttle's repository](https://github.com/TinyTapeout/tinytapeout-sky-26c/blob/30c4fad4948e83e235ef47cce73258b3e00bd328/projects/tt_um_saltworks_ndf_c32/stats/metrics.csv). Its least room is
less, 0.19 ns after the edge and 8.0 ns before the next one, for it takes more off: 0.25 ns on each side, for a clock that is not even, and before the next edge it also counts the ways through the pins, with
11 ns left to the host at each. With the same taken off, ours is the record's in each of the nine corners, within 0.01 ns after the edge and 0.1 ns before the next one. The record also has a figure from
register to register, 19.4 ns before the next edge in the slowest corner, which is more than ours: it looks at the slowest way into each flip-flop alone, and leaves the flip-flop out if that way starts at
a pin. By that rule the delays give the record's figure within 0.24 ns in all nine; this was worked out once, on 2026-12-24, and no script here shows it.

What this believes: the delays, all of them worked out by one tool, OpenSTA, in the runs that made the tile and the chip; for the tile, a second run of the same flow that gave the same layout file.
The script adds them up a second time and holds its sums against the reports of the chip's own run where these have the way: 1,000 ways in, and one way out in each corner. No report has the earliest
change of an output, so the first line has no second reading. Each corner is one for the whole chip: that two parts of one chip come out unlike is not asked. The board, the package and the host are not in it, nor the short wires between the frame and the pads.

## Beside the chain: a host that makes up for the CPU's errors

[`rv32i_port.v`](../SaltWorks/Silicon/Formal/host_link/rv32i_port.v) is a design in Verilog, written after the chip was submitted. It stands between the chip's pins and a memory, and works
out itself what the CPU gets wrong, and the loads and stores of bytes and half-words, which the CPU does not have. It is on no chip and on no board.

| | From | to | How | Where, and how long | What it believes |
|---|---|---|---|---|---|
| a | RV32I but for FENCE, ECALL and EBREAK | the CPU and the host together, both as Lean designs, on a memory that may answer late | a theorem, [`chip_runs_on_a_ram`](../SaltWorks/Silicon/Refine/HostPortRam.lean) | Lean, with step 1 | as step 1. It holds while `sof` is low, if the chip and the host leave reset in the same clock cycle and the memory answers each request in the end, however late, and up to the program's first misaligned address |
| b | the host's Lean design | the same as Verilog, printed by Lean | a theorem, [`printed_design`](../SaltWorks/Silicon/Refine/PortPrint.lean) | Lean, with step 1 | Verilog's rules for width and sign as that file states them; [`rules.py`](../SaltWorks/Silicon/Formal/host_link/rules.py) tests them on random expressions, against Icarus and yosys (Links, `chip`; 40 s) |
| c | the printed text, kept as [`port_lean.v`](../SaltWorks/Silicon/Formal/host_link/port_lean.v); the workflow Lean prints the design again and compares the two byte for byte | `rv32i_port.v` | a SAT solver, as in step 2: [`link.py`](../SaltWorks/Silicon/Formal/host_link/link.py) | Links, `chip`; 5 s | yosys and its solver |
| d | the submitted Verilog, and then the signed-off netlist, each with `rv32i_port.v` | an interpreter of RV32I | a test and no proof: random programs, each transfer to the memory compared: [`bench.py`](../SaltWorks/Silicon/Sim/host_port/bench.py) | Links, `chip`; 5 to 8 min | that Icarus runs Verilog as it should; that random programs meet what matters |

## To run a step yourself

Each script says at its head what it asks. The two jobs in [`links.yml`](../.github/workflows/links.yml) are the shortest complete recipe: what to fetch, what to set, and in which order.
A script that ends with exit code 0 found everything as it should be; with any other it did not, or it could not look. Each file that comes from outside is held to its hash or its commit, so
a step that cannot get the same bytes is red.

Step 2 is a good one to begin with. It needs Lean, yosys with ABC, and a clone of [the tile's repository](https://github.com/jyh/tt-neural-dataflow-fabric), and before the script three things, all of
them in the job `chip`: `lake build SaltWorks.Silicon.Refine.Emit`; a file `saltbuild.sh` of two lines in the folder that holds your clone of this repository, by which the script calls Lean; and two
variables, `TTDIR` for the clone of the tile and `OUT` for a folder that the script may write to.
