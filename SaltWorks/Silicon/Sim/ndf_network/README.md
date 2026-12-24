# Whole networks through the pins of the submitted chip

The chip `tt_um_saltworks_ndf_c32` ([`jyh/tt-neural-dataflow-fabric`](https://github.com/jyh/tt-neural-dataflow-fabric) at `01e19f7`, on the shuttle
TTSKY26c) was meant to compute a small neural network with int8 weights. It does not. This bench sends 256 networks through its pins and compares the
answers with arithmetic. It is the second bench of [`docs/ERRATUM-ndf-mac-weights-2026-12-23.md`](../../../../docs/ERRATUM-ndf-mac-weights-2026-12-23.md),
which says what is wrong and what a host can still use. Nobody ran such a bench before the submission.

```sh
bash SaltWorks/Silicon/Sim/ndf_network/run.sh                    # the submitted Verilog. iverilog, python3, git, curl
bash SaltWorks/Silicon/Sim/ndf_network/run.sh rtl gates solver   # and the signed-off netlist, and the solver. yosys and the PDK too
```

On a 14-core machine the first line took half a minute and the second about four minutes. The solver holds 16 GB of memory for its four designs side by
side; with `SERIAL=1` it takes them one by one, in 5 GB and five and a half minutes.

It fetches the chip's sources and the shuttle's netlist from their public repositories and checks each file against its hash. The PDK is open_pdks
`8afc8346a57fe1ab7934ba5a6056ea8b43078e71`, the version of the signoff run; the script looks for it under `~/.volare`, or takes it from `PDK`.

**The exit code is 0 when the submitted design FAILS and the control designs PASS**, and every line is the one recorded in `results/`. So 0 says
that the bench still sees the fault and can still tell a good design from it. It does not say that the chip is good. It is 1 when every run looked and
something came out otherwise, and 2 when the script could not look (a tool, a file or a hash is missing, or a tool broke). A 2 says nothing about the design.

## What comes out

The same numbers for the Verilog and for the netlist:

| design | loads that leave their value | sums right (cells 0 and 1) | verdict |
|---|---|---|---|
| submitted, value bits low bit first (the timetable's order) | 18 of 2,304 | 0 of 512 | FAIL |
| submitted, value bits high bit first | 18 of 2,304 | 0 of 512 | FAIL |
| control, with its change switched off | 18 of 2,304 | 0 of 512 | FAIL |
| control: the load direction in the cell turned round | 2,304 of 2,304 | 512 of 512 | PASS |
| control: shipped direction, the full 32-bit word sent high bit first | 2,304 of 2,304 | 512 of 512 | PASS |

- Each of the nine loads takes every int8 value once. The 18 that are right are 0 and -1, nine times each.
- The result byte (bits 13 to 6) of the submitted design is still right in 111 of the 256 networks, and in 105 with the high bit first. That is no sign of
  working arithmetic: the right byte is 0 in 133 of the 256, so a design that sends nothing but zeros would be right more often.
- What a load leaves is a rule, met in all 4,608 loads of the submitted design: the first bit received at bit 31, the eighth at bit 24, and 24
  copies of the eighth below.
- The sign of a weighted sum does reach the pins: 768 of 768 results, and the four cases of the exclusive or (`sign.py`).
- **The solver** looks for any drive of the pins that puts another weight in a cell: any state of the registers, one realign (`sof`, reset or both), then
  309 cycles with every other pin free. There is none. Whenever a weight is used, bits 24 to 0 of its register are copies of one bit, and of the int8 values
  only 0 and -1 are like that. With the load direction turned round, the same question finds such a drive (`drives.sh`).

## What a PASS here does not say

- **It is not what the design document promises.** The document promises the low byte of each result. The serialiser sends bits 13 to 6. That is the chip's
  second fault, and no control here mends it, so PASS asks for bits 13 to 6 of the right sum. The low byte is counted on the last line of each run and
  is right in 68 of 256 results of the controls. No design has been seen to pass on it.
- The control changes the next value of the 32 weight bits and nothing else (`mkctl.py`). It is a control for the bench, not a repaired chip.
- These are simulations and solver runs of the logic: no delays, no layout, no chip. The state between power-up and the first realign is not covered.
- The bench reads the registers inside the design. Only the result bytes and the sign rule are seen at the pins.

## The files

| file | what it does |
|---|---|
| `run.sh` | gets the sources, builds, runs, compares; the header lists its options |
| `model.py` | the timetable as a pin tape, and the arithmetic; written from [`docs/ndf-council-example-221.md`](../../../../docs/ndf-council-example-221.md) and [`docs/ndf-top-module-design-v1.md`](../../../../docs/ndf-top-module-design-v1.md), not from the Verilog |
| `tb.v`, `mkprobes.py` | play a tape and print the pins and the registers in every cycle |
| `score.py`, `rule.py`, `sign.py` | the verdict, the register rule, the sign rule |
| `mkctl.py` | makes the control design |
| `drives.sh`, `mkmon.py` | the solver's question |
| `results/` | what the three parts printed on 2026-12-23 |
