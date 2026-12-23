#!/bin/bash
# run_one_clock.sh: is the Lean model of the bus adapter RIGHT about the RTL?
#
#   run_one_clock.sh             # compare both adapters with the tables in SaltWorks/HDL/BusClockTable.lean
#   run_one_clock.sh --selftest  # the comparison can go red: one fault for each term of the RTL, and more
#
# The kernel checks that each table IS the model (`*_table_is_the_model`). This reads the same numbers
# out of the same file and drives the RTL through every state and input for one clock. Neither half is
# worth much alone: a table that only the bench reads says nothing about the theorems, and one that only
# the kernel reads says nothing about the chip.
#
# exit 0 agree · 1 a state differs · 2 could not look (no iverilog, no python3, no table, a wrong number of cells)
# WHAT IT DOES NOT SEE: in_acc, instr_r and rdata_r (the adapter's data registers), reset, and which
# instruction `req` and `we` decode; nor a beat left high under an instruction that is not its own (`load_beat` under
# a store, `store_beat` under a load). It never runs Lean: that the table is the model is the build's to say.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../../../.." && pwd)
LEAN=${LEAN_TABLE:-$ROOT/SaltWorks/HDL/BusClockTable.lean}
command -v iverilog >/dev/null 2>&1 || { echo "⛔ no iverilog: NOTHING WAS COMPARED"; exit 2; }
TD=$(mktemp -d) && [ -d "$TD" ] || { echo "⛔ no scratch folder: nothing was run"; exit 2; }
trap 'rm -rf -- "${TD:?}"' EXIT

compare(){ # compare <table name> <rtl file> <lean file>
  local def=""; grep -q '^ *reg .*load_beat' "$2" && def=-DHAS_LOAD_BEAT
  iverilog -g2005 $def -o "$TD/t.vvp" "$HERE/tb_one_clock.v" "$2" 2> "$TD/err" || { echo "⛔ $1: it does not compile"; head -3 "$TD/err"; return 2; }
  vvp -n "$TD/t.vvp" > "$TD/cells" || { echo "⛔ $1: the simulation failed"; return 2; }
  python3 -I - "$1" "$3" "$TD/cells" <<'PY'
import os, re, sys
sys.stdout.reconfigure(errors="backslashreplace") # a locale without these signs: the hook's own print would end with 1
sys.excepthook = lambda k, e, t: (print("⛔ %s: could not look: %s: %s" % (sys.argv[1], k.__name__, e), flush=True), os._exit(2))
name, lean, cells = sys.argv[1:]
m = re.search(r"-- TABLE %s .*?\n(.*?)-- END TABLE %s\n" % (name, name), open(lean, encoding="utf-8").read(), re.S)
if not m: print("⛔ %s: no table of that name in %s" % (name, lean)); sys.exit(2)
body = "\n".join(l.split("--")[0] for l in m.group(1).split("\n") if not l.startswith("def "))
want = [int(x) for x in re.findall(r"[0-9]+", body)]
if len(want) != 256: print("⛔ %s: %d numbers in the table, not 256" % (name, len(want))); sys.exit(2)
rows = [l.split() for l in open(cells) if l.startswith("CELL ")]
if len(rows) != 512 or len({tuple(r[1:6]) for r in rows}) != 512:
    print("⛔ %s: %d cases driven, not 512" % (name, len(rows))); sys.exit(2)
bad = []
for _, st, sof, ph, q, w, _, got, pins in rows:
    st, sof, ph, q, w = map(int, (st, sof, ph, q, w))
    exp = want[16 * st + 8 * sof + 4 * (ph == 3) + 2 * q + w]
    if got != str(exp) or pins != "1":
        k = ("idle", "fetch", "load", "store")[st // 4]
        bad.append("   %s%s%s, phase %d, sof=%d req=%d we=%d: the table says %d, the RTL did %s%s" % (
            k, " beat" if st & 2 else "", " owed" if st & 1 else "", ph, sof, q, w, exp, got,
            "" if pins == "1" else ", and phase, phase_pins or the byte lane is wrong"))
if bad:
    print("⛔ %s: %d of 512 cases differ from the Lean model" % (name, len(bad)))
    print("\n".join(bad[:12])); sys.exit(1)
print("✅ %s: the RTL does what the Lean model says at every state and input, 512 cases of one clock" % name)
PY
}

M="$ROOT/SaltWorks/Silicon/RTL/busadapt8.v"; F="$ROOT/SaltWorks/Silicon/Fabricated/01e19f7/src/busadapt8.v"
if [ "${1:-}" != "--selftest" ]; then
  [ "$#" -eq 0 ] || { echo "usage: run_one_clock.sh [--selftest]" >&2; exit 2; }
  compare master "$M" "$LEAN"; a=$?
  compare submitted "$F" "$LEAN"; b=$?
  if [ "$a" -gt 1 ] || [ "$b" -gt 1 ]; then exit 2; fi
  [ "$a$b" = 00 ]; exit
fi

fail=0
want_rc(){ if [ "$2" = "$3" ]; then echo "  ok   $1 (rc $3)"; else echo "  FAIL $1: rc $3, wanted $2"; head -3 "$TD/out"; fail=1; fi; }
fault(){ # fault <what> <table> <rtl> <old> <new>: the old text must stand exactly once, or no fault was made
  python3 -I - "$3" "$TD/x.v" "$4" "$5" <<'PY' || { echo "  FAIL $1: the text to change does not stand exactly once"; fail=1; return; }
import sys
s = open(sys.argv[1], encoding="utf-8").read()
if s.count(sys.argv[3]) != 1: sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(s.replace(sys.argv[3], sys.argv[4]))
PY
  compare "$2" "$TD/x.v" "$LEAN" > "$TD/out" 2>&1; want_rc "$1" 1 $?
}
echo "run_one_clock --selftest"
compare master "$M" "$LEAN" > "$TD/out" 2>&1;    want_rc "control: master's file, unchanged" 0 $?
compare submitted "$F" "$LEAN" > "$TD/out" 2>&1; want_rc "control: the submitted file, unchanged" 0 $?
compare master "$F" "$LEAN" > "$TD/out" 2>&1;    want_rc "the submitted file against master's table" 1 $?
compare submitted "$M" "$LEAN" > "$TD/out" 2>&1; want_rc "master's file against the submitted table" 1 $?
for t in master submitted; do
  if [ $t = master ]; then R=$M; else R=$F; fi
  fault "$t: no mem_retire_now in the guard"    $t "$R" '(fetch_owed || mem_retire_now) && !instr_avail' 'fetch_owed && !instr_avail'
  fault "$t: no instr_avail in the guard"       $t "$R" '(fetch_owed || mem_retire_now) && !instr_avail' '(fetch_owed || mem_retire_now)'
  fault "$t: no fetch_owed in the guard"        $t "$R" '(fetch_owed || mem_retire_now) && !instr_avail' 'mem_retire_now && !instr_avail'
  fault "$t: fetch_owed is not cleared"         $t "$R" 'else if (instr_avail)          fetch_owed <= 1'"'b0;" ''
  fault "$t: a store's words change places"     $t "$R" '(kind == T_STORE && store_beat) ? c_dmem_wdata' '(kind == T_STORE && !store_beat) ? c_dmem_wdata'
  fault "$t: two byte lanes change places"      $t "$R" "(phase == 2'd1) ? out_word[15:8]" "(phase == 2'd1) ? out_word[23:16]"
  fault "$t: sof does not reset the phase"      $t "$R" "else if (sof) phase <= 2'd0;" ''
done
fault "master: a load retires on its address loop" master "$M" '(kind == T_LOAD)  ? load_beat' "(kind == T_LOAD)  ? 1'b1"
sed 's/-- END TABLE master/-- END/' "$LEAN" > "$TD/l1"; compare master "$M" "$TD/l1" > "$TD/out" 2>&1; want_rc "a table without its end marker" 2 $?
python3 -I - "$LEAN" "$TD/l2" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read(); i = s.index("-- TABLE master"); j = s.index("92, 92", i)
open(sys.argv[2], "w", encoding="utf-8").write(s[:j] + "92, 93" + s[j + 6:])
PY
compare master "$M" "$TD/l2" > "$TD/out" 2>&1; want_rc "one number of the table changed" 1 $?
compare master "$M" "$TD/none" > "$TD/out" 2>&1; want_rc "a table file that is not there" 2 $?
L1=$(locale -a 2>/dev/null | grep -iE '8859-?1$' | sed -n 1p) # python3 -I looks at the locale alone
if [ -n "$L1" ]; then ( export LC_ALL="$L1"; compare master "$M" "$TD/none" ) > "$TD/out" 2>&1; want_rc "the same, in a locale without these signs" 2 $?
else echo "  --   not run: the same in a locale without these signs (none here)"; fi
compare master "$M" "$TD" > "$TD/out" 2>&1; want_rc "a table file that cannot be read" 2 $?
if [ "$fail" = 0 ]; then echo "✅ every fault was seen, and the unchanged files pass"; else echo "⛔ the comparison is not to be believed"; fi
exit "$fail"
