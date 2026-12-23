#!/bin/bash
# saltqueue_selftest.sh — drive EVERY arm of the ticket layer, both ways.
#
#   bash docs/silicon-tools/saltqueue_selftest.sh
#
# ⛔ IT NEVER TOUCHES THE REAL MARKER. `LOCK` is repointed at a private temp dir before
# saltqueue.sh is sourced, so a selftest run beside a live fleet build is inert. The first
# arm PROVES that repointing took, because a test that silently ran against /tmp/salt-fleet-
# build.lock would be indistinguishable from a passing one right up until it reaped a peer.
#
# Every arm is DRIVEN BOTH WAYS: each check is shown to say NO on input that should fail and
# YES on input that should pass. A criterion only ever run on passing input has not been
# shown to discriminate.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/saltqueue-selftest.XXXXXX")" || { echo "no scratch folder: nothing was run" >&2; exit 1; }; [ -d "$TMP" ] || exit 1
trap 'rm -rf -- "${TMP:?}"' EXIT
LOCK="$TMP/lock"
. "$HERE/saltqueue.sh"

RC=0
pass(){ printf '  ✅ %s\n' "$1"; }
fail(){ printf '  ⛔ %s\n' "$1"; RC=1; }

echo "SELFTEST saltqueue.sh"
echo
echo "(0) THE TEST IS ISOLATED — proven before anything else runs"
case "$Q_TKT_GLOB" in
  "$TMP"/*) pass "Q_TKT_GLOB is under the private temp dir ($Q_TKT_GLOB)" ;;
  *) fail "Q_TKT_GLOB is $Q_TKT_GLOB — NOT isolated. ABORTING before any reap."; exit 2 ;;
esac
[ "$Q_TKT_GLOB" = "/tmp/salt-fleet-build.lock.tkt" ] && { fail "would have run against the LIVE marker"; exit 2; }

echo
echo "(1) EMPTY QUEUE — a blank must be a measurement, not a broken glob"
[ "$(q_census_count)" = "0" ] && pass "count 0 on an empty queue" || fail "count was $(q_census_count)"
q_census | grep -q "queue empty" && pass "census prints '(queue empty)'" || fail "census did not report empty"

echo
echo "(2) TAKE / RELEASE"
q_take P2 silicon >/dev/null
[ -n "$Q_TICKET" ] && [ -e "$Q_TICKET" ] && pass "ticket created: ${Q_TICKET##*/}" || fail "no ticket created"
[ "$(q_census_count)" = "1" ] && pass "count 1 after take" || fail "count was $(q_census_count) after take"
q__ahead && fail "q__ahead TRUE with only my own ticket present" || pass "q__ahead FALSE when I am alone (my own ticket is excluded)"

echo
echo "(3) ⛔ THE RECYCLED-PID ARM — the helm's 12:0x amendment, driven BOTH ways"
# CONTROL (must SURVIVE): a live pid whose stamped start time is CORRECT.
good="${Q_TKT_GLOB}.2.$(/bin/date +%s%N).$$"
{ ps -o lstart= -p $$ | tr -s ' ' | sed 's/^ *//;s/ *$//'; echo P2; echo control; } > "$good"
q__live "$good" && pass "CONTROL: live pid + matching start time is LIVE (so the arm can say YES)" \
                || fail "CONTROL failed — a correct ticket was judged dead; every reap below is meaningless"
# THE FABRICATED TICKET (must be REAPED): a LIVE pid, a MISMATCHED start time.
bad="${Q_TKT_GLOB}.2.$(/bin/date +%s%N).$$"
{ echo "Mon Jan  1 00:00:00 2001"; echo P2; echo recycled; } > "$bad"
q__live "$bad" && fail "FABRICATED recycled-pid ticket judged LIVE — THE IMMORTAL TICKET IS BACK" \
               || pass "FABRICATED: live pid + WRONG start time is DEAD"
q__reap
[ -e "$bad" ]  && fail "q__reap did not remove the fabricated ticket" || pass "q__reap REMOVED it"
[ -e "$good" ] && pass "q__reap left the control ticket alone" || fail "q__reap destroyed a live ticket"
rm -f "$good"

echo
echo "(4) A GENUINELY DEAD PID IS REAPED"
sh -c 'exit 0' & dead=$!; wait $dead 2>/dev/null
dt="${Q_TKT_GLOB}.2.$(/bin/date +%s%N).${dead}"
{ echo "Mon Jan  1 00:00:00 2001"; echo P2; echo ghost; } > "$dt"
q__reap
[ -e "$dt" ] && fail "a ticket for dead pid $dead survived" || pass "dead pid $dead reaped"

echo
echo "(5) A TICKET WITH NO STAMP: judged by its AGE (2026-12-22), never confirmed, never immortal"
# A build inside a sandbox can not run ps, so its ticket has no stamp; reaping it cost that build its turn. The ticket's own name says WHEN it was taken, and a process that STARTED
#   after that did not take it: so a pid given out again is still found, and the ticket of a build that runs stands.
es="${Q_TKT_GLOB}.2.$(/bin/date +%s%N).$$"
: > "$es"
q__live "$es" && fail "an empty stamp was CONFIRMED live: a signal may be sent on that word" || pass "an empty stamp is never a confirmed pid (q__live says no)"
q__reap; [ -e "$es" ] && pass "...but the ticket of a process that is OLDER than the ticket stands" || fail "a ticket with no stamp was deleted while its build runs"
rm -f -- "${es:?}"
sleep 30 & yp=$!; es="${Q_TKT_GLOB}.2.$(( $(/bin/date +%s) - 3600 ))000000000.$yp"; : > "$es"; q__reap
[ -e "$es" ] && fail "a pid that was given out an hour after the ticket holds it: the immortal ticket by another route" || pass "...and one whose process started AFTER the ticket was taken is REAPED"
kill "$yp" 2>/dev/null; wait "$yp" 2>/dev/null

echo
echo "(6) ORDER — class beats time, time beats pid, and the order is TOTAL"
k(){ q__key "$1"; }
a="${Q_TKT_GLOB}.1.1000000000000000000.500"    # P1, late
b="${Q_TKT_GLOB}.2.1000000000000000000.100"    # P2, same ns, lower pid
[ "$(printf '%s\n%s\n' "$(k $a)" "$(k $b)" | sort | head -1)" = "$(k $a)" ] \
  && pass "P1 sorts before P2 even with a lower-pid P2" || fail "class did not dominate"
c="${Q_TKT_GLOB}.2.1000000000000000001.100"
[ "$(printf '%s\n%s\n' "$(k $b)" "$(k $c)" | sort | head -1)" = "$(k $b)" ] \
  && pass "within a class, earlier ns wins" || fail "timestamp order wrong"
d="${Q_TKT_GLOB}.2.1000000000000000000.101"
[ "$(printf '%s\n%s\n' "$(k $b)" "$(k $d)" | sort | head -1)" = "$(k $b)" ] \
  && pass "on an ns tie, lower pid wins (order is TOTAL — no mutual 'you first')" || fail "pid tiebreak wrong"

echo
echo "(7) q__ahead SEES A REAL P1 AHEAD OF MY P2, AND NOT A P3 BEHIND"
p1="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).$$"
{ ps -o lstart= -p $$ | tr -s ' ' | sed 's/^ *//;s/ *$//'; echo P1; echo peer; } > "$p1"
q__ahead && pass "a live P1 is seen ahead of my P2" || fail "q__ahead missed a live P1"
rm -f "$p1"
p3="${Q_TKT_GLOB}.3.$(/bin/date +%s%N).$$"
{ ps -o lstart= -p $$ | tr -s ' ' | sed 's/^ *//;s/ *$//'; echo P3; echo peer; } > "$p3"
q__ahead && fail "a P3 BEHIND me was counted as ahead" || pass "a live P3 behind me is not ahead"
rm -f "$p3"

echo
echo "(8) A DEAD P1 DOES NOT BLOCK ME — anti-hostage, end to end"
dp="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).${dead}"
{ echo "Mon Jan  1 00:00:00 2001"; echo P1; echo ghost; } > "$dp"
q__ahead && fail "a DEAD P1 held me behind it — the hostage case" || pass "dead P1 reaped by the ahead-check; I am head"

echo
echo "(9) UNQUEUED DEGRADATION — no ticket must never block"
q_release
Q_TICKET=""
q__ahead && fail "q__ahead TRUE with no ticket of mine" || pass "unqueued: q__ahead FALSE, q_wait returns at once"
q_wait && pass "q_wait returns immediately when unqueued" || fail "q_wait blocked an unqueued caller"

echo
echo "(10) THE P1 LEASE (desk AGN) — each arm states its direction; RED on the pre-lease file"
if ! command -v q_lease_write >/dev/null 2>&1; then
  fail "q_lease_write is not defined — this saltqueue.sh has no P1 lease"
else
  q_take P2 math >/dev/null
  q_lease_write vir 30
  lf="$(ls "${Q_TKT_GLOB}".1.* 2>/dev/null | head -1)"
  [ -n "$lf" ] && [ "$(sed -n 2p "$lf")" = LEASE ] && [ "${lf##*.}" = "$Q_LEASE_PID" ] \
    && pass "a lease is a rank-1 ticket, class LEASE, pid = its sleeper" || fail "no rank-1 LEASE ticket (got: ${lf:-none})"
  q__live "$lf" && pass "the lease ticket is LIVE by the ordinary pid+start-time test" || fail "the lease ticket is judged dead"
  q__ahead && pass "EXPECT ahead: a lease holds my P2 back" || fail "a P2 did NOT see the lease ahead — the gap stays open"
  [ "$(q_order_line)" = "LEASE:vir" ] && pass "q_order_line lists the lease and excludes my own ticket" || fail "q_order_line read '$(q_order_line)'"
  q_release
  q_take P1 mojave >/dev/null
  q__ahead && fail "another seat's P1 waited on vir's lease" || pass "EXPECT not ahead: another seat's P1 skips the lease"
  [ -e "$lf" ] && pass "...and mojave's q_take P1 did NOT cancel vir's lease" || fail "mojave's P1 cancelled vir's lease"
  q_release
  sp="${lf##*.}"
  q_take P1 vir >/dev/null
  [ -e "$lf" ] && fail "vir's next P1 left its own lease in place" || pass "EXPECT gone: vir's next P1 cancelled its own lease at q_take"
  sleep 0.3; kill -0 "$sp" 2>/dev/null && fail "the lease sleeper $sp is still alive after the cancel" || pass "...and its sleeper is dead"
  q_release
  q_lease_write vir 1; lf="$(ls "${Q_TKT_GLOB}".1.* 2>/dev/null | head -1)"
  q_take P2 math >/dev/null; sleep 2
  q__ahead && fail "an EXPIRED lease still held a P2 — a lease outliving its TTL" || pass "EXPECT not ahead: an expired lease (TTL 1 s) is reaped"
  q_release
  q_lease_write vir 0;  [ -z "$Q_LEASE_PID" ] && pass "TTL 0 writes no lease (the off switch)" || fail "TTL 0 wrote a lease"
  q_lease_write vir 2m; [ -z "$Q_LEASE_PID" ] && pass "a non-number writes no lease" || fail "TTL '2m' wrote a lease"
  q_lease_write vir 99999
  [ "$(ps -p "$Q_LEASE_PID" -o command= 2>/dev/null)" = "sleep $Q_LEASE_MAX" ] && pass "TTL is clamped to Q_LEASE_MAX ($Q_LEASE_MAX s)" \
    || fail "TTL not clamped: '$(ps -p "$Q_LEASE_PID" -o command= 2>/dev/null)'"
  q_lease_cancel vir
fi

echo
echo "(11) ⛔ A REFUSED QUESTION IS NOT AN ANSWER (2026-12-22) — \`kill -0\` fails for a dead pid AND when this process may not ask (a sandbox). Only the first is dead"
# The refusal is a function here (it shadows the builtin), with the words the kernel's refusal has. A log shows every other signal that would have been sent.
deny(){ kill(){ if [ "$1" = -0 ]; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; echo "$*" >> "$TMP/signals"; }; }
mk(){ { q__starttime "$2"; echo "$3"; echo "$4"; } > "$1"; }   # <ticket> <pid> <class> <seat>
q_take P2 math >/dev/null
lt="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).$$"; mk "$lt" $$ P1 vir
deny; q__reap 2> "$TMP/said"; q__ahead 2>> "$TMP/said"; ah=$?; n=$(q__ahead_count 2>/dev/null); ol=$(q_order_line 2>/dev/null); unset -f kill
[ -e "$lt" ] && pass "a LIVE build's ticket stands when its pid may not be asked after" || fail "q__reap DELETED the ticket of a live build: a refusal was read as a death"
[ "$ah" = 0 ] && [ "$n" = 1 ] && [ "$ol" = P1:vir ] && pass "...and it is still ahead of my P2 (count 1, named in the order line)" || fail "the unmeasured P1 is not ahead: q__ahead rc $ah, count $n, order '$ol'"
[ "$(grep -c UNMEASURED "$TMP/said")" = 1 ] && pass "...and it is SAID, once a ticket, not at every poll" || fail "UNMEASURED was said $(grep -c UNMEASURED "$TMP/said") times (want 1)"
[ -e "$lt" ] || mk "$lt" $$ P1 vir
ps(){ return 1; }; q__reap 2>/dev/null; unset -f ps
[ -e "$lt" ] && pass "a live pid whose START TIME can not be read (ps refused) is not dead either" || fail "ps was refused and a live build's ticket was deleted"
rm -f -- "${lt:?}"
ot="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).1"; { echo "Mon Jan  1 00:00:00 2001"; echo P1; echo ghost; } > "$ot"
if kill -0 1 2>/dev/null; then echo "  (skipped: this user may signal pid 1, so the arm has no refusal to read)"; rm -f -- "${ot:?}"
else q__reap 2>/dev/null; [ -e "$ot" ] && fail "a pid given out again to ANOTHER USER's process holds a ticket for ever" || pass "EXPECT reaped: the pid is another user's process now (the kernel refuses that one too, and no build of ours is another user's)"; fi
bt="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).x1"; { echo "Mon Jan  1 00:00:00 2001"; echo P1; echo ghost; } > "$bt"; q__reap 2>/dev/null
[ -e "$bt" ] && fail "a ticket with no pid in its name is immortal" || pass "EXPECT reaped: a ticket whose name holds no pid"
bt="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).0"; { echo "Mon Jan  1 00:00:00 2001"; echo P1; echo ghost; } > "$bt"; q__reap 2>/dev/null   # (reader-gemini)
[ -e "$bt" ] && fail "a ticket of pid 0 is immortal: kill -0 0 asks this process group, and ps knows no pid 0" || pass "EXPECT reaped: a ticket of pid 0, which is no process"
bt="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).2147483648"; { echo "Mon Jan  1 00:00:00 2001"; echo P1; echo ghost; } > "$bt"; q__reap 2>/dev/null   # (gemini and reader-gemini)
[ -e "$bt" ] && fail "a ticket of a pid above 2^31 is immortal: kill says 'arguments must be process or job IDs', which is not 'No such process'" || pass "EXPECT reaped: a ticket of pid 2147483648, which no box gives"
# A ticket with no stamp (taken where ps does not start) is judged by the time in its name.
nt(){ : > "$1"; "$2"; q__reap 2> "$TMP/said"; unset -f ps; [ -e "$1" ]; }   # <ticket> <what ps is meanwhile>
late(){ ps(){ command ps "$@"; case "$*" in *etime=*) sleep 4 ;; esac; }; }; same(){ :; }
sleep 30 & slp=$!; bt="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).$slp"      # (a process of this moment: an old one would forgive the 4 s)
nt "$bt" late && pass "a live process's ticket with no stamp stands when ps answers 4 s late (the clock is read before ps)" || fail "ps was slow and a LIVE build's ticket was deleted: the process read as younger than it is"
for sh in "$(/bin/date +%s)N" "$(/bin/date +%s)" 17 x; do rm -f -- "${bt:?}"; bt="${Q_TKT_GLOB}.1.$sh.$$"; Q_UNMEASURED_SAID=" "
  nt "$bt" same && [ "$(grep -c UNMEASURED "$TMP/said")" = 1 ] && pass "...and when its name holds no time of nineteen digits ('$sh'): it is UNMEASURED, and said" || fail "a live build's ticket named '$sh' was deleted, or stood without a word: $(head -1 "$TMP/said")"; done; rm -f -- "${bt:?}"
bt="${Q_TKT_GLOB}.1.$(( $(/bin/date +%s) - 60 ))000000000.$slp"; nt "$bt" same && fail "CONTROL: a ticket a minute older than its process stands: its pid was given out again" || pass "CONTROL, EXPECT reaped: a ticket with no stamp that is older than the process of its pid"
kill "$slp" 2>/dev/null; wait "$slp" 2>/dev/null
: > "$TMP/signals"; sleep 30 & slp=$!; lt="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).$slp"; mk "$lt" "$slp" LEASE vir
deny; q_lease_cancel vir 2>/dev/null; unset -f kill
[ ! -s "$TMP/signals" ] && pass "a lease whose sleeper can not be asked after is never SIGNALLED (a kill needs a confirmed pid, not an unrefuted one)" || fail "q_lease_cancel signalled an unconfirmed pid: $(cat "$TMP/signals")"
kill "$slp" 2>/dev/null; rm -f -- "${lt:?}"; q_release
# The ticket is whole from its first moment. It was opened first and stamped by a `ps` after that, and an EMPTY stamp is a dead one, so a peer's poll in between deleted it.
eval "$(declare -f q__starttime | sed '1s/q__starttime/q__st_real/')"
q__starttime(){ ls "${Q_TKT_GLOB}".* >> "$TMP/early" 2>/dev/null; q__st_real "$@"; }
: > "$TMP/early"; q_take P2 math >/dev/null; q__starttime(){ q__st_real "$@"; }
[ ! -s "$TMP/early" ] && [ "$(sed -n 1p "$Q_TICKET")" = "$(q__st_real $$)" ] && pass "a ticket is never on the disk without its stamp" || fail "the ticket file stood EMPTY while ps ran: a peer's reap in that moment deletes it"
q_release

echo
echo "(12) THE STAMP IS READ IN ONE ZONE AND ONE LANGUAGE (gemini, 2026-12-22) — ps answers in the ASKER's, so a build with another TZ read a live holder's start as a different one"
q_take P1 vir >/dev/null; mt="$Q_TICKET"
( export TZ=Asia/Tokyo; q__reap; ); [ -e "$mt" ] && pass "a live ticket stands when the asker is in another time zone" || fail "a reader with TZ=Asia/Tokyo DELETED a live build's ticket"
if [ "$(LC_ALL=fr_FR.UTF-8 ps -o lstart= -p $$ 2>/dev/null)" != "$(LC_ALL=C ps -o lstart= -p $$)" ]; then
  [ -e "$mt" ] || { q_take P1 vir >/dev/null; mt="$Q_TICKET"; }
  ( export LC_ALL=fr_FR.UTF-8; q__reap ); [ -e "$mt" ] && pass "...and when the asker speaks another language" || fail "a reader with a French locale DELETED a live build's ticket"
else echo "  (not asked: this box's ps has no French)"; fi
[ "$(sed -n 1p "$mt" 2>/dev/null)" = "$(q__starttime $$)" ] && pass "line 1 is still the stamp that an OLDER copy reads (its own zone): the two can share one queue" || fail "line 1 reads '$(sed -n 1p "$mt" 2>/dev/null)', an older copy would call this build dead"
q_release
( export TZ=UTC; q_take P1 far >/dev/null; echo "$Q_TICKET" > "$TMP/far"; sleep 3 ) & fp=$!; sleep 1; ft="$(cat "$TMP/far")"; mv "$ft" "$ft.x" 2>/dev/null; ft2="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).$fp"
{ TZ=UTC q__starttime "$fp"; echo P1; echo far; } > "$ft2"; ( export TZ=Asia/Tokyo; q__reap ); [ -e "$ft2" ] && pass "an OLDER copy's ticket that was stamped in UTC stands too" || fail "a three-line ticket stamped in UTC was deleted by a reader in another zone"   # (the reader's zone is set: on a runner that is in UTC the arm could not fail)
rm -f -- "${ft2:?}" "${ft:?}.x"; wait "$fp" 2>/dev/null
echo
echo "(13) A ZOMBIE HOLDS NOTHING — it has ended, and only its parent has not asked; kill -0 says yes and the start time agrees"
( sleep 0.3 & echo $! > "$TMP/z"; exec sleep 8 ) & zp=$!; sleep 0.1; z="$(cat "$TMP/z")"; zt="${Q_TKT_GLOB}.1.$(/bin/date +%s%N).$z"; { q__starttime "$z"; echo P1; echo ghost; } > "$zt"; sleep 1
case "$(ps -o stat= -p "$z" 2>/dev/null)" in Z*) q__reap; [ -e "$zt" ] && fail "a zombie's ticket stands until its parent waits for it" || pass "EXPECT reaped: the ticket of a process that has ended and was not waited for" ;;
  *) fail "FIXTURE: pid $z is no zombie ('$(ps -o stat= -p "$z")'), so the arm asked nothing" ;; esac
kill "$zp" 2>/dev/null; wait "$zp" 2>/dev/null; rm -f -- "${zt:?}"

echo
[ "$RC" = 0 ] && echo "⇒ ✅ saltqueue SELFTEST PASSED — every arm driven both ways." \
              || echo "⇒ ⛔ saltqueue SELFTEST FAILED — do not deploy."
exit $RC
