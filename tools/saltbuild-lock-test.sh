#!/bin/bash
# saltbuild-lock-test.sh — ROW CK. Drives the REAL saltbuild.sh against a PRIVATE lock and a
# PRIVATE log, and asks the only question the row cares about: is contention now VISIBLE?
#
# ⛔⛔ NO ARM TOUCHES /tmp/salt-fleet-build.lock. Every arm sets SALTBUILD_LOCK to a path under
#   its own mktemp dir, and S0 PROVES the fleet lock was not the one used — a suite that can
#   wedge the fleet while testing the fleet's wedge-detector is the 08/26 defect this file's
#   own subject was written after (an earlier cut took the flock and rm -rf'd a live marker).
# ⭐ B IS THE ROW: a builder that WAITS AND THEN GIVES UP must leave a record. A log of
#   acquire/release alone is SURVIVORSHIP BIAS — it contains only the builds that won, and
#   omits exactly the events the 24.5-minute stall was. The abort arms are the whole point.
# ⭐ AND EVERY ABORT ARM ALSO ASSERTS THAT `ACQUIRED` IS ABSENT. "It logged an abort" and "it
#   did not also think it acquired the lock" are different claims, and only the pair is news.
set -u
export SALTBUILD_HOLD_FILE=""   # (a hold that stands on this box must not decide an arm; the lock test's section L makes its own)
HERE="$(cd "$(dirname "$0")" && pwd -P)"
SB="${1:-$HERE/saltbuild.sh}"
case "$(basename "$SB")" in saltbuild.sh) ;; *) SB="$HERE/saltbuild.sh" ;; esac
[ -r "$SB" ] || { echo "ABORT: no saltbuild.sh at $SB" >&2; exit 2; }
TD=$(mktemp -d "${TMPDIR:-/tmp}/sblock.XXXXXX") && [ -d "$TD" ] || { echo "no scratch folder: nothing was run" >&2; exit 2; }
KEEP=""
end(){ # end <signal> <pid>... -> every signal that this suite sends to a NUMBER goes through here: a whole number above 1, and never this shell's own.
  #   To kill, a -1 is every process of this user, a 0 this process group, a 1 launchd or init. Anything else is passed over, not an error.
  #   What was ended is forgotten: minutes later its number can be somebody else's process, and the EXIT trap ended it a second time
  local s="$1" p; shift
  for p in "$@"; do case "$p" in ''|*[!0-9]*|0*|1|"$$") ;; *) kill "-$s" "$p" 2>/dev/null; over "$p" ;; esac; done
}
over(){ KEEP=" $KEEP "; KEEP="${KEEP/ $1 / }"; }   # over <pid>: it has ended (or was just told to), and is struck from the list
cleanup(){ set -f; end TERM $KEEP; set +f; rm -rf -- "${TD:?}"; }
trap cleanup EXIT
pass=0; fail=0
ok(){ pass=$((pass+1)); printf '  ok   %s\n' "$1"; }
no(){ fail=$((fail+1)); printf '  FAIL %s\n' "$1"; }
LOG="$TD/lock.log"
LK="$TD/flock-under-test"

echo "== S — WHAT THIS SUITE ITSELF ENDS (kill and rm only print here: nothing is ended or removed) =="
arm_S(){
  local s; mkdir -p "$TD/digits"; : > "$TD/digits/4242"
  s=$( kill(){ printf 'K%s ' "${*: -1}"; }; KEEP=" 201 202 203"; end TERM 202 -1 0 1 01 12x '?242' "" $$ 204; echo left: $KEEP )
  [ "$s" = "K202 K204 left: 201 203" ] && ok "S1  only a whole number above 1, never this shell's own, and what was ended leaves the list" || no "S1  [$s]"
  s=$( kill(){ printf 'K%s ' "${*: -1}"; }; rm(){ printf 'RM '; }; cd "$TD/digits"; KEEP=" 201 ?242 -1 203"; cleanup )
  [ "$s" = "K201 K203 RM " ] && ok "S2  cleanup: a pattern in the list is no pid, though a file here is named so" || no "S2  [$s]"
  s=$( kill(){ printf 'K%s ' "${*: -1}"; }; rm(){ :; }; KEEP=" 201 202"; end TERM 201; over 202; cleanup )
  [ "$s" = "K201 " ] && ok "S3  what an arm ended, or waited for, is not ended again at the exit" || no "S3  [$s]"
}
arm_S
RUN(){ # RUN [maxwait]  — a build in a dir with NO lakefile: lake fails fast, the LOCK path runs whole
  ( cd "$TD" && SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" \
      SALTBUILD_MAXWAIT="${1:-5400}" SEAT=tseat bash "$SB" >/dev/null 2>&1 )
  return 0
}
ev(){ grep -c -F "	$1	" "$LOG" 2>/dev/null | tr -d ' '; }
field(){ grep -F "	$1	" "$LOG" 2>/dev/null | tail -1 | tr '\t' '\n' | grep -F "$2=" | tail -1; }

echo "== S — THE SUITE CANNOT TOUCH THE FLEET =="
FLEET=/tmp/salt-fleet-build.lock
before_fleet=$(ls -d "$FLEET" 2>/dev/null; ls "$FLEET.flk" 2>/dev/null)
RUN
after_fleet=$(ls -d "$FLEET" 2>/dev/null; ls "$FLEET.flk" 2>/dev/null)
[ "$before_fleet" = "$after_fleet" ] && ok "S0  the FLEET lock is untouched by a run under SALTBUILD_LOCK" \
                                     || no "S0  the fleet lock CHANGED: [$before_fleet] -> [$after_fleet]"
[ -e "$LK.flk" ] && ok "S0b ...and the PRIVATE lock is what was used" || no "S0b no private lockfile at $LK.flk"

echo "== A — THE UNCONTENDED RUN LEAVES A COMPLETE RECORD =="
[ "$(ev WAIT-START)" -ge 1 ] && ok "A1  WAIT-START is logged (the clock starts BEFORE the flock)" || no "A1  no WAIT-START"
[ "$(ev ACQUIRED)"  -ge 1 ] && ok "A2  ACQUIRED is logged" || no "A2  no ACQUIRED"
[ "$(ev RELEASED)"  -ge 1 ] && ok "A3  RELEASED is logged" || no "A3  no RELEASED"
case "$(field ACQUIRED waited)" in waited=*s) ok "A4  ACQUIRED carries waited=<n>s — contention is a DURATION" ;;
  *) no "A4  no waited= field: [$(field ACQUIRED waited)]" ;; esac
case "$(field RELEASED held)" in held=*s) ok "A5  RELEASED carries held=<n>s" ;; *) no "A5  no held= field" ;; esac
grep -F "	ACQUIRED	" "$LOG" | grep -F -q "pid=$$" && no "A6  the log says the TEST's pid, not the builder's" \
  || ok "A6  the line carries the BUILDER's pid, not the caller's"
# ⛔ SEAT=, not SB_SEAT=: SB_SEAT is DERIVED inside the script from $SEAT/$SELF (or the
#   script's own path) and OVERWRITES anything the caller set — my first cut set the derived
#   variable and the run logged seat=unknown. Set the INPUT, never the intermediate.
grep -F -q "seat=tseat" "$LOG" && ok "A7  the seat is named (a fleet lock's contenders are seats)" || no "A7  no seat: $(grep -F ACQUIRED "$LOG" | tail -1)"
[ "$(ev RELEASED)" -eq 1 ] && ok "A8  exactly ONE RELEASED per run — the trap fires twice and is latched" \
                           || no "A8  RELEASED appeared $(ev RELEASED) times for one run"

echo "== B — THE ROW: A BUILDER THAT WAITS AND GIVES UP MUST LEAVE A RECORD =="
: > "$LOG"
sleep 300 & HOLDER=$!; KEEP="$KEEP $HOLDER"
mkdir -p "$LK"; echo "$HOLDER" > "$LK/pid"          # a LIVE holder: the marker cannot be reaped
T0=$(date +%s); RUN 2; T1=$(date +%s)
[ "$(ev WAIT-ABORT)" -ge 1 ] && ok "B1  ⭐ a builder that gave up logged WAIT-ABORT" || no "B1  the give-up left NO record — the row's defect"
grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=marker" && ok "B1b ...and NAMES the stage it died at (marker, not flock)" || no "B1b no stage=marker"
case "$(field WAIT-ABORT waited)" in waited=*s) ok "B2  ...carrying the waited= duration" ;; *) no "B2  no waited=" ;; esac
grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "holder=$HOLDER" && ok "B3  ...and WHO held it" || no "B3  no holder="
[ "$(ev ACQUIRED)" -eq 0 ] && ok "B4  ⭐ and it did NOT also log ACQUIRED (the discrimination)" || no "B4  it logged ACQUIRED while aborting"
[ "$(ev RELEASED)" -eq 0 ] && ok "B4b ...nor RELEASED for a lock it never held" || no "B4b it logged RELEASED"
end TERM "$HOLDER"; rm -rf "$LK"

echo "== C — THE OTHER ABORT PATH: the flock, held by somebody else =="
: > "$LOG"
FL=$(command -v flock 2>/dev/null || true)
if [ -n "$FL" ]; then
  ( "$FL" -x 8; sleep 30 ) 8>"$LK.flk" & FLH=$!; KEEP="$KEEP $FLH"
  sleep 0.5
  RUN 1
  [ "$(ev WAIT-ABORT)" -ge 1 ] && ok "C1  a builder blocked on the FLOCK logs WAIT-ABORT" || no "C1  no record of the flock wait"
  grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=flock" && ok "C1b ...and names stage=flock, distinguishing the two waits" || no "C1b no stage=flock"
  [ "$(ev ACQUIRED)" -eq 0 ] && ok "C2  ...and did not claim ACQUIRED" || no "C2  claimed ACQUIRED"
  end TERM "$FLH"
else
  no "C1  no flock(1) on PATH — this arm cannot run, and a control that cannot run has NOT passed"
fi

echo "== D — LOGGING IS NEVER FATAL: an unwritable log must not break a build =="
: > "$LOG"; rm -rf "$LK"
mkdir -p "$TD/nolog"; chmod 500 "$TD/nolog"
( cd "$TD" && SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/nolog/deep/x.log" \
    SEAT=tseat bash "$SB" >"$TD/d.out" 2>&1 )
drc=$?
chmod 700 "$TD/nolog"
[ "$drc" != 76 ] && [ "$drc" != 75 ] && ok "D1  an unwritable LOCKLOG does not turn into a lock refusal (rc=$drc)" \
                                     || no "D1  the build was refused because a LOG was unwritable (rc=$drc)"
grep -F -q "saltbuild EXIT=" "$TD/d.out" && ok "D1b ...and the run still reported its own exit line" || no "D1b no EXIT line"
# ROW LK: "never fatal" was true and "never disturbs the build" was not: the failed open printed to stderr.
grep -F -q "$TD/nolog/deep/x.log" "$TD/d.out" && no "D1c an unwritable LOCKLOG still PRINTS its open error: $(grep -F -m1 "$TD/nolog" "$TD/d.out")" \
  || ok "D1c ...and says NOTHING about the unwritable log (its open error does not leak to stderr)"

echo "== E — THE SEAMS REFUSE RATHER THAN FALL BACK ON THE FLEET =="
o=$( cd "$TD" && SALTBUILD_LOCK= bash "$SB" 2>&1 ); rc=$?
printf '%s' "$o" | grep -F -q "SET BUT EMPTY" && [ "$rc" = 76 ] \
  && ok "E1  ⭐ an EMPTY SALTBUILD_LOCK is REFUSED, not silently replaced by the fleet lock" \
  || no "E1  empty lock path gave rc=$rc: $o"
o=$( cd "$TD" && SALTBUILD_MAXWAIT=abc bash "$SB" 2>&1 ); rc=$?
[ "$rc" = 76 ] && ok "E2  a non-numeric SALTBUILD_MAXWAIT is refused" || no "E2  rc=$rc"
# E3/E4 — census D (D15), 2026-09-13: the LOG seam and the QUEUE's lock seam used `:-` / `:=`, the form this
#   file's own E1 refuses for the lock. An empty SALTBUILD_LOCKLOG wrote the fixture's lines into the FLEET's
#   contention log. ⛔ The arm runs the wrapper under sandbox-exec with writes to the real fleet log DENIED, so a
#   subject that still falls back cannot contaminate the log it is being tested against; S-style, the log's
#   size and mtime are compared before and after as well.
FLEETLOG=/Users/jyh/projects/claude/.saltbuild-lock.log
GH_E="$TD/ehome"; mkdir -p "$GH_E/.elan/bin"; printf '#!/bin/bash\nexit 0\n' > "$GH_E/.elan/bin/lake"; chmod +x "$GH_E/.elan/bin/lake"
# ⛔ TWO WAYS TO RUN IT SAFELY, AND A THIRD STATE THAT REFUSES. On macOS, sandbox-exec denies the write. On a
#   host where the fleet log's DIRECTORY does not exist (the CI runner), a fallback write cannot land anywhere,
#   and E3b asserts the directory is still absent. Anywhere else the arm FAILS as could-not-run, never passes.
#   Measured on ubuntu-latest (saltworks #41's first cut): sandbox-exec absent, and E3 was the ONLY red, 48/1.
e3_run(){ # e3_run <prefix...> -> $o $rc
  o=$( cd "$TD" && "$@" env HOME="$GH_E" BASH_ENV= SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG= SALTBUILD_MAXWAIT=5 SEAT=e3 bash "$SB" 2>&1 ); rc=$?
}
e3_mode=""
if command -v sandbox-exec >/dev/null 2>&1; then e3_mode=sandbox
elif [ ! -d "$(dirname "$FLEETLOG")" ]; then e3_mode=nodir
fi
if [ -n "$e3_mode" ]; then
  fl_before=$(ls -ln "$FLEETLOG" 2>/dev/null; ls -d "$(dirname "$FLEETLOG")" 2>/dev/null)
  if [ "$e3_mode" = sandbox ]; then
    e3_run sandbox-exec -p "(version 1)(allow default)(deny file-write* (literal \"$FLEETLOG\"))"
  else
    e3_run
  fi
  fl_after=$(ls -ln "$FLEETLOG" 2>/dev/null; ls -d "$(dirname "$FLEETLOG")" 2>/dev/null)
  printf '%s' "$o" | grep -F -q "SALTBUILD_LOCKLOG is SET BUT EMPTY" && [ "$rc" = 76 ] \
    && ok "E3  ⭐ an EMPTY SALTBUILD_LOCKLOG is REFUSED (76), not silently replaced by the FLEET's log [$e3_mode]" \
    || no "E3  empty log path gave rc=$rc (want 76) [$e3_mode]: $(printf '%s' "$o" | tail -1)"
  [ "$fl_before" = "$fl_after" ] && ok "E3b ...and the fleet log is unchanged [$e3_mode]" || no "E3b the FLEET LOG CHANGED: [$fl_before] -> [$fl_after]"
else
  no "E3  no sandbox-exec and the fleet log's directory exists: the arm cannot run without risking the fleet log; a control that cannot run has NOT passed"
fi
o=$( LOCK= ; . "$(dirname "$SB")/saltqueue.sh" 2>&1; echo "rc=$? LOCK=[$LOCK] GLOB=[${Q_TKT_GLOB:-}]" ); 
printf '%s' "$o" | grep -F -q "rc=76 LOCK=[] GLOB=[]" \
  && ok "E4  saltqueue.sh sourced with an EMPTY LOCK refuses (76) and points its tickets at nothing" \
  || no "E4  saltqueue.sh with LOCK empty: $(printf '%s' "$o" | tail -1)"

echo "== F — ROW LK: A BUILD THAT MAY NOT REAP A DEAD HOLDER MUST RELEASE THE FLOCK, NOT HOLD IT =="
# ⛔ The row: a sandboxed build could not rename a dead holder's marker, looped for the whole MAXWAIT holding
#   the flock, and every seat that COULD have reaped it blocked in flock -w, silently. "May not rename" is a
#   property of ONE PROCESS, so it is modelled per process: an `mv` on that process's PATH that refuses, with
#   the error text a sandbox gives. Every other builder runs the real mv.
# ⭐ F2 IS THE ROW. F1 alone could pass on a wrapper that exits on refusal and never lets anyone else in.
SHIM="$TD/shim"; mkdir -p "$SHIM"
printf '#!/bin/sh\necho "mv: rename $1 to $2: Operation not permitted" >&2\nexit 1\n' > "$SHIM/mv"; chmod +x "$SHIM/mv"
DEAD=$(bash -c 'echo $$')
mkmarker(){ rm -rf "$LK" "$LK".reaping.*; mkdir -p "$LK"; echo "$DEAD" > "$LK/pid"; }
kill -0 "$DEAD" 2>/dev/null && no "F0  FIXTURE: pid $DEAD is alive, so no F arm below means anything"
: > "$LOG"; mkmarker
T0=$(date +%s)
o=$( cd "$TD" && PATH="$SHIM:$PATH" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=20 SEAT=refused bash "$SB" 2>&1 ); rc=$?
dt=$(( $(date +%s) - T0 ))
[ "$rc" = 75 ] && [ "$dt" -lt 10 ] && ok "F1  a REFUSED claim on a dead holder exits 75 at once (${dt}s), not at MAXWAIT (20s)" \
  || no "F1  rc=$rc after ${dt}s — a refused reap waited out MAXWAIT holding the flock (the row's wedge)"
printf '%s' "$o" | grep -F -q "Operation not permitted" && printf '%s' "$o" | grep -F -q "pid $DEAD" \
  && ok "F1b ...and SAYS so, with the holder's pid and the rename's own error" || no "F1b the refusal is silent: $(printf '%s' "$o" | tail -2 | tr '\n' '|')"
grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=reap-refused" && ok "F1c ...and LOGS WAIT-ABORT stage=reap-refused" || no "F1c no stage=reap-refused in the log"
[ "$(ev ACQUIRED)" -eq 0 ] && [ "$(cat "$LK/pid" 2>/dev/null)" = "$DEAD" ] \
  && ok "F1d ...claimed nothing, and left the dead holder's marker exactly as it found it" || no "F1d ACQUIRED=$(ev ACQUIRED) marker=[$(cat "$LK/pid" 2>/dev/null)]"
# F2: the refused builder takes the flock FIRST, a normal builder arrives 1 s later.
# ⛔ "THE REAPER GOT IN" IS NOT THE ASSERTION — "IT GOT IN BEFORE THE REFUSED BUILDER'S MAXWAIT" IS. The first cut
#   of this arm checked only that the reaper acquired and reaped, and it PASSED ON THE PRE-FIX WRAPPER: the reaper
#   queued behind the refused builder's ticket (the queue has no timeout, by ruling), waited the full 30 s, then got
#   in. Every one of its facts was true and the wedge was still there. Only the DURATION tells the two apart.
: > "$LOG"; mkmarker
( cd "$TD" && PATH="$SHIM:$PATH" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=30 SEAT=refused bash "$SB" >"$TD/f2a.out" 2>&1 ) & FA=$!; KEEP="$KEEP $FA"
sleep 1
T0=$(date +%s)
o=$( cd "$TD" && SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=reaper bash "$SB" 2>&1 )
dt=$(( $(date +%s) - T0 ))
wait "$FA" 2>/dev/null; over "$FA"
grep -F "	ACQUIRED	" "$LOG" | grep -F -q "seat=reaper" && printf '%s' "$o" | grep -F -q "reaped a marker whose holder (pid $DEAD)" && [ "$dt" -lt 15 ] \
  && ok "F2  ⭐ a builder that CAN reap gets in within ${dt}s and reaps the dead marker — the refused one did not hold it for its 30s" \
  || no "F2  the reaper took ${dt}s (the refused builder's MAXWAIT is 30s): $(grep -F 'seat=reaper' "$LOG" | cut -f2,6 | tr '\n' '|') :: $(printf '%s' "$o" | tail -1)"
# F3 CONTROL: a rename that fails because the marker is GONE (its holder released it) is NOT a refusal.
: > "$LOG"; mkmarker
printf '#!/bin/sh\nrm -rf "$1"\necho "mv: rename $1 to $2: No such file or directory" >&2\nexit 1\n' > "$SHIM/mv"
o=$( cd "$TD" && PATH="$SHIM:$PATH" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=20 SEAT=vanish bash "$SB" 2>&1 ); rc=$?
[ "$rc" != 75 ] && [ "$(ev ACQUIRED)" -ge 1 ] && ! grep -F -q "stage=reap-refused" "$LOG" \
  && ok "F3  CONTROL: a marker that VANISHED mid-claim is retried and acquired, never reported as a refusal" \
  || no "F3  rc=$rc ACQUIRED=$(ev ACQUIRED) :: $(printf '%s' "$o" | tail -1)"
# F4 CONTROL: a LIVE holder is still never touched, and its abort is still stage=marker.
: > "$LOG"; rm -rf "$LK"
sleep 60 & LIVE=$!; KEEP="$KEEP $LIVE"
mkdir -p "$LK"; echo "$LIVE" > "$LK/pid"
( cd "$TD" && SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=2 SEAT=live bash "$SB" >/dev/null 2>&1 )
grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=marker" && [ "$(cat "$LK/pid" 2>/dev/null)" = "$LIVE" ] \
  && ok "F4  CONTROL: a LIVE holder's marker survives and the abort is stage=marker, not reap-refused" || no "F4  live holder: $(cut -f2,6 "$LOG" | tr '\n' '|')"
end TERM "$LIVE"; rm -rf "$LK"

echo "== G — A SIGNALLED WRAPPER MUST NOT BUILD LATER (census D #8, 2026-09-13) =="
# ⛔ MEASURED ON THE UNFIXED WRAPPER: a builder SIGTERM'd while QUEUED ran its trap (which returned),
#   left the queue, took the flock when the holder finished, BUILT, and exited 0. These arms need a
#   holder that really holds, so `lake` is a STUB under a private HOME (the wrapper calls
#   ~/.elan/bin/lake by absolute path); every lock, log and ticket stays under $TD.
GH="$TD/ghome"; mkdir -p "$GH/.elan/bin"; BUILT="$TD/built.log"
printf '#!/bin/bash\necho "BUILT seat=$SEAT" >> "%s"\nsleep "${STUB_SLEEP:-12}"\n' "$BUILT" > "$GH/.elan/bin/lake"
chmod +x "$GH/.elan/bin/lake"
GRUN(){ # GRUN <seat> <stub-sleep> -> runs the wrapper in the background; pid in $!
  ( cd "$TD" && HOME="$GH" BASH_ENV= STUB_SLEEP="$2" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" \
      SALTBUILD_MAXWAIT=60 SEAT="$1" exec bash "$SB" G ) >"$TD/g-$1.out" 2>&1 &
}
gwait(){ local i; for i in $(seq 1 75); do grep -q -F "$2" "$1" 2>/dev/null && return 0; sleep 0.2; done; return 1; }
: > "$LOG"; : > "$BUILT"; rm -rf "$LK" "$LK".tkt.*
GRUN gholder 12; GHOLD=$!; KEEP="$KEEP $GHOLD"; gwait "$BUILT" "seat=gholder"
GRUN gwaiter 1;  GWAIT=$!;  KEEP="$KEEP $GWAIT"; gwait "$TD/g-gwaiter.out" "QUEUED"
sleep 1; end TERM "$GWAIT"; T0=$(date +%s); wait "$GWAIT"; grc=$?; gdt=$(( $(date +%s) - T0 ))
wait "$GHOLD" 2>/dev/null; over "$GHOLD"
[ "$grc" = 143 ] && [ "$gdt" -lt 15 ] && ok "G1  ⭐ a wrapper SIGTERM'd while queued exits 143 within ${gdt}s" \
  || no "G1  the signalled waiter exited rc=$grc after ${gdt}s (want 143, promptly)"
grep -F -q "seat=gwaiter" "$BUILT" && no "G2  ⭐ the SIGTERM'd waiter BUILT anyway, after its holder finished" \
  || ok "G2  ⭐ ...and it NEVER builds (only the holder appears in the stub's build log)"
# G3 CONTROL: without the signal the same waiter DOES build -- or G2's absence proves nothing.
: > "$LOG"; : > "$BUILT"; rm -rf "$LK" "$LK".tkt.*
GRUN gholder 6; GHOLD=$!; KEEP="$KEEP $GHOLD"; gwait "$BUILT" "seat=gholder"
GRUN gwaiter 1; GWAIT=$!; KEEP="$KEEP $GWAIT"; gwait "$TD/g-gwaiter.out" "QUEUED"
wait "$GWAIT"; grc=$?; wait "$GHOLD" 2>/dev/null; over "$GWAIT"; over "$GHOLD"
grep -F -q "seat=gwaiter" "$BUILT" && [ "$grc" = 0 ] \
  && ok "G3  CONTROL: the same waiter, NOT signalled, builds after its holder (rc 0)" \
  || no "G3  CONTROL FAILED: the unsignalled waiter rc=$grc, built=$(grep -c -F seat=gwaiter "$BUILT")"
# G4: a signal during a HELD build releases the lock, and the next builder gets straight in.
# ⚠️ "straight in" is <= 1s, not == 0s (desk AHX, 2026-11-28): the wrapper's `waited=` is whole seconds of
#   `date +%s`, so an acquire that STARTS late in one second and lands early in the next reads waited=1s.
#   saltworks master run 46179660783 went red on exactly that (re-run green, same tree). A held lock that
#   LEAKED to a surviving builder would hold it for the rest of the stub's sleep, so the stub sleeps 8s
#   here: a leak reads about 6s or more, far past the bound.
#   ⛔ MEASURED GAP (2026-11-28), not this arm's to close: a lake that INHERITS fd 9 (saltbuild.sh's defence (1)
#   removed) turns no arm red, here or in saltbuild-orphan-test.sh. The TERM trap's group kill and the watchdog
#   free the lock inside every window both suites use (on that mutant: this suite 62/0, the orphan test 7/0).
: > "$LOG"; : > "$BUILT"; rm -rf "$LK" "$LK".tkt.*
GRUN gheld 8; GHELD=$!; KEEP="$KEEP $GHELD"; gwait "$BUILT" "seat=gheld"
end TERM "$GHELD"; wait "$GHELD"; grc=$?
lk_left=$([ -e "$LK" ] && echo YES || echo no); tk_left=$(ls "$LK".tkt.* 2>/dev/null | wc -l | tr -d ' ')
GRUN gnext 0; GNEXT=$!; wait "$GNEXT"
gw=$(field ACQUIRED waited | tail -1); case "$gw" in waited=0s|waited=1s) gw_ok=yes ;; *) gw_ok=no ;; esac
[ "$grc" = 143 ] && [ "$lk_left" = no ] && [ "$tk_left" = 0 ] && [ "$gw_ok" = yes ] \
  && ok "G4  a wrapper signalled mid-build exits 143, leaves no marker or ticket, and the next builder waits <= 1s ($gw)" \
  || no "G4  rc=$grc marker=$lk_left tickets=$tk_left next=[$(field ACQUIRED waited)] (want waited=0s or 1s)"
rm -rf "$LK" "$LK".tkt.*

echo "== H — ROW LK (A): ONE RUN CLONE, AND THE SEAT IS STILL THE ONE THAT INVOKED IT =="
# ⛔ Every seat's ../saltbuild.sh now links into ONE run clone outside seats/, so the RESOLVED path
#   names no seat and the old derivation labelled every build `root`. The label that matters is the
#   seat that TYPED the command, which only the INVOKING link still carries. A fixture fleet under $TD
#   with SEAT and SELF unset; lake is the stub from G, so nothing builds and nothing leaves $TD.
FT="$TD/fleet"; RC="$FT/.saltbuild-root/saltworks/tools"
mkdir -p "$RC" "$FT/salt" "$FT/seats/hseat/proj" "$FT/seats/mseat/saltworks/tools" "$FT/seats/cross"
cp "$SB" "$RC/saltbuild.sh"; cp "$(dirname "$SB")/saltqueue.sh" "$RC/saltqueue.sh" 2>/dev/null
cp "$SB" "$FT/seats/mseat/saltworks/tools/saltbuild.sh"
cp "$(dirname "$SB")/saltqueue.sh" "$FT/seats/mseat/saltworks/tools/saltqueue.sh" 2>/dev/null
ln -s .saltbuild-root/saltworks/tools/saltbuild.sh "$FT/saltbuild.sh"
ln -s ../../.saltbuild-root/saltworks/tools/saltbuild.sh "$FT/seats/hseat/saltbuild.sh"
ln -s ../mseat/saltworks/tools/saltbuild.sh "$FT/seats/cross/saltbuild.sh"
HRUN(){ # HRUN <cwd> <path as typed> [SEAT] — output in $TD/h.out
  ( cd "$1" && env -u SEAT -u SELF ${3:+SEAT="$3"} HOME="$GH" BASH_ENV= STUB_SLEEP=0 SALTBUILD_LOCK="$LK" \
      SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 bash "$2" H ) >"$TD/h.out" 2>&1
  grep -F "	ACQUIRED	" "$LOG" 2>/dev/null | tail -1 | tr '\t' '\n' | grep '^seat=' | tail -1
}
rm -rf "$LK" "$LK".tkt.*; : > "$LOG"
s=$(HRUN "$FT/seats/hseat/proj" ../saltbuild.sh)
[ "$s" = seat=hseat ] && ok "H1  ⭐ ../saltbuild.sh through a seat link into the shared run clone logs the INVOKING seat" \
  || no "H1  a seat link into the run clone logged [$s], not seat=hseat"
grep -F -q "NOT FOUND" "$TD/h.out" && no "H1b the seat link did not find saltqueue.sh beside the run clone: $(grep -F -m1 'NOT FOUND' "$TD/h.out")" \
  || ok "H1b ...and the queue is sourced from the RUN CLONE (no NOT FOUND line)"
s=$(HRUN "$TD" "$FT/seats/hseat/saltbuild.sh")
[ "$s" = seat=hseat ] && ok "H2  ...and the same by the link's ABSOLUTE path" || no "H2  absolute seat link logged [$s]"
s=$(HRUN "$FT/salt" ../saltbuild.sh)
[ "$s" = seat=root ] && ok "H3  CONTROL: the fleet-root link into the same clone is still seat=root" || no "H3  root link logged [$s]"
s=$(HRUN "$FT/seats/mseat/saltworks" ./tools/saltbuild.sh)
[ "$s" = seat=mseat ] && ok "H4  CONTROL: a seat clone's own copy, run directly and relatively, is still that seat" || no "H4  direct seat-clone run logged [$s]"
s=$(HRUN "$FT/seats/cross" ./saltbuild.sh)
[ "$s" = seat=cross ] && ok "H5  ⭐ a seat whose link points into ANOTHER seat's clone logs ITSELF, not the clone's owner" \
  || no "H5  a cross-seat link logged [$s], not seat=cross (the label named whose clone, not who built)"
s=$(HRUN "$FT/seats/hseat/proj" ../saltbuild.sh named)
[ "$s" = seat=named ] && ok "H6  CONTROL: an explicit SEAT still wins over the invoking link" || no "H6  explicit SEAT logged [$s]"
rm -rf "$LK" "$LK".tkt.*

echo "== I — A RECYCLED PID IS NOT A LIVE HOLDER (census D, D17, 2026-09-13) =="
# ⛔ claim_reap judged the marker's holder by `kill -0` alone, and saltqueue.sh's own header says why that is wrong:
#   it succeeds for ANY live process this user owns, so a dead holder whose pid was reused holds the marker until
#   MAXWAIT (90 min) and then every build aborts. The holder now stamps its START TIME beside its pid, and a stamped
#   marker is live only if both match. An UNSTAMPED marker (an older wrapper's) is still judged by kill -0 alone.
sb_st(){ ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ *//;s/ *$//'; }
sleep 60 & IL=$!; KEEP="$KEEP $IL"; sleep 0.3
: > "$LOG"; rm -rf "$LK" "$LK".tkt.* "$LK".reaping.*; mkdir -p "$LK"; echo "$IL" > "$LK/pid"; echo "Thu Jan  1 00:00:00 1970" > "$LK/start"
T0=$(date +%s)
o=$( cd "$TD" && HOME="$GH" BASH_ENV= STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=irecyc bash "$SB" I 2>&1 ); rc=$?
dt=$(( $(date +%s) - T0 ))
printf '%s' "$o" | grep -F -q "reaped a marker whose holder (pid $IL)" && [ "$(ev ACQUIRED)" -ge 1 ] && [ "$dt" -lt 5 ] \
  && ok "I1  ⭐ a marker whose pid is ALIVE but whose start time does not match is reaped at once (${dt}s)" \
  || no "I1  a recycled-pid marker held the lock: rc=$rc after ${dt}s, ACQUIRED=$(ev ACQUIRED) :: $(printf '%s' "$o" | tail -1)"
kill -0 "$IL" 2>/dev/null && ok "I1b ...and the unrelated live process was not touched" || no "I1b the live process died"
: > "$LOG"; rm -rf "$LK" "$LK".tkt.*; mkdir -p "$LK"; echo "$IL" > "$LK/pid"; sb_st "$IL" > "$LK/start"
( cd "$TD" && HOME="$GH" BASH_ENV= STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=4 SEAT=itrue bash "$SB" I >/dev/null 2>&1 )
grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=marker" && [ "$(cat "$LK/pid" 2>/dev/null)" = "$IL" ] && [ -s "$LK/start" ] \
  && ok "I2  CONTROL: the same live pid with its TRUE start time is a live holder: not reaped, abort stage=marker" \
  || no "I2  a correctly stamped live holder: $(cut -f2,6 "$LOG" | tr '\n' '|') marker=[$(cat "$LK/pid" 2>/dev/null)]"
: > "$LOG"; rm -rf "$LK" "$LK".tkt.*; mkdir -p "$LK"; echo "$IL" > "$LK/pid"
( cd "$TD" && HOME="$GH" BASH_ENV= STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=4 SEAT=iold bash "$SB" I >/dev/null 2>&1 )
grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=marker" && [ "$(cat "$LK/pid" 2>/dev/null)" = "$IL" ] \
  && ok "I3  CONTROL: an UNSTAMPED marker (an older wrapper's) with a live pid is still never reaped" \
  || no "I3  an unstamped live marker: $(cut -f2,6 "$LOG" | tr '\n' '|')"
end TERM "$IL"; rm -rf "$LK" "$LK".tkt.*
: > "$LOG"; : > "$BUILT"
GRUN istamp 4; IS=$!; KEEP="$KEEP $IS"; gwait "$BUILT" "seat=istamp"
hp=$(cat "$LK/pid" 2>/dev/null); hs=$(sed -n 1p "$LK/start" 2>/dev/null); want=$(sb_st "$hp"); hu=$(sed -n 2p "$LK/start" 2>/dev/null); wantu="utc $(LC_ALL=C TZ=UTC0 sb_st "$hp")"
wait "$IS" 2>/dev/null; over "$IS"
[ -n "$hp" ] && [ "$hu" = "$wantu" ] && ok "I4b ...and once more in UTC, on line 2, which no asker's zone or language moves" || no "I4b line 2 reads [$hu], want [$wantu]"
[ -n "$hp" ] && [ -n "$want" ] && [ "$hs" = "$want" ] \
  && ok "I4  ⭐ a holder stamps its own start time beside its pid ([$hs])" \
  || no "I4  holder pid=[$hp] start file=[$hs] ps says=[$want]"
rm -rf "$LK" "$LK".tkt.*

echo "== J — A REFUSED OR UNREADABLE PID-MARKER WRITE IS A FAILED ACQUIRE (gemini 2026-10-13 17:27:03) =="
# ⛔ THE EVENT: a fenced build allowed `/tmp/salt-fleet-build.lock*` by NAME GLOB. The lock is a DIRECTORY and saltbuild
#   writes `<lock>/pid` INSIDE it, which the fence DENIED ("line 321: …/pid: Operation not permitted"). `echo $$ > pid`
#   failed, the script went on, and a build "ACQUIRED" with no pid marker; math's waiter acquired the same second. Two
#   heavy Lean jobs is the fleet's 08-06 OOM. Row LK made a refused RENAME exit 75; the refused marker WRITE still
#   proceeded as held. A flock-holder whose marker cannot be written has not acquired the interop mechanism at all.
# THE MODEL, per process like F's mv shim: a `mkdir` on THAT process's PATH that creates the marker directory and then
#   makes it refuse (write: the directory takes no file; read: the file lands but cannot be read back). Every other
#   mkdir is the real one.
MK="$TD/mkshim"; mkdir -p "$MK"
cat > "$MK/mkdir" <<'EOS'
#!/bin/sh
/bin/mkdir "$@" || exit $?
if [ "$#" = 1 ] && [ "$1" = "$J_LOCK" ]; then
  case "$J_MODE" in
    write) chmod 0500 "$1" ;;
    read)  : > "$1/pid"; chmod 0200 "$1/pid" ;;
  esac
fi
exit 0
EOS
chmod +x "$MK/mkdir"
JRUN(){ # JRUN <mode>  — one builder whose marker directory refuses
  ( cd "$TD" && PATH="$MK:$PATH" J_LOCK="$LK" J_MODE="$1" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" \
      SALTBUILD_MAXWAIT=20 SEAT="jref$1" bash "$SB" 2>&1 )
}
unjam(){ chmod -R u+rwx "${LK:?}" 2>/dev/null; rm -rf -- "${LK:?}" "${LK:?}".tkt.* "${LK:?}".reaping.*; }
# J0 FIXTURE: the shim really does refuse, so no J arm below is a pass for the wrong reason.
unjam; : > "$LOG"
J_LOCK="$LK" J_MODE=write PATH="$MK:$PATH" mkdir "$LK"
{ echo x > "$LK/pid"; } 2>/dev/null \
  && no "J0  FIXTURE: a write into the shimmed marker dir SUCCEEDED, so no J arm means anything" \
  || ok "J0  FIXTURE: the shim's marker directory refuses a write into it"
unjam
J_LOCK="$LK" J_MODE=read PATH="$MK:$PATH" mkdir "$LK"
{ echo x > "$LK/pid"; } 2>/dev/null; [ -z "$(cat "$LK/pid" 2>/dev/null)" ] \
  && ok "J0b FIXTURE: the shim's read-mode marker takes a write and refuses the read-back" \
  || no "J0b FIXTURE: the read-mode marker was readable"
unjam
# J1 (a): the marker write is REFUSED.
: > "$LOG"; T0=$(date +%s)
o=$(JRUN write); rc=$?; dt=$(( $(date +%s) - T0 ))
[ "$rc" = 75 ] && [ "$dt" -lt 10 ] && ok "J1  ⭐ a REFUSED marker write exits 75 at once (${dt}s) — it did not run a build as the holder" \
  || no "J1  rc=$rc after ${dt}s: $(printf '%s' "$o" | tail -1)"
[ "$(ev ACQUIRED)" -eq 0 ] && ok "J1b ...and NEVER logged ACQUIRED (a log that says it held the lock is the lie that let two builds run)" \
  || no "J1b ACQUIRED appeared $(ev ACQUIRED) time(s)"
grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=marker-write" && ok "J1c ...and LOGS WAIT-ABORT stage=marker-write" \
  || no "J1c no stage=marker-write: $(cut -f2,6 "$LOG" | tr '\n' '|')"
printf '%s' "$o" | grep -F -q "NEVER STARTED" && ok "J1d ...and SAYS the build never started (exit 75 is the retry code)" || no "J1d silent: $(printf '%s' "$o" | tail -2 | tr '\n' '|')"
[ ! -e "$LK" ] && ok "J1e ...and RELEASED the directory it created (no orphan marker for the next builder to reap or wait on)" \
  || no "J1e the marker dir is still there: $(ls -la "$LK" 2>&1 | tr '\n' '|')"
# J2: the flock came back. A normal builder acquires at once.
: > "$LOG"; T0=$(date +%s)
( cd "$TD" && SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=after bash "$SB" >/dev/null 2>&1 ); dt=$(( $(date +%s) - T0 ))
[ "$(ev ACQUIRED)" -ge 1 ] && [ "$dt" -lt 8 ] && ok "J2  the builder after the refused one acquires in ${dt}s — the flock was RELEASED, not leaked" \
  || no "J2  the next builder: ACQUIRED=$(ev ACQUIRED) dt=${dt}s :: $(cut -f2,6 "$LOG" | tr '\n' '|')"
unjam
# J3 (b): the write lands and the READ-BACK is refused.
: > "$LOG"
o=$(JRUN read); rc=$?
[ "$rc" = 75 ] && [ "$(ev ACQUIRED)" -eq 0 ] && grep -F "	WAIT-ABORT	" "$LOG" | grep -F -q "stage=marker-readback" \
  && ok "J3  an UNREADABLE marker (written, cannot be read back) is a failed acquire: exit 75, no ACQUIRED, stage=marker-readback" \
  || no "J3  rc=$rc ACQUIRED=$(ev ACQUIRED) :: $(cut -f2,6 "$LOG" | tr '\n' '|') :: $(printf '%s' "$o" | tail -1)"
[ ! -e "$LK" ] && ok "J3b ...and the half-made marker (an empty pid file) is gone" || no "J3b leftover: $(ls -la "$LK" 2>&1 | tr '\n' '|')"
unjam
# J5 (reader's LOW): if the sandbox ALSO refuses rmdir, the refusal must still exit 75 and SAY the directory was left.
printf '#!/bin/sh\necho "rmdir: $1: Operation not permitted" >&2\nexit 1\n' > "$MK/rmdir"; chmod +x "$MK/rmdir"
: > "$LOG"
o=$(JRUN write); rc=$?
rm -f -- "${MK:?}/rmdir"
[ "$rc" = 75 ] && printf '%s' "$o" | grep -F -q "could NOT be removed" && [ "$(ev ACQUIRED)" -eq 0 ] \
  && ok "J5  an rmdir the sandbox ALSO refuses still exits 75, says the empty marker directory was left, and never logged ACQUIRED" \
  || no "J5  rc=$rc ACQUIRED=$(ev ACQUIRED) :: $(printf '%s' "$o" | tail -2 | tr '\n' '|')"
unjam
# J4 (c) CONTROL: the normal path is unchanged — acquired, released, nothing marker-shaped in the log.
: > "$LOG"
( cd "$TD" && SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=normal bash "$SB" >/dev/null 2>&1 )
[ "$(ev ACQUIRED)" -eq 1 ] && [ "$(ev RELEASED)" -eq 1 ] && ! grep -F -q "stage=marker-" "$LOG" \
  && ok "J4  CONTROL: a normal run is ACQUIRED once, RELEASED once, with no marker-write/readback abort" \
  || no "J4  normal run: $(cut -f2,6 "$LOG" | tr '\n' '|')"
unjam

echo "== K — A HOLDER THAT CAN NOT BE ASKED AFTER IS NOT A DEAD HOLDER (2026-12-22) =="
# ⛔ `kill -0` fails for a dead pid AND when this process may not signal the holder (a sandbox; gemini drove it on the queue's and the commit tool's locks). The wrapper read both
#   as dead and removed a LIVE holder's marker. It must not wait either: it holds the flock here, and a wait that nothing in the sandbox can end is row LK's wedge (F above).
#   ⇒ exit 75 at once, the marker untouched. The refusals are functions, put into the one process under test by BASH_ENV.
printf '%s\n' 'kill(){ if [ "$1" = -0 ] && [ "$2" = "$ASKED" ]; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }' > "$TD/no-kill.sh"
printf '%s\n' 'ps(){ case "$*" in *lstart*"$ASKED"*) return 1 ;; esac; command ps "$@"; }' > "$TD/no-ps.sh"
printf '%s\n' 'ps(){ case "$*" in *lstart*"$ASKED"*) case "$ASKED" in ""|*[!0-9]*|0*|1) ;; *) builtin kill -9 "$ASKED" ;; esac; sleep 0.3; return 1 ;; esac; command ps "$@"; }' > "$TD/ends-now.sh"
KRUN(){ # KRUN <bash_env file> <holder pid>: sets o rc dt
  local t0; t0=$(date +%s); : > "$LOG"
  o=$( cd "$TD" && HOME="$GH" BASH_ENV="$1" ASKED="$2" STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=kseat bash "$SB" K 2>&1 ); rc=$?
  dt=$(( $(date +%s) - t0 )); }
kclear(){ rm -rf -- "${LK:?}" "${LK:?}".tkt.* "${LK:?}".reaping.*; }
kmark(){ kclear; mkdir -p "$LK"; echo "$1" > "$LK/pid"; sb_st "$1" > "$LK/start"; }   # a TRUE stamp
KH=$( sleep 90 >/dev/null 2>&1 & echo $! ); KEEP="$KEEP $KH"; sleep 0.2
for w in no-kill no-ps; do
  kmark "$KH"; KRUN "$TD/$w.sh" "$KH"
  [ "$rc" = 75 ] && [ "$(cat "$LK/pid" 2>/dev/null)" = "$KH" ] && [ "$(ev ACQUIRED)" -eq 0 ] && [ "$dt" -lt 5 ] && [ "$(field WAIT-ABORT stage)" = stage=holder-unmeasured ] && printf '%s' "$o" | grep -F -q UNMEASURED \
    && ok "K1  ⭐ ($w) a live holder that can not be asked after keeps its marker; exit 75 in ${dt}s, logged and said" \
    || no "K1  ($w) rc=$rc in ${dt}s, marker pid [$(cat "$LK/pid" 2>/dev/null)] (want $KH), ACQUIRED=$(ev ACQUIRED), $(field WAIT-ABORT stage) :: $(printf '%s' "$o" | tail -1 | cut -c1-140)"
done
kmark "$KH"; echo 1 > "$LK/pid"; KRUN "" 1
if kill -0 1 2>/dev/null; then echo "  (K2 skipped: this user may signal pid 1)"
else [ "$rc" != 75 ] && [ "$(ev ACQUIRED)" -ge 1 ] && [ "$dt" -lt 5 ] && ok "K2  CONTROL: a pid that is another user's process now (refused by the kernel too) is reaped at once" || no "K2  rc=$rc in ${dt}s ACQUIRED=$(ev ACQUIRED) :: $(printf '%s' "$o" | tail -1 | cut -c1-140)"; fi
kmark "$KH"; KRUN "$TD/ends-now.sh" "$KH"
[ "$rc" != 75 ] && [ "$(ev ACQUIRED)" -ge 1 ] && ok "K3  CONTROL: a holder that ENDS between the two questions is dead: reaped, and the build runs" || no "K3  rc=$rc in ${dt}s ACQUIRED=$(ev ACQUIRED) :: $(printf '%s' "$o" | tail -1 | cut -c1-140)"
# K4, K5 (gemini, 2026-12-22): ps answers in the ASKER's zone and language, so a holder stamped here read as another process to a build with TZ=UTC, which removed its marker
kstamped(){ kmark "$1"; echo "utc $(LC_ALL=C TZ=UTC0 sb_st "$1")" >> "$LK/start"; }
KZ=$( sleep 90 >/dev/null 2>&1 & echo $! ); KEEP="$KEEP $KZ"; sleep 0.2
for w in "both lines" "an older wrapper's one line, stamped in UTC"; do
  if [ "$w" = "both lines" ]; then kstamped "$KZ"; z=Asia/Tokyo; else kmark "$KZ"; TZ=UTC0 sb_st "$KZ" > "$LK/start"; z=Asia/Tokyo; fi
  : > "$LOG"; o=$( cd "$TD" && TZ=$z HOME="$GH" BASH_ENV= STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=1 SEAT=kzone bash "$SB" K 2>&1 ); rc=$?
  [ "$rc" = 75 ] && [ "$(cat "$LK/pid" 2>/dev/null)" = "$KZ" ] && [ "$(ev ACQUIRED)" -eq 0 ] && [ "$(field WAIT-ABORT stage)" = stage=marker ] \
    && ok "K4  ⭐ a live holder is live to a build in another time zone ($w)" || no "K4  ($w) rc=$rc marker pid [$(cat "$LK/pid" 2>/dev/null)] (want $KZ) ACQUIRED=$(ev ACQUIRED) $(field WAIT-ABORT stage)"
done
( sleep 0.3 & echo $! > "$TD/zpid"; exec sleep 20 ) >/dev/null 2>&1 & KP=$!; KEEP="$KEEP $KP"; sleep 0.1; Z=$(cat "$TD/zpid"); kstamped "$Z"; sleep 1; KRUN "" "$Z"
case "$(ps -o stat= -p "$Z" 2>/dev/null)" in
  Z*) [ "$rc" != 75 ] && [ "$(ev ACQUIRED)" -ge 1 ] && [ "$dt" -lt 5 ] && ok "K5  a ZOMBIE is no holder: reaped at once" || no "K5  rc=$rc in ${dt}s ACQUIRED=$(ev ACQUIRED) :: $(printf '%s' "$o" | tail -1 | cut -c1-140)" ;;
  *) no "K5  FIXTURE: pid $Z is no zombie, so nothing was asked" ;; esac
# K6 (reader-gemini, 2026-12-22): kill -0 0 asks the caller's own process group and says yes, and ps knows no pid 0: a corrupt marker stood for ever. So did one with a
#   pid above 2^31, which bash refuses in words of its own.
for w in "0 stamped" "0 unstamped" "2147483648 stamped" "2147483648 unstamped"; do
  kclear; mkdir -p "$LK"; echo "${w% *}" > "$LK/pid"; [ "${w#* }" = stamped ] && echo "Thu Jan  1 00:00:00 1970" > "$LK/start"; KRUN "" 0
  [ "$rc" != 75 ] && [ "$(ev ACQUIRED)" -ge 1 ] && [ "$dt" -lt 5 ] && ok "K6  a marker that holds a pid that no process has ($w) is no holder: reaped at once" || no "K6  ($w) rc=$rc in ${dt}s ACQUIRED=$(ev ACQUIRED) :: $(printf '%s' "$o" | tail -1 | cut -c1-120)"
done
kclear

echo "== L — A HOLD FILE: WHILE IT STANDS NOTHING STARTS, UNLESS IT SAYS SO ITSELF (2026-12-22) =="
HF="$TD/HOLD"; hold(){ printf 'HOLD on large writes, a test\n%s\n' "$1" > "$HF"; }
LRUN(){ # LRUN <arg>... : a run under the hold file; sets o rc
  : > "$LOG"; : > "$BUILT"; o=$( cd "$TD" && HOME="$GH" STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=lseat SALTBUILD_HOLD_FILE="$HF" BASH_ENV="${LENV:-}" bash "$SB" "$@" 2>&1 ); rc=$?; }
held(){ [ "$rc" = 75 ] && [ "$(ev ACQUIRED)" -eq 0 ] && [ ! -s "$BUILT" ] && [ -z "$(ls -d "$LK" "$LK".tkt.* 2>/dev/null)" ] && printf '%s' "$o" | grep -q '^saltbuild EXIT=75 (HOLD: '; }
ran(){ [ "$rc" != 75 ] && [ "$(ev ACQUIRED)" -eq 1 ] && [ -s "$BUILT" ]; }
said(){ printf 'rc=%s ACQUIRED=%s built=[%s] :: %s' "$rc" "$(ev ACQUIRED)" "$(head -1 "$BUILT" | cut -c1-60)" "$(printf '%s' "$o" | tail -1 | cut -c1-150)"; }
kclear; hold "UNTIL: the backup is complete"; LRUN K; held && [ ! -s "$LOG" ] && printf '%s' "$o" | grep -q 'HOLD on large writes, a test' && ok "L1  ⭐ a hold with no ALLOW line: exit 75 before the queue (the lock log is empty), no lake; its first line is printed" || no "L1  $(said)"
rm -f -- "${HF:?}"; LRUN K; ran && ok "L1b CONTROL: the same run with the file gone builds" || no "L1b $(said)"
kclear; hold "ALLOW lean"; LRUN K; ran && ok "L2  'ALLOW lean' lets a build through" || no "L2  $(said)"
kclear; hold "ALLOW lean 999999"; LRUN K; held && printf '%s' "$o" | grep -Eq "'ALLOW lean 999999', and [0-9]+ GiB are free" && ok "L3  'ALLOW lean 999999' holds, and says how much is free" || no "L3  $(said)"
hold "ALLOW lean 0"; LRUN K; ran && ok "L3b 'ALLOW lean 0' lets it through (the number is compared, not only read)" || no "L3b $(said)"
kclear; printf 'df(){ return 1; }\n' > "$TD/no-df.sh"; hold "ALLOW lean 0"; LENV="$TD/no-df.sh" LRUN K; held && ok "L4  free space that can not be measured holds" || no "L4  $(said)"
# L10-L12: the number is compared with the right column, in the right unit: a df of 900 GiB used and 7 free
printf 'df(){ printf "Filesystem 1024-blocks Used Available Capacity Mounted\\nx 0 943718400 7340032 99%%%% /\\n"; }\n' > "$TD/df7.sh"
f=""; for w in "7 ran" "07 ran" "8 held" "08 held"; do kclear; hold "ALLOW lean ${w% *}"; LENV="$TD/df7.sh" LRUN K; "${w#* }" || f="$f [$w: $(said)]"; done
[ -z "$f" ] && ok "L10 with 7 GiB free and 900 used: 7 and 07 pass, 8 and 08 hold" || no "L10 $f"
kclear; printf 'HOLD \0 x\nALLOW lean 999999\n' > "$HF"; LRUN K; held && [ ! -s "$LOG" ] && ok "L11 a NUL in the file: held before the queue, and it says why" || no "L11 $(said)"
f=""; for w in 'ALLOW lean\0' 'ALLOW lean\00+0' 'ALLOW lean\0 (disabled)' 'ALLOW lean 9\0 99999' 'ALLOW lean 0\0' '\0ALLOW lean' 'ALLOW\0 lean' 'ALLOW lean\nx\0' 'ALLOW lean\r'; do
  kclear; printf "HOLD on large writes, a test\n$w\n" > "$HF"; LRUN K; held && [ ! -s "$LOG" ] || f="$f [$w: $(said)]"; done
[ -z "$f" ] && ok "L15 ⭐ a NUL on the ALLOW line itself holds, before the queue (seven shapes), on another line too, and so does a CR" || no "L15 $f"
f=""; for w in "ALLOW lean 0|ALLOW lean 999999" "ALLOW lean 999999|ALLOW lean 0" "ALLOW lean|ALLOW lean 999999" "ALLOW lean 999999|ALLOW lean"; do kclear; hold "${w%|*}"; echo "${w#*|}" >> "$HF"; LRUN K; held || f="$f [$w: $(said)]"; done
[ -z "$f" ] && ok "L16 of two lines for one kind the stricter counts, in either order" || no "L16 $f"
printf 'df(){ printf "Filesystem 1024-blocks Used Available Capacity Mounted\\n//me@nas/My Disk 0 943718400 7340032 99%%%% /Volumes/My Disk\\n"; }\n' > "$TD/df7s.sh"
f=""; for w in "7 ran" "8 held"; do kclear; hold "ALLOW lean ${w% *}"; LENV="$TD/df7s.sh" LRUN K; "${w#* }" || f="$f [$w: $(said)]"; done
[ -z "$f" ] && ok "L17 a device whose name holds a space: 7 GiB free are read as 7, not as the 900 used" || no "L17 $f"
kclear; rm -f -- "${HF:?}"; mkfifo "$HF"; LRUN K & lp=$!; i=0; while kill -0 "$lp" 2>/dev/null && [ "$i" -lt 60 ]; do sleep 0.5; i=$((i+1)); done
if kill -0 "$lp" 2>/dev/null; then mv -- "$HF" "$HF.x"; : > "$HF.x"; wait "$lp"; rm -f -- "${HF:?}.x"; no "L18 a FIFO in the file's place: the wrapper hung on it for 30 s"; else rm -f -- "${HF:?}"; mkfifo "$HF"; LRUN K; held && ok "L18 a FIFO in the file's place holds, and is not read" || no "L18 $(said)"; fi; rm -f -- "${HF:?}"
kclear; rm -f -- "${HF:?}"; ln -s "$TD/gone" "$HF"; LRUN K; held && ok "L12 a link to nothing holds, as in hold-check.sh" || no "L12 $(said)"; rm -f -- "${HF:?}"
kclear; mkdir "$HF"; LRUN K; held && ok "L12b ...and so does a folder in the file's place (presence is what holds)" || no "L12b $(said)"; rmdir "$HF"
kclear; mkdir -p "$GH/.fleet/watch"; echo HOLD > "$GH/.fleet/watch/HOLD-LARGE-WRITES"; HFS="$HF"; HF=""; LRUN K; HF="$HFS"; ran && ok "L13 set and empty: the file under the home folder is not read" || no "L13 $(said)"; rm -f -- "${GH:?}/.fleet/watch/HOLD-LARGE-WRITES"
kclear; hold "ALLOW fetch"; LRUN K; held && ok "L5  'ALLOW fetch' does not let a build through" || no "L5  $(said)"
LRUN --fetch update; ran && ok "L5b ...and does let a fetch through" || no "L5b $(said)"
kclear; hold "ALLOW lean"; LRUN --fetch update; held && ok "L5c 'ALLOW lean' does not let a fetch through" || no "L5c $(said)"
f=""; for w in "ALLOW lean twenty" " ALLOW lean" "ALLOW leaning" "ALLOW lean 5 or so" "no ALLOW lean"; do kclear; hold "$w"; LRUN K; held || f="$f [$w: $(said)]"; done
[ -z "$f" ] && ok "L6  a line that only looks like ALLOW holds (five shapes)" || no "L6 $f"
kclear; hold "ALLOW lean"; chmod 000 "$HF"; if [ -r "$HF" ]; then echo "  (L7 not asked: this user reads a mode-000 file)"; else LRUN K; held && ok "L7  a hold that can not be read holds" || no "L7  $(said)"; fi; chmod 600 "$HF"
kclear; mkdir -p "$GH/.fleet/watch"; hold ""; cp "$HF" "$GH/.fleet/watch/HOLD-LARGE-WRITES"; : > "$LOG"; : > "$BUILT"
o=$( cd "$TD" && unset SALTBUILD_HOLD_FILE; HOME="$GH" STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=lseat bash "$SB" K 2>&1 ); rc=$?
held && ok "L8  with nothing set, the file under the home folder is the one that is read" || no "L8  $(said)"; rm -f -- "${GH:?}/.fleet/watch/HOLD-LARGE-WRITES"
# L19: a seat's HOME can be a folder of its own, with no hold file in it (reader-gemini, on #209: each Gemini seat's is). The account's home is asked too: the run here is a copy of the wrapper
#   in which the one line that asks for that home names a test folder; L20 asks the line itself. L19b, L19c: a file under HOME that lets lean through does not answer for the account's
kclear; mkdir -p "$TD/acct/.fleet/watch"; echo "HOLD, in the account's home" > "$TD/acct/.fleet/watch/HOLD-LARGE-WRITES"; : > "$LOG"; : > "$BUILT"
grep -q '_sb_h="$(eval "printf %s ~' "$SB" && sed "s|^  _sb_h=.*; HOLD_FILES=()\$|  _sb_h=\"$TD/acct\"; HOLD_FILES=()|" "$SB" > "$TD/sb-acct.sh" && ! cmp -s "$SB" "$TD/sb-acct.sh" && cp "$(dirname "$SB")"/saltqueue.sh "$TD/" 2>/dev/null
for w in "$GH" ""; do
  o=$( cd "$TD" && unset SALTBUILD_HOLD_FILE; HOME="$w" STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=lseat bash "$TD/sb-acct.sh" K 2>&1 ); rc=$?
  held && printf '%s' "$o" | grep -q "HOLD, in the account's home" && ok "L19 ⭐ a hold in the account's home holds a run whose HOME is ${w:-empty}" || no "L19 HOME=[$w] $(said)"
done
mkdir -p "$GH/.fleet/watch"
for w in "L19b|ALLOW lean" "L19c|ALLOW lean 0"; do
  kclear; printf 'HOLD, under HOME\n%s\n' "${w#*|}" > "$GH/.fleet/watch/HOLD-LARGE-WRITES"; : > "$LOG"; : > "$BUILT"
  o=$( cd "$TD" && unset SALTBUILD_HOLD_FILE; HOME="$GH" STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT=10 SEAT=lseat bash "$TD/sb-acct.sh" K 2>&1 ); rc=$?
  held && printf '%s' "$o" | grep -q "HOLD, in the account's home" && ok "${w%%|*} '${w#*|}' under HOME does not let a run past a hold in the account's home" || no "${w%%|*} $(said)"
done
rm -f -- "${GH:?}/.fleet/watch/HOLD-LARGE-WRITES"
want="$(python3 -c 'import os,pwd; print(pwd.getpwuid(os.getuid()).pw_dir)')"; got="$(env HOME="$GH" bash -c "$(grep '^  _sb_h=' "$SB" | sed 's/^ *//; s/; HOLD_FILES=()$//'); printf %s \"\$_sb_h\"")"
[ -n "$want" ] && [ "$got" = "$want" ] && ok "L20 the account's home is read from the account and not from HOME" || no "L20 want [$want] got [$got]"
# L23, L24 (kent, on #209): a line that was meant for this kind and can not be read holds, though a good one stands beside it. It was passed over: 'ALLOW lean 999999GB' beside 'ALLOW lean' built
f=""; for w in "ALLOW lean 999999GB" "ALLOW lean 20 " "ALLOW lean 9999999" "ALLOW  lean 20" " ALLOW lean 20" "allow lean 20" "ALLOW lean: 20" "ALLOW lean -1" "ALLOW	lean 20" "- ALLOW lean 20"; do
  kclear; hold "ALLOW lean"; printf '%s\n' "$w" >> "$HF"; LRUN K; held && [ ! -s "$LOG" ] && printf '%s' "$o" | grep -q 'can not be read' || f="$f [$w: $(said)]"; done
[ -z "$f" ] && ok "L23 ⭐ a line for this kind that can not be read holds beside a good one, before the queue, and is named (ten shapes)" || no "L23 $f"
kclear; hold "ALLOW lean"; printf '%s\n' "ALLOW leaning 20 or so" "ALLOW lean-chain 20GB" "ALLOW fetch x" "we ALLOW lean when the disk is well" "ALLOWED: lean 20" >> "$HF"; LRUN K
ran && ok "L24 ...and another kind's bad line, or prose, does not" || no "L24 $(said)"
# L9: the hold goes up while a build waits for the lock. A holder builds for 4 s; the second build is queued, then the file appears
kclear; rm -f -- "${HF:?}"; : > "$LOG"; : > "$BUILT"
( cd "$TD" && HOME="$GH" STUB_SLEEP=4 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SEAT=lholder bash "$SB" K > "$TD/l9h.out" 2>&1 ) & lh=$!; gwait "$BUILT" "seat=lholder"
( cd "$TD" && HOME="$GH" STUB_SLEEP=0 SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SEAT=lwaiter SALTBUILD_HOLD_FILE="$HF" bash "$SB" K > "$TD/l9w.out" 2>&1 ) & lw=$!; gwait "$TD/l9w.out" "QUEUED"; hold ""
wait "$lw"; rc=$?; wait "$lh"
[ "$rc" = 75 ] && grep -q '^saltbuild EXIT=75 (HOLD: ' "$TD/l9w.out" && ! grep -q 'seat=lwaiter' "$BUILT" && [ "$(field WAIT-ABORT stage)" = stage=hold ] && [ -z "$(ls -d "$LK" "$LK".tkt.* 2>/dev/null)" ] \
  && ok "L9  ⭐ a hold that goes up while a build waits stops it at the lock: exit 75, logged, the lock and its ticket gone" || no "L9  rc=$rc, $(field WAIT-ABORT stage), left [$(ls -d "$LK" "$LK".tkt.* 2>/dev/null | tr '\n' ' ')] :: $(tail -1 "$TD/l9w.out" | cut -c1-150)"
rm -f -- "${HF:?}"; kclear
# L14: the wait for the marker folder is a wait too (a wrapper of the old form holds it; gemini, 2026-12-22). The wrapper's own `sleep 5` is the moment: there the hold goes up and the
#   marker's holder ends, so the wrapper that does not ask again goes on to build. No clock is raced. The control is the same wait with no hold.
printf '%s\n' 'sleep(){ if [ "$1" = 5 ]; then [ -z "$PUT_UP" ] || echo "HOLD, put up in the marker wait" > "$PUT_UP"; mv -- "${MARKER:?}" "${MARKER:?}.ended"; else command sleep "$@"; fi; }' > "$TD/in-wait.sh"
LH=$( sleep 90 >/dev/null 2>&1 & echo $! ); KEEP="$KEEP $LH"; sleep 0.2   # (its own holder: section K's has ended by now on a loaded box)
for w in "$HF" ""; do
  kmark "$LH"; rm -rf -- "${LK:?}.ended"; PUT_UP="$w" MARKER="$LK" LENV="$TD/in-wait.sh" LRUN K
  [ -d "$LK.ended" ] || { no "L14 FIXTURE: the wrapper never came to the marker wait: $(said)"; continue; }
  if [ -n "$w" ]; then held && [ "$(field WAIT-ABORT stage)" = stage=hold ] && ok "L14 ⭐ a hold that goes up while a build waits for the marker folder stops it: exit 75, logged, no lake" || no "L14 $(said)"
  else ran && ok "L14b CONTROL: the same wait with no hold: the build runs when the marker is gone" || no "L14b $(said)"; fi
  rm -rf -- "${LK:?}.ended"; rm -f -- "${HF:?}"
done
kclear
# L21: a dead holder's marker is reaped with no wait after it, and the hold that goes up in that moment is asked after at the door. `mv` (the reaper's own claim) is the moment.
printf '%s\n' 'mv(){ command mv "$@"; local r=$?; case "$*" in *reaping*) [ -z "$PUT_UP" ] || echo "HOLD, put up at the reap" > "$PUT_UP" ;; esac; return $r; }' > "$TD/at-reap.sh"
for w in "$HF" ""; do
  mkdir -p "$LK"; echo 99999999 > "$LK/pid"; PUT_UP="$w" LENV="$TD/at-reap.sh" LRUN K
  printf '%s' "$o" | grep -q 'reaped a marker whose holder' || { no "L21 FIXTURE: nothing was reaped: $(said)"; kclear; continue; }
  if [ -n "$w" ]; then [ "$rc" = 75 ] && [ ! -s "$BUILT" ] && [ -z "$(ls -d "$LK" "$LK".tkt.* 2>/dev/null)" ] && printf '%s' "$o" | grep -q 'HELD at the door' && grep -q HELD-AT-THE-DOOR "$LOG" \
      && ok "L21 ⭐ a hold that goes up while a dead holder's marker is reaped stops the build at the door: exit 75, no lake, the marker and the ticket given back" || no "L21 $(said) left [$(ls -d "$LK" "$LK".tkt.* 2>/dev/null | tr '\n' ' ')]"
  else ran && ok "L21b CONTROL: the same reap with no hold: the build runs" || no "L21b $(said)"; fi
  rm -f -- "${HF:?}"; kclear
done
# L22 (gemini, on #209): a P1 that is held at the door built nothing, so it leaves no P1 lease: a lease kept every P2 out of the queue for its 120 s. The control: the same P1 with no hold leaves one
for w in "$HF" ""; do
  mkdir -p "$LK"; echo 99999999 > "$LK/pid"; PRIO=P1 SALTBUILD_P1_LEASE=60 PUT_UP="$w" LENV="$TD/at-reap.sh" LRUN K; sl="$(field LEASE sleeper)"; sl="${sl#sleeper=}"
  if [ -n "$w" ]; then [ "$rc" = 75 ] && [ ! -s "$BUILT" ] && grep -q HELD-AT-THE-DOOR "$LOG" && [ "$(ev LEASE)" -eq 0 ] && [ -z "$(ls -d "$LK" "$LK".tkt.* 2>/dev/null)" ] \
      && ok "L22 ⭐ a P1 that is held at the door leaves no lease behind it" || no "L22 $(said) LEASE=$(ev LEASE) left [$(ls -d "$LK" "$LK".tkt.* 2>/dev/null | tr '\n' ' ')]"
  else ran && [ "$(ev LEASE)" -eq 1 ] && ok "L22b CONTROL: the same P1 with no hold builds, and leaves its lease" || no "L22b $(said) LEASE=$(ev LEASE)"; fi
  end TERM "$sl"; rm -f -- "${HF:?}"; kclear
done

echo
printf 'saltbuild-lock-test: %d/%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
