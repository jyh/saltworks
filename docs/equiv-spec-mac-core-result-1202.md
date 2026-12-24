# equiv_spec on the MAC cell's emitted core: the run a README sentence cites (2026-12-02)

> **📌 2026-12-23.** The checker of this run could end with `ALL 96 OUTPUTS` and exit 0 after its first arm had found a counterexample: the
> second arm's exit code was the only one kept. It also took outputs 0..31 to be the same nets as 64..95 and did not look. The run below is not
> touched by the first fault, for it prints SUCCESS for both arms; the second is a fact about the file that anyone can read in its last lines.
> And it did not ask whether a net has two drivers: with two, the solver finds no state and says SUCCESS. The cured checker refuses such a file, and
> does not refuse this one. All three are cured, [`equiv_spec_test.sh`](ledger-tools/equiv_spec_test.sh) plants such faults, and the cured checker passes the same netlist, with
> an arm for outputs 0..31. The shipped cell has a run of its own now:
> [`run_mac_cell.sh`](../SaltWorks/Silicon/Formal/mac_cell/run_mac_cell.sh). The text below is left as it was.

`SaltWorks/Silicon/TTNDF/README.md` cites `docs/ledger-tools/equiv_spec.sh` for the MAC cell's combinational core. Until this file, no
tracked Markdown recorded a run of it, so a non-author had nothing to read that sentence against. This file is that
record: the inputs by hash, the command, and the tool's output as it printed, unedited. It records a run and its
inputs; it adds no reading of its own beyond the scope section below.

## The run, as printed

Inputs, each pinned by its own bytes:

| input | path | pin |
|---|---|---|
| the emitted core | `SaltWorks/Silicon/RTL/mac_cell_signed.v` | git blob `4411046cf03f2c164d2de2ddb74e47c4ec6d274f` |
| the checker | `docs/ledger-tools/equiv_spec.sh` | git blob `7bd7367ca7750aa3d9920610e0b82e1dacdb365c` |
| the cell library | sky130A `sky130_fd_sc_hd__tt_025C_1v80.lib`, open_pdks `c6d73a35f524070e85faff4a6a9eef49553ebc2b` (the script's `PDK_VER` default) | sha256 `8e78e14442062dba34d414fca6490b2f6b96038d4510d1438ca44fee31487135` |
| the solver | `Yosys 0.68+post (git sha1 c12172fbae8af5e20f6fb52e3d4e92d56ed587b6, Release, AppleClang clang++ 21.0.0.21000101)` | as printed by `yosys -V` |

The command, from the repository root, and its exit code:

```
sh docs/ledger-tools/equiv_spec.sh SaltWorks/Silicon/RTL/mac_cell_signed.v
rc 0
```

Its output:

```
======================================================================
LINK (2) — the EMITTED netlist against the SPEC, exhaustively by SAT
======================================================================
ARTIFACT   SaltWorks/Silicon/RTL/mac_cell_signed.v  (top mac_cell_signed)
ARMS       acc  outs[64..95] = acc + (andWord x w XOR sign) + sign
           wsh  outs[32..63] = {w[30:0], x AND load}
⭐ outs[0..31] NEED NO ARM: they are the SAME NETS as outs[64..95]
   (compiler 19:48, re-verified here: 32/32 identical assigns, o0=o64=n133).
   So the acc arm is literally a proof about the readable outputs too.
SCOPE      the COMBINATIONAL core. A clocked cell does not exist (emitSeq,
           V7+V9), so this is not a statement about a machine on a die.
--- ARM acc ---
  eq_acc     SAT proof finished - no model found: SUCCESS!
             Solving problem with 4120 variables and 10720 clauses..
  ✅ acc EQUIVALENT over ALL inputs
--- ARM wsh ---
  eq_wsh     SAT proof finished - no model found: SUCCESS!
             Solving problem with 57 variables and 62 clauses..
  ✅ wsh EQUIVALENT over ALL inputs
✅ ALL 96 OUTPUTS of the combinational core proved over ALL inputs.
```

The tool's selftest on the same input (each arm's negative control must find a model before the real arm is
believed), and its exit code:

```
sh docs/ledger-tools/equiv_spec.sh --selftest SaltWorks/Silicon/RTL/mac_cell_signed.v
rc 0
```

```
======================================================================
LINK (2) — the EMITTED netlist against the SPEC, exhaustively by SAT
======================================================================
ARTIFACT   SaltWorks/Silicon/RTL/mac_cell_signed.v  (top mac_cell_signed)
ARMS       acc  outs[64..95] = acc + (andWord x w XOR sign) + sign
           wsh  outs[32..63] = {w[30:0], x AND load}
⭐ outs[0..31] NEED NO ARM: they are the SAME NETS as outs[64..95]
   (compiler 19:48, re-verified here: 32/32 identical assigns, o0=o64=n133).
   So the acc arm is literally a proof about the readable outputs too.
SCOPE      the COMBINATIONAL core. A clocked cell does not exist (emitSeq,
           V7+V9), so this is not a statement about a machine on a die.
--- ARM acc ---
  neg_acc    SAT proof finished - model found: FAIL!
             Solving problem with 3803 variables and 9833 clauses..
  ✅ discriminates
  eq_acc     SAT proof finished - no model found: SUCCESS!
             Solving problem with 4120 variables and 10720 clauses..
  ✅ acc EQUIVALENT over ALL inputs
--- ARM wsh ---
  neg_wsh    SAT proof finished - model found: FAIL!
             Solving problem with 52 variables and 49 clauses..
  ✅ discriminates
  eq_wsh     SAT proof finished - no model found: SUCCESS!
             Solving problem with 57 variables and 62 clauses..
  ✅ wsh EQUIVALENT over ALL inputs
✅ ALL 96 OUTPUTS of the combinational core proved over ALL inputs.
```

## Scope, as the tool states it

- The subject is the combinational core in `SaltWorks/Silicon/RTL/mac_cell_signed.v`: 96 outputs, two arms (`acc`, `wsh`), outputs 0..31 being the
  same nets as 64..95.
- It is not the shipped cell. `mac_cell_signed_shell.v` adds clear and enable gating and 64 state flops around this
  core; no SAT run compares that file with a specification (the README says so).
- The sequencer, the pin wrapper and the fabric glue are hand RTL and are outside this run.
- The SCOPE line printed above says a clocked cell does not exist. That text was already stale when this run was
  made: the clocked shell has been emitted since 2026-08-10 (a6e1c30). The checker's text was corrected after this
  run, so a re-run with a later checker prints a different SCOPE line; the verdict lines are the ones to compare.
- A record that cites this section attests that a reader read the sentence against this record. It does not attest
  that the run was right; re-running the command above is how to check that.
