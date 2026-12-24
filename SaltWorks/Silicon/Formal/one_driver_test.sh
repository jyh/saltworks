#!/bin/sh
# one_driver_test.sh : one_driver.ys on small designs, each with its verdict known; and every checker that asks `check -assert` asks it there.
# usage: sh one_driver_test.sh      (yosys; seconds)      0: all as wanted; 1: not; 2: could not look
H=$(cd "$(dirname "$0")" && pwd) || exit 2; ROOT=$(cd "$H/../../.." && pwd) || exit 2
command -v yosys > /dev/null 2>&1 || { echo "yosys is not here"; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/one_driver.XXXXXX") || exit 2; trap 'rm -rf "${T:?}"' EXIT
n=0; bad=0
ask() { # want(one|two|blind|early) label body (blind: `check` alone passes it; early: yosys ends before `check`): a module with the inputs a, b and the outputs y, z; `y` is what is planted
  n=$((n + 1)); w=$1
  printf 'module hi(output wire o); assign o = 1; endmodule\nmodule lo(output wire o); assign o = 0; endmodule\nmodule t(input wire a, b, output wire y, z);\n  assign z = a ^ b;\n  %s\nendmodule\n' "$3" > "$T/$n.v"
  R="read_verilog $T/$n.v; hierarchy -check -top t; proc -noopt; flatten"
  if yosys -q -p "$R; script $H/one_driver.ys; select -assert-count 1 t:\$xor; select -assert-none t:one_driver_*" > "$T/$n.log" 2>&1; then got=one
  elif grep -q "ERROR: Found [0-9]* problems in 'check -assert'" "$T/$n.log" && grep -Eq 'multiple conflicting drivers|conflicting with a constant' "$T/$n.log"; then got=two
  elif grep -q 'ERROR: Cell port .* is driving constant bits' "$T/$n.log"; then got=early
  else tail -n 2 "$T/$n.log"; exit 2; fi
  if [ "$w" = blind ]; then if yosys -q -p "$R; check -assert" > "$T/$n.old" 2>&1; then w=two; else w='two, and check alone passing it'; fi; fi
  if [ "$got" = "$w" ]; then echo "ok    $got: $2"; else echo "FAIL  wanted $w, got $got: $2"; bad=1; fi
}
ask one   'a gate'                             'assign y = a & b;'
ask one   'a constant'                         "assign y = 1'b1;"
ask one   'a tie cell'                         'hi h(.o(y));'
ask one   'two nets on one constant'           "wire k; assign k = 1'b0; assign y = k;"
ask two   'a gate and its inverse'             'assign y = a & b; assign y = ~y;'
ask two   'a gate and an input'                'assign y = a & b; assign y = a;'
ask two   'a constant and an input'            "assign y = 1'b1; assign y = a;"
ask two   'a gate and a constant'              "assign y = a & b; assign y = 1'b0;"
ask blind 'tied to 0, then to 1'               "assign y = 1'b0; assign y = 1'b1;"
ask blind 'tied to 1, then to 0'               "assign y = 1'b1; assign y = 1'b0;"
ask blind 'two tie cells'                      'lo l(.o(y)); hi h(.o(y));'
ask early 'a tie cell and a constant'          "lo l(.o(y)); assign y = 1'b1;"
ask blind 'tied through a second name'         "wire k; assign k = 1'b0; assign y = k; assign y = 1'b1;"
ask two   'tied to 0, then to x'               "assign y = 1'b0; assign y = 1'bx;"
# No checker asks `check -assert` by itself; and here is where it is asked.
( cd "$ROOT" && grep -rlF "check -assert" --include='*.sh' --include='*.py' --include='*.ys' SaltWorks docs ) | sort > "$T/say"
( cd "$ROOT" && grep -rlF "one_driver.ys" --include='*.sh' --include='*.py' SaltWorks docs ) | grep -v one_driver_test.sh | sort > "$T/use"
[ -s "$T/say" ] && [ -s "$T/use" ] || { echo "no checker found in $ROOT"; exit 2; }
if ( cd "$ROOT" && xargs grep -nE "(^|; *)check -assert *(;|\"|$)" < "$T/say" ) | grep -v '^SaltWorks/Silicon/Formal/one_driver' > "$T/bare"; then
  echo "FAIL  asked without one_driver.ys:"; cut -c1-160 "$T/bare"; bad=1
else echo "ok    $(wc -l < "$T/use" | tr -d ' ') checkers ask through one_driver.ys, none by itself: $(sed 's/.*\///' "$T/use" | tr '\n' ' ')"; fi
[ $bad = 0 ] && echo "ONE DRIVER: all as wanted"
exit $bad
