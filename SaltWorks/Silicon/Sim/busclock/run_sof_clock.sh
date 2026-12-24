#!/bin/bash
# run_sof_clock.sh: is the model in SaltWorks/HDL/BusSof.lean RIGHT about the core and the adapter together?
#
#   run_sof_clock.sh             # compare both designs with the two tables at the end of that file
#   run_sof_clock.sh --selftest  # the comparison can go red: a fault for each thing that the model says
#
# BusSof.lean says what `sof` does to the instructions: none runs twice, none is lost. The kernel checks
# that each table IS its model (`*_sof_table_is_the_model`). This reads the same numbers out of the same
# file and drives plane32bus (core32 + busadapt8) through them, one clock each. It also asks the core for
# its decode of all 1,024 pairs of opcode and funct3, for the model has the decode and not the word.
#
# exit 0 agree · 1 something differs · 2 could not look (a tool that is missing or does not start, no table, a wrong number of cases,
#        a simulation that does not end)
# WHAT IT DOES NOT SEE: states of the bus that do not occur (run_one_clock.sh drives those), the
# addresses, the data, reset, and `finished`, which is history and not a register; nor a `load_beat` left
# high under a fetch, for the code shows the beat of the kind that is on the bus. It never runs Lean.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../../../.." && pwd)
LEAN=${LEAN_TABLE:-$ROOT/SaltWorks/HDL/BusSof.lean}
for t in iverilog vvp python3 grep; do command -v $t >/dev/null 2>&1 || { echo "⛔ no $t: NOTHING WAS COMPARED"; exit 2; }; done
TD=$(mktemp -d) && [ -d "$TD" ] || { echo "⛔ no scratch folder: nothing was run"; exit 2; }
trap 'rm -rf -- "${TD:?}"' EXIT

compare(){ # compare <table name> <folder with the three rtl files> <lean file>
  local def=""; grep -q '^ *reg .*load_beat' "$2/busadapt8.v" && def=-DHAS_LOAD_BEAT
  iverilog -g2005 $def -o "$TD/t.vvp" "$HERE/tb_sof_clock.v" "$2/plane32bus.v" "$2/core32.v" "$2/busadapt8.v" 2> "$TD/err" \
    || { echo "⛔ $1: it does not compile"; head -3 "$TD/err"; return 2; }
  python3 -I - "$1" "$3" "$TD/t.vvp" "${SIM_LIMIT:-120}" <<'PY'
import os, re, subprocess, sys
sys.stdout.reconfigure(errors="backslashreplace") # a locale without these signs: the hook's own print would end with 1
sys.excepthook = lambda k, e, t: (print("⛔ %s: could not look: %s: %s" % (sys.argv[1], k.__name__, e), flush=True), os._exit(2))
name, lean, sim, limit = sys.argv[1:]
cells = subprocess.run(["vvp", "-n", sim], stdout=subprocess.PIPE, timeout=float(limit), check=True).stdout.decode().split("\n")
m = re.search(r"-- SOFTABLE %s .*?\n(.*?)-- END SOFTABLE %s\n" % (name, name), open(lean, encoding="utf-8").read(), re.S)
if not m: print("⛔ %s: no table of that name in %s" % (name, lean)); sys.exit(2)
body = "\n".join(l.split("--")[0] for l in m.group(1).split("\n") if not l.startswith("def "))
want = [int(x) for x in re.findall(r"[0-9]+", body)]
if len(want) != 432: print("⛔ %s: %d numbers in the table, not 432" % (name, len(want))); sys.exit(2)
rows = [l.split() for l in cells if l.startswith("CELL ")]
decs = [l.split() for l in cells if l.startswith("DEC ")]
if len(rows) != 4800 or len({tuple(r[1:5]) for r in rows}) != 4800 or len(decs) != 4096 or len({tuple(r[1:5]) for r in decs}) != 4096:
    print("⛔ %s: %d clocks and %d decodes driven, not 4800 and 4096" % (name, len(rows), len(decs))); sys.exit(2)
hit = {(int(r[1]), int(r[3]), int(r[6]), int(r[7])) for r in rows}
if len(hit) != 432: print("⛔ %s: the words reach %d of the table's 432 numbers" % (name, len(hit))); sys.exit(2)
bad = []
for _, row, h, sof, a, _, ch, ca, got, exact in rows:
    row, sof, ch, ca = int(row), int(sof), int(ch), int(ca)
    exp = want[18 * row + 6 * ch + 3 * sof + ca]
    if got != str(exp) or exact != "1":
        bad.append("   %s, phase %d, holds word %s, sof=%d, word %s arrives: the table says %d, the RTL did %s%s" % (
            ("fetch", "fetch owed", "load", "load beat", "store", "store beat")[row // 4], row % 4, h, sof, a, exp, got,
            "" if exact == "1" else ", and instr_r is not the right word"))
nd = 0
for _, path, fill, op, f3, _, q, w in decs:
    mem = f3 == "2" and op in ("3", "35")
    if (q, w) != ("1" if mem else "0", "1" if mem and op == "35" else "0"):
        nd += 1
        if nd < 5: bad.append("   the core's decode of opcode %s, funct3 %s (%s): req %s we %s" % (op, f3, "arriving" if path == "1" else "held", q, w))
if bad:
    print("⛔ %s: %d differences from the Lean model, in 4800 clocks and 4096 decodes" % (name, len(bad) + max(0, nd - 4)))
    print("\n".join(bad[:12])); sys.exit(3)
print("✅ %s: core and adapter do what the Lean model says: 4800 clocks over its 432 cases, and 4096 decodes" % name)
PY
  case $? in 0) return 0 ;; 3) return 1 ;; 2) ;; *) echo "⛔ $1: python3 ended without a verdict: NOTHING WAS COMPARED" ;; esac
  return 2 # 1 is python's own word for "I did not start", so it is not taken for "differs"
}

M="$ROOT/SaltWorks/Silicon/RTL"; F="$ROOT/SaltWorks/Silicon/Fabricated/01e19f7/src"
if [ "$*" != "--selftest" ]; then
  [ "$#" -eq 0 ] || { echo "usage: run_sof_clock.sh [--selftest]" >&2; exit 2; }
  compare master "$M" "$LEAN"; a=$?
  compare submitted "$F" "$LEAN"; b=$?
  if [ "$a" -gt 1 ] || [ "$b" -gt 1 ]; then exit 2; fi
  [ "$a$b" = 00 ]; exit
fi

fail=0
want_rc(){ # want_rc <what> <wanted> <got> [<words that the output must have>]
  if [ "$2" = "$3" ] && { [ -z "${4:-}" ] || grep -qF -- "$4" "$TD/out"; }; then echo "  ok   $1 (rc $3)"; else echo "  FAIL $1: rc $3, wanted $2${4:+ and the words: $4}"; head -3 "$TD/out"; fail=1; fi; }
fault(){ # fault <what> <table> <rtl folder> <file> <old> <new>: the old text must stand exactly once, or no fault was made
  mkdir -p "$TD/x"; cp "$3/plane32bus.v" "$3/core32.v" "$3/busadapt8.v" "$TD/x/"
  python3 -I - "$3/$4" "$TD/x/$4" "$5" "$6" <<'PY' || { echo "  FAIL $1: the text to change does not stand exactly once"; fail=1; return; }
import sys
s = open(sys.argv[1], encoding="utf-8").read()
if s.count(sys.argv[3]) != 1: sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(s.replace(sys.argv[3], sys.argv[4]))
PY
  compare "$2" "$TD/x" "$LEAN" > "$TD/out" 2>&1; want_rc "$1" 1 $?
}
echo "run_sof_clock --selftest"
compare master "$M" "$LEAN" > "$TD/out" 2>&1;    want_rc "control: master's design, unchanged" 0 $?
compare submitted "$F" "$LEAN" > "$TD/out" 2>&1; want_rc "control: the submitted design, unchanged" 0 $?
compare master "$F" "$LEAN" > "$TD/out" 2>&1;    want_rc "the submitted design against master's table" 1 $?
compare submitted "$M" "$LEAN" > "$TD/out" 2>&1; want_rc "master's design against the submitted table" 1 $?
G='(fetch_owed || mem_retire_now) && !instr_avail'
for t in master submitted; do
  if [ $t = master ]; then R=$M; else R=$F; fi
  fault "$t: no mem_retire_now in the guard"      $t "$R" busadapt8.v "$G" 'fetch_owed && !instr_avail'
  fault "$t: no instr_avail in the guard"         $t "$R" busadapt8.v "$G" '(fetch_owed || mem_retire_now)'
  fault "$t: no fetch_owed in the guard"          $t "$R" busadapt8.v "$G" 'mem_retire_now && !instr_avail'
  fault "$t: a new word is not seen in its clock" $t "$R" busadapt8.v "assign c_instr      = (kind == T_FETCH && phase == 2'd3)" "assign c_instr      = (1'b0)"
  fault "$t: instr_r takes a load's data"         $t "$R" busadapt8.v 'if (kind == T_FETCH) instr_r <=' 'if (kind != T_STORE) instr_r <='
  fault "$t: sof does not reset the phase"        $t "$R" busadapt8.v "else if (sof) phase <= 2'd0;" ''
  fault "$t: the core asks for memory on lb"      $t "$R" core32.v 'wire is_load_w  = is_load  & is_word;' 'wire is_load_w  = is_load;'
  fault "$t: the core drops sw's we"              $t "$R" core32.v 'assign dmem_we    = is_store_w;' "assign dmem_we    = 1'b0;"
done
sed 's/-- END SOFTABLE master/-- END/' "$LEAN" > "$TD/l1"; compare master "$M" "$TD/l1" > "$TD/out" 2>&1; want_rc "a table without its end marker" 2 $?
python3 -I - "$LEAN" "$TD/l2" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8").read(); i = s.index("-- SOFTABLE master"); j = s.index("257", i)
open(sys.argv[2], "w", encoding="utf-8").write(s[:j] + "256" + s[j + 3:])
PY
compare master "$M" "$TD/l2" > "$TD/out" 2>&1; want_rc "one number of the table changed" 1 $?
compare master "$M" "$TD/none" > "$TD/out" 2>&1; want_rc "a table file that is not there" 2 $?
L1=$(locale -a 2>/dev/null | grep -iE '8859-?1$' | sed -n 1p) # python3 -I looks at the locale alone
if [ -n "$L1" ]; then ( export LC_ALL="$L1"; compare master "$M" "$TD/none" ) > "$TD/out" 2>&1; want_rc "the same, in a locale without these signs" 2 $?
else echo "  --   not run: the same in a locale without these signs (none here)"; fi
compare master "$M" "$TD" > "$TD/out" 2>&1; want_rc "a table file that cannot be read" 2 $?
NEVER='module never; reg r; initial begin r = 1; while (r) r = 1; end endmodule'
mkdir "$TD/n"; cp "$M/plane32bus.v" "$M/core32.v" "$M/busadapt8.v" "$TD/n/"; echo "$NEVER" >> "$TD/n/core32.v"
( SIM_LIMIT=3; compare master "$TD/n" "$LEAN" ) > "$TD/out" 2>&1; want_rc "a simulation that does not end" 2 $? TimeoutExpired
P=$(command -v python3); mkdir "$TD/p1" "$TD/p2"; printf '#!/bin/sh\nexit 1\n' > "$TD/p1/python3"; chmod +x "$TD/p1/python3"
( PATH="$TD/p1:$PATH"; compare master "$M" "$LEAN" ) > "$TD/out" 2>&1; want_rc "a python3 that does not start" 2 $? "ended without a verdict"
printf '#!/bin/sh\nshift 2; { echo "import sys; sys.stdout = None"; cat; } | "%s" -I - "$@"\n' "$P" > "$TD/p2/python3"; chmod +x "$TD/p2/python3"
( PATH="$TD/p2:$PATH"; compare master "$M" "$LEAN" ) > "$TD/out" 2>&1; want_rc "a python3 without reconfigure, as before 3.7" 2 $? "ended without a verdict"
( compare master "$M" "$LEAN" ) 2> "$TD/out" >&-; want_rc "no stdout to say it on" 2 $?
SELF="$HERE/run_sof_clock.sh"
LEAN_TABLE="$TD/l1" bash "$SELF" > "$TD/out" 2>&1; want_rc "the whole script, one of its two tables cut short" 2 $?
LEAN_TABLE="$TD/l2" bash "$SELF" > "$TD/out" 2>&1; want_rc "the whole script, one number of one table changed" 1 $?
bash "$SELF" 2> "$TD/out" >&-; want_rc "the whole script without a stdout" 2 $?
bash "$SELF" more > "$TD/out" 2>&1; want_rc "a word that it does not know" 2 $?
if [ "$fail" = 0 ]; then echo "✅ every fault was seen, and the unchanged designs pass"; else echo "⛔ the comparison is not to be believed"; fi
exit "$fail"
