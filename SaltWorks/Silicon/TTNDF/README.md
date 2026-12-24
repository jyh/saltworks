# NDF — a bit-serial neural dataflow fabric (TinyTapeout, ttsky26c)

MAC cells on a self-routing banyan switch, with a small byte-phase processor beside
them sharing the same 24 pins. Six-by-two tiles.

**Each MAC cell is generated from a Lean model, `scellSeq`, whose signed accumulation
is proved in the Lean kernel** (github.com/jyh/saltworks at `52fe75d`,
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
The signed accumulation is proved for the drive schedule
the design specifies. **The sequencer that produces that schedule, the pin wrapper
and the fabric glue are agent-written RTL: none of the three proofs of the cell covers them, and
the tile's miter compares them with the netlist, not with a specification.**

> **📌 2026-12-23, after submission.** The sentence above on the drive schedule is too strong. The proof of the accumulation covers one product with
> the weight already in its register, and the schedule includes the loading. On the submitted chip the loading is wrong: of the int8 weights only 0
> and −1 load as sent. See
> [`docs/ERRATUM-ndf-mac-weights-2026-12-23.md`](../../../docs/ERRATUM-ndf-mac-weights-2026-12-23.md).

The datasheet is `docs/info.md`. The pin map, tile count and source list are in
`info.yaml`.

> **📌 2026-12-01, after submission.** The sections below describe this staging
> directory before the design was submitted, and two of their statements are no longer
> true: `test/` exists here (since 2026-08-18), and the design this directory stages
> was submitted to TTSKY26c from `jyh/tt-neural-dataflow-fabric@01e19f7` on 2026-09-07. That repository's README now states the submitted status (its commit
> `7546ea311d`). `assemble.sh` copies this file into the target tree as `README.md`, so
> assembling into that repository again would replace its README with this one. The
> sections are kept as written, as the record of the staging.

## ⛔ THIS IS NOT A SUBMITTABLE TREE YET, AND THE TOOLING SAYS SO RATHER THAN THIS FILE

`assemble.sh` **exits 3** and names what is missing. That is deliberate: an
incomplete tree must not exit 0, because a caller that reads only the exit code
would otherwise ship it.

```
present   info.yaml · src/config.json · docs/info.md · README.md · assemble.sh
missing   test/   — a cocotb bench (see below: blocked, not merely unwritten)
derived   src/*.v — copied from SaltWorks/Silicon/RTL/ by assemble.sh, never
                    committed here
```

**Why the RTL is derived and not checked in:** it lives in one place,
`SaltWorks/Silicon/RTL/`, because that is the source `Flow/synth.sh` reads; the
equivalence checks read what synthesis produced (the SAT check above, and the Lean
imports of synth's netlists under `Silicon/Imported`), never a copy of the RTL.
A second committed copy is a copy a human maintains, and a copy a human maintains drifts.

**Why the bench is blocked rather than lazy:** a testbench binds `PROJECT_SOURCES`,
which must agree with `source_files`, which follows `top_module` — and which top
ships is not yet ruled. A bench written against the wrong top is wasted twice.

## Building the submission tree

```sh
./assemble.sh <target-dir>     # refuses first, copies second
```

It runs `docs/silicon-tools/manifest_check.sh` and **consumes its exit status**: if
`source_files` is not exactly the transitive closure of `top_module`, nothing is
copied. That gate exists because `info.yaml` said in its own comments that *nothing*
checked this agreement — and a comment saying nothing checks this is a defect report
addressed to nobody. It is checked now.

`.github/workflows/`, `.devcontainer/`, `.vscode/` and `LICENSE` come from
TinyTapeout's template repo verbatim and must not be hand-written: create the repo
**from** the template, then run `assemble.sh` over it.

## Layout receipts

There are none yet, and none will be produced locally. `Flow/synth.sh` pins PDK
revision `c6d73a35…`; TinyTapeout hardens against `8afc8346…`. Those two revisions
are byte-identical in `lib/` and `verilog/` — so **cell areas, and therefore the
synthesis numbers, do not depend on the choice** — but they differ in all 893
`sky130_fd_sc_hd` files under `mag/`, `maglef/`, `gds/` and `spice/`, which is
exactly what DRC and LVS consume. A local run would be a receipt for something that
is not what ships. The venue is TinyTapeout's own CI.

Reasoning in full: `docs/silicon-rungzero-layout-venue-0818.md` in the repo root.

## The other submission

`../TT/` is a **different** TinyTapeout project and is untouched by anything here.
This directory exists precisely so that this one never borrows its manifest.
