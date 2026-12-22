<!--
 The docs check greps for the UNEDITED template sentences under "How it works"
 and "How to test", not for section headings. Both are fully rewritten below.
 NOTE TO FUTURE EDITORS: do not quote the template's placeholder sentences
 anywhere in this file, not even in a comment -- the check is a substring grep
 over the whole file and a comment quoting them fails it just as loudly.
-->

## How it works

This is an **8×8 self-routing packet switch fabric** of twelve bit-serial 2×2 elements, and the
element's gate netlist is **proved equivalent to its specification inside the Lean kernel**.

It follows the banyan half of **US Patent 4,910,730** (filed 1988, issued 1990), a
Batcher–banyan packet network built from two chip designs, a Batcher sorter and a
banyan router. The proofs divide in the same place: that packets arrive in sorted
order is the *hypothesis*, that they are then routed is the *theorem*. This design is
the banyan half, with a circuit of our own for the element.

**The fabric.** Twelve 2×2 switch elements in three stages. For each of its two
inputs, an element latches two bits per frame — an activity bit and one
destination-address bit — and then streams data through transparently. Stage 0
resolves the most significant address bit, stage 1 the next, stage 2 the least. After
three stages a packet has arrived on the line its address names.

**The frame**, MSB first, on each of the 8 serial lines:

| cycle | 0 | 1 | 2 | 3 | 4 | 5 | 6 to 13 |
|---|---|---|---|---|---|---|---|
| | ACT | a₂ | ACT | a₁ | ACT | a₀ | payload, 8 bits |

The counter then starts again at 0, so the next frame follows at once.

The activity bit is repeated once per stage. That is not redundancy: an interior
stage can only latch a *routed* activity bit, and the stage upstream of it has
not decided how to route at cycle 0. Without the repeat, interior stages read the
previous frame's routing as their activity.

An idle line carries all zeros, so its activity bit is 0 and it claims no output;
an unclaimed output drives 0, so idleness propagates. That matters more than it
looks — an earlier version of this design could not distinguish "idle" from
"destination bit 0", and silently dropped packets.

**What is proved.** The synthesized gate netlist of the switch element — real
sky130 standard cells, flip-flops included — computes the same outputs and next
state as the Lean specification, for **every state and every input**, checked by
kernel reduction (`switch_step_eq` in
[saltworks](https://github.com/jyh/saltworks)). Agreement in one cycle gives
agreement over any number of cycles by a general lemma (`iterate_congr`). The fabric
is proved as a model: twelve copies of a function that is proved equal to the
element's specification deliver every packet in all 255 cases of the condition below
(`fabric_routes`; one frame from the reset state, with one fixed payload for each line).
No SAT solver is trusted, no `native_decide` is used, and these theorems use no axiom
beyond Lean's three standard ones.

**What is not proved.** No proof reads the fabric's netlist, and none reads the
placed-and-routed netlist that TinyTapeout's flow made: that one was simulated.

**The condition.** A banyan can block: two packets can need the same internal link.
It does not block when the active packets enter on **lines 0 to n-1 with strictly
increasing destinations**. The condition is sufficient, not necessary: of all 40,320
full-load permutations, exactly **4,096 (10.16%)** route without internal collision —
one per switch setting — and only one of those is sorted. This design does not sort or
pack its inputs, so that order must come from off-chip, as in the patent, where a
Batcher network comes first. In Lean, as separate work in saltworks, Batcher's 8-wire
network is proved to sort (`batcher8_sorts`); that theorem is not about this design.

## How to test

Drive `ui_in[7:0]` with 8 serial bit streams, one per input line, clocked at up
to 25 MHz. Pulse `uio_in[0]` (`sof`) high for one cycle to align the frame
counter, then present frames as in the table above. Read the routed streams from
`uo_out[7:0]`.

`uio_out[4]` (`valid`) is high during the payload window, so you can align a capture
to it without counting cycles yourself. The frame counter is on the pins too: its low
three bits are `uio_out[3:1]`, and its fourth bit is `uio_out[5]`. (The design that was
submitted has the low three bits only.)

A worked example: to send a packet from input line 5 to output line 2, drive
line 5 with `1, 0, 1, 1, 1, 0` followed by the payload — activity 1, then
address bits 0,1,0 = 2, each preceded by its repeated activity bit. Leave the
other lines at 0. The payload appears on `uo_out[2]`. (One packet alone cannot
collide, so it may enter on any line.)

**Outputs are meaningless before cycle 6.** The data path is combinational, so
the header cycles at the output carry whatever the previous frame's routing
produced. Sample only while `valid` is high.

**Put the packets on lines 0 to n-1, with distinct destinations in increasing
order.** That is the condition under which routing is proved. Other inputs can
collide inside the fabric. Colliding packets are not dropped: their bits are ORed
together, and the mixture can come out on a line that none of them named. No pin
reports it.

## Speed — three different numbers, and they are not interchangeable

| | rate | what it is |
|---|---|---|
| **the logic** | **89 Mbit/s per link** (102 typical) | post-place-and-route signoff STA, slow corner `ss_100C_1v60`. The fabric is bit-serial, so MHz *is* Mbit/s per link |
| **this design** | **25 Mbit/s per link** | what `info.yaml` requests. **A pad limit, not a core limit** — the TinyTapeout pad's maximum *output* rate is 33 MHz, half its input ceiling, and a bit-serial fabric toggles every output every cycle |
| the harness | shared | the demo rate is set by the pinout and the board, not by the fabric |

Signoff, all nine corners: **zero setup violations, zero hold violations**, worst
hold slack **+0.11 ns**. Hold is the number worth quoting, because lowering a
clock fixes setup and does nothing for hold — a design can be "run slower" out of
a setup problem and never out of a hold one.

The two rates of the logic, the violation counts and the hold slack are not of the
design in this directory. They are from the run that was submitted, with a clock period
of 20 ns and three counter pins: `stats/metrics.csv` of this project in the shuttle's repository, at
commit
[`33b44a18`](https://github.com/TinyTapeout/tinytapeout-sky-26c/commit/33b44a1838).
Each rate is 1 / (20 ns − the worst setup slack at its corner). The same run also counts slew-limit violations at the three slow corners, 11, 11 and
22 of them, and none at the other six.

## External hardware

None required. Any source of 8 synchronised bit streams will do — a
microcontroller, an FPGA, or the TinyTapeout demo board's GPIO.
