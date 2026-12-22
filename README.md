# SaltWorks

SaltWorks is a demonstration stack from application code to a RISC-V processor
taped out on a community silicon shuttle. A program that sorts eight words
([`SaltWorks/Stack/`](SaltWorks/Stack/)), a compiler and a model of an executive
([`SaltWorks/HDL/`](SaltWorks/HDL/)) are each verified in Lean, separately, within
the scope that the table below gives: the program was not produced by the compiler,
and no executive code was compiled. The processor was not verified before
submission, and the correction below says what that means. No proof passed through
human review, and no RTL was written by a human. The working discipline — the Salt
method — rests on a proof kernel no hallucinated proof can pass: proved results
travel between agents as kernel-checked artifacts, and human attention is meant for
statements, designs, and rulings. Each check names what it covers, from the Lean 4
kernel to SAT-checked equivalence at the silicon boundary; no chain of proof runs
from application to silicon.
We include the accounting: theorem provenance; a token meter, whose counting rules
were written down on the campaign's first morning, after the work that it counts had
begun, and amended by dated addenda; and an error ledger, constituted from the
campaign's append-only logs.

## Correction, 2026-10-05

The RISC-V core on this chip was not verified by the method this repository
describes. Lean proves a 7-instruction model of the core, but no theorem relates
that model to the fabricated design, and no instruction-conformance suite was run
before tapeout. The first conformance run, on 2026-10-04, after submission, found
3 of 31 in-scope instructions failing on the signed-off netlist: SRA, SRAI and LW.

The measurement, with every table reproducible from objects whose hashes
[`docs/ledger-tools/check_fabricated_fixture.sh`](docs/ledger-tools/check_fabricated_fixture.sh)
checks, is
[`docs/silicon-step0-core32-conformance-1004.md`](docs/silicon-step0-core32-conformance-1004.md).
The three defects, their causes and measured software workarounds are in
[`docs/ERRATUM-core32-2026-10-05.md`](docs/ERRATUM-core32-2026-10-05.md).

### Addendum, 2026-10-25

The correction above was true on its date and is kept as written. Since
2026-10-06, after submission, a Lean theorem does relate a model of the core to
the fabricated design. `core32bus_refinesE : RefinesE core32bus`, in
[`SaltWorks/Silicon/Refine/Main.lean`](SaltWorks/Silicon/Refine/Main.lean), is
about `core32bus`, a Lean transcription of the core and its bus adapter at
`jyh/tt-neural-dataflow-fabric@01e19f7`. `RefinesE` says that, for the 31 in-scope
RV32I instructions with `sof` held low, the machine's pins and architectural state
match RV32I with erratum E: SRA and SRAI shift logically, and LW returns the word
of the previous load. Two SAT checks tie the transcription to the fabricated RTL
([`run_link.sh`](SaltWorks/Silicon/Formal/refine_link/run_link.sh)) and that RTL
to the signed-off netlist
([`run_w5.sh`](SaltWorks/Silicon/Formal/refine_w5/run_w5.sh)). They trust yosys's
reading of the Verilog, the model's printer, the cell library and ABC, and neither
reaches the layout. The control `core32bus_not_refinesRV32I` shows that the same
machine does not refine plain RV32I. The scope, the limits and the statement's
non-author read are in
[`docs/silicon-aau-result-1006.md`](docs/silicon-aau-result-1006.md) and
[`docs/silicon-aau-statement-1006.md`](docs/silicon-aau-statement-1006.md). This
is a theorem about the design as fabricated, with its defects; it does not change
the finding above that the core was not verified before tapeout.

## The stack, layer by layer

| Layer | Where | What is proved |
|---|---|---|
| Application | [`SaltWorks/Stack/`](SaltWorks/Stack/) | a program that sorts eight words (held in registers, compared as signed integers, on this repository's model of the instruction set), its specification and its proofs; the theorem that joins a sorting network to the switch's routing theorem ([`Bridge.lean`](SaltWorks/Stack/Bridge.lean)); and gate-level proofs about processor circuit blocks designed in Lean, which are not the processor on the chip |
| Compiler | [`SaltWorks/HDL/`](SaltWorks/HDL/) | the verified compiler from expressions, straight-line code and loops (no conditionals) to the ISA, with the ISA semantics: when a well-typed program that the compiler accepts finishes under the source semantics, the compiled code, started at its first instruction from registers holding the initial values, reaches its end with the register assigned to each variable in scope holding that variable's final value (memory is not covered; [`SaltWorks/Certs/Compiler.lean`](SaltWorks/Certs/Compiler.lean) gives the limits); separately, the circuit DSL with its optimiser proved semantics-preserving (`opt_sem`), whose Verilog printer is untrusted by design and checked downstream by SAT equivalence |
| Executive | [`SaltWorks/HDL/`](SaltWorks/HDL/) | a model of a round-robin executive that runs one instruction of a task at a time; no compiled executive is in this repository. Isolation of register writes, for one step: a task whose program writes only registers in its own set leaves the registers of a disjoint set unchanged (`execStep_frame_disjoint`). Fairness: if the scheduled task always has an instruction to run, every task runs again and again (`fair`). Reads, memory, and isolation between arbitrary tasks over many steps are not covered; [`SaltWorks/Certs/Executive.lean`](SaltWorks/Certs/Executive.lean) gives the limits |
| CPU / silicon | [`SaltWorks/Silicon/`](SaltWorks/Silicon/) | the flow, the netlist importer, and SAT-checked equivalence at the silicon boundary; its proofs cover the MAC cells and, since 2026-10-06, the RISC-V core against RV32I with erratum E (`core32bus_refinesE`; see the addendum above) |
| The switch | [`SaltWorks/Banyan/`](SaltWorks/Banyan/) | the Batcher–banyan self-routing switch, sort-then-route closed end to end |
| Certificates | [`SaltWorks/Certs/`](SaltWorks/Certs/) | the comprehensibility layer: headline theorems restated in primitive vocabulary, the restatement kernel-proved equivalent |

**A note on historical commit ids.** Documents written during the campaign cite
commit ids from the pre-consolidation history; those ids do not resolve in this
repository. The mapping from historical to current ids is
[`docs/ledger-tools/flip-sha-map-0816.tsv`](docs/ledger-tools/flip-sha-map-0816.tsv).
Silicon-lane readers can start at the `silicon-*` documents under
[`docs/`](docs/), which are that lane's working set.

## What is here

- [`SaltWorks/`](SaltWorks/) — a Lean 4 library: the machine-checked artifacts
  of the program (definitions, theorems, and the audit stanzas that certify
  them). `lake build` replays the kernel's check of every module except the two
  generator scripts under `SaltWorks/Silicon/Formal/`, which write Verilog and
  test vectors when run and so build only by name.
- [`docs/`](docs/) — the program's registers and records: preregistrations,
  evidence ledgers, design documents, and seat records, kept as the work
  happened.
- [`tools/`](tools/) — scripts used to build, audit, and maintain the records
  above.

## Building

Requires [elan](https://github.com/leanprover/elan); the toolchain is pinned in
`lean-toolchain`.

    lake build

## The Salt method

<!-- claim-check: not-a-claim: states the method's rule, not a claim about an artifact; the artifacts are cited in the table above -->
The method makes three commitments. The first is a rule, not a report: a claim
counts only once it lands in the kernel, and nothing unverified accumulates into
the record as checked; the correction above says that the processor was not verified.
Whatever the kernel cannot check is checked by structured opposition: designs receive
adversarial refuter passes before execution, landings are witnessed
independently, and measurements travel with the commands that produced them. These
rules were not kept every time: the submitted processor core had no refuter pass and
no registered acceptance criteria.
Human attention is treated as the scarcest resource in the system, meant to be
spent only on statements, designs, and rulings.

**Every objective returns five artifacts:**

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

**Six required invariants** (tool-agnostic — what the method *is*):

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

**Six advisory articles** (the reference configuration this case study ran and
measured):

- **A1** — a single orchestrator agent on the top model class performs the most
  complex design work, passes routine work to executor agents, and owns the
  referee's own infrastructure; audit tooling is never owned by a seat it
  audits.
- **A2** — executor agents are the workhorses — building, verifying, proving,
  refuting — and every task is classified by difficulty and priced before it is
  attempted.
- **A3** — attempts are budgeted small, and an agent that exhausts its budget
  stops and announces its failure rather than grinding on.
- **A4** — every major design phase has an exploration part and an adversarial
  refutation part, iterated until dry, with acceptance criteria pre-registered
  before the artifact exists.
- **A5** — human interaction is periodic and scheduled; this program held a
  daily council with recorded rulings.
- **A6** — every landing is verified by a second agent that did not produce it. <!-- claim-check: not-a-claim: an invariant of the method, not a claim about an artifact -->

## Reading the record

This repository is a record first and a library second. Three kinds of documents
live in `docs/`, and they are read differently:

- **Preregistrations** ([`docs/measurement-preregistration.md`](docs/measurement-preregistration.md)
  and the `*-PREREG-*` files): commitments written before their measurements ran.
  The first of these, which registers the token meter named above and the silence
  ledger, is an exception: it was first committed nine hours after the campaign's window
  had opened, and the salt record that the silence ledger also reads begins on 2026-07-23
  (ADDENDUM 6 of that file). Read these first when evaluating any
  claimed result; the matching scores and retractions sit beside them under the
  same name stem.
- **Evidence ledgers** (`docs/EVIDENCE-*.md`, [`docs/ledger-tools/`](docs/ledger-tools/)): the error
  ledger and measurement records named above, kept append-only, corrections
  landed as corrections rather than edits. Errors are part of the record by
  design.
- **Design documents** (`*-design-*.md`, the `aim-high-*` series): what each
  campaign intended, written before it ran. Provenance travels in the
  library's audit stanzas: every public result is roll-called with its axiom
  audit, and `lake build` replays the certification.

The submission-state snapshot of this repository is preserved as an annotated
tag and a release bundle; the default branch continues past it as the program
continues.

## Provenance

The work in this repository was produced by a human-directed fleet of AI agents
(Claude, by Anthropic), with human direction, review, and rulings throughout, and
the Lean kernel as the final referee for all formal claims. The collaboration
methodology and its numbers of record are described in the paper.

## License

Apache License 2.0 — see `LICENSE`.

