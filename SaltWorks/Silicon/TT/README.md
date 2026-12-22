# The source of the banyan chip's repository

This directory holds the sources from which the repository
`jyh/tt-verified-banyan-switch` on GitHub was made:
an 8×8 bit-serial banyan switch fabric of twelve 2×2 elements, designed for the
TinyTapeout shuttle TTSKY26c. **Read that repository's page for what the design is, and
for what Lean does and does not show about it.** Until December 2026 this page was a second copy of it.

The design was submitted on 2026-08-07. On 2026-08-20 the neural-dataflow fabric was
submitted in its place, so this design was not fabricated. The chip that was submitted
last is the one that the top-level [README](../../../README.md) describes.

The design here is later than the one in that repository, in two places:

- `src/project.v` puts the fourth bit of the frame counter on `uio[5]` (2026-08-08). The
  submitted design has three bits, which cannot tell all fourteen cycles of a frame apart.
- `src/config.json` sets `CLOCK_PERIOD` to 40 ns, the 25 MHz that `info.yaml` asks for
  (2026-08-09). The submitted design was hardened at 20 ns.

| path | what |
|---|---|
| `assemble.sh` | makes a submission tree: these files, and the two Verilog files from [`../RTL/`](../RTL/) |
| `validate.py` | assembles a tree, checks it, and tests its own checks |
| `info.yaml`, `src/`, `test/` | the manifest, the wrapper and the configuration, the bench |
| `docs/info.md` | the datasheet, for the design in this directory |
| `docs/hardening-choices.md` | why two settings of `src/config.json` have their values |
| `docs/submission-checklist.md` | a record of 2026-08-06, with later notes at its head |
