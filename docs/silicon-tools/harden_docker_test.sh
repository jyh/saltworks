#!/bin/bash
# harden_docker_test.sh — harden_run.sh stops the Docker that it started, on every way out, and no other; it ends no process by a search.
#
# THE WHOLE SCRIPT IS RUN, not a block cut out of it. It is copied to a scratch folder with ONE line changed, the path of the build
# marker, so that the real marker is never touched; the test refuses unless that line is there exactly once. The copy stands alone, so it
# finds no saltqueue.sh and takes no ticket. docker, open, osascript, kill, pgrep and sleep are exported functions that write a log:
# nothing real is started, asked to quit or ended.   usage: bash harden_docker_test.sh [path of the runner]
set -u
HERE="$(cd -P "$(dirname "$0")" && pwd)"; SRC="${1:-$HERE/harden_run.sh}"
refuse() { echo "⛔ REFUSED: $* This test is stale, NOT passing." >&2; exit 2; }
[ -r "$SRC" ] || refuse "cannot read $SRC."
[ "$(grep -c '^LOCK=/tmp/salt-fleet-build.lock$' "$SRC")" = 1 ] || refuse "the line that names the build marker is not there exactly once."
DIGEST=$(sed -n 's/^WANT_DIGEST=\(sha256:[0-9a-f]*\).*/\1/p' "$SRC"); PDKV=$(sed -n 's/^PDKV=\([0-9a-f]*\).*/\1/p' "$SRC")
[ -n "$DIGEST" ] && [ -n "$PDKV" ] || refuse "the digest or the PDK version could not be read."

T=$(mktemp -d) || exit 2
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/repo/docs/silicon-tools" "$T/w" "$T/home/.volare/volare/sky130/versions/$PDKV"
sed "s|^LOCK=/tmp/salt-fleet-build.lock\$|LOCK=$T/marker|" "$SRC" > "$T/repo/docs/silicon-tools/harden_run.sh"
echo '{}' > "$T/w/config-t.json"; : > "$T/w/tt_block_6x2_pg.def"

log() { echo "$*" >> "$T/log"; }
docker() { case "$1" in
  info)  [ "$(cat "$T/up")" = 1 ] ;;
  image) echo "librelane@$SHOWN" ;;
  run)   log RUN; [ "$SIGNAL" = 1 ] && builtin kill -TERM $$; return 0 ;;
esac; }
open() { log OPEN; [ "$COMES" = 1 ] && echo 1 > "$T/up"; return 0; }
osascript() { if [ -d "$T/marker" ]; then log QUIT marker-held; else log QUIT marker-gone; fi; [ "$OBEYS" = 1 ] && echo 0 > "$T/up"; return 0; }
pgrep() { log PGREP; echo 4242; }
kill() { log KILL "$*"; }
sleep() { :; }
export -f log docker open osascript pgrep kill sleep
export T

fail=0
drive() { # drive <up before> <comes up when opened> <obeys quit> <signal during the run> <digest shown>
  : > "$T/log"; echo "$1" > "$T/up"
  COMES=$2 OBEYS=$3 SIGNAL=$4 SHOWN=$5 HOME="$T/home" WORKDIR="$T/w" bash "$T/repo/docs/silicon-tools/harden_run.sh" t > "$T/out" 2>&1; rc=$?
}
want() { # want <label> <what> <expected> <got>
  if [ "$3" = "$4" ]; then printf '  ok   %-34s %-28s %s\n' "$1" "$2" "$4"
  else printf '  FAIL %-34s %-28s %s, wanted %s\n' "$1" "$2" "$4" "$3"; fail=$((fail + 1)); fi
}
n() { grep -c "^$1" "$T/log"; }
said() { grep -c "$1" "$T/out"; }
always() { want "$1" "processes ended or searched" 0 "$(($(n KILL) + $(n PGREP)))"; want "$1" "marker left behind" no "$([ -e "$T/marker" ] && echo yes || echo no)"; }

L="an ordinary run";               drive 0 1 1 0 "$DIGEST"; want "$L" RUN 1 "$(n RUN)"; want "$L" "asked to quit" 1 "$(n QUIT)"; want "$L" "while the marker is held" 1 "$(n 'QUIT marker-held')"; always "$L"
L="Docker was running before";     drive 1 1 1 0 "$DIGEST"; want "$L" RUN 1 "$(n RUN)"; want "$L" "asked to quit" 0 "$(n QUIT)"; want "$L" "says so" 1 "$(said 'Docker was up before')"; always "$L"
L="it does not quit when asked";   drive 0 1 0 0 "$DIGEST"; want "$L" "asked to quit" 1 "$(n QUIT)"; want "$L" "says so" 1 "$(said 'Docker is STILL UP')"; always "$L"
L="abort: another digest";         drive 0 1 1 0 sha256:0;  want "$L" "exit code" 3 "$rc"; want "$L" RUN 0 "$(n RUN)"; want "$L" "asked to quit" 1 "$(n 'QUIT marker-held')"; always "$L"
L="abort: the daemon never answers"; drive 0 0 1 0 "$DIGEST"; want "$L" "exit code" 1 "$rc"; want "$L" "asked to quit" 1 "$(n 'QUIT marker-held')"; always "$L"
L="abort: digest, not our Docker"; drive 1 1 1 0 sha256:0;  want "$L" "exit code" 3 "$rc"; want "$L" "asked to quit" 0 "$(n QUIT)"; always "$L"
L="a signal during the run";       drive 0 1 1 1 "$DIGEST"; want "$L" "exit code" 143 "$rc"; want "$L" "asked to quit" 1 "$(n 'QUIT marker-held')"; want "$L" "went on after it" 0 "$(said 'DRV GATE')"; always "$L"
[ "$fail" -eq 0 ] && { echo "harden_docker_test: PASS (seven cases)"; exit 0; }
echo "harden_docker_test: FAILED ($fail)"; exit 1
