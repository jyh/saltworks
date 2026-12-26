"""run.py FIRMWARE MICROPYTHON CHIPDIR WORKDIR: on_board() of first_day.py through the board's library, off the board.

FIRMWARE     a clone of github.com/TinyTapeout/tt-micropython-firmware at f2e54ebe, with its submodule microcotb
MICROPYTHON  the Unix port of MicroPython (used here: v1.29.0, `make` in ports/unix)
CHIPDIR      the folder that ../run.sh wrote, with pins.vvp in it
WORKDIR      a new folder

Each run starts the board's unchanged main.py, library and config.ini in a file system of its own, then types
`import first_day; first_day.on_board()`. The registers, pins, PWM and the chip are the model in net.py and machine.py.
The first four runs must give the very report of the simulator. Each other run breaks one thing, and CASES says what
must come of it. Exit 0: none wrong.
"""

import json
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
FIRMWARE, PYTHON, CHIP, WORK = map(os.path.abspath, sys.argv[1:5])
COMMIT = "f2e54ebe45083b6f8ddb3192c042a450c2b8809e"
# our tile and the factory test, as index.tinytapeout.com/ttsky26c.json had them on 2026-12-25
TILES = [
    {"macro": "tt_um_factory_test", "address": 1, "clock_hz": 0, "title": "Tiny Tapeout Factory Test"},
    {"macro": "tt_um_saltworks_ndf_c32", "address": 46, "clock_hz": 18181818, "title": "Neural dataflow fabric"},
]
STOP = "    tt.clock_project_stop()  # after enable(), which starts the clock at the frequency of info.yaml\n"
ENABLE = "    if not tt.shuttle.tt_um_saltworks_ndf_c32.enable():\n"
LOW = "    tt.ui_in.value = 0  # low before the mode lets the pins go: a pin of the RP2350 let go from high can stay high\n"
RESET = "            tt.reset_project(not v)  # high is let go to the board's pull-up: the reset button pulls this line to ground\n"
RST_N = "            tt.rst_n(v)\n"
PRESS = """            tt.clk(v)
            self.n = getattr(self, "n", 0) + 1
            if self.n == 3000:
                tt.clock_project_once()
"""

# (name, changes in first_day.py, faults for start.py, the shuttle's list on the board, what must come of it)
# the list: "short" as a release of the firmware has it, "json" the bare file, "high" our tile marked dangerous, "" none
# SAME: the simulator's report, no pin driven from both sides · NEWS: a report that says NEWS, on this line at least ·
# BOTH n: GPIO n driven from both sides, the button's side too · anything else: the words with which the call ends, and no report
CASES = [
    ("nothing broken", [], [], "short", "SAME"),
    ("a board of revision 3.2", [], ["rev32=1"], "short", "SAME"),
    ("the shuttle's list as the bare JSON file", [], [], "json", "SAME"),
    ("a pin that is let go from high stays high", [], ["held=1"], "short", "SAME"),
    ("a firmware without a list for the shuttle", [], [], "", "AttributeError: What is 'tt_um_saltworks"),
    ("the library does not select the tile", [], [], "high", "RuntimeError: the board did not select"),
    ("an input switch is on", [], ["switches=8"], "short", "RuntimeError: an input switch is on: ui_in reads 08"),
    ("the same pin, and the host does not pull it low", [(LOW, "")], ["held=1"], "short", "RuntimeError: an input switch"),
    ("the clock stopped before enable()", [(STOP, ""), (ENABLE, STOP + ENABLE)], [], "short", "TypeError: 'PWM' object"),
    ("the clock not stopped", [(STOP, "")], [], "short", "TypeError: 'PWM' object"),
    ("the multiplexer does not count", [], ["stuck=1"], "short", "NEWS COUNT"),
    ("the clock pin left an input", [("    tt.pins.project_clk_driven_by_RP2(True)\n", "")], [], "short", "NEWS COUNT"),
    ("the reset pin left an input", [("    tt.reset_project(True)\n", ""), (RESET, RST_N)], [], "short", "NEWS COUNT"),
    ("uio not driven", [("    tt.uio_oe_pico.value = DRIVEN\n", "")], [], "short", "NEWS COUNT"),
    ("the host drives uio[0] too", [("DRIVEN = 0x4C", "DRIVEN = 0x4D")], [], "short", "BOTH 25"),
    ("the board's clock button is pressed once", [("            tt.clk(v)\n", PRESS)], [], "short", "NEWS ZERO"),
    ("the board's reset button is pressed once", [], ["press=3000"], "short", "NEWS ZERO"),
    ("the same button, and the host drives reset high", [(RESET, RST_N)], ["press=3000"], "short", "BOTH 14"),
]


def run(n):
    name, changes, faults, shuttle, must = CASES[n]
    fs = os.path.join(WORK, "%02d" % n)
    source = os.path.join(FIRMWARE, "src")
    shutil.copytree(os.path.join(source, "ttboard"), fs + "/lib/ttboard")
    shutil.copytree(os.path.join(FIRMWARE, "microcotb/src/microcotb"), fs + "/lib/microcotb")
    for f in "main.py", "config.ini":
        shutil.copy(os.path.join(source, f), fs)
    os.mkdir(fs + "/model")
    for f in "net.py", "machine.py", "rp2.py":
        shutil.copy(os.path.join(HERE, f), fs + "/model")
    host = open(os.path.join(HERE, "..", "first_day.py")).read()
    for old, new in changes:
        if host.count(old) != 1:
            raise SystemExit("%s: %r is not there once" % (name, old))
        host = host.replace(old, new)
    open(fs + "/first_day.py", "w").write(host)
    os.mkdir(fs + "/shuttles")
    path = fs + "/shuttles/ttsky26c.json"
    if shuttle:
        tiles = [TILES[0], dict(TILES[1], danger_level="high")] if shuttle == "high" else TILES
        json.dump({"projects": tiles}, open(path, "w"))
    if shuttle in ("short", "high"):  # by the library's own script, as the firmware's release does it
        env = dict(os.environ, PYTHONPATH=fs + "/lib", PYTHONDONTWRITEBYTECODE="1")
        make = [sys.executable, os.path.join(FIRMWARE, "bin/serialize_shuttle.py"), path]
        subprocess.run(make, env=env, check=True, capture_output=True)
    os.mkfifo(fs + "/to_chip")
    os.mkfifo(fs + "/from_chip")
    vvp = ["sh", "-c", 'exec vvp -n "$0" < to_chip > from_chip', os.path.join(CHIP, "pins.vvp")]
    chip = subprocess.Popen(vvp, cwd=fs)
    try:
        start = [PYTHON, os.path.join(HERE, "start.py"), fs]
        p = subprocess.run(start + faults, capture_output=True, text=True, timeout=300)
    finally:
        chip.kill()
        chip.wait()
    open(fs + "/out.txt", "w").write(p.stdout + p.stderr)
    return p.stdout.partition("PROMPT\n")[2]


def judge(must, out, simulator):
    """what is wrong with this run: nothing, or a few words"""
    lines = out.splitlines()
    report = [s for s in lines if s[9:20] in ("as expected", "NEWS       ")]
    last = lines[-3:]
    if len(last) != 3 or not last[0].startswith("ENDED") or "AFTER" not in last[2]:
        return "it did not come to its end"
    if must != "SAME" and not must.startswith(("NEWS", "BOTH")):
        return "" if last[0].startswith("ENDED " + must) and not report else last[0]
    if must.startswith("BOTH"):
        return "" if last[1].startswith("DRIVEN BY BOTH {%s:" % must[5:]) else last[1]
    if last[1] != "DRIVEN BY BOTH {}":
        return last[1]
    if must == "SAME":
        if " AFTER 0 " not in last[2]:
            return last[2]
        return "" if report == simulator and last[0] == "ENDED 0" else "the report is another one"
    return "" if any(s.startswith(must[5:]) and "NEWS" in s for s in report) else "no NEWS at " + must[5:]


def main():
    commit = subprocess.run(["git", "-C", FIRMWARE, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    if commit != COMMIT:
        raise SystemExit("the firmware is at %s, not at %s" % (commit, COMMIT))
    os.makedirs(WORK)
    direct = [sys.executable, os.path.join(HERE, "..", "first_day.py"), os.path.join(CHIP, "pins.vvp")]
    simulator = subprocess.run(direct, capture_output=True, text=True, check=True).stdout.splitlines()[:-1]
    print("the simulator without the board: %d lines" % len(simulator))
    with ThreadPoolExecutor(4) as pool:
        outs = list(pool.map(run, range(len(CASES))))
    wrong = 0
    for (name, _, _, _, must), out in zip(CASES, outs):
        words = judge(must, out, simulator)
        wrong += bool(words)
        print("%-6s %-42s %s" % ("WRONG" if words else "ok", name, words or must))
    print("wrong: %d of %d" % (wrong, len(CASES)))
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
