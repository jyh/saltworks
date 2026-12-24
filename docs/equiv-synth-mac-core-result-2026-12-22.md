# equiv_synth on the MAC cell's core: a run of link 4, with its netlists (2026-12-22)

`docs/silicon-tools/equiv_synth.sh` asks whether a synthesised netlist computes what the emitted one computes. It was first run
on 2026-08-09, and until this file the only record of that run was the message of commit `5b2618e`; the netlist it read was never
committed. This file records two new runs, with the netlists they read beside it, so that a reader can repeat them. It does not
recover the August netlist.

## Inputs

| input | path | pin |
|---|---|---|
| the emitted core | `SaltWorks/Silicon/RTL/mac_cell_signed.v` | git blob `4411046cf03f2c164d2de2ddb74e47c4ec6d274f` |
| the checker | `docs/silicon-tools/equiv_synth.sh` | git blob `7b82b0bc01be5e387c9ac20dcc3740c3a9ace6e5` |
| the synthesis script (run 1) | `SaltWorks/Silicon/Flow/synth.sh` | git blob `e5266f6713396a7ed66c6c7abe522e4e6c549812` |
| the cell library | sky130A `sky130_fd_sc_hd__tt_025C_1v80.lib`, open_pdks `c6d73a35f524070e85faff4a6a9eef49553ebc2b` (both scripts' `PDK_VER` default) | sha256 `8e78e14442062dba34d414fca6490b2f6b96038d4510d1438ca44fee31487135` |
| the synthesiser and solver | `Yosys 0.68+post (git sha1 c12172fbae8af5e20f6fb52e3d4e92d56ed587b6, Release, AppleClang clang++ 21.0.0.21000101)` | as printed by `yosys -V` |

*Added 2026-12-23:* the blob is the checker that made the runs below. It passed a netlist with two drivers on one net; the checker in the
tree now refuses one, and its selftest prints one line more. Both runs were repeated with it, with the same counts and the same verdicts.

The core is already mapped to library cells: 225 of them (97 and2_1 · 32 or2_1 · 96 xor2_1).

## Run 1: the core passed through the synthesiser

The committed script, in the mode it has for a source that instantiates library cells. From the repository root:

```
SYNTH_STRUCTURAL=1 bash SaltWorks/Silicon/Flow/synth.sh mac_cell_signed
rc 0
sh docs/silicon-tools/equiv_synth.sh --selftest SaltWorks/Silicon/RTL/mac_cell_signed.v SaltWorks/Silicon/Flow/mac_cell_signed_nl.v mac_cell_signed
rc 0
```

The checker's output, unedited:

```
SELFTEST ✅ one flipped gate -> counterexample found, exit 1. The check DISCRIMINATES.
Solving problem with 6175 variables and 15796 clauses..
SAT proof finished - no model found: SUCCESS!
✅ EQUIVALENT — SaltWorks/Silicon/RTL/mac_cell_signed.v == SaltWorks/Silicon/Flow/mac_cell_signed_nl.v over all inputs (SAT, proof shown above).
```

The netlist is `SaltWorks/Silicon/Flow/mac_cell_signed_nl.v`, sha256 `dfc5cca0ea3bf9219bed565976f203b8c42a48ba61498c634164f137289ef1f9`:
222 cells (95 and2_1 · 31 or2_1 · 96 xor2_1).

**What the synthesiser did here is small.** In this mode it does not look inside the cells. It kept 222 of the 225 instances and removed
three, `g289`, `g290` and `g291`: the carry out of the top bit, which no output reads. The commit message of August gives the
same three counts for LibreLane's netlist (`and2` 97 to 95, `or2` 32 to 31, `xor2` 96 to 96), 63 buffers that this netlist does not
have, and the same size of problem, 6,175 variables and 15,796 clauses.

## Run 2: the core's logic rebuilt by the mapper

Here the library is read with its logic functions, so the cells are opened and the mapper chooses new ones. `$LIB` is the library above.

```
yosys -p "read_liberty -ignore_miss_func $LIB; read_verilog SaltWorks/Silicon/RTL/mac_cell_signed.v; synth -top mac_cell_signed -flatten; abc -liberty $LIB; opt_clean -purge; write_verilog -noattr SaltWorks/Silicon/Flow/mac_cell_signed_remap_nl.v"
rc 0
sh docs/silicon-tools/equiv_synth.sh SaltWorks/Silicon/RTL/mac_cell_signed.v SaltWorks/Silicon/Flow/mac_cell_signed_remap_nl.v mac_cell_signed
rc 0
```

```
Solving problem with 6849 variables and 17524 clauses..
SAT proof finished - no model found: SUCCESS!
✅ EQUIVALENT — SaltWorks/Silicon/RTL/mac_cell_signed.v == SaltWorks/Silicon/Flow/mac_cell_signed_remap_nl.v over all inputs (SAT, proof shown above).
```

The netlist is `SaltWorks/Silicon/Flow/mac_cell_signed_remap_nl.v`, sha256
`bbc695b986555616ce1c82a06d50383296b467ec5a195a624c9a334c4d437e83`: 188 cells
(1 and2_0 · 30 clkinv_1 · 30 maj3_1 · 1 mux2i_1 · 32 nand2_1 · 63 xnor2_1 · 31 xor2_1).

The checker's `--selftest` cannot run on this netlist: it flips an `and2_1`, and there is none. The negative control was made by hand,
by changing the one `and2_0` into an `or2_0`:

```
sed 's/sky130_fd_sc_hd__and2_0 /sky130_fd_sc_hd__or2_0 /' SaltWorks/Silicon/Flow/mac_cell_signed_remap_nl.v > mutant.v
sh docs/silicon-tools/equiv_synth.sh SaltWorks/Silicon/RTL/mac_cell_signed.v mutant.v mac_cell_signed
rc 1
```

```
Solving problem with 6850 variables and 17527 clauses..
SAT proof finished - model found: FAIL!
⛔ NOT EQUIVALENT — synthesis changed the function. Counterexample exists.
```

## Scope

- The subject is the combinational core. The shipped cell, `mac_cell_signed_shell.v`, adds clear and enable gating and 64 state flops around
  this core; neither run reads it.
- Neither netlist came from LibreLane, and neither is on the submitted die. The die's netlist was built from the whole design by the shuttle's flow.
- Both sides are read with the library's own description of each cell, and in run 2 the mapper chose its cells by that description too. So an
  error in the description would show in neither run.
- A miter compares two circuits. It does not say that the emitted core is the design: that is link 2, `docs/equiv-spec-mac-core-result-1202.md`.
