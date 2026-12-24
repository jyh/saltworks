<!--
⚠️ SPLICED UNDER A HEADING THE DATASHEET SUPPLIES. Starts at `##`, never `#` —
`validate.py:check_docs` fails the file otherwise, and the title/author/description
come from info.yaml above this slot.

✅ THE LADDER IS RULED (Captain, 2026-08-18 14:5x): tt_um_saltworks_ndf_c32 ships.
"The processor beside it" was the one ladder-dependent paragraph and it now follows
the ruled top. Everything else describes the fabric/neuron complex, which both
candidate tops carried unchanged.
-->

> **📌 2026-12-23, after submission.** Three statements of this staging copy, among others, are too strong. The proof of the accumulation covers one
> product with the weight already in its register, and not "the drive schedule the design specifies", which includes the loading. The submitted chip
> does not compute the 2-2-1 network: of the int8 weights only 0 and −1 load as sent. And the one frame per result is not the int8 result: it carries
> bits 6 to 13 of the accumulator. See
> [`docs/ERRATUM-ndf-mac-weights-2026-12-23.md`](../../../../docs/ERRATUM-ndf-mac-weights-2026-12-23.md).

> **📌 2026-12-22, after submission.** This is the staging copy of the datasheet, from before the
> design was submitted. The datasheet of the submitted design is `docs/info.md` in
> `jyh/tt-neural-dataflow-fabric`. It is longer, it has the erratum on `SRA`, `SRAI` and `LW`, it
> says how much memory a host can serve (added 2026-12-23), and it describes the cocotb bench, which this copy says does not exist.

## How it works

This is a **bit-serial neural dataflow fabric**: signed multiply-accumulate cells
sitting on a self-routing banyan switch, with a small processor beside them sharing
the same 24 pins.

**The fabric.** An 8-port banyan network moves one bit per cycle. Ports are frozen
by the D6 pin map: **0–3** are the MAC cells, **4** is edge-in, **5** is edge-out,
**6** is a CPU-stub and **7** is spare. A packet is self-routing — its header names
the destination and the switch elements read it as it passes, so nothing central
schedules the traffic.

**The frame.** Time is divided into 14-cycle frames. Cycles 0–5 carry the header as
three `ACT`/address pairs, most-significant bit first; cycles 6–13 carry the
payload. `sof` (on `uio_in[6]`) realigns every counter in the design to frame zero,
so a host that loses sync recovers by pulsing one pin.

**The computation.** A 22-frame timetable drives a **2-2-1 schedule**: three cells
compute two hidden units and one output. Cells 0–2 carry the demo. Cell 3
is instantiated in the RTL so that the array is uniform, but nothing uses its output,
and synthesis removed it: the signed-off netlist holds cells 0–2 only. Each cell accumulates a signed
product bit-serially, with the sign handled on the final cycle of the frame. Three
serialiser organs read the accumulators back out onto the fabric.

**The processor beside it.** *(This paragraph was ladder-dependent and the ladder is
now ruled: the 32-bit plane ships.)* The top carries a **32-bit RV32I-subset core
reaching memory off-chip through a byte-phase bus adapter**. Every transaction is a
whole 4-phase loop: the adapter drives one address byte per cycle on `uo_out`, takes
one returned byte back on `ui_in`, and reports the transaction TYPE on
`uio_out[1:0]` at phase 0 and the PHASE NUMBER at phases 1-3 — so the host learns
what kind of transaction it is in the same sample it uses to stay aligned, at zero
pin cost. A load costs two loops, a store three: address then data.
**The 32-bit plane occupies the same three pin groups the earlier 16-bit core used**
(`ui_in`, `uo_out`, `uio_out[1:0]`), which is why it needed no new pins.
⚠️ *The core advances only when a transaction retires. That enable wire is a marked
validation artifact rather than a ratified design decision, and this datasheet does
not claim otherwise.*

**What is proved and what is not — stated precisely, because the distinction is the
point of the project.** Each MAC cell is generated from a Lean model, `scellSeq`, whose
signed accumulation is proved in the Lean kernel (github.com/jyh/saltworks at `52fe75d`,
`SaltWorks/HDL/MacBridge.lean`, `scellSeq_computes_signed_mac`). The combinational
core that model generates is proved equal to its arithmetic specification over all
inputs by SAT (saltworks'
`docs/ledger-tools/equiv_spec.sh`). **The shipped cell,
`src/mac_cell_signed_shell.v`, adds clear and enable gating and 64 state flops around
that core. The gating is proved on the Lean composition of the shell, `shCore` (saltworks'
`SaltWorks/HDL/ShellRun.lean`), not on that file. Since 2026-12-23, after submission, a SAT run compares that file, its
flip-flops included, with one page of Verilog that says what the cell does (saltworks'
`SaltWorks/Silicon/Formal/mac_cell/run_mac_cell.sh`): from equal states, the same outputs and the same next state.** A separate SAT
miter checks that the whole tile's RTL at `01e19f7`, that file included, equals the
signed-off gate netlist (saltworks'
`SaltWorks/Silicon/Formal/refine_w5/run_w5.sh`).
The signed accumulation is proved
for the drive schedule the design specifies. **The sequencer that produces that
schedule, the pin wrapper, and the fabric glue are agent-written RTL: none of the three proofs of the
cell covers them, and the tile's miter compares them with the netlist, not with a
specification.** A layout of this composition measures area, timing, DRC, LVS and
antenna — it is not a functional demo and not a proof of the whole.

## How to test

**Reset, then frame.** Hold `rst_n` low, release it, then pulse `sof` on
`uio_in[6]`. Every counter in the design returns to frame zero on that pulse — the
sequencer, the fabric and the core's phase counter all read the same net, so they
cannot disagree about where a frame begins.

**Drive an edge.** Present serial data on `uio_in[2]` (`edge_in_dat`) with
`uio_in[3]` as its valid. Results emerge on `uio_out[4]` (`edge_out_dat`) with
`uio_out[7]` (`valid`) marking the cycles that carry them.

**Watch the core.** `uio_out[1:0]` reports the byte-phase; `uo_out` carries the
address byte for that phase. Feeding instruction bytes back on `ui_in` in phase
order walks the core through its loop.

**Clock.** The design is specified at a 55 ns period (18,181,818 Hz). That figure
and `clock_hz` in the manifest are separate fields in separate files and nothing in
either tool checks that they agree — they are kept equal by hand and by review.

⛔ **THERE IS NO COCOTB BENCH IN THIS PROJECT YET, AND THIS SECTION DOES NOT PRETEND
OTHERWISE — but it is no longer BLOCKED, only unwritten.** It was blocked while the
top was unruled: a testbench binds `PROJECT_SOURCES`, which must agree with
`source_files`, which follows `top_module`, so a bench written against the wrong top
is wasted twice. **The ladder is now ruled, so the target is named and the bench is
buildable.** The manifest's source list is machine-checked against the RTL closure by
`docs/silicon-tools/manifest_check.sh`, and `assemble.sh` REFUSES to build a
submission tree while `test/` is missing — so this gap cannot ship unnoticed.

## Known limitation — one result per frame, and it is a design decision not a bug

The serialiser organs have **no shift-enable**: they shift on every load-low cycle.
A 32-bit emission spread across four frames would therefore lose 24 bits into the
header windows. This artifact emits **one int8 frame per result** instead. Full-width
emission needs either a shift-enable port on the serialiser (about +32 selects) or
per-frame reloads; it is priced and owed, and it does not move the area, timing,
DRC, LVS or antenna numbers a layout of this composition produces.

## External hardware

None. The design needs no external hardware: drive the pins directly, or from a
microcontroller if you want to stream frames faster than by hand.
