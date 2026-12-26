# The first day of the chip

A test host for `tt_um_saltworks_ndf_c32` on the Tiny Tapeout shuttle TTSKY26c. It answers one question: does the
made chip do what the submitted design does in simulation, the design's known errors included?

**State, 2026-12-25: run in simulation only.** The chips are not back, and the part for the demo board has never run
on a board; it has run through the board's own library in simulation (below). Against the submitted Verilog (commit `01e19f7` of
[`jyh/tt-neural-dataflow-fabric`](https://github.com/jyh/tt-neural-dataflow-fabric)) the host reports every line as
expected.

| file | what it is |
|---|---|
| `first_day.py` | the host and its tests; one file, for the board and for the simulator |
| `run.sh`, `pins.v` | the same tests against the submitted Verilog: `run.sh TILE_REPOSITORY WORKDIR` |
| `controls.py` | breaks one thing at a time, in the host or in the Verilog, and asks if the host sees it: `controls.py WORKDIR WORKDIR2`, with the first folder from `run.sh` |
| `probes.py` | makes the table of three probe programs in `first_day.py` from their sources and from the [conformance page](../../../../docs/silicon-step0-core32-conformance-1004.md) |
| `board/` | the board's part off the board: `board/run.py FIRMWARE MICROPYTHON CHIPDIR WORKDIR`, with the first folder from `run.sh` |

## On the board

1. Turn the eight input switches off. In the mode used here the board's library leaves an input alone if it reads high, so
   the host stops with an error if a switch is on.
2. Copy `first_day.py` to the board, and at its MicroPython prompt: `import first_day; first_day.on_board()`.
3. Leave the board's clock and reset buttons alone until the report is there: one press is one clock more, or a reset in
   the middle of a test, and a line says `NEWS`.

If the call ends with `What is 'tt_um_saltworks_ndf_c32'?`, the board's firmware has no list of the designs on this
shuttle. The firmware's release script at `f2e54ebe` does not name TTSKY26c. Take a later firmware, or put the list from
`https://index.tinytapeout.com/ttsky26c.json?fields=type,address,subtile_addr,subtile_addr_bits,subtile_group,clock_hz,title,danger_level` on the board as
`/shuttles/ttsky26c.json`.

The host selects the tile, stops the board's own clock and moves clock, reset and pins itself, about 4,200 clocks in
all. It drives `uio[2]`, `uio[3]` and `uio[6]`; the chip drives the other five. The calls were written from the source
of the board's library
([`tt-micropython-firmware`](https://github.com/TinyTapeout/tt-micropython-firmware) at `f2e54ebe`).

**In simulation** `board/run.py` starts that library unchanged, with its own `main.py` and `config.ini`, under the Unix
port of MicroPython 1.29.0, and types the line of step 2. The registers, the pins, the clock's PWM, the shuttle's
multiplexer and its ROM are a model of ours; the tile behind them is the submitted Verilog. The report is the same as
without the board, line for line, and no pin is ever driven from both sides. That holds too when a pin that was high,
and that nobody drives any more, stays high, which the RP2350's erratum E9 allows: the host pulls `ui_in` low before it
sets the mode. Fourteen more runs break one thing each. Among them are the order that the first version of the host had
(it stopped the clock before the tile was selected, and the call ends with a `TypeError`), a library that does not
select the tile (an error and no report), and a switch that is on.

What only a board can show: levels and timing on real pins, the RP2350's own MicroPython, the text of the chip's ROM (the
library finds the list of designs by it, and ours is written from the library's source), which stepping of the RP2350 it
has (E9 belongs to the first ones), and a firmware other than this. Also not run: a board on which another mode was chosen
by hand between the start and the call.

## The tests, in their order

| line | what is done | expected |
|---|---|---|
| `COUNT` | reset, one `sof`, then nothing but NOPs on `ui_in` | 65 fetches, the address from 0 up by 4 |
| `PINS` | the same run | each of `uo_out[7:2]` has been 0 and 1 |
| `FLAG` | the same run | the phase on `uio[1:0]`; `uio[7]` and `uio[5]` high in the 8 payload clocks of every frame of 14; no output changes with an input inside a clock |
| `ZERO` | the three cells with weights and biases of 0 and -1 | the result is `00`, eight runs |
| `XOR` | the exclusive or, with weights and biases sent high bit first | `00`, `ff`, `ff`, `00` |
| `CPU` | a short program of 14 words | five stores, two of them wrong in the known way |
| `SRA` | `sra_probe`, the shifts | 11 results, five of them wrong in the known way |
| `LW` | `lw_probe`, the loads | 6 results, four of them wrong in the known way |
| `LW2` | `workaround_probe2`, the doubled `LW` of the erratum | 6 results, two of them wrong in the known way |

`COUNT` comes first because it asks the most with the least: supply, clock, reset, the choice of the tile and the
processor's fetch.

## Known errors are expected, not news

The submitted design has errors that were found after it was submitted, so the made chip should show them. A line that
shows one says `as expected` and names the word that a right RV32I processor would give. If the error is **not** there,
the line says `NEWS`: then the chip is not the design that was submitted.

- `SRA` and `SRAI` shift in zeros, and `LW` gives the word of the load before it:
  [erratum on the core](../../../../docs/ERRATUM-core32-2026-10-05.md).
- A weight or a bias other than 0 and -1 does not load as sent, and a result carries bits 6 to 13 of the sum:
  [erratum on the MAC cells](../../../../docs/ERRATUM-ndf-mac-weights-2026-12-23.md).

## If a line says NEWS

- `COUNT` shows no count at all: look at the supply, the choice of the tile, the clock and the reset, before the design.
- `COUNT` skips, or `PINS` names a pin: a pin, a solder joint, or the host's timing.
- `FLAG` is wrong and so are the lines `ZERO` to `LW2`, but the words under `CPU`, `SRA`, `LW` and `LW2` are right:
  `uio[5]` or `uio[7]`. If nearly every line is wrong: `uio[1:0]`, or `uio[6]`, on which the host sends `sof`.
- `ZERO` or `XOR` is wrong while `FLAG` is right: `uio[2]`, where the packets go in, and `uio[4]`, where the result comes
  out; then the network or the cells.
- Only the processor's lines are wrong (`CPU`, `SRA`, `LW`, `LW2` and the words under them), in another way than they say:
  the eight `ui_in` pins and `uo_out[1]` first. The lines before them can miss a dead one: the chip does not notice a
  wrong bit in a NOP, and `PINS` asks for `uo_out[7:2]` only. Then the processor as made is perhaps not the one that was
  simulated.

These are places to look first, from reading the design. No faulty chip has been seen.

## How we know that the host can see a fault

`controls.py` breaks one thing in each of 16 runs, beside one run with nothing broken. What must turn to `NEWS` was
written down before each control was first run. One forecast was wrong and was corrected: `SRAI` has two faults, so
mending the shift alone does not mend it. As the file stands, all 17 come out as written (2026-12-25). Among them are
three chips that lack a known error, a store that the host forgets, a pin stuck at 0 and a flag that is one clock late.

## What it does not test

A chip with a fault in one of these can still give the report `ALL AS EXPECTED`.

- **Speed.** The host moves the clock by hand, far below the 55 ns of the design. Running the chip at speed needs a
  clock and a memory made by hardware.
- **Nineteen of the 31 instructions in scope.** The programs here use `ADD`, `ADDI`, `JAL`, `LUI`, `LW`, `SRA`, `SRAI`,
  `SRL`, `SRLI`, `SUB`, `SW` and `XOR`. A chip on which all branches fail would give the same report. The conformance page
  has the 32 scored tests of `riscv-tests` for the others; they were run in simulation.
- **`sof` in the middle of a run.** It comes once, straight after each reset, so a reset that misses the sequencer does
  not show either.
- **The cells with most inputs.** `XOR` sends only 0 and 1, and `ZERO` expects 0 whatever is sent.
- **`uio_oe` on the board.** The simulator checks that it is 1011_0011; the board's part does not look.
- **Programs over 256 bytes.** The host goes by the low address byte. `workaround_probe`, the fourth probe, is longer
  and is not here. The datasheet names two ways to serve more.
- **The gate-level netlist, by this host.** `run.sh` uses the Verilog sources. For the three probes the conformance page
  shows the same words from the netlist.
