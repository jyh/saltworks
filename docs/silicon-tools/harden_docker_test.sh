#!/bin/sh
# harden_docker_test.sh — harden_run.sh stops only the Docker that it started, and ends no process by a search.
#
# The two blocks under test are CUT OUT of harden_run.sh by anchor at run time (as harden_verdict_test.sh does), so this test
# moves with the runner or refuses. `docker`, `open`, `osascript`, `kill`, `pgrep` and `sleep` are stubs that write a log: nothing real
# is started, asked to quit or ended, whatever the block says.
set -u
HERE="$(cd -P "$(dirname "$0")" && pwd)"
SRC="${1:-$HERE/harden_run.sh}"
[ -r "$SRC" ] || { echo "harden_docker_test: cannot read $SRC" >&2; exit 2; }
UP=$(awk '/^# DOCKER UP$/{f=1} /^GOT=\$\(docker image inspect/{f=0} f{print}' "$SRC")
DOWN=$(awk '/^say "--- daemon down/{f=1} /^say "ARM \$TAG DONE"$/{f=0} f{print}' "$SRC")
# the runner before 2026-12-22 has no "# DOCKER UP" line: its first block starts at the `open` line
[ -n "$UP" ] || UP=$(awk '/^open -a Docker/{f=1} /^GOT=\$\(docker image inspect/{f=0} f{print}' "$SRC")
[ -n "$UP" ] && [ -n "$DOWN" ] || { echo "⛔ REFUSED: a block was not found in $SRC — an anchor moved. This test is stale, NOT passing." >&2; exit 2; }

T=$(mktemp -d) || exit 2
trap 'rm -rf "${T:?}"' EXIT
fail=0
drive() { # drive <daemon up before: 0|1> <does it obey quit: 0|1>
  : > "$T/log"; echo "$1" > "$T/up"
  T="$T" OBEY="$2" bash -c '
    say(){ echo "SAY $*" >> "$T/log"; }
    docker(){ [ "$(cat "$T/up")" = 1 ]; }
    open(){ echo "OPEN $*" >> "$T/log"; echo 1 > "$T/up"; }
    osascript(){ echo "QUIT" >> "$T/log"; [ "$OBEY" = 1 ] && echo 0 > "$T/up"; return 0; }
    pgrep(){ echo "PGREP $*" >> "$T/log"; echo 4242; }
    kill(){ echo "KILL $*" >> "$T/log"; }
    sleep(){ :; }
    '"$UP"'
    '"$DOWN" >/dev/null 2>&1
}
want() { # want <label> <word> <yes|no>
  if grep -q "^$2" "$T/log"; then got=yes; else got=no; fi
  if [ "$got" = "$3" ]; then printf '  ok   %-44s %s: %s\n' "$1" "$2" "$got"
  else printf '  FAIL %-44s %s: %s, wanted %s\n' "$1" "$2" "$got" "$3"; fail=$((fail + 1)); fi
}
drive 0 1; L="not running before, quits when asked"; want "$L" OPEN yes; want "$L" QUIT yes; want "$L" KILL no; want "$L" PGREP no
drive 1 1; L="running before (somebody else's)";      want "$L" QUIT no;  want "$L" KILL no;  want "$L" PGREP no; want "$L" "SAY Docker was up before" yes
drive 0 0; L="started here, does not quit";           want "$L" QUIT yes; want "$L" KILL no;  want "$L" PGREP no; want "$L" "SAY ⛔ Docker is STILL UP" yes
[ "$fail" -eq 0 ] && { echo "harden_docker_test: PASS (three cases)"; exit 0; }
echo "harden_docker_test: FAILED ($fail)"; exit 1
