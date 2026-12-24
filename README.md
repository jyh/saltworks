# SaltWorks

SaltWorks is a demonstration stack from application code to a RISC-V processor
taped out on a community silicon shuttle. A program that sorts eight words
([`SaltWorks/Stack/`](SaltWorks/Stack/)), a compiler and a model of an executive
([`SaltWorks/HDL/`](SaltWorks/HDL/)) are each verified in Lean, separately, within
the scope that the table below gives: the program was not produced by the compiler,
and no executive code was compiled. The chip is a neural dataflow fabric with a small
RISC-V core beside it
([`jyh/tt-neural-dataflow-fabric`](https://github.com/jyh/tt-neural-dataflow-fabric)).
The processor was not verified before
submission, and the neural half does not compute the network that it was built for. The two corrections
below say what that means. No proof passed through human review, and no RTL was written by a human.
Both statements rest on the author's word.
The working discipline — the Salt
method — rests on a proof kernel no hallucinated proof can pass: proved results
travel between agents as kernel-checked artifacts, and human attention is meant for
statements, designs, and rulings. The checks run from a theorem in Lean 4 about the
processor to our tile in the layout of the shuttle chip
([step by step](docs/from-lean-to-the-chip.md)); only the first step is a theorem, and programs
check the others. No chain of proof runs from the application to the chip's processor. The sorting program is proved on another core, one
composed in Lean (`core_sorts_every_input`, in the table below).
We include the accounting: theorem provenance; a token meter, whose window
opened in the evening of 2026-08-05 and whose counting rules were written down about nine
hours later and amended the same morning; and error records. The meter counts the
language-model tokens that the campaign used. The error ledger that
[the paper](https://arxiv.org/abs/2608.21356) counts is the mathematics campaign's
flags log, in the
[salt repository](https://github.com/jyh/salt/blob/main/docs/blueprints/flags.md).
A single error ledger for the whole campaign was begun in this repository and not
finished: it holds [17 seed incidents](docs/ledger-incidents-seed-0812.json) and 388
posts of the agents' message log, classified twice, with
[the two passes agreeing on 110](docs/compiler-doublecode-COMPARE-0813.txt).

## Correction, 2026-10-05

The RISC-V core on this chip was not verified by the method this repository
describes. Lean proves a 7-instruction model of the core, but no theorem relates
that model to the fabricated design, and no instruction-conformance suite was run
before tapeout. The first conformance run, on 2026-10-04, after submission, found
3 of 31 in-scope instructions failing on the signed-off netlist: SRA, SRAI and LW.

The measurement, with every table reproducible from objects whose hashes
[`docs/ledger-tools/check_fabricated_fixture.sh`](docs/ledger-tools/check_fabricated_fixture.sh)
checks (narrowed at the end of this section), is
[`docs/silicon-step0-core32-conformance-1004.md`](docs/silicon-step0-core32-conformance-1004.md).
The three defects, their causes and measured software workarounds are in
[`docs/ERRATUM-core32-2026-10-05.md`](docs/ERRATUM-core32-2026-10-05.md).

### Addendum, 2026-10-25

The correction above is kept as written; the lines added on 2026-12-22 at the
end of this section narrow three points of it.
Since 2026-10-06, after submission, the core is related to RV32I by
a Lean theorem about a transcription of it and by two SAT checks, which tie that
transcription to the design submitted for fabrication.
`core32bus_refinesE : RefinesE core32bus`, in
[`SaltWorks/Silicon/Refine/Main.lean`](SaltWorks/Silicon/Refine/Main.lean), is
about `core32bus`, a Lean transcription of the core and its bus adapter at
`jyh/tt-neural-dataflow-fabric@01e19f7`. `RefinesE` says that, for the 31 in-scope
RV32I instructions, with the frame-realign pin `sof` held low and every load, store,
jump and taken-branch address aligned, the machine's pins and architectural state
match RV32I with erratum E: SRA and SRAI shift logically, and LW returns the word
of the previous load, or zero if there was none since reset. Two SAT checks tie the
transcription to the submitted RTL
([`run_link.sh`](SaltWorks/Silicon/Formal/refine_link/run_link.sh)) and that RTL
to the signed-off netlist
([`run_w5.sh`](SaltWorks/Silicon/Formal/refine_w5/run_w5.sh)). They trust yosys's
reading of the Verilog, the model's printer, the cell library and the SAT solver of ABC,
and neither reaches the layout. Since 2026-12-23 other checks go on from there, through the submitted
layout and the file of the whole shuttle chip, to the cells of its pads. One page has each step, what checks
it and what it believes: [`docs/from-lean-to-the-chip.md`](docs/from-lean-to-the-chip.md). They say
nothing of the fabricated part, and of time only when the chip's pins change, when a host may read them, and whether each signal inside
the tile is at its flip-flop in time. The control `core32bus_not_refinesRV32I` shows that
the same machine does not refine plain RV32I. The scope and the limits are in the first of
these two pages; the second is about the statement, which an AI agent that had not written it read
before the proof:
[`docs/silicon-aau-result-1006.md`](docs/silicon-aau-result-1006.md) and
[`docs/silicon-aau-statement-1006.md`](docs/silicon-aau-statement-1006.md). The
theorem is about the transcription; it speaks of the design as submitted, defects
included, only together with the two SAT checks. None of this changes the finding
above that the core was not verified before tapeout.

Added 2026-12-22. The text of 2026-10-25 was made more exact on that date; git keeps the
earlier one. Three points of the correction of 2026-10-05 need a narrower reading:

- "The fabricated design" is the design submitted for fabrication. The shuttle,
  TTSKY26c, closed on 2026-09-07, and
  [Tiny Tapeout](https://tinytapeout.com/chips/) expects its chips on 2027-03-11
  (read 2026-12-22).
- "A 7-instruction model of the core" is two things. The instruction set modelled in
  Lean has seven instructions. The core composed in Lean is proved to execute the five
  that do not touch memory: its registers and program counter agree with the
  instruction-set model after each cycle (`THE_POSITIVE_HALF`, in
  [`R9BPositiveHalf.lean`](SaltWorks/HDL/R9BPositiveHalf.lean)). Without that
  restriction the same statement is proved false, and the counter-example is an LW
  (`the_scope_is_doing_the_work`, in the same file).
- `check_fabricated_fixture.sh` checks the three vendored source files: the core, its
  bus adapter and the module that joins them. The measured tables are printed by
  [`run_step0.sh`](SaltWorks/Silicon/Sim/conformance/run_step0.sh), which first checks
  the hashes of the core's source file and of the signed-off netlist. It does not judge
  them: it ends with exit code 0 whatever they show, so compare them with the record's.

### Addendum, 2026-12-23: a host that makes up for the core's errors

The three errors stay on the submitted chip. A design beside the chip, the host, can make up for them, and this repository has one,
written after submission: [`rv32i_port.v`](SaltWorks/Silicon/Formal/host_link/rv32i_port.v), which stands between the chip's pins
and a memory. It works out SRA, SRAI and LW itself, and the byte and half-word loads and stores, which the core does not have.

`chip_runs_on_a_ram`, in [`HostPortRam.lean`](SaltWorks/Silicon/Refine/HostPortRam.lean), says what the two do together. Take any
contents of a 4 GiB memory, the program among them, and any registers at reset. Hold the chip's pin `sof` (`uio[6]`) low, and let
the chip and the host leave reset in the same clock. Let the memory take any time for each answer, as long as it answers. Then for
each instruction of the program, from address 0 on, there is a clock at which the program counter, the registers and the memory
are what RV32I says they are after it (the memory with its last store counted, which may still wait for its answer). The program
may use every RV32I instruction but FENCE, ECALL and EBREAK. The theorem follows it up to the first instruction outside that set,
the first word load or store at, or jump or taken branch to, an address that is no multiple of 4, or the first half-word load or
store at an odd address. The specification is in two files: [`Statement.lean`](SaltWorks/Silicon/Refine/Statement.lean) has 31
instructions, and [`BytesSpec.lean`](SaltWorks/Silicon/Refine/BytesSpec.lean) has the six for bytes and half-words.

The theorem is about Lean models of both parts. The two SAT checks named above tie the core's model to the chip's signed-off
netlist. Another, [`link.py`](SaltWorks/Silicon/Formal/host_link/link.py), ties the host's model to `rv32i_port.v`; it runs in the
hosted job Links, and it trusts yosys, the solver ABC and the printer that writes the model out as Verilog. An instruction takes 12 to 52
clocks when the memory gives each answer in one of the first three clocks (`price_le` for one, `chip_clocks` for a run of them, in
[`HostPortClocks.lean`](SaltWorks/Silicon/Refine/HostPortClocks.lean)). Nothing here was measured on a chip or a board, and
nothing above changes: the core was not verified before submission.

## Correction, 2026-12-23: the MAC cells

The neural half of the submitted chip does not compute the 2-2-1 network that its timetable was built for. Of the 256
int8 weights, 0 and −1 load as sent and the others do not, and a result frame carries bits 6 to 13 of the accumulator, or 0 if it is negative, not its low
byte. Under conditions that the erratum gives, the cells can still test the sign of a weighted sum. This was found after submission, in simulation, and it is the same on the
submitted RTL and on the signed-off netlist. No theorem here is contradicted: the one about the cell starts with the
weight in its register, and none is about the sequencer that loads it. Since 2026-12-24 a SAT check
holds that sequencer, wrong loading included, to [one page of Verilog](SaltWorks/Silicon/Formal/sequencer/spec.v). The causes, what a host can still use, and why no check saw it are in
[`docs/ERRATUM-ndf-mac-weights-2026-12-23.md`](docs/ERRATUM-ndf-mac-weights-2026-12-23.md).

## The stack, layer by layer

| Layer | Where | What is proved |
|---|---|---|
| Application | [`SaltWorks/Stack/`](SaltWorks/Stack/) | a program that sorts eight words (held in registers, compared as signed integers, on this repository's model of the instruction set), its specification and its proofs; the theorem that joins a sorting network to the switch's routing theorem ([`Bridge.lean`](SaltWorks/Stack/Bridge.lean)); and gate-level proofs about processor circuit blocks designed in Lean. A whole core composed in Lean is proved to run the program (`core_sorts_every_input`, in [`CoreSortsPinned.lean`](SaltWorks/HDL/CoreSortsPinned.lean)): started at the first instruction with any eight words in registers `x1` to `x8`, and given each instruction by a Lean function that stands in for the program memory, after at most 120 cycles, and from then on, it holds the same words in those registers sorted as signed integers, smallest first. Neither the blocks nor that core is the processor on the chip |
| Compiler | [`SaltWorks/HDL/`](SaltWorks/HDL/) | the verified compiler from expressions, straight-line code and loops (no conditionals) to this repository's model of seven RV32I instructions, with its semantics: when a well-typed program that the compiler accepts finishes under the source semantics, the compiled code, started at its first instruction from registers holding the initial values, reaches its end with the register assigned to each variable in scope holding that variable's final value (memory is not covered; [`SaltWorks/Certs/Compiler.lean`](SaltWorks/Certs/Compiler.lean) gives the limits); separately, the language for circuits, with its one optimisation, which removes gates that no output needs, proved to keep the circuit's meaning (`opt_sem`), whose Verilog printer is untrusted by design; what it printed for the MAC (multiply-accumulate) cell's combinational core is checked by SAT against its arithmetic, written as a formula in Verilog ([record](docs/equiv-spec-mac-core-result-1202.md)) |
| Executive | [`SaltWorks/HDL/`](SaltWorks/HDL/) | a model of a round-robin executive that runs one instruction of a task at a time; no compiled executive is in this repository. Isolation of register writes, for one step: a task whose program writes only registers in its own set leaves the registers of a disjoint set unchanged (`execStep_frame_disjoint`). Fairness: if the scheduled task always has an instruction to run, every task runs again and again (`fair`). Reads, memory, and isolation between arbitrary tasks over many steps are not covered; [`SaltWorks/Certs/Executive.lean`](SaltWorks/Certs/Executive.lean) gives the limits |
| CPU / silicon | [`SaltWorks/Silicon/`](SaltWorks/Silicon/) | the flow and the netlist importer. In Lean: the switch element's gate netlist against its specification, for every state and input (`switch_step_eq`); a model of the twelve-element fabric on 255 traffic patterns (`fabric_routes`); and, since 2026-10-06, the RISC-V core against RV32I with erratum E (`core32bus_refinesE`; see the addendum above). By SAT: the two checks of that addendum, the second of which covers the whole tile; and the chip's MAC cell, its 64 flip-flops included, against [one page of Verilog](SaltWorks/Silicon/Formal/mac_cell/spec.v) that says what it does in a clock ([`run_mac_cell.sh`](SaltWorks/Silicon/Formal/mac_cell/run_mac_cell.sh), from equal states, written after submission); and what feeds the three cells, with the switch fabric, against [another page](SaltWorks/Silicon/Formal/sequencer/spec.v) ([`run_sequencer.sh`](SaltWorks/Silicon/Formal/sequencer/run_sequencer.sh)). From the netlist to the layout and on to the pads of the chip, by other tools: [the steps](docs/from-lean-to-the-chip.md). On the cell's Lean model one signed multiply-accumulate is proved right, in [`MacBridge.lean`](SaltWorks/HDL/MacBridge.lean) (`scellSeq_computes_signed_mac`): with the weight already in its register, the load input off, the sign input on in the last cycle and in no other, and no overflow, the accumulator grows by the weight times the input; the theorem assumes those control inputs and covers no sequencer |
| The switch | [`SaltWorks/Banyan/`](SaltWorks/Banyan/), [`Bridge.lean`](SaltWorks/Stack/Bridge.lean) | the banyan's routing theorem: active inputs on consecutive lines from line 0, with destinations in strictly increasing order, never share a line at any stage, and each reaches its destination (`banyan_selfrouting`). A Batcher sorter in front supplies that order for eight active inputs with distinct destinations (`batcher8_banyan_selfrouting`); [`SeamJoinB.lean`](SaltWorks/HDL/SeamJoinB.lean) proves it for 3-bit destinations with the sorter as a gate-level circuit in Lean, reset once, in the first cycle, and driven with eight active frames of equal length (`composed_switch_of_bnC_driven`). The banyan in these theorems is arithmetic on line numbers, not gates |
| Certificates | [`SaltWorks/Certs/`](SaltWorks/Certs/) | the comprehensibility layer: headline theorems restated in plainer vocabulary, with the restatements proved in Lean. Most are the same proposition as the original; the `DIRECTION` section of each of the five files that [`All.lean`](SaltWorks/Certs/All.lean) describes says how they compare |

**A note on historical commit ids.** Documents written during the campaign cite
commit ids from the pre-consolidation history; those ids do not resolve in this
repository. The mapping from historical to current ids is
[`docs/ledger-tools/flip-sha-map-0816.tsv`](docs/ledger-tools/flip-sha-map-0816.tsv).
Silicon-lane readers can start at the `silicon-*` documents under
[`docs/`](docs/), which are that lane's working set.

## What is here

- [`SaltWorks/`](SaltWorks/) — a Lean 4 library: the machine-checked artifacts
  of the program (definitions, theorems, and the audit stanzas that certify
  them). `SaltWorks/Silicon/` also holds Verilog, synthesis output and test benches.
  `lake build` replays the kernel's check of every module except the three
  generator scripts under `SaltWorks/Silicon/Formal/`, which write Verilog and
  test vectors when run and so build only by name.
- [`docs/`](docs/) — records that the program has published: preregistrations,
  evidence ledgers, design documents, and seat records, kept as the work
  happened.
- [`tools/`](tools/) — the build wrapper, its queue, an environment probe and their
  tests. The scripts that audit and maintain the records are in [`scripts/`](scripts/)
  and in `docs/` (`ledger-tools/`, `hdl-tools/`, `hdl-c2-tools/`, `silicon-tools/`).

## Building

Requires [elan](https://github.com/leanprover/elan); the toolchain is pinned in
`lean-toolchain`. The first command fetches mathlib's prebuilt files; without it,
the second compiles mathlib from source. With them a build of this repository takes 40 to 60
minutes on a GitHub-hosted machine, and single modules need 9 to 15 GB of memory.

    lake exe cache get
    lake build

The check "the Lean tree builds from its sources" ([lean.yml](.github/workflows/lean.yml))
does this on a GitHub-hosted machine for each pull request that changes a Lean file, for
pushes to `master` that do (of several in a row, the last), and once a week. It fails on a
`sorry` (the audit command's own test keeps one on purpose) and on any declaration of this
repository that rests on an axiom beyond Lean's usual three. Once a week it also gives every
compiled declaration of this repository, but for those marked `unsafe` or `partial`, to the
kernel again, with Lean's own `leanchecker`, and fails if one is refused: a module can tell Lean
not to give a declaration to the kernel, and Lean compiles it all the same.
[Its script](scripts/check_lean_build.py) says at the top what it does not see.

## The Salt method

<!-- claim-check: not-a-claim: states the method's rule, not a claim about an artifact; the artifacts are cited in the table above -->
The method makes three commitments. The first is a rule, not a report: a mathematical claim
counts only once it lands in the kernel, and nothing unverified accumulates into
the record as checked; the first correction above says that the processor was not verified.
Whatever the kernel cannot check is checked by structured opposition: designs receive
adversarial refuter passes before execution, landings (results merged
into the record) are checked by a second agent, and measurements travel with the commands that produced them. These
rules were not kept every time: the submitted processor core had no refuter pass and
no registered acceptance criteria, and some landings had no second verifier.
Human attention is treated as the scarcest resource in the system, meant to be
spent only on statements, designs, and rulings.

**Every objective is meant to return five artifacts:**

| Artifact | |
|---|---|
| implementation | *P* |
| specification | *S* |
| correctness proof | ⊢ *P* ∈ *S* |
| adversarial tests | *T(P)* |
| comprehensibility certificates *S′* | ⊢ *S* ⇒ *S′* |

<!-- claim-check: not-a-claim: defines a term of the method; no artifact is claimed -->
The certificates *S′* are easily comprehensible properties that justify the
specification *S*. A common example of such an *S′* is that the tests are
formally proved: ⊢ *S* ⇒ *T(P)*, in other words, the system tests are formally
proved.

**Six required invariants** (tool-agnostic: what the method *is*, as ratified on
2026-08-12; [its definition](https://github.com/jyh/salt/blob/main/docs/SALT-METHOD.md)
has since gained two more):

- **R1** — there are five artifacts (listed above), at every level from project
  design to component design.
- **R2** — no claim is admitted without its checker: the kernel for mathematics,
  the named instrument for measurements, structured opposition for designs.
- **R3** — all design decisions, including human choices, are recorded in an
  append-only ledger whose distinctive content is the errors and retractions,
  amended at their source and recorded as first-class results.
- **R4** — no statement is ever weakened to admit a proof; statement changes are
  design-tier acts, never taken by an executor agent.
- **R5** — a small class of irreversible, outward-facing acts is reserved to
  human hands; the system's job is to reduce each to a prepared click and stop.
- **R6** — conditional objectives are allowed: a statement may name hypotheses it
  does not discharge, provided each is named in the statement itself with a
  declared disposition — *to be discharged* (ledger-owed) or *out of domain* (a
  stated trust boundary with another discipline). A program's final deliverable
  carries no undischarged in-domain hypotheses.

**Six advisory articles** (the reference configuration of this case study, not kept
every time, as said above; A1 and A5 are worded here as this program did them):

- **A1** — a single orchestrator agent on the top model class performs the most
  complex design work, passes routine work to executor agents, and owns the
  referee's own infrastructure, the axiom-audit tactic included, although it also lands
  some of the work that the tactic audits.
- **A2** — executor agents are the workhorses — building, verifying, proving,
  refuting — and every task is classified by difficulty and priced before it is
  attempted.
- **A3** — attempts are budgeted small, and an agent that exhausts its budget
  stops and announces its failure rather than grinding on.
- **A4** — every major design phase has an exploration part and an adversarial
  refutation part, iterated until dry, with acceptance criteria pre-registered
  before the artifact exists.
- **A5** — human interaction is periodic and scheduled; this program held a
  council with recorded rulings, 20 sittings in the 37 days to 2026-08-11 that the paper
  measures, by the campaign's private registers.
- **A6** — every landing is verified by a second agent that did not produce it. <!-- claim-check: not-a-claim: an invariant of the method, not a claim about an artifact -->

## Reading the record

This repository is a record first and a library second. Three kinds of documents
live in `docs/`, and they are read differently:

- **Preregistrations** ([`docs/measurement-preregistration.md`](docs/measurement-preregistration.md)
  and the files with `PREREG` or `prereg` in their names): commitments written before their
  measurements ran.
  The first of these, which registers the token meter named above and the silence
  ledger (how long the agents ran between human inputs), is an exception: it was first
  committed nine hours after the meter's window had opened, and the salt
  repository's record, which the silence ledger also reads, begins on 2026-07-23
  (ADDENDUM 6 of that file). Read these first when evaluating any
  claimed result; scores and retractions, where they exist, are usually in the same
  file or beside it.
- **Evidence ledgers** (`docs/EVIDENCE-*.md`, [`docs/ledger-tools/`](docs/ledger-tools/)): the
  campaign's measurement records, the token meter's among them, and the tools that make
  them. Generated tables are replaced in place, and many corrections are dated in the
  text; git keeps the earlier versions. Errors are part of the record by
  design.
- **Design documents** (`*-design-*.md`, the `aim-high-*` series): what each
  campaign intended, written before it ran. Provenance travels in the
  library's audit stanzas: the headline results are roll-called with an axiom
  audit, and `lake build` replays the certification.

Two annotated tags keep this repository as two paper submissions cite it:
`nature-2026-08` and `tacas27-submission`. The default branch continues past them as
the program continues.

## Provenance

The work in this repository was produced by a human-directed fleet of AI agents
(Claude, by Anthropic), with human direction and rulings throughout, and
the Lean kernel as the final referee for every result in Lean. The collaboration
methodology and its numbers of record are described in the paper,
[AI with Authority, from Application to Silicon](https://arxiv.org/abs/2608.21356).
Its version 2 is dated 2026-08-25, before the chip's final submission on 2026-09-07
and before the corrections above. Where it and this page differ, this page is the later.

The chip was made with other people's tools too. [Tiny Tapeout](https://tinytapeout.com)'s GitHub action made the
submitted layout with [LibreLane](https://github.com/librelane/librelane) 3.0.5, which ran Yosys for synthesis,
OpenROAD for placement and routing, and Magic to write the layout file, on SkyWater's open 130 nm process, sky130A, as
[open_pdks](https://github.com/fossi-foundation/open-pdks) packages it (version `8afc8346a57f`). The checks
here run on other people's work as well, among it: Lean 4, which brings CaDiCaL, and mathlib; Yosys and ABC for the
SAT runs; SymbiYosys and riscv-formal for the submitted core; Icarus Verilog and riscv-tests for simulation; Spike and the
Sail RISC-V model, held against the Lean model of the instructions; Magic, Netgen and KLayout for the layout.

## License

Apache License 2.0 — see `LICENSE`.

