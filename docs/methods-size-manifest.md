# METHODS SIZE MANIFEST — the "verified compiler" row

**This manifest DEFINES the "verified compiler" size row.** Born 2026-08-14 at the
Captain's cleanup ruling. The historical figure **5,067 lines / 13 files was not
reproducible**: the 13-file list was recorded nowhere, no canonical reading of the
compiler neighborhood produces it (named-modules gives 10 files / 5,189; adding the
certificate file gives 11 / 5,510; the true import closure gives 39 / 24,338), and
about 37 trillion sets of 13 Lean files sum to 5,067 (corrected 2026-12-21 from "145") — the
pair identifies nothing. From this date forward the row is derived from THIS file
list and never re-derived from prose.

**Status: PRE-FREEZE.** Extracted at saltworks HEAD
**a7935bedefe756e7e84b4b78874bfd377a046385** (branch master). HEAD advanced to
**bcf6453d071791effe89cc850f632b7bf3a5db36** during the extraction sitting with
ZERO diff to the 11 listed files (`git diff --stat a7935be..bcf6453 -- <list>` →
empty), so every number holds at both shas. Every number below re-runs at THE
ratified freeze sha in one sitting; this manifest fixes the LIST, the freeze
re-extraction fixes the numbers of record.

## The normative rule

The row counts `SaltWorks/Certs/Compiler.lean` (the compiler's comprehensibility
certificate) plus the import closure that elaborates it — the emitter, the scheme
consumers, and the compiler's IR/spec modules — truncated at exactly two named
boundaries:

1. `SaltWorks/Stack/Program.lean` (9,318 lines) — imported by `StraightLine.lean`
   but EXCLUDED: it is the application row's file (this line said "executive+app
   stack" until 2026-12-21: see the last section); counting it here would
   double-count across rows (the overlap hazard named in the 8/14 size-table audit).
2. `SaltWorks/Tactic/AuditAxioms.lean` — imported by `ISA.lean` but EXCLUDED:
   corpus-wide audit-gate infrastructure, belonging to no size row.

Derivation (every import edge read at the bytes, 8/14):
`Certs/Compiler → WhileSim → WhileScheme → IteScheme → BlockCalc → CompileS →
CompileE → {RegMap, TinyRustN0, StraightLine}`, and `RegMap → ISA`. The closure is
exhaustive: `TinyRustN0` imports nothing; the only other edges are the two boundary
exits above.

## The normative file list (11 files)

| File | Lines @ a7935be |
|---|---|
| SaltWorks/Certs/Compiler.lean | 321 |
| SaltWorks/HDL/CompileE.lean | 1,035 |
| SaltWorks/HDL/CompileS.lean | 848 |
| SaltWorks/HDL/WhileSim.lean | 315 |
| SaltWorks/HDL/WhileScheme.lean | 498 |
| SaltWorks/HDL/IteScheme.lean | 216 |
| SaltWorks/HDL/BlockCalc.lean | 323 |
| SaltWorks/HDL/RegMap.lean | 67 |
| SaltWorks/HDL/TinyRustN0.lean | 490 |
| SaltWorks/HDL/StraightLine.lean | 181 |
| SaltWorks/HDL/ISA.lean | 1,216 |
| **TOTAL** | **5,510** |

Sub-reading for comparison: the 10 module files without the certificate file total
**5,189** — the "named-modules" candidate of the 8/14 audit. Choosing 11/5,510 vs
10/5,189 as the published row is the Captain's ruling; this manifest records BOTH
sums from the SAME list so either choice is one deletion, not a re-derivation.

## The exact commands

```sh
cd saltworks
git rev-parse HEAD    # a7935bedefe756e7e84b4b78874bfd377a046385 at extraction
wc -l SaltWorks/Certs/Compiler.lean \
      SaltWorks/HDL/CompileE.lean SaltWorks/HDL/CompileS.lean \
      SaltWorks/HDL/WhileSim.lean SaltWorks/HDL/WhileScheme.lean \
      SaltWorks/HDL/IteScheme.lean SaltWorks/HDL/BlockCalc.lean \
      SaltWorks/HDL/RegMap.lean SaltWorks/HDL/TinyRustN0.lean \
      SaltWorks/HDL/StraightLine.lean SaltWorks/HDL/ISA.lean
# total 5,510; import edges verified with: grep -F "import " <each file>
```

## On 5,067 / 13

No 13-file reading reproduces it and none was forced. The compiler neighborhood
enumerated above has 11 files totaling 5,510 — already ABOVE 5,067 — so no
extension of the normative list to 13 files can sum to 5,067, and no principled
13-file subset of it exists (a subset of 13 would exceed the list's size). The
8/14 size-table audit printed 145 such subsets of the wider corpus and recorded no universe
or command; the recount at the foot of this file gives 36,883,243,374,452 — the
pair identifies nothing. The figure is retired as NOT INDEPENDENTLY REPRODUCIBLE
AS PRINTED; this manifest replaces it.

## The recount of 2026-12-21

The number of 13-file subsets that sum to 5,067, over the 123 Lean files of `c63e695`
(the public name of `a7935be`; `docs/ledger-tools/flip-sha-map-0816.tsv`):

```sh
python3 - <<'PY'
import subprocess
g = lambda *a: subprocess.run(["git", *a], capture_output=True, check=True).stdout
fs = [f for f in g("ls-tree", "-r", "--name-only", "c63e695").decode().split("\n") if f.endswith(".lean")]
dp = [[0] * 5068 for _ in range(14)]; dp[0][0] = 1
for f in fs:
    x = g("show", "c63e695:" + f).count(b"\n")
    for k in range(13, 0, -1):
        for s in range(5067, x - 1, -1): dp[k][s] += dp[k - 1][s - x]
print(len(fs), dp[13][5067])   # 123 36883243374452
PY
```

## The other Lean rows, recounted 2026-12-21

The size table of arXiv:2608.21356 (versions 1 and 2) has three more Lean rows. Each is
one directory at `3602d5f` (2026-08-12), and each count reproduces to the line. Two of
them have a wrong name:

| Row as printed | Lines | What the lines are |
|---|---|---|
| Verified executive + application stack | 11,001 | `SaltWorks/Stack/`, 5 files: the sorting program, its specification and its proofs, and gate-level proofs about processor circuit blocks designed in Lean (adder, PC, ALU select, register read and write, decoder, immediates). The second part is `Program.lean` lines 3310 to 8947, about half of the row. **No file there is about the executive.** |
| Silicon flow: importer, equivalence, cell models | 4,251 | `SaltWorks/Silicon/`, 20 files. 1,765 of the lines, the 7 files of `Imported/`, are generated netlists. **The importer is not in the count:** it is Python (`SaltWorks/Silicon/Importer/`). |
| Certificates (systems side) | 1,884 | `SaltWorks/Certs/`, 6 files; one, `Compiler.lean` (321 lines), is also in the compiler row, and `Executive.lean` (320 lines) is in this row only |

The executive is `SaltWorks/HDL/ExecutiveX0.lean`, `ExecutiveX1.lean` and
`ExecutiveX2.lean`: 711 lines at the same commit. The compiler's list above gives 5,493
lines there (5,510 at `c63e695`, two days later).

The table's Verilog row, "Agent-written RTL", has the right count and the wrong name: see
the addendum of `docs/silicon-figure3-verilog-split-0812.md`.

```sh
c=3602d5f
count() { git ls-tree -r --name-only $c -- "$@" | grep '\.lean$' | while read f; do git show $c:$f; done | wc -l; }
count SaltWorks/Stack      # 11001
count SaltWorks/Silicon    # 4251
count SaltWorks/Silicon/Imported    # 1765
count SaltWorks/Certs      # 1884
count SaltWorks/HDL/ExecutiveX0.lean SaltWorks/HDL/ExecutiveX1.lean SaltWorks/HDL/ExecutiveX2.lean   # 711
count SaltWorks/Certs/Compiler.lean SaltWorks/HDL/{CompileE,CompileS,WhileSim,WhileScheme,IteScheme,BlockCalc,RegMap,TinyRustN0,StraightLine,ISA}.lean   # 5493
```
