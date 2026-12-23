# Three memory hosts for the processor of `tt_um_saltworks_ndf_c32`

1. **Question.** The chip takes byte *k* of a fetched word in the cycle that shows byte *k* of its address. Which hosts can serve the 480-byte sort program?
2. **Run.** `bash SaltWorks/Silicon/Sim/ndf_three_hosts/run.sh` fetches the chip's Verilog at `01e19f7` ([`jyh/tt-neural-dataflow-fabric`](https://github.com/jyh/tt-neural-dataflow-fabric)), or reads it from a clone named in `CHIP`, and checks each file against its hash. Exit code 0: each host did what it must, and every line is the one in `results/rtl.txt`. 1: every run was looked at, and something came out otherwise. 2: it could not look, and says nothing about the design. Half a minute. Run with Icarus Verilog 13.0, Python 3.14.4 and git, on macOS only; no CI job runs it.
3. **Host 1, pins alone:** the address bits that this loop has shown so far, 7:0 at phase 0, 15:0 at phase 1, 23:0 at phase 2, all at phase 3; the rest is taken as 0. `sof` low. Sorts 0 of 200 random inputs.
4. **Host 2, one `sof` pulse in phase 2 of each fetch:** the loop starts again, and the host then uses bits 23:0 from the first pass for every byte. 7 cycles a fetch, not 4. Sorts 200 of 200.
5. **Host 3, remembers the address of the last fetch (0 at reset):** bits 7:0 at phase 0, and bits 31:8 inferred as the first address at or after the last one that ends in that byte. `sof` low. Sorts 200 of 200.
6. **What a program must satisfy for host 3:** each fetch is 0 to 252 bytes after the one before it. The runs with a first jump of 252 bytes (right) and of 256 bytes (wrong) show the edge. Any other fixed window of 256 bytes, such as 128 back to 124 forward, works by the same arithmetic; that was not run.
7. **What the bench does itself:** it loads x1 to x8 before each run, watches the program counter for the end, and reads x1 to x8, all inside the simulation. The hosts use only the pins, and their phase count is checked against `uio_out[1:0]`.
8. **The program** (`program.py`) is written out again from the text of [`SaltWorks/Stack/Program.lean`](../../../Stack/Program.lean) and [`ZeroOne.lean`](../../../Stack/ZeroOne.lean), not extracted from Lean. The control runs its first 12 comparators, 240 bytes, which all three hosts serve.
9. **Not covered:** delays and a host that needs time (all three answer in the same cycle), the gate netlist, silicon, loads and stores (the program has none), backward branches, and what the `sof` pulses do to the neural half.
10. **Branches that are covered:** the sort program's own, 16 bytes forward, and the one first jump of item 6.
11. **Beside it:** [`ndf_bus_window`](../ndf_bus_window/) plays host 2's way, one `sof` pulse, with loads and stores, up to 16 MiB, on the netlist too, and with a host that needs time.

Host 3 is the way of the [datasheet](https://github.com/jyh/tt-neural-dataflow-fabric/blob/main/docs/info.md) to serve more program than 256 bytes with `sof` low.
