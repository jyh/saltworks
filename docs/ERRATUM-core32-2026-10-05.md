# ERRATUM — the fabricated RISC-V core (`core32`), 2026-10-05

**Corrected on 2026-12-22.** If you have used the `LW` workaround from an earlier copy: no store to
the loaded address may stand between the two `LW`s, and there is now a form for `rd = rs1`. Every
change is listed [at the end](#changes-of-2026-12-22).

**Added 2026-12-23, later than the rest:** no instruction that writes `rs1` or reads `rd` may stand between
the two `LW`s either, and no jump may enter between them or at the second.

**Part:** `tt_um_saltworks_ndf_c32` on the Tiny Tapeout shuttle TTSKY26c. The erratum was written
for the chip's own datasheet (`docs/info.md` in
[`jyh/tt-neural-dataflow-fabric`](https://github.com/jyh/tt-neural-dataflow-fabric)), and Tiny
Tapeout's repository for the shuttle has carried it since 2026-11-13. On 2026-12-22 both still had
the text of 2026-10-05, without the corrections made here.

*Added after submission. It describes the fabricated design (commit `01e19f7`, the shuttle
slot's `commit_id`) and changes nothing in it.*

**The RISC-V core on this chip was not verified by the method the SaltWorks project describes.**
Lean proves a 7-instruction model of the core, but no theorem relates that model to the
fabricated design, and no instruction-conformance suite was run before tapeout. The first
conformance run, on 2026-10-04, after submission, found **3 of 31 in-scope instructions failing
on the signed-off netlist: SRA, SRAI and LW.** The other 28 conform, with the frame-realign pin
`sof` held low and every load, store, jump and taken-branch address a multiple of 4 (the core has
no traps). Of these, 26 pass their own tests in the standard `riscv-tests` suite (`rv32ui`), and
`LUI` and `SW` fail theirs only through an `SRAI` and an `LW` inside the test, passing once the
shifts and the load path alone are corrected. The fabricated RTL and the signed-off gate-level
netlist gave the same result after the same number of cycles on each of the 32 scored tests.

*In scope* means RV32I without the sub-word loads and stores (`LB LBU LH LHU SB SH`, outside
this core's word-only bus by design) and without `FENCE`, `ECALL`, `EBREAK` and the CSR
instructions, which this core does not implement. Code for this chip must not use any of them.

| instruction | what the chip does | cause, in the fabricated source |
|---|---|---|
| `SRA` | shifts in **zeros** (a logical shift): `-16 >> 2` gives `0x3ffffffc`, not `0xfffffffc` | `src/core32.v` line 106: `$signed(rf1) >>> b_op[4:0]` sits in a `?:` chain whose other results are unsigned, so Verilog evaluates the whole expression unsigned and `>>>` becomes a logical shift |
| `SRAI` | the same | `src/core32.v` line 80: an immediate-form operation takes its ALU code from `funct3` alone and drops instruction bit 30, so `SRAI` decodes as `SRLI` — a second, separate cause; line 106 would also make it logical |
| `LW` | writes `rd` with the word read by the **previous** `LW` (`0x00000000` for the first `LW` after reset) | `src/busadapt8.v`: the loaded word is captured into `rdata_r` (line 230) on the same clock edge at which `src/core32.v` writes `rd` from it (line 260 connects the two). The fetch path has a bypass for exactly this timing (`c_instr`, line 257); the load path does not |

*Added 2026-12-23:* a program needs none of the workarounds below, and may use `LB LBU LH LHU SB SH`, if
[`rv32i_port.v`](../SaltWorks/Silicon/Formal/host_link/rv32i_port.v) stands between the chip and its memory, leaves
reset in the same clock as the chip, and the chip's pin `sof` (`uio[6]`) is held low. That is proved in Lean on models of both, and was not measured on a chip; the last addendum on the core in the
[README](../README.md) gives the statement and its limits.

**Software workarounds — measured on the fabricated RTL and the signed-off netlist.**

```
# SRA rd, x, n    s and t are scratch registers, distinct from each other and from x and n
srli s, x, 31     # 1 if x is negative, else 0
sub  s, x0, s     # all ones if x is negative, else 0
xor  t, x, s      # x itself, or ~x if x is negative (either way non-negative)
srl  t, t, n      # a logical shift of a non-negative value is the arithmetic shift
xor  rd, t, s     # undo the complement
# SRAI rd, x, k: the same, with  srli t, t, k  in the fourth line

# LW rd, off(rs1): issue it twice, with rd != rs1; between the two, no other load,
# no store to the loaded address, and no instruction that writes rs1 or reads rd
lw   rd, off(rs1) # rd receives the PREVIOUS load's word; this load's word is captured
lw   rd, off(rs1) # rd receives the word captured by the first

# if rd is rs1, load into x0 first: the base register is then still there for the second;
# the same rule between the two, but rd still holds the address and may be read
lw   x0, off(rs1) # this load's word is captured, as for any other rd
lw   rd, off(rs1) # rd receives the word captured by the first
```

Every instruction in the `SRA` sequence is one that conforms. Results read at the pins (the test
host takes each address from inside the design): 15 of 15 workaround results are correct on the
fabricated RTL and on the signed-off netlist (functional sky130 cell models, unit delay); the same
program on a corrected core gives identical results; and a single first `LW` stores `0x00000000`
(the first row of `lw_probe`), so the measurement can fail.

**What may stand between the two `LW`s.** A store to another address is harmless. After a store to
the loaded address, `rd` still receives the word from before the store. Both were measured, and so
was the form with `x0`, on 2026-12-22, on the same RTL and netlist, with nothing read from inside
the design. By the source, only a load replaces the captured word. The host sees two loads, and
`rd` gets the word of the first, which matters if a read has a side effect. So no instruction between
the two may write `rs1`: the second `LW` would go to another address, and `rd` would still get the word
of the first one. And none may read `rd`, which holds the previous load's word until the second `LW`.
All of this is about the order in which instructions run, not the order in the listing: on every
path to the second `LW`, the last load that ran must be the first one. So no jump or branch may enter between the two
or at the second `LW`, and code called between the two must keep the same rule.

Simulation samples operands and is not a proof. A C compiler emits `SRA`/`SRAI` for right shifts of
signed values and `LW` for every word load, and we know of no compiler option that avoids them, so
compiled code for this core must be rewritten after compilation. It must also contain no sub-word
load or store, which C code for `char` and `short` usually does.

The conformance record is [`silicon-step0-core32-conformance-1004.md`](silicon-step0-core32-conformance-1004.md);
the workarounds are measured in its sections (D) and (E). To repeat all of it:

```
TTDIR=<clone of jyh/tt-neural-dataflow-fabric> OUT=<scratch> \
  sh SaltWorks/Silicon/Sim/conformance/run_step0.sh
```

The script checks the hashes of `core32.v` and of the signed-off netlist, and takes the other
sources at commit `01e19f7`. It needs Python 3, Icarus Verilog, `riscv64-elf-gcc`, and the sky130A
cell models of the version it names, under `~/.volare`. It fetches the netlist and `riscv-tests`
from GitHub.

## Changes of 2026-12-22

A reader who had written none of this page compared it with the sources. These sentences of
2026-10-05 were wrong or said too much, and are corrected above:

- **The store.** "A store between the two `LW`s was measured and is harmless": the one store
  measured went to another address.
- **`LUI`.** Its test was said to fail through an `SRA`. The test writes `sra` with a constant, and
  the assembler encodes that as `SRAI`. So "those two paths", whose correction makes the tests of
  `LUI` and `SW` pass, are now "the shifts and the load path".
- **"The other 28 conform"** stood without its two conditions, on `sof` and on the addresses.
- **"Measured at the pins"** is true of the results, not of the addresses.
- **"A variant with a single `LW` stores `0x00000000`"**: the record gives that variant for the
  RTL only, and its program is not in this repository. The sentence now names a measurement that the
  script repeats on the RTL and on the netlist.
- **"Agree cycle for cycle on every test"**: what is compared is the result and the total number of
  cycles of each test.
- **"Lifted from it so the two cannot drift"**: nothing compares the datasheet with this page, and
  the datasheet has had an addendum since 2026-12-21 that is not here.
- **"Both reproduce from hash-verified objects"**: two objects are checked, and the command did not
  say that it needs a clone of the chip's repository.

Added later on 2026-12-23, from a separate check. The page of 2026-10-05 said "issue it twice, with
rd != rs1 and no other load between the two", and the correction of 2026-12-22 added the store. Neither
named an instruction that writes `rs1` or reads `rd`, or said that the rule is about the order in which
instructions run. Each of these gave wrong registers in simulation.

Added above: the form for `rd = rs1`, the host's two loads, and the sub-word loads and stores of
compiled code. Three things to know that are not in the text of 2026-10-05:

- Since 2026-10-06, after submission, there is a Lean theorem about a transcription of the core and
  its bus adapter, and there are two SAT checks that tie the transcription to the submitted design,
  defects included. The [README](../README.md), under "Addendum, 2026-10-25", gives the statement
  and its scope. The core was still not verified before tapeout.
- "Fabricated" means submitted for fabrication.
  [Tiny Tapeout](https://tinytapeout.com/chips/) expects the chips on 2027-03-11 (read
  2026-12-22), and nothing on this page was measured on a chip.
- "A 7-instruction model of the core" is two things, a model of an instruction set and a core
  composed in Lean. The README, under "Added 2026-12-22", says what is proved of each.
