#!/bin/sh
# equiv_spec_test.sh: does equiv_spec.sh say no, and does it say "could not run", when it should?
#
#   sh docs/ledger-tools/equiv_spec_test.sh [emitted.v]
#
# One output of the netlist is inverted in each third of the 96, one plant at a time; then one is driven twice, and a net is tied to 0 and to 1; then a file that yosys cannot read, a
# cell library that is not one, and a single arm. For each: the exit code, and whether the line "ALL 96 OUTPUTS" is printed.
# Written on 2026-12-23, because the tool found the fault in o64, printed NOT EQUIVALENT, and ended with that line and 0.
#
# EXIT 0 = every row as expected · 1 = a row is not · 2 = could not run (a plant did not change the file)
set -u
here=$(dirname "$0"); V=${1:-$here/../../SaltWorks/Silicon/RTL/mac_cell_signed.v}
T=$(mktemp -d "${TMPDIR:-/tmp}/equiv_spec_test.XXXXXX") || exit 2
trap 'rm -rf "${T:?}"' EXIT
bad=0
row() { # expected-exit all96(yes|no) label file [arm]
  ARM=${5:-} ; export ARM; [ -n "$ARM" ] || unset ARM
  sh "$here/equiv_spec.sh" "$4" > "$T/out" 2>&1; got=$?
  if grep -q 'ALL 96 OUTPUTS' "$T/out"; then all=yes; else all=no; fi
  if [ "$got" = "$1" ] && [ "$all" = "$2" ]; then w=ok; else w=WRONG; bad=1; fi
  printf '%-5s exit %s (want %s)  "ALL 96" %-3s (want %-3s)  %s\n' "$w" "$got" "$1" "$all" "$2" "$3"
}
row 0 yes 'the netlist as it is' "$V"
for k in 0 31 32 63 64 95; do
  sed "s/^\( *assign o$k = \)\(.*\);/\1~(\2);/" "$V" > "$T/o$k.v"
  cmp -s "$V" "$T/o$k.v" && { echo "could not plant a fault in o$k" >&2; exit 2; }
  row 1 no "output $k inverted" "$T/o$k.v"
done
for k in 5 40 90; do # the output is driven a second time, by its own inverse: no state is left, and SAT alone calls that equal
  sed "s/^endmodule/  sky130_fd_sc_hd__inv_1 twice (.A(o$k), .Y(o$k)); endmodule/" "$V" > "$T/twice$k.v"
  cmp -s "$V" "$T/twice$k.v" && { echo "could not drive o$k twice" >&2; exit 2; }
  row 2 no "output $k driven twice" "$T/twice$k.v"
done
sed 's/^endmodule/  wire tied; assign tied = 0; assign tied = 1; endmodule/' "$V" > "$T/tied.v"
cmp -s "$V" "$T/tied.v" && { echo "could not tie a net twice" >&2; exit 2; }
row 2 no 'a net tied to 0, then to 1' "$T/tied.v"
sed 's/^endmodule/endmodul/' "$V" > "$T/broken.v"
cmp -s "$V" "$T/broken.v" && { echo "could not break the file" >&2; exit 2; }
row 2 no 'a file that yosys cannot read' "$T/broken.v"
row 0 no 'one arm alone' "$V" wsh
# a yosys that says nothing, with 0, from its second call on: the counterexample of the first arm must still be the verdict
Y=$(command -v yosys); mkdir "$T/bin"; printf '#!/bin/sh\n[ -e "$ONCE" ] && exit 0\n: > "$ONCE"; exec "%s" "$@"\n' "$Y" > "$T/bin/yosys"; chmod +x "$T/bin/yosys"
P=$PATH; PATH=$T/bin:$P; export ONCE
ONCE=$T/once1; row 1 no 'output 0 inverted, and yosys falls silent after it' "$T/o0.v"
ONCE=$T/once2; row 2 no 'the netlist as it is, and yosys falls silent after the first arm' "$V"; PATH=$P
sh "$here/equiv_spec.sh" > "$T/out" 2>&1; got=$?; if [ $got = 2 ]; then w=ok; else w=WRONG; bad=1; fi; echo "$w    exit $got (want 2)  no file named"
echo 'not a library' > "$T/junk.lib"; LIB=$T/junk.lib; export LIB
row 2 no 'a cell library that is not one' "$V"
exit $bad
