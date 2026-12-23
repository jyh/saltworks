# How much memory a host can serve to the submitted chip's processor

The processor of `tt_um_saltworks_ndf_c32` ([`jyh/tt-neural-dataflow-fabric`](https://github.com/jyh/tt-neural-dataflow-fabric) at `01e19f7`, on the
shuttle TTSKY26c) shows an address on eight pins, one byte in each cycle, low byte first. It takes byte *k* of the word in the same cycle in which it shows byte *k* of
the address. So the first byte of a word is due when the host has seen eight address bits, and the later ones when it has seen 16, 24 and 32. This bench plays memory
hosts at the pins, on random programs scattered over an image, and shows

- that a plain host, which takes the address bits it has not seen as zero, runs 20 of 20 programs in 256 bytes and 0 of 80 in images of 512 bytes to 16 MiB, and
- that a host which raises `sof` for one cycle in phase 2 of each fetch and load loop runs all of them, up to 16 MiB: the loop starts again with the same address, and
  by then the host knows address bits 23 to 0.

That is not a limit of 256 bytes for every host that leaves `sof` low. The datasheet has a way to serve a larger program, and
[`ndf_three_hosts`](../ndf_three_hosts/) tests it.

It stands behind the section "How much memory a host can serve" of the chip's
[datasheet](https://github.com/jyh/tt-neural-dataflow-fabric/blob/main/docs/info.md), which tells a host how to do it.

```sh
bash SaltWorks/Silicon/Sim/ndf_bus_window/run.sh                  # the submitted Verilog. iverilog, python3, git, curl
bash SaltWorks/Silicon/Sim/ndf_bus_window/run.sh rtl gates step   # and the signed-off netlist, and the solver. yosys and the PDK too
```

On a 14-core machine the first line took 17 seconds and the second three minutes. A simulation of the netlist holds 0.4 GB of memory, and six run side by side
(`J=2` makes it two). The sources and the netlist come from their public repositories, and each file is checked against its hash. The PDK is open_pdks
`8afc8346a57fe1ab7934ba5a6056ea8b43078e71`, as in [`ndf_network`](../ndf_network/).

**The exit code is 0 when every host serves what it should and fails where it should**, and every line is the one recorded in `results/`. It is 1 when everything
was looked at and something came out otherwise, and 2 when the script could not look (a tool, a file or a hash is missing, or a tool broke).

## What comes out

Random RV32I programs, with code and data scattered over an image of 256 bytes to 16 MiB. A run is right only if every fetch, load and store, with its address and
its word, is the one that a model of the processor makes, in the same order. Every row came out the same on the Verilog and on the netlist, cycle counts included.

| host | image | runs right | cycles for a fetch or load | for a store |
|---|---|---|---|---|
| plain, `sof` low | 256 bytes | 20 of 20 | 4 | 8 |
| plain, `sof` low | 512 bytes, 4 KiB, 64 KiB, 16 MiB | 0 of 20 each | | |
| with its own copy of the processor, `sof` low | all five | 20 of 20 each | 4 | 8 |
| **`sof` in phase 2 of each fetch and load** | 256 bytes, 4 KiB, 64 KiB, 16 MiB | **20 of 20 each** | 7 | 8 |
| **the same, a clocked host:** what it drives depends on earlier cycles only | the same four | **20 of 20 each** | 7 | 8 |
| `sof` in phase 2 only when a byte already served was wrong | the same four | 5 of 5 each | 4 to 4.3 | 8 |
| `sof` in phase 2, then kept high for 0 to 9 cycles more, both kinds of host | the same four | 5 of 5 each | 11.4 to 11.5 | 8 |
| `sof` in phase 2, and at random in 1 cycle of 16, in any loop and phase | the same four | 5 of 5 each | 7.6 | 9.2 to 10.0 |
| both of these together, a clocked host | the same four | 5 of 5 each | 13.8 | 11.5 to 13.0 |
| `sof` in phase 2, and an image in two parts, 16 MiB apart | 2 x 64 KiB | 0 of 5: the limit | | |

- **Why the plain host fails.** In 78 of its 80 runs above 256 bytes the first wrong word is that of the first fetch or load at or above address 0x100. In the other two
  that word was right by chance, because the byte at the wrong address happened to be the same.
- **The host with its own copy of the processor** never looks at the address pins. It shows that the programs and the chip are right where the plain host is not.
- **A store** shows its whole address before its data. It needs no pulse. It takes 8 cycles, and more only where a pulse cuts it short.
- **While `sof` is kept high** the host drives random bytes, and they do no harm: byte 0 is taken at the end of the first cycle in which `sof` is low.
- **`sof` blindly, one cycle in every T:** at T = 3 no fetch comes to its end, at T = 4 and 7 no store does; at 8, 9, 13, 14 and 28 every program runs through.
- **The neural half can not run meanwhile.** Each pulse sends it back to its frame zero. It needs 308 cycles without one, and with a pulse in every fetch and load
  `sof` is never low for more than 14.
- **The control** (Verilog only) is the same chip without the effect of its repair of 2026-09-06: one line of `busadapt8.v` is cut. Of 20 programs in 64 KiB it runs all
  when `sof` stays low, and none with the pulse. So the way works because of that repair, and this bench can see a chip on which it does not.
- **The solver** (`step.sh`, Verilog only) looks at one clock edge from every state that a reset can lead to, with every input. A pulse in phase 0, 1 or 2 of a fetch
  or load starts the same loop again. Of all registers of the core and the bus adapter only the bytes collected for the unfinished word may differ, and the new pass
  writes them again. In phase 3 it is too late: the loop is done.

## What this does not say

- These are simulations without delays, and a solver's run on the logic. Nothing was measured on a chip or a board.
- The programs keep out of the way of the processor's known faults ([erratum](../../../../docs/ERRATUM-core32-2026-10-05.md)): no `SRA`, no `SRAI`, and every `LW` stands
  twice. They have `LW` and `SW` and no smaller loads or stores.
- Two more sentences of that section of the datasheet are not tested here. One is that a plain host can serve 256 bytes of program and another 256 bytes of data. The other is
  that a host which remembers the last fetch can serve a larger program with `sof` low; `ndf_three_hosts` has that.
- The solver answers for one clock edge. That a whole run with pulses is the run without them, with some cycles repeated, is argued from that answer and seen in the
  simulations. Nothing here settles it for every program.

## The files

| file | what it does |
|---|---|
| `run.sh` | gets the sources, builds, runs, compares; the header lists its options |
| `program.py` | the random programs, and the model of the processor, written from the RISC-V manual and not from the Verilog |
| `host.v` | the memory host: only the pins drive the chip, and nothing is read from inside it |
| `sweep.py` | the rows of the table, with the outcome that each must have |
| `step.sh`, `step.vh` | the solver's questions |
| `results/` | what the three parts printed on 2026-12-23 |
