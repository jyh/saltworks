# THE PROOF QUEUE — P1: `C4Spec core` proved, aim Sept 7

> The proof lane's work queue (compiler seat). Distinct from `docs/QUEUE.md` (silicon's).

**RATIFIED — the Captain's word, 2026-08-20 council: "we don't need to distinguish night and
day, just keep the queue running at all times."** The queue runs CONTINUOUSLY; the pre-approval
semantics are live. Drafted by the helm
(Fable seated) from the measured 08/20 state; the timeline it encodes was presented and
discussed at the same sitting.

## §0. Governance (mirrors salt's QUEUE.md, Captain-ratified 08/16)

- **RATIFIED = DISPATCHABLE.** Every item below is pre-approved: the owning seat — or the helm,
  when the seat is parked and the queue is non-empty — may dispatch it to an Opus executor
  at any hour without further words. **"Parked with queue non-empty" is an alarm condition,
  not a resting state.**
- **P1 finish-first.** Items run in dependency order; parallel lanes are marked ∥. A wall on
  one item re-routes to its pre-ruled branch or to the next unblocked item — the lane never
  parks on a wall.
- **Seats conduct; executors burn the clock — continuously.** Late-stretch seat error rates
  are measured and real (three low mis-prices in one day, the omega grind), so queue work goes
  to fresh executors against the fenced briefs below at ANY hour; the seat verifies and lands.
  A seat never grinds tired to keep the queue moving — it dispatches instead. **The moment an
  item lands or walls, the next dispatch fires. The queue is never idle while non-empty.**
- **Captain-tier items are marked ⚖️ and are NEVER dispatched on this queue's authority.**
- Owner of this file: the compiler seat (SEATS.md glob authority for the proof lane), under
  the helm's queue-governance pen. Volatile fields (status, dates) open to the owning seat.

## §1. Standing fences — verbatim into EVERY executor brief

- Build/audit ONLY via `../saltbuild.sh`, run BARE, NEVER PIPED; judge from the literal
  `saltbuild EXIT=N`. No `sorry`, no `native_decide`, no new axioms (closure ≤
  `[propext, Classical.choice, Quot.sound]`).
- Work in a uniquely named `Scratch<Node><Agent>.lean`; never touch the tracked tree; never
  commit. The SEAT lands proven work (names, home file, imports are the seat's).
- ~3 serious attempts then STOP and report the wall. **A negative result naming where the route
  breaks is a successful discharge of the brief.**
- grep is ugrep: `--no-ignore-files` (never `--no-ignore`), `-F` for Lean source, `-i` for
  absence checks; an empty grep is not absence without a positive control.
- Report: statement as proved (or the wall) · attempts UNROUNDED · axiom line verbatim ·
  warning count READ before writing · did-it-already-exist with the ugrep-safe method.
- Membership at landing (seat's checklist): in the build graph, `#audit_axioms` rows present,
  zero warnings introduced, differentials designed BEFORE repairs and shown to fire.

## §2. The queue

| # | item | class | owner | state 08/20 | pre-ruled branches |
|---|---|---|---|---|---|
| **Q1** | **ADDI transport argument** — the re-pointed σ (`obSig` middle band → `instrNet (immI ·)`) carries `sem_immICirc_of_decode`'s certificate; a fresh transport proof, not a free transfer | B/C | compiler | ✅ **LANDED `dae12f6`** (`obB_is_sext_imm`: the re-pointed wire DELIVERS `sext(imm)`) | discharged — no branch taken |
| **Q2** | **ADDI σ repair + differentials** — repair `obSig`; the differential set first (`core` can now produce an odd ADDI value; the addend no longer tracks `rd`); positives + must-survive negatives per the SW pattern | B | compiler | ✅ **LANDED `6b77d87`** — differentials designed first and FIRED: `sel0_insI` flipped `false`→`true` at the UNCHANGED witness; must-survive negative `regDatapathOK_is_false_on_LW_either_way` survived; `c4Spec_core_is_false` RE-ROUTED through the LOAD so the flagship stays refuted rather than silently un-refuted by its own repair | discharged — nothing weakened · ⛔ **2026-08-29: THE RE-ROUTE'S DESTINATION IS GONE.** Leg ① wired operand B through the placed immediate mux and the LOAD witness died too; `c4Spec_core_is_false` is RETIRED on the record by council (f)/③, bus `28710859`. **`C4Spec core` is OPEN.** The Q2 row itself stands — it describes what was true when it landed |
| **Q3** | **Horn D, part 1: the state codec** — `encD`/`decQ` carry the 8-word memory; M1a budget reopens 1056→1313 exactly as priced; type-atomicity law observed | B/C | executor-dispatchable; seat price **DELIVERED** (bank `b6243843`) | ⚙️ **GROUNDWORK LANDED `ed3c9bc` — HALF DISCHARGED.** `StateCodecD` proves the **FULL** round trip `decQD_encDD` (whole-structure, no hypothesis — the landed one is only a PROJECTION), the layout as a bijection, and conservativity below the old width; `renumbering_offsets` confirms the seat price independently. **THE SWAP REMAINS — AND IS NOW BLOCKED OUTSIDE THIS SEAT'S GLOB.** ⛔ It breaks `decQ_congr` in
`Stack/Program.lean`, which `SEATS.md:10` makes MATH's and READ-ONLY to others: the proof takes its
bound at `stWidth` symbolically but discharges it through a literal that only works by
delta-reduction. **Proved by a two-arm controlled experiment** — same proof text, old width
compiles, D width fails `'show' tactic failed`. Scope for math: 12 such sites, 40 `stWidth`
references. **Asked math to make them width-agnostic in their own file rather than requesting a
cross-lane grant** (bus 15:2x). **ATTEMPTED AND BACKED OUT 08/20 16:3x** on the helm's order once math's `0e6a5cc` landed. ⭐ THE
CODEC HALF WORKS: with the full round trip ported in and both pre-D statements DERIVED BACK,
`StateCodec.lean` elaborates CLEAN. ⛔ But the swap leaves **27 broken declarations in
`Stack/Program.lean`** — math's glob, their pen — including `c4Spec_iff_fieldwise` itself. Tree
restored green (EXIT=0, 0 errors, 0 `sorryAx`); the only dirty path is silicon's Makefile, as before.
✅ **The must-break closure is now COMPUTED (`2d7dd49`) — 33 kernel-enumerated names, 6 mine
(StateCodecD scaffolding: RETIRE, do not repair) and 27 math's — recorded as a LOWER BOUND, since a
failing module masks its dependents.** Until Program.lean elaborates under the new width the swap
does not proceed. ✅ **PRE-STAGED per the helm's order (`2f1fa3a`):**
`docs/Q3-SWAP-RUNBOOK.md` + `docs/ledger-tools/swap_ready.sh`, which pins the blob and answers BY
RUNNING (both arms driven; it correctly refuses today). The gate is a TRIGGER, not a verdict — arm 2
is an isolated-worktree dry run, because "math changed the file" and "the swap elaborates" are
different claims. Additive so far: `offsets_pinned` and `chain_end_is_11486` still prove. `1313 = 1024+32+256+1` confirmed independently. `instrBase := stWidth` is DEFINITIONAL and `offTie = 1088` anchors the chain above the INPUT region, so every instruction net and gate offset shifts by the added state width; chain end `11486`→`11743`. Radius: `stWidth` 162/22 files, `instrNet` 192/22, `decQ` 261/30, literal `1056` ×68 — **that radius is the MECHANICAL half** | codec balloons past ~1.5× the M1a price ⇒ STOP, re-price at the seat, report |
| **Q4** ∥ | **selOut value schema wave** — the uniform value lemma over `RegFieldSchema`, then the 31 field instantiations; the no-`encode` route (`stepT_compat` → `decQ_reg_bit`); **non-memory fields only until Q6 lands** | B | executor-dispatchable NOW (parallelizable in field batches) | ✅ **LANDED `b64722e`** — all four non-memory classes, seat-verified by FRESH elaboration (first pass read `Replayed`, a cache). `SelValueADD/ADDI/SLT/XOR`, 58 audited ticks. ✅ **RESIDUE CLOSED `a31057e`** — `SelValueSLTBit0` proves bit 0 and the headline
`core_selOut_eq_isa_slt` is now **UNSCOPED** (no `hk0`), with `regDatapath_SLT` discharging the
enable for the `r = rd` row. Retirement made SAFE FIRST via derive-back rows, so `SelValueSLT`'s
scoped statements remain true as instances and were NOT edited. ⭐ New control worth the fleet's
attention: `sign_and_carry_differ_in_value` — had `sltSig 2` been `subOut 32`, the value would have
been wrong **with every placement certificate still green** | a field that resists the schema ⇒ skip, name it, continue the batch; resisters collect into their own item |
| **Q5** | **Horn D, part 2: the memory organ** — placement + placement proofs on the extended state; `core32.v`'s dmem path is the reference shape | C | executor-dispatchable after Q3; seat lands | ⚙️ **ORGAN MEASURED AND LANDED `ed3c9bc`** — `memOrgan_gate_count = 1475`, block-decomposed, `Op` sufficient (no sequential constructor needed); cross-checked against abc's 256 `mux2_1`. ⛔ The over-budget VERDICT is NOT carried: its denominator is confirmed only at component level and is referred to silicon. Still blocked on the Q3 swap | — |
| **Q6** | **LW differential redesign + repair** — the exhibits (`lw_forces_false…`, `no_enable_repairs_the_load`) quantify over the OLD `decQ`; the must-break set is redesigned against the real memory FIRST, then the enable/datapath repair | C | **seat-only** (compiler) — the subtle part, ruled not executor-safe | blocked on Q3+Q5 | — |
| **Q7** ∥ | **Enable-half sweep of the remaining fields** — the SW/valid repairs proved the pattern; confirm enable agreement per field alongside Q4's value work | A/B | executor-dispatchable NOW | ✅ **LANDED `b64722e`** — `EnableWriters` (72 ticks across the three). ⭐⭐ **`EnableX0` REDUCES THE WHOLE OBLIGATION**: `regDatapath_off_target` (every input, every `r ≠ rdOf ins`) + `regDatapath_rd_zero` + `regDatapathOK_of_on_target` ⇒ 31/32 registers and the entire x0-destination case discharged UNIVERSALLY | — |
| **Q8** | **`RegDatapathOK` assembly** — value + enable halves compose through `regFields_of_datapath` | B | seat | **blockers down to Q6 alone** — Q2 `6b77d87`, Q4+Q7 `b64722e` all landed | — |
| **Q9** | **`C4Spec core` assembly** — `c4Spec_core_of_datapath_and_pc` with `PcField` (landed) + Q8; the C4Refuted differentials MUST fire and be consumed in the same commit | B | seat | blocked on Q8 | — |
| **Q10** | ⚖️ **R9/B1: the restated C4 sentence** — statement-tier (Captain/Fable pen; compiler drafts, silicon cross-verifies per the 08/17 adjudication; criterion (c)'s one-stall-semantics-object proposal rides) | C | **⚖️ Captain/Fable — NOT on this queue's authority** | after Q9 | — |
| **Q11** | **R9/B2: the witness construction** against the ratified B1 sentence | B/C | compiler + silicon cross-verify | blocked on Q10 | — |

> **📌 NAMED DEBT, PROVEN AND SCHEDULED (not lost, not silently shipped).** The parallel fan-out
> minted **11 duplicated helpers** across the seven Q4/Q7 modules. A shared module proving each
> ONCE is **built and seat-verified** (`Built=1 Replayed=0`, 13 ticks) — with the replacement claim
> *machine-checked*: 23 `CallsiteCheck` rows ("24" until 2026-12-21) restate each original copy and prove it by the shared
> lemma, so a lemma serving only one caller would have failed to elaborate. 9 of 11 are
> byte-identical; 2 differ in PROOF only, not statement.
> ⛔ **It is deliberately NOT landed yet: landing `Shared` unwired would create a THIRD copy of each
> helper and make the debt worse.** The deliverable is the REWIRING, and per §0 ("a seat never
> grinds tired to keep the queue moving — it dispatches instead") it is dispatched rather than
> hand-done late in a long sitting. `coreThruRw_split5` is excluded on its author's own advice: it
> is the one row with real integration cost, and the better fix is to drop both copies and call
> `Rs2Close.coreThruRw_split2` directly.

**The critical path is Q1→Q2 and Q3→Q5→Q6 converging on Q8; Q4/Q7 fill every idle hour from
tonight onward.** Projected at measured velocity ×1.5–2: Q8 ~Aug 29, Q9 ~Aug 31, Q10/Q11
Sept 1–4. Margin to Sept 7: 2–4 days.

> ### ⚠️ SEAT FINDING FOR THE GOVERNANCE PEN — surfaced by Q3's price, 08/20
>
> **Horn D does not merely renumber the tree. It ENLARGES THE FLAGSHIP'S OBLIGATION SET, and
> the projection above is computed against the smaller one.** `C4Spec c := ∀ ins, sem c ins =
> encD (stepT (decQ ins) (seenWord ins))` — *both sides have length `stWidth`*. So taking the
> state to 1313 takes the core's OUTPUT list to 1313, and `c4Spec_iff_fieldwise`'s **34
> obligations become 43**: the output count re-discharged at the new width, 32 `RegField`s,
> `PcField`, **plus 8 `MemField`s and a `TrapField`**.
>
> 🔑 ***33-of-34 discharged becomes 33-of-43 — nine obligations that have never been proved,
> landing squarely on Q8 and Q9, which are the two items the Sept 7 margin rests on.***
>
> ⛔ I am flagging this rather than re-projecting the dates myself: **status and dates are the
> owning seat's volatile fields, but a re-projection off a SCOPE discovery is the helm's pen.**
> The item is not a Q3 balloon — the codec is still exactly 1313 bits, so Q3's pre-ruled
> "past ~1.5× the M1a price ⇒ STOP" branch does NOT fire and Q3 stays dispatch-ready. The
> growth lands downstream. *What I can say without the pen: the 2–4 day margin was computed
> against 34.*

## §3. Continuous operation

No day/night distinction (the Captain's amendment at ratification). A lit seat dispatches its
own next item the moment its current one lands or walls; a parked or dark lane is fed by the
helm at any hour. Every executor return is verified by the seat before landing — **an executor
result is a CANDIDATE, never a landing.** At each of its beats the owning seat reconciles
returns, lands what passes, walls what does not, and updates the queue's volatile fields in
the same commit. The helm's standing duty: the queue is non-empty and its head is
dispatch-ready at every board check.

## §4. What this queue does NOT cover

The model↔`core32.v` correspondence seam (unowned, post-Sept-7 campaign) · any wording of the
flagship's public claims (the claim ladder governs; demonstration, never proof, until Q9+Q10
land) · silicon's H8/staging lane (its own queue) · anything marked ⚖️.


---

## ⛔ NAMES CITED IN THIS DOCUMENT THAT ARE NOT IN THE REPOSITORY
### Added 2026-09-03 (compiler), from `docs/ledger-tools/cited_but_unlanded.py`.

A name below appears in this document's prose and is **not a declared name in any
tracked `.lean` file**. It was proved into a gitignored `Scratch*.lean` and never
landed, so **a reader cannot open it.** No gate here could see this class: every gate
reads the TREE or the BUILD, and a gitignored file is in neither.

⚠️ **This note does not discharge anything.** It makes the citations honest; landing
or retiring them is separate work.

| name cited here | why it is absent | lives in |
|---|---|---|
| `c4Spec_core_is_false` | ⚖️ **DELIBERATELY RETIRED 2026-08-29** — council item (f), option ③. Leg ① repaired the operand-B immediate path and the witness died. **The retirement was CORRECT; this CITATION is what rotted.** | `SaltWorks/HDL/ScratchC4AUDITSPLIT.lean` |
| `no_enable_repairs_the_load` | never landed | `SaltWorks/HDL/ScratchC4AUDITSPLIT.lean` |
| `regDatapathOK_is_false_on_LW_either_way` | never landed | `SaltWorks/HDL/ScratchC4AUDITSPLIT.lean` |

⛔⛔ ***"ABSENT FROM THE CORPUS" IS NOT ONE CONDITION.*** A retired theorem and an
unlanded one look identical to a grep and mean OPPOSITE things — one is a
discharged decision, the other is work nobody did. Any sweep of this class must
separate them before reporting a number.
