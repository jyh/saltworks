#!/bin/bash
# harden_docker_test.sh — harden_run.sh stops the Docker that it started, on every way out, and no other; it ends no process by a search.
#
# THE WHOLE SCRIPT IS RUN, not a block cut out of it. It is copied to a scratch folder with ONE line changed, the path of the build
# marker, so that the real marker is never touched; the test refuses unless that line is there exactly once. The copy finds a saltqueue.sh
# of three stubs beside it, so no real ticket is taken. docker, open, osascript, kill, pgrep and sleep are exported functions that write a log:
# nothing real is started, asked to quit or ended.   usage: bash harden_docker_test.sh [path of the runner]
set -u
HERE="$(cd -P "$(dirname "$0")" && pwd)"; SRC="${1:-$HERE/harden_run.sh}"
refuse() { echo "⛔ REFUSED: $* This test is stale, NOT passing." >&2; exit 2; }
[ -r "$SRC" ] || refuse "cannot read $SRC."
[ "$(grep -c '^LOCK=/tmp/salt-fleet-build.lock$' "$SRC")" = 1 ] || refuse "the line that names the build marker is not there exactly once."
DIGEST=$(sed -n 's/^WANT_DIGEST=\(sha256:[0-9a-f]*\).*/\1/p' "$SRC"); PDKV=$(sed -n 's/^PDKV=\([0-9a-f]*\).*/\1/p' "$SRC")
[ -n "$DIGEST" ] && [ -n "$PDKV" ] || refuse "the digest or the PDK version could not be read."

HDT_DIR=$(mktemp -d) || exit 2
trap 'rm -rf "${HDT_DIR:?}"' EXIT
mkdir -p "$HDT_DIR/repo/docs/silicon-tools" "$HDT_DIR/w" "$HDT_DIR/home/.volare/volare/sky130/versions/$PDKV"
sed "s|^LOCK=/tmp/salt-fleet-build.lock\$|LOCK=$HDT_DIR/marker|" "$SRC" > "$HDT_DIR/repo/docs/silicon-tools/harden_run.sh"
echo '{}' > "$HDT_DIR/w/config-t.json"; : > "$HDT_DIR/w/tt_block_6x2_pg.def"

mkdir -p "$HDT_DIR/repo/tools"
cat > "$HDT_DIR/repo/tools/saltqueue.sh" <<'EOF_Q'
q_take() { log TICKET-TAKEN; }
q_wait() { [ "$WAITSIG" = 1 ] && builtin kill -TERM $$; return 0; }
q_release() { log TICKET-BACK; }
EOF_Q

log() { echo "$*" >> "$HDT_DIR/log"; }
docker() { case "$1" in
  info)  [ "$(cat "$HDT_DIR/up")" = 1 ] ;;
  image) echo "librelane@$SHOWN" ;;
  run)   log RUN; [ "$SIGNAL" = 1 ] && builtin kill -TERM $$; return 0 ;;
esac; }
open() { log OPEN; [ "$COMES" = 1 ] && echo 1 > "$HDT_DIR/up"; return 0; }
osascript() { if [ -d "$HDT_DIR/marker" ]; then log QUIT marker-held; else log QUIT marker-gone; fi; [ "$OBEYS" = 1 ] && echo 0 > "$HDT_DIR/up"; return 0; }
pgrep() { log PGREP; echo 4242; }
kill() { log KILL "$*"; }
sleep() { :; }
export -f log docker open osascript pgrep kill sleep
export HDT_DIR

fail=0
drive() { # drive <up before> <comes up when opened> <obeys quit> <signal during the run> <digest shown> [<signal in the wait>]
  : > "$HDT_DIR/log"; echo "$1" > "$HDT_DIR/up"
  COMES=$2 OBEYS=$3 SIGNAL=$4 SHOWN=$5 WAITSIG=${6:-0} HOME="$HDT_DIR/home" WORKDIR="$HDT_DIR/w" bash "$HDT_DIR/repo/docs/silicon-tools/harden_run.sh" t > "$HDT_DIR/out" 2>&1; rc=$?
}
want() { # want <label> <what> <expected> <got>
  if [ "$3" = "$4" ]; then printf '  ok   %-34s %-28s %s\n' "$1" "$2" "$4"
  else printf '  FAIL %-34s %-28s %s, wanted %s\n' "$1" "$2" "$4" "$3"; fail=$((fail + 1)); fi
}
n() { grep -c "^$1" "$HDT_DIR/log"; }
said() { grep -c "$1" "$HDT_DIR/out"; }
always() { want "$1" "processes ended or searched" 0 "$(($(n KILL) + $(n PGREP)))"; want "$1" "marker left behind" no "$([ -e "$HDT_DIR/marker" ] && echo yes || echo no)"; want "$1" "ticket given back" yes "$([ "$(n TICKET-BACK)" -ge 1 ] && echo yes || echo no)"; }

L="an ordinary run";               drive 0 1 1 0 "$DIGEST"; want "$L" RUN 1 "$(n RUN)"; want "$L" "asked to quit" 1 "$(n QUIT)"; want "$L" "while the marker is held" 1 "$(n 'QUIT marker-held')"; always "$L"
L="Docker was running before";     drive 1 1 1 0 "$DIGEST"; want "$L" RUN 1 "$(n RUN)"; want "$L" "asked to quit" 0 "$(n QUIT)"; want "$L" "says so" 1 "$(said 'Docker was up before')"; always "$L"
L="it does not quit when asked";   drive 0 1 0 0 "$DIGEST"; want "$L" "asked to quit" 1 "$(n QUIT)"; want "$L" "says so" 1 "$(said 'Docker is STILL UP')"; always "$L"
L="abort: another digest";         drive 0 1 1 0 sha256:0;  want "$L" "exit code" 3 "$rc"; want "$L" RUN 0 "$(n RUN)"; want "$L" "asked to quit" 1 "$(n 'QUIT marker-held')"; always "$L"
L="abort: the daemon never answers"; drive 0 0 1 0 "$DIGEST"; want "$L" "exit code" 1 "$rc"; want "$L" "asked to quit" 1 "$(n 'QUIT marker-held')"; always "$L"
L="abort: digest, not our Docker"; drive 1 1 1 0 sha256:0;  want "$L" "exit code" 3 "$rc"; want "$L" "asked to quit" 0 "$(n QUIT)"; always "$L"
L="a signal during the run";       drive 0 1 1 1 "$DIGEST"; want "$L" "exit code" 143 "$rc"; want "$L" "asked to quit" 1 "$(n 'QUIT marker-held')"; want "$L" "went on after it" 0 "$(said 'DRV GATE')"; always "$L"
L="a signal in the wait";           drive 0 1 1 0 "$DIGEST" 1; want "$L" "exit code" 143 "$rc"; want "$L" "Docker started" 0 "$(n OPEN)"; want "$L" RUN 0 "$(n RUN)"; always "$L"
# the log must still be read after the runner's last line: a runner that searches in its EXIT trap, behind the verdict, has to be seen
if [ -z "${HDT_INNER:-}" ]; then
  sed "s|^trap 'st=\$?; docker_down;|trap 'st=\$?; pgrep -f x; docker_down;|" "$SRC" > "$HDT_DIR/late.sh"
  cmp -s "$SRC" "$HDT_DIR/late.sh" && refuse "the EXIT trap was not found for the last control."
  HDT_INNER=1 bash "$0" "$HDT_DIR/late.sh" > "$HDT_DIR/late.out" 2>&1; want "control: a search behind the verdict" "exit code of this test" 1 "$?"
fi
[ "$fail" -eq 0 ] && { echo "harden_docker_test: PASS (eight cases, one control)"; exit 0; }
echo "harden_docker_test: FAILED ($fail)"; exit 1
