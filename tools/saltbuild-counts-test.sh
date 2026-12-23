#!/bin/bash
# saltbuild-counts-test.sh — THE WRAPPER PRINTS ITS OWN DIAGNOSTIC COUNTS, IN BOTH ORDERS (desk AKE, 2026-12-16).
#
# `lake build` prints `error: F:L:C: …` and `warning: F:L:C: …`; `lake env lean` prints `F:L:C: error(tag): …` and
# `F:L:C: warning: …`. A needle written for one order reads 0 on the other, and a 0 reads as "clean": h2c's one-order
# warning needle passed four files that each carried a lint. The wrapper now counts its own run's output and prints
#     saltbuild COUNTS err=N (lake A + lean B; plain P) warn=M (lake C + lean D; plain Q)
# directly above `saltbuild EXIT=N`, which stays the last line, byte for byte as it was.
#
# The arms (every lock and log under a scratch dir; a STUB lake under a scratch HOME, as the sibling tests do). The stub
# runs the bash text in $STUB, so each arm says exactly what lake prints, on which stream, and how it ends.
#   C1  all shapes in one log (both orders, a named tag, an end position, colour codes), in one stream: every bucket
#       exact, and equal to `grep -cE` / `grep -c` run over the same log                     (red before the counts)
#   C2  each shape ALONE lands in its own bucket and no other: a one-order count cannot pass (red before the counts)
#   C3  a clean run reads err=0 warn=0, plain 0; a bare `error: build failed` reads err=0, plain 1, EXIT=1
#   C4  COUNTS is the line above EXIT; EXIT is last; COUNTS itself contains neither "error" nor "warning"
#   C5  TRANSPARENT: lake's bytes pass unchanged (NUL, invalid UTF-8, a carriage return, no final newline), and with two
#       separate streams stdout holds lake's stdout and the EXIT line ONLY (callers read stdout as data), stderr the rest
#   C6  with 2>&1, 2,000 lines alternating between the two streams keep their order
#   C7  the exit code is lake's: 3; 137 for a SIGKILLed lake; 0 with errors printed
#   C8  a stray child of lake that keeps the output open, silent or still writing (100 MB of it), does not hold the wrapper or the lock
#   C9  a slow reader gets every byte, and EXIT last; so does one behind a non-blocking pipe
#   C10 the counter cannot start (no python3 · one that exits · one that HANGS · an unwritable TMPDIR) or is killed mid-run:
#       lake runs once, its exit code travels, and COUNTS says "not taken" and why, never 0
#   C11 stdout is a terminal: lake still sees a terminal, and COUNTS says "not taken"; stderr alone is one: stdout is counted
#   C12 the audit arm: the import build's and the audit's diagnostics are summed
#   C13 a diagnostic written in two pieces is one diagnostic; a last line with no newline is counted
#   C14 the reader goes away (`| head -1`): the wrapper ends, the lock is free, and the cut count is not given as a count
#   C15 lake and the counter run with the lock's fd CLOSED (control: the wrapper holds it open)
#   C16 the wrapper is SIGKILLed: lake and the counter are gone within 5 s, and the lock is free; a TERM also leaves no directory
#   C17 stderr is a pipe whose reader has gone (evidence's LOW 1 on 3701221): the COUNTS line there must not take the wrapper with
#       it; EXIT is still stdout's last line and the exit code is lake's (before #164 the wrapper wrote nothing to stderr after lake).
#       Lake exits 3, not 0, so the arm pins that the rc is lake's (evidence's NOTE 1 on 704f7a3): an rc of 0 can come from anywhere
#   C18 ONE log opened TWICE (> f 2> f) and the counter cannot start (no FIFO; no python3): lake's first line survives, and the
#       COUNTS line goes after it (gemini's guest read of #164, its LOW 2: the line was written over lake's first line). Its mirror,
#       lake on stderr only, is DECLARED, not driven: there the line lands over lake's text, as EXIT did at base (kent's LOW-3)
#   C19 a TERM while the counter has not said it is ready: the counter (a python3 that hangs) does not outlive the wrapper
#       (the guest's LOW 3: it held the caller's output open, 25.3 s against 1.5 s before #164)
#   C20 a TERM while a READY counter still holds lake's bytes: the counter ends by itself and is not KILLed (kent's read of #172, LOW-1:
#       his mutant W3, the ready clause dropped from the counter's kill, left the suite green). The bytes themselves are not checked: see the arm
#   C21 a TERM before ready, the python3 a launcher that FORKS and waits: its child does not outlive the wrapper (LOW-2: the counter
#       was killed by pid, not by its group, and the child held the caller's output 24.8 s)
#   C22 a HUP before ready: the counter does not outlive the wrapper (LOW-2: there was no HUP trap, 24.8 s). NOT DRIVEN: the rest of that trap. Without
#       it the EXIT trap still releases and the watchdog still ends lake's group, about 1 s later (a first reader of #173)
#   S   THIS SUITE's own cleanup, against a fixed listing: it ends its own processes and nobody else's, and with a folder's name that is empty,
#       a slash, a parent, an option, relative, on two lines or of another shape it ends and removes nothing (saltworks #193's first read)
#   CM  MUTANTS on a copy, each of which must turn an arm red; a mutation that matches nothing is ROTTED and fails. They run side by side, four at
#       a time (COUNTS_JOBS), and beside each runs its CONTROL: the same arm on the unchanged wrapper, which must stay green. So an arm that is red
#       because the box is busy never passes for a mutant that was caught: the pair runs again, and with three red controls the suite fails
#   ⚠️ HARNESS NOISE (kent's read of #172, NOTE-1): under `set -m` a forked child may print "<script>: child setpgid (N to N): Operation
#       not permitted" on the wrapper's stderr (the fleet map's false-zero rule 6). C5 and C9 set that one line aside BY ITS SHAPE.
set -u
export SALTBUILD_HOLD_FILE=""   # (a hold that stands on this box must not decide an arm; the lock test's section L makes its own)
SB="${1:-$(cd "$(dirname "$0")" && pwd)/saltbuild.sh}"
case "$SB" in /*) ;; *) SB="$PWD/$SB" ;; esac   # every arm runs it from a directory of its own
FLOCK="$(command -v flock)" || { echo "SKIP: no flock(1) on PATH — saltbuild itself refuses to run here (exit 3: NOT a pass)"; exit 3; }
command -v python3 >/dev/null || { echo "SKIP: no python3 — nothing would be counted (exit 3: NOT a pass)"; exit 3; }
# ── what this suite may end, and what it may remove ──
own_folder()( # own_folder <folder> -> 0 only for a folder that mktemp made for THIS suite: an absolute path, on one line, with no "..", whose last
  #   part is "sb-counts." and six letters or digits (of ASCII: in another locale A-Z takes an é too, hence the subshell and its LC_ALL).
  #   Whatever ends a process or removes a tree asks this first
  LC_ALL=C
  case "$1" in *$'\n'*|*/../*) return 1 ;; /*) ;; *) return 1 ;; esac
  case "$1" in */sb-counts.[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9]) return 0 ;; esac
  return 1
)
end(){ # end <signal> <pid>... -> every signal that this suite sends to a NUMBER goes through here: a whole number above 1, and never this shell's own.
  #   To kill, a -1 is every process of this user, a 0 this process group, a 1 launchd or init. Anything else is passed over, not an error
  local s="$1" p; shift
  for p in "$@"; do case "$p" in ''|*[!0-9]*|0*|1|"$$") ;; *) kill "-$s" "$p" 2>/dev/null ;; esac; done
}
tap_of(){ # tap_of <pid> -> of a `ps -axo pid,ppid,command` listing on stdin, the counter that is this process's child. A whole number above 1, asked as one:
  #   awk compares a word with 1 as TEXT, so "abc">1 is true, and "abc"+0 is 0, this process group
  LC_ALL=C awk -v w="$1" '$2==w && $1 ~ /^[0-9]+$/ && $1+0>1 && /sb-tap\./ {print $1}'
}
export -f tap_of   # C10's stand-in for lake asks it from a shell of its own
named_in(){ # named_in <folder> -> of a `ps -axo pid=,command=` listing on stdin, the pids whose command line names that folder. The fixed half
  #   of the needle is typed HERE, not taken from a variable: with no folder it would be "/sb-counts./", which names nothing
  own_folder "$1" || return 1
  LC_ALL=C awk -v n="/sb-counts.${1##*/sb-counts.}/" 'index($0, n) {print $1}'
}
# The path is made absolute, with single slashes (macOS's own TMPDIR ends in one), so a child's command line names it as it stands.
TD="$(mktemp -d "${TMPDIR:-/tmp}/sb-counts.XXXXXX")" && TD="$(CDPATH= cd -- "$TD" && pwd)" && own_folder "$TD" \
  || { echo "no scratch folder of this suite's own [${TD:-}]: nothing was run" >&2; exit 1; }
pass=0; fail=0; KEEP=""
ok(){ printf '  PASS %s\n' "$1"; pass=$((pass+1)); }
no(){ printf '  FAIL %s — %s\n' "$1" "$2"; fail=$((fail+1)); }
# ⛔ EVERY WRITER HERE IS BOUNDED, BECAUSE A MUTANT LEAVES THEM RUNNING. On 2026-12-16 a mutant that no longer ended its counter left
#   a fake lake's endless child writing through it: 42 GB into one log in 8 minutes, after the wrapper under test had been
#   killed. So: no stub writes without a byte bound of its own; no process of this test may write a file past 200 MB (the
#   kernel's limit, inherited by every child); and each arm's strays are ended after it, and at the end every process whose command
#   line names this folder, by pid, KILL (the counter ignores TERM), BEFORE the directory goes, whose files they would keep open.
#   ⛔ NO PROCESS IS CHOSEN BY A TEXT THAT CAN BE EMPTY, OR A PARENT'S. On 2026-12-22 a script that fed `ps | grep -F "$x"` into kill, with no
#   folder in x, stopped a whole machine's work. This suite's needle was "$TD/" then: with no folder, in 964 of that machine's 1,123 command lines.
ulimit -f 409600
sweep(){ # end what was WRITTEN DOWN: $KEEP and $TD/strays. After EACH arm, for minutes later such a number can be somebody else's process.
  #   set -f: a pattern written there is a word, and not the names of the files that it fits
  set -f; end KILL $KEEP $(cat "$TD/strays" 2>/dev/null); set +f
  KEEP=""; : > "$TD/strays"
}
cleanup(){
  own_folder "$TD" || { echo "cleanup: [$TD] is not this suite's folder: nothing was ended or removed" >&2; return 1; }
  sweep
  local l; l="$(ps -axo pid=,command=)"   # the listing is whole before anything reads it, so no reader of it is in it
  set -f; end KILL $(printf '%s\n' "$l" | named_in "$TD"); set +f
  rm -rf -- "${TD:?}"
}
trap cleanup EXIT
H="$TD/home"; R="$TD/repo"; mkdir -p "$H/.elan/bin" "$R" "$TD/tmp"; export TMPDIR="$TD/tmp" TD
printf '#!/bin/bash\necho $$ > "%s/lake.pid"\necho x >> "%s/lake.calls"\neval "$STUB"\n' "$TD" "$TD" > "$H/.elan/bin/lake"; chmod +x "$H/.elan/bin/lake"
alive(){ [ -n "$1" ] && [ -n "$(ps -p "$1" -o pid= 2>/dev/null | tr -dc 0-9)" ]; }
Z="warn=0 (lake 0 + lean 0; plain 0)"; E="err=0 (lake 0 + lean 0; plain 0)"
N=0
fresh(){ N=$((N+1)); LK="$TD/lock-$N"; rm -f -- "${TD:?}/lake.pid" "${TD:?}/lake.calls"; }
W(){ # W [args] — the wrapper in the scratch repo, on a private lock and private logs; the caller redirects. BASH_ENV is
    #   emptied: one that rebuilds PATH in every child bash would undo the PATH the C10 arms set. BOUNDED: 60 s (30 beside a mutant), then killed, rc 99.
  ( cd "$R" && BASH_ENV= HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec bash "${SBX:-$SB}" "$@" ) &
  local p=$! k=0 b="${W_TICKS:-600}"; while /bin/kill -0 "$p" 2>/dev/null && [ "$k" -lt "$b" ]; do /bin/sleep 0.1; k=$((k+1)); done
  if [ "$k" -ge "$b" ]; then end KILL "$p"; wait "$p" 2>/dev/null; return 99; fi
  wait "$p"
}
counts(){ LC_ALL=C command grep -a '^saltbuild COUNTS ' "$1" | tail -1; }
is(){ # is <label> <want> <got>
  if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "want [$2] got [$3]"; fi
}
bounded(){ # bounded <seconds> <pid> -> 0 ended, 1 still running (and then killed)
  local k=0; while alive "$2" && [ "$k" -lt "$(( $1 * 10 ))" ]; do sleep 0.1; k=$((k+1)); done
  alive "$2" || return 0; end KILL "$2"; return 1
}
fd_has(){ # fd_has <pid> <path> -> 0 open · 1 not open · 2 no probe (the orphan test's O6 probe)
  local rp; rp="$(cd "$(dirname "$2")" 2>/dev/null && pwd -P)/$(basename "$2")"
  if [ -d "/proc/$1/fd" ]; then
    local f t; for f in /proc/"$1"/fd/*; do t=$(readlink "$f" 2>/dev/null); [ "$t" = "$2" ] || [ "$t" = "$rp" ] && return 0; done; return 1
  elif command -v lsof >/dev/null 2>&1; then lsof -a -p "$1" -Fn 2>/dev/null | command grep -q -x -F -e "n$2" -e "n$rp"
  else return 2; fi
}

# ── S: what the cleanup above ends and removes. kill, ps, rm, cat and command are functions here that only print: nothing is ended, listed or removed ──
arm_S(){
local g=/nowhere/sb-counts.abc123 b nl=$'\n' all='  101 /usr/bin/python3 /nowhere/other-seat/work.py
  102 /sbin/launchd
  103 /bin/bash /nowhere/sb-counts.abc123/run.sh
  104 bash https://example.org//x -e/ y
  105 python3 -I -c x /nowhere/sb-counts.abc123/tmp/sb-tap.zzzzzz o:1
  106 /bin/bash /nowhere/sb-counts.abc124/run.sh
  107 vi /nowhere/sb-counts./notes
  108 tail -f /nowhere/sb-counts.abc123.log
  -1 /nowhere/sb-counts.abc123/all-of-this-user
  0 /nowhere/sb-counts.abc123/this-group
  1 /nowhere/sb-counts.abc123/the-first
  12x /nowhere/sb-counts.abc123/a-word
  ?242 /nowhere/sb-counts.abc123/a-pattern'
all="$all$nl  $$ /nowhere/sb-counts.abc123/this-very-suite"   # the last six are in no real listing, or are this shell: nobody is ended for them
stubs(){ kill(){ printf 'K%s ' "${*: -1}"; }; rm(){ printf 'RM[%s] ' "${*: -1}"; }; ps(){ printf '%s\n' "$all"; }; command(){ printf 'COMMAND '; }; }
would(){ ( stubs; cat(){ printf '%s\n' "$W3"; }; TD="$1"; KEEP="$2"; W3="${3:-}"; cleanup ) 2>/dev/null; }   # would <TD> <KEEP> [the strays]
is "S its own folder: its two processes, nobody else's, and the folder"  "K103 K105 RM[$g] " "$(would "$g" "")"
is "S ...a double slash above it: the same two"  "K103 K105 RM[/nowhere//sb-counts.abc123] " "$(would /nowhere//sb-counts.abc123 "")"
is "S ...what was written down goes first"       "K201 K202 K103 K105 RM[$g] " "$(would "$g" " 201" 202)"
is "S ...of that, a word, a -1, a 0 and a 1 are no pids" "K203 K103 K105 RM[$g] " "$(would "$g" " abc -1 0 1 $$" "12x${nl}-1${nl}${nl}203${nl}01")"
mkdir -p "$TD/digits"; : > "$TD/digits/4242"
is "S a pattern is no pid, though a file here is named so" "K103 K105 RM[$g] " "$(cd "$TD/digits" && would "$g" " ?242" "[0-9]242")"
for b in "" / /nowhere -e "$nl$g" "/nowhere/$nl/sb-counts.abc123" "$g$nl" sb-counts.abc123 ./sb-counts.abc123 "$g/tmp" "$g/" /nowhere/sb-counts.a/b/cd \
  /nowhere/../sb-counts.abc123 /../sb-counts.abc123 /nowhere/sb-counts.abc12é /nowhere/sb-counts.a..... /nowhere/sb-counts.abc12 /nowhere/sb-counts.abc1234 /nowhere/sb-counts. '/nowhere/sb-counts.??????' /nowhere/xsb-counts.abc123; do
  is "S not its folder [${b//$nl/<newline>}]: nothing, not even what was written down" "" "$({ LC_ALL=en_US.UTF-8; } 2>/dev/null; would "$b" " 201" 202)"
done
is "S the counter of a wrapper: its child, a number, and nobody else's" "4242 " "$( { printf '%s 77 python3 /x/sb-tap.a/f\n' abc 12x -1 0 1 '*' 4242; printf '4243 78 python3 /x/sb-tap.b/f\n4244 77 python3 /x/other\n'; } | tap_of 77 | tr '\n' ' ')"
is "S with no folder, the listing names nobody"  "" "$(printf '%s\n' "$all" | named_in "")"
is "S a pid written down is ended once, not again after the next arm" "K201 K202 " "$( ( stubs; KEEP=" 201"; echo 202 > "$TD/strays"; sweep; sweep ) 2>/dev/null )"
is "S ...and patterns work again for the next arm" "on" "$( ( stubs; KEEP=" 201"; sweep > /dev/null; [ "${-#*f}" = "$-" ] && echo on || echo OFF ) 2>/dev/null )"
is "S ...and before the next arm starts" "K201 next " "$( ( stubs; KEEP=""; arm_s1(){ KEEP="$KEEP 201"; }; arm_s2(){ printf 'next '; }; ONLY="s1 s2" arms ) 2>/dev/null )"
}
# ── C1: every shape, in one stream (and C4 on the same log) ──
arm_C1(){
cat > "$TD/all.txt" <<'EOF'
✔ [1/9] Built Salt.A (0.1s)
error: Salt/A.lean:3:4: unknown identifier
error: Salt/My File.lean:30:14: type mismatch
warning: Salt/A.lean:5:6: unused variable `x`
Salt/B.lean:7:8: error: unsolved goals
Salt/B.lean:7:8: error(lean.unknownIdentifier): Unknown identifier `y`
Salt/B.lean:7:8-9:10: error: an end position
Salt/B.lean:11:12: warning: declaration uses `sorry`
Salt/B.lean:11:12: warning(lean.someName): a named one
info: Salt/C.lean:1:2: 'Salt.t' depends on axioms: [propext]
warning: manifest out of date
error: Lean exited with code 1
error: build failed
EOF
fresh; STUB='cat "'"$TD"'/all.txt"; printf "\033[31merror:\033[39;49;00m Salt/D.lean:1:2: in colour\n"; exit 1'
W > "$TD/c1.log" 2>&1
is "C1 every bucket, one stream" "saltbuild COUNTS err=6 (lake 3 + lean 3; plain 8) warn=3 (lake 1 + lean 2; plain 4)" "$(counts "$TD/c1.log")"
g(){ LC_ALL=C command grep -a -c -E "$1" "$TD/all.txt"; }
is "C1 the same log under grep (without the one line in colour)" "2 3 7 1 2 4" \
  "$(g '^error(\([^)]*\))?: .*:[0-9]+:[0-9]+:') $(g ':[0-9]+:[0-9]+(-[0-9]+:[0-9]+)?: error(\([^)]*\))?:') $(g error) $(g '^warning(\([^)]*\))?: .*:[0-9]+:[0-9]+:') $(g ':[0-9]+:[0-9]+(-[0-9]+:[0-9]+)?: warning(\([^)]*\))?:') $(g warning)"
is "C4 COUNTS is the line above EXIT, and EXIT is last" "saltbuild COUNTS|saltbuild EXIT=1" "$(tail -2 "$TD/c1.log" | sed 's/^\(saltbuild COUNTS\) .*/\1/' | tr '\n' '|' | sed 's/|$//')"
if [ -n "$(counts "$TD/c1.log")" ] && ! counts "$TD/c1.log" | command grep -qiE 'error|warning'; then ok "C4 the COUNTS line carries neither word a plain grep counts"; else no "C4 COUNTS wording" "[$(counts "$TD/c1.log")]"; fi
}
# ── C2: each shape alone ──
arm_C2(){
one(){ fresh; STUB="printf '%s\\n' \"$1\"; exit 0"; W > "$TD/c2.log" 2>&1; is "C2 alone: $1" "saltbuild COUNTS $2" "$(counts "$TD/c2.log")"; }
one 'error: A.lean:3:4: x'              "err=1 (lake 1 + lean 0; plain 1) $Z"
one 'A.lean:3:4: error: x'              "err=1 (lake 0 + lean 1; plain 1) $Z"
one 'A.lean:3:4: error(lean.foo_1): x'  "err=1 (lake 0 + lean 1; plain 1) $Z"
one 'A.lean:3:4-5:6: error: x'          "err=1 (lake 0 + lean 1; plain 1) $Z"
one 'warning: A.lean:3:4: x'            "$E warn=1 (lake 1 + lean 0; plain 1)"
one 'A.lean:3:4: warning: x'            "$E warn=1 (lake 0 + lean 1; plain 1)"
one 'A.lean:3:4-5:6: warning(a.b): x'   "$E warn=1 (lake 0 + lean 1; plain 1)"
one 'info: A.lean:3:4: x'               "$E $Z"
}
# ── C3 ──
arm_C3(){
fresh; STUB='echo "Build completed successfully (3 jobs)."'; W > "$TD/c3.log" 2>&1
is "C3 a clean run reads zeros" "saltbuild COUNTS $E $Z" "$(counts "$TD/c3.log")"
fresh; STUB='echo "error: build failed" >&2; exit 1'; W > "$TD/c3b.log" 2>&1
is "C3 an error with no position shows in plain only" "saltbuild COUNTS err=0 (lake 0 + lean 0; plain 1) $Z" "$(counts "$TD/c3b.log")"
}
# ── C5: transparent ──
arm_C5(){
printf 'a\0b\r\n\377\376 bad utf8\nerror: A.lean:1:2: x\nlast line, no newline' > "$TD/raw.out"
printf 'warning: A.lean:1:2: y\n\001\nerr tail' > "$TD/raw.err"
fresh; STUB='cat "'"$TD"'/raw.out"; cat "'"$TD"'/raw.err" >&2'
W > "$TD/c5.out" 2> "$TD/c5.err"
python3 -I - "$TD" <<'PY' > "$TD/c5.verdict"
import re, sys
d = sys.argv[1]; rd = lambda n: open(d + "/" + n, "rb").read()
o, e = rd("c5.out"), rd("c5.err")
o = re.sub(rb"^(saltqueue:[^\n]*\n)+", b"", o)          # the queue's own lines come before lake's
e = re.sub(rb"^[^\n]*: child setpgid \([0-9]+ to [0-9]+\): Operation not permitted\n", b"", e, flags=re.M)   # NOTE-1: harness noise, by its shape
print("stdout", "exact" if o == rd("raw.out") + b"saltbuild EXIT=0\n" else "DIFFERS %r" % o[-200:])
m = re.fullmatch(re.escape(rd("raw.err")) + rb"\n?saltbuild COUNTS [^\n]*\n", e)
print("stderr", "exact" if m else "DIFFERS %r" % e[-300:])
PY
is "C5 two streams: stdout is lake's stdout and the EXIT line, nothing else" "stdout exact" "$(sed -n 1p "$TD/c5.verdict")"
is "C5 two streams: stderr is lake's stderr and the COUNTS line" "stderr exact" "$(sed -n 2p "$TD/c5.verdict")"
is "C5 two streams: both are counted" "saltbuild COUNTS err=1 (lake 1 + lean 0; plain 1) warn=1 (lake 1 + lean 0; plain 1)" "$(LC_ALL=C command grep -a -o 'saltbuild COUNTS.*' "$TD/c5.err")"
fresh; W > "$TD/c5m.log" 2>&1
python3 -I - "$TD" <<'PY' > "$TD/c5m.verdict"
import sys
d = sys.argv[1]; rd = lambda n: open(d + "/" + n, "rb").read()
print("exact" if rd("raw.out") + rd("raw.err") + b"\nsaltbuild COUNTS " in rd("c5m.log") else "DIFFERS %r" % rd("c5m.log")[-300:])
PY
fresh; STUB='echo "warning: A.lean:1:2: y"; echo to-stderr >&2'; W > "$TD/c5s.log" 2> "$TD/c5s.log"
is "C5 one file opened twice: COUNTS then EXIT still end it" "saltbuild COUNTS err=0|saltbuild EXIT=0" "$(tail -2 "$TD/c5s.log" | cut -c1-22 | tr '\n' '|' | sed 's/|$//')"
is "C5 one stream: lake's bytes are unchanged, and COUNTS starts its own line" "exact" "$(cat "$TD/c5m.verdict")"
}
# ── C6: order ──
arm_C6(){
fresh; STUB='i=0; while [ $i -lt 1000 ]; do echo "n$i o"; echo "n$i e" >&2; i=$((i+1)); done'
W > "$TD/c6.log" 2>&1
command grep -E '^n[0-9]+ [oe]$' "$TD/c6.log" > "$TD/c6.got"; i=0; while [ $i -lt 1000 ]; do echo "n$i o"; echo "n$i e"; i=$((i+1)); done > "$TD/c6.want"
if cmp -s "$TD/c6.got" "$TD/c6.want"; then ok "C6 2,000 alternating lines keep their order under 2>&1"; else no "C6 order" "$(diff "$TD/c6.got" "$TD/c6.want" | head -3 | tr '\n' '|')"; fi
}
# ── C7: the exit code ──
arm_C7(){
fresh; STUB='echo "error: A.lean:1:2: x"; exit 3'; W > "$TD/c7.log" 2>&1; is "C7 lake's rc 3 travels" "3 saltbuild EXIT=3" "$? $(tail -1 "$TD/c7.log")"
fresh; STUB='echo "error: A.lean:1:2: x"; exit 0'; W > "$TD/c7.log" 2>&1; is "C7 rc 0 with an error printed stays 0" "0 saltbuild EXIT=0" "$? $(tail -1 "$TD/c7.log")"
mkdir -p "$TD/t7"; fresh; STUB='echo "A.lean:1:2: error: x"; kill -KILL $$'; TMPDIR="$TD/t7" W > "$TD/c7.log" 2>&1; is "C7 a SIGKILLed lake reads 137" "137 saltbuild EXIT=137" "$? $(tail -1 "$TD/c7.log")"
is "C7 ...and what it printed first is counted" "saltbuild COUNTS err=1 (lake 0 + lean 1; plain 1) $Z" "$(counts "$TD/c7.log")"
is "C7 ...and nothing is left in TMPDIR" 0 "$(ls "$TD/t7" | wc -l | tr -d ' ')"
}
# ── C8: a stray child, silent and then still writing ──
arm_C8(){
fresh; STUB='sleep 60 & echo $! | tee "'"$TD"'/stray.pid" >> "$TD/strays"; echo "warning: A.lean:1:2: x"; exit 0'
W > "$TD/c8.log" 2>&1 & w=$!; KEEP="$KEEP $w"
if bounded 10 "$w"; then ok "C8 a stray child holding the output does not hold the wrapper"; else no "C8 a stray child holding the output" "the wrapper was still waiting after 10 s"; fi
st=$(cat "$TD/stray.pid" 2>/dev/null); KEEP="$KEEP $st"
is "C8 ...and the stray was really alive, and the line counted" "alive $E warn=1 (lake 1 + lean 0; plain 1)" "$(alive "$st" && echo alive || echo GONE) $(counts "$TD/c8.log" | sed 's/^saltbuild COUNTS //')"
"$FLOCK" -w 1 "$LK.flk" true && ok "C8 ...and the lock is free" || no "C8 lock" "still held"
end KILL "$st"
fresh; STUB='( yes stray 2>/dev/null | head -c 100000000 ) & echo $! >> "$TD/strays"; echo "warning: A.lean:1:2: x"; sleep 0.5; exit 0'
W > "$TD/c8b.log" 2>&1; is "C8 a stray child still writing: the wrapper ends, EXIT last" "0 saltbuild EXIT=0" "$? $(tail -1 "$TD/c8b.log")"
# A live writer leaves gaps, and the counter ends at the first one; its BOUND is met only by an output that is never empty. So
#   the counter program itself is taken from the wrapper and given one: o is /dev/zero, and c, at end-of-file, says "lake is gone".
mkdir -p "$TD/z"; ln -s /dev/zero "$TD/z/o"; : > "$TD/z/c"; eval "$(sed -n "/^SB_TAP='/,/^'\$/p" "${SBX:-$SB}")"
python3 -I -c "${SB_TAP:-raise SystemExit(9)}" "$TD/z" o:1 > /dev/null & w=$!; KEEP="$KEEP $w"
if bounded 20 "$w"; then wait "$w"; is "C8 bound: an output that is never empty does not hold the counter" 0 $?; else no "C8 bound: an output that is never empty" "the counter was still reading after 20 s"; fi
}
# ── C9: a slow reader ──
arm_C9(){
fresh; STUB='i=0; while [ $i -lt 6000 ]; do echo "line $i ........................................................"; i=$((i+1)); done; echo "error: A.lean:1:2: last"'
W 2>&1 | ( sleep 3; cat ) > "$TD/c9.log"
is "C9 a slow reader gets every line, COUNTS and EXIT last" "6000 saltbuild COUNTS err=1|saltbuild EXIT=0" "$(command grep -c '^line ' "$TD/c9.log") $(tail -2 "$TD/c9.log" | cut -c1-22 | tr '\n' '|' | sed 's/|$//')"
python3 -I - "$TD" "$R" "$H" "$LK-nb" "${SBX:-$SB}" <<'PY' > "$TD/c9b.verdict"
import fcntl, os, signal, subprocess, sys, time
signal.alarm(60); td, r, h, lk, sb = sys.argv[1:]
a, b = os.pipe(); fcntl.fcntl(b, fcntl.F_SETFL, fcntl.fcntl(b, fcntl.F_GETFL) | os.O_NONBLOCK)
stub = "head -c 400000 /dev/zero | tr \"\\0\" z; echo; echo \"error: A.lean:1:2: x\""
env = dict(os.environ, BASH_ENV="", HOME=h, SALTBUILD_LOCK=lk, SALTBUILD_LOCKLOG=td + "/lock.log", SALTBUILD_AUDITLOG=td + "/audit.log", SEAT="countstest", STUB=stub)
p = subprocess.Popen(["bash", sb], cwd=r, env=env, stdout=b, stderr=open(td + "/c9b.err", "wb")); os.close(b)
time.sleep(2); out = b""
while True:
    x = os.read(a, 65536)
    if not x: break
    out += x
import re   # NOTE-1: the harness's setpgid line set aside by its shape, not by position
err = re.sub(r"^[^\n]*: child setpgid \([0-9]+ to [0-9]+\): Operation not permitted\n", "", open(td + "/c9b.err").read(), flags=re.M)
print(p.wait(), out.count(b"z"), out.count(b"error: A.lean"), err.strip()[:22])
PY
is "C9 a NON-BLOCKING stdout with a slow reader gets every byte" "0 400000 1 saltbuild COUNTS err=1" "$(cat "$TD/c9b.verdict")"
}
# ── C10: the counter cannot start ──
arm_C10(){
B="$TD/bin"; mkdir -p "$B" "$TD/ro"; chmod 500 "$TD/ro"
STUB='echo "error: A.lean:1:2: x"; exit 4'
nt(){ # nt <label> <rc> <log>
  is "C10 $1: lake ran once, rc 4, not taken" "4 1 1 saltbuild COUNTS not taken ($4)" "$2 $(wc -l < "$TD/lake.calls" | tr -d ' ') $(command grep -c '^error: A.lean' "$3") $(counts "$3")"
}
printf '#!/bin/bash\nexit 1\n' > "$B/python3"; chmod +x "$B/python3"
fresh; PATH="$B:$PATH" W > "$TD/c10.log" 2>&1; nt "a python3 that exits 1" $? "$TD/c10.log" "the counter did not start"
printf '#!/bin/bash\nexec sleep 60\n' > "$B/python3"
fresh; PATH="$B:$PATH" W > "$TD/c10.log" 2>&1; nt "a python3 that hangs" $? "$TD/c10.log" "the counter did not start"
mkdir -p "$TD/nopy"; for t in bash cat cut date dirname basename readlink flock git grep mkdir mkfifo mktemp mv ps rm rmdir sed shasum sleep tail tr touch uname head sort awk ls wc env; do p=$(command -v "$t" 2>/dev/null) && ln -sf "$p" "$TD/nopy/$t"; done
fresh; PATH="$TD/nopy" W > "$TD/c10.log" 2>&1; nt "no python3" $? "$TD/c10.log" "no python3"
if [ "$(id -u)" = 0 ]; then echo "  note: C10 unwritable TMPDIR not run as root"; else
  fresh; TMPDIR="$TD/ro" W > "$TD/c10.log" 2>&1; nt "an unwritable TMPDIR" $? "$TD/c10.log" "no FIFO could be made under TMPDIR"; fi
fresh; STUB='echo "error: A.lean:1:2: x"; sleep 0.5; kill -KILL $(ps -axo pid,ppid,command | tap_of $PPID); exit 4'
W > "$TD/c10.log" 2>&1; nt "the counter killed mid-run" $? "$TD/c10.log" "the counter ended early, rc 137"
}
# ── C11: a terminal ──
arm_C11(){
fresh; STUB='[ -t 1 ] && echo lake-sees-a-terminal || echo lake-sees-no-terminal'
export TD R H LK STUB; SBT="${SBX:-$SB}" python3 -I -c '
import os, pty, signal, sys
signal.alarm(60)
e = os.environ
env = dict(e, BASH_ENV="", HOME=e["H"], SALTBUILD_LOCK=e["LK"], SALTBUILD_LOCKLOG=e["TD"]+"/lock.log", SALTBUILD_AUDITLOG=e["TD"]+"/audit.log", SEAT="countstest")
pid, fd = pty.fork()
if pid == 0:
    os.chdir(e["R"]); os.execvpe("bash", ["bash", e["SBT"]], env)
out = b""
while True:
    try: b = os.read(fd, 4096)
    except OSError: break
    if not b: break
    out += b
os.waitpid(pid, 0); open(e["TD"]+"/c11.log", "wb").write(out.replace(b"\r\n", b"\n"))'
is "C11 a terminal: lake still sees it; COUNTS not taken" "lake-sees-a-terminal|saltbuild COUNTS not taken (stdout is a terminal)|saltbuild EXIT=0" "$(tail -3 "$TD/c11.log" | tr '\n' '|' | sed 's/|$//')"
# gemini's LOW 1 on #164: lake's stderr is not counted here (an unknown target is printed there and read err=0 beside EXIT=1), so the
#   line says whose count it is. The stub's second error goes to stderr and is NOT counted.
fresh; STUB='[ -t 2 ] && echo lake-stderr-is-a-terminal; echo "error: A.lean:1:2: x"; echo "error: B.lean:1:2: on stderr" >&2'
export TD R H LK STUB; SBT="${SBX:-$SB}" python3 -I -c '
import os, pty, signal, sys
signal.alarm(60); e = os.environ
env = dict(e, BASH_ENV="", HOME=e["H"], SALTBUILD_LOCK=e["LK"], SALTBUILD_LOCKLOG=e["TD"]+"/lock.log", SALTBUILD_AUDITLOG=e["TD"]+"/audit.log", SEAT="countstest")
pid, fd = pty.fork()
if pid == 0:
    os.chdir(e["R"]); os.dup2(os.open(e["TD"]+"/c11b.out", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644), 1); os.execvpe("bash", ["bash", e["SBT"]], env)
out = b""
while True:
    try: b = os.read(fd, 4096)
    except OSError: break
    if not b: break
    out += b
os.waitpid(pid, 0); open(e["TD"]+"/c11b.err", "wb").write(out.replace(b"\r\n", b"\n"))'
is "C11 stderr alone a terminal: lake still sees it, stdout is counted, and the line says stdout only" "lake-stderr-is-a-terminal saltbuild COUNTS err=1 (lake 1 + lean 0; plain 1) $Z of stdout only (stderr is a terminal)" "$(command grep -o 'lake-stderr-is-a-terminal' "$TD/c11b.out") $(counts "$TD/c11b.err")"
}
# ── C12: the audit arm ──
arm_C12(){
printf 'import Salt.Foo\n#eval 1\n' > "$R/S.lean"
fresh; STUB='case "$1" in build) echo "warning: Salt/Foo.lean:1:2: w" ;; env) echo "S.lean:2:0: warning: w"; echo "S.lean:2:0: error(lean.x): e"; exit 1 ;; esac'
W S.lean > "$TD/c12.log" 2>&1
is "C12 the import build and the audit are summed" "saltbuild COUNTS err=1 (lake 0 + lean 1; plain 1) warn=2 (lake 1 + lean 1; plain 2)" "$(counts "$TD/c12.log")"
}
# ── C13: pieces ──
arm_C13(){
fresh; STUB='printf "error: A.le"; sleep 0.3; printf "an:1:2: x\nA.lean:3:4: war"; sleep 0.3; printf "ning: y"'; W > "$TD/c13.log" 2>&1
is "C13 a diagnostic in two pieces, and one with no newline" "saltbuild COUNTS err=1 (lake 1 + lean 0; plain 1) warn=1 (lake 0 + lean 1; plain 1)" "$(counts "$TD/c13.log")"
}
# ── C14: the reader goes away ──
arm_C14(){
fresh; STUB='i=0; while [ $i -lt 400000 ]; do echo "line .............................................................." || exit 9; i=$((i+1)); done'
( W 2> "$TD/c14.err" | head -1 > "$TD/c14.log" ) & w=$!; KEEP="$KEEP $w"
if bounded 15 "$w"; then ok "C14 the reader goes away: the wrapper ends"; else no "C14 the reader goes away" "still running after 15 s"; fi
"$FLOCK" -w 5 "$LK.flk" true && ok "C14 ...and the lock is free" || no "C14 lock" "still held"
is "C14 ...and a count cut short is not given as a count" "saltbuild COUNTS not taken (a reader of this output went away)" "$(counts "$TD/c14.err")"
end KILL "$(cat "$TD/lake.pid" 2>/dev/null)"
}
# ── C15/C16: fds, then the orphan case ──
arm_C15(){
fresh; STUB='echo "error: A.lean:1:2: x"; sleep 60'
( cd "$R" && BASH_ENV= HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec bash "${SBX:-$SB}" ) > "$TD/c15.log" 2>&1 &
w=$!; KEEP="$KEEP $w"; k=0; while [ ! -s "$TD/lake.pid" ] && [ "$k" -lt 300 ]; do sleep 0.1; k=$((k+1)); done
lp=$(cat "$TD/lake.pid" 2>/dev/null); KEEP="$KEEP $lp"
cp=$(ps -axo pid,ppid,command | tap_of "$w" | head -1); KEEP="$KEEP $cp"
fd_has "$w" "$LK.flk"; a=$?; fd_has "$lp" "$LK.flk"; b=$?; if [ -n "$cp" ]; then fd_has "$cp" "$LK.flk"; c=$?; else c=nopid; fi
end TERM "$cp"; sleep 0.5; is "C15 a TERM to the counter does not end it (lake would lose its output)" alive "$([ -n "$cp" ] && alive "$cp" && echo alive || echo GONE)"
is "C15 the lock's fd: open in the wrapper (control), closed in lake and in the counter" "0 1 1" "$a $b $c"
end KILL "$w"; k=0; while { alive "$lp" || alive "$cp"; } && [ "$k" -lt 50 ]; do sleep 0.1; k=$((k+1)); done
is "C16 the wrapper SIGKILLed: lake and the counter are gone within 5 s" "gone gone" "$(alive "$lp" && echo ALIVE || echo gone) $( [ -n "$cp" ] && { alive "$cp" && echo ALIVE || echo gone; } || echo nopid )"
"$FLOCK" -w 5 "$LK.flk" true && ok "C16 ...and the lock is free" || no "C16 lock" "still held"
}
arm_C16(){
mkdir -p "$TD/t16"; fresh; STUB='echo x; sleep 60'
( cd "$R" && BASH_ENV= TMPDIR="$TD/t16" HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec bash "${SBX:-$SB}" ) > "$TD/c16.log" 2>&1 &
w=$!; KEEP="$KEEP $w"; k=0; while [ ! -s "$TD/lake.pid" ] && [ "$k" -lt 300 ]; do sleep 0.1; k=$((k+1)); done
a=$(ls "$TD/t16" | wc -l | tr -d ' '); end TERM "$w"; wait "$w"; b=$?; k=0; lp=$(cat "$TD/lake.pid"); while alive "$lp" && [ "$k" -lt 50 ]; do sleep 0.1; k=$((k+1)); done
is "C16 a TERM: rc 143, lake gone, and the counter's directory (control: 1 while it ran) is removed" "1 143 gone 0" "$a $b $(alive "$lp" && echo ALIVE || echo gone) $(ls "$TD/t16" | wc -l | tr -d ' ')"
}

# ── C17: a closed stderr (evidence's read of 3701221, LOW 1, driven by its brokenerr.py) ──
arm_C17(){
# A red reading 141 with no out-line is NOT this fix: under `set -m` the forked child writes "child setpgid ... Operation not permitted" to the
#   fd 2 it inherited, before its own redirections, and with no reader there dies by SIGPIPE before exec (evidence's LOW 1 on 704f7a3: 7 in 1,766
#   runs on one macOS box, master and the fix alike; the fork race itself is a lane item against saltbuild.sh, not this arm's).
fresh; STUB='echo out-line; exit 3'
( cd "$R" && BASH_ENV= HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec python3 -I -c '
import os, subprocess, sys
r, w = os.pipe(); os.close(r)
try: print(subprocess.run(["bash", sys.argv[1]], stdin=subprocess.DEVNULL, stdout=open(sys.argv[2], "wb"), stderr=w, timeout=60).returncode)
except subprocess.TimeoutExpired: print("timeout")' "${SBX:-$SB}" "$TD/c17.out" ) > "$TD/c17.rc" 2>/dev/null
is "C17 stderr's reader gone: the wrapper ends with lake's rc 3, and stdout's last line is EXIT" "3 saltbuild EXIT=3" "$(cat "$TD/c17.rc") $(tail -1 "$TD/c17.out")"
}

# ── C18: one log opened twice, and the counter cannot start (gemini's guest read of #164, LOW 2, driven by its a2-head.sh) ──
arm_C18(){
# `> f 2> f` opens the file twice: two descriptors, two offsets. The one-file test ran only on the tapped path, so with no FIFO (or no
#   python3) the untapped line went to fd 2, at offset 0, over lake's first line. The test now runs before either early return.
mkdir -p "$TD/ro18"; chmod 500 "$TD/ro18"
STUB='printf "FIRST-LINE-1234567890-ABCDEFGHIJKLMNOPQRSTUVWXYZ\nSECOND\n"'
ft(){ # ft <label> <log> <why>
  # the wrapper's own queue line is written before lake, on its own; it is not this arm's subject and is set aside by name.
  is "C18 one file opened twice, $1: lake's first line survives, COUNTS after it, EXIT last" "FIRST-LINE-1234567890-ABCDEFGHIJKLMNOPQRSTUVWXYZ|SECOND|saltbuild COUNTS not taken ($3)|saltbuild EXIT=0" "$(LC_ALL=C command grep -a -v -E '^(saltbuild LOCK|saltqueue: )' "$2" | tr '\n' '|' | sed 's/|$//')"
}
if [ "$(id -u)" = 0 ]; then echo "  note: C18 no FIFO not run as root"; else
  fresh; TMPDIR="$TD/ro18" W > "$TD/c18.log" 2> "$TD/c18.log"; ft "no FIFO" "$TD/c18.log" "no FIFO could be made under TMPDIR"; fi
mkdir -p "$TD/nopy18"; for t in bash cat cut date dirname basename readlink flock git grep mkdir mkfifo mktemp mv ps rm rmdir sed shasum sleep tail tr touch uname head sort awk ls wc env printf; do q=$(command -v "$t" 2>/dev/null) && ln -sf "$q" "$TD/nopy18/$t"; done
fresh; PATH="$TD/nopy18" W > "$TD/c18b.log" 2> "$TD/c18b.log"; ft "no python3" "$TD/c18b.log" "no python3"
}
# ── C19: a TERM before the counter is ready (gemini's guest read of #164, LOW 3, driven by its a4-head.sh) ──
arm_C19(){
# The counter is started with INT and TERM ignored (it must pass lake's last bytes on), and that disposition survives its exec. One that
#   never says ready (a python3 that hangs) was killed only by tap_start's own 10 s give-up; a TERM inside that wait ended the wrapper and
#   left it running, holding the caller's output open. The stub records its pid and sleeps (bounded: 60 s).
B19="$TD/bin19"; mkdir -p "$B19"
printf '#!/bin/bash
echo $$ > "%s/c19.py.pid"
echo $$ >> "%s/strays"
exec sleep 60
' "$TD" "$TD" > "$B19/python3"; chmod +x "$B19/python3"
fresh; rm -f -- "${TD:?}/c19.py.pid"; STUB='echo ok'
( cd "$R" && BASH_ENV= PATH="$B19:$PATH" HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec bash "${SBX:-$SB}" ) > "$TD/c19.log" 2>&1 &
w=$!; KEEP="$KEEP $w"; k=0; while [ ! -s "$TD/c19.py.pid" ] && [ "$k" -lt 100 ]; do sleep 0.05; k=$((k+1)); done
pp=$(cat "$TD/c19.py.pid" 2>/dev/null); sleep 0.2; end TERM "$w"; wait "$w"; b=$?
k=0; while alive "$pp" && [ "$k" -lt 20 ]; do sleep 0.1; k=$((k+1)); done
is "C19 a TERM while the counter is not ready: the wrapper ends 143 and the counter (control: it started) is gone" "started 143 gone" "$([ -n "$pp" ] && echo started || echo NOT-STARTED) $b $(alive "$pp" && echo ALIVE || echo gone)"
}

# ── C20: a TERM while the counter is READY (kent's read of #172, LOW-1: his mutant W3, the ready clause dropped from the kill, left the
#   suite green) ──
arm_C20(){
# A ready counter ignores TERM and ends by itself when fd 7 closes, after passing on what it holds; W3 KILLs it at the TERM. Bytes are a
#   weak witness here (measured r330: with a FIFO stdout lake blocks at the 16 KB pipe and the counter holds nothing at the TERM), so the
#   arm reads the counter's own end: python3 is a shim that runs the real one as its child and records the child's exit status. Ended by
#   itself, the shim writes its line; KILLed (by pid or by group), the shim writes nothing. The rc is not pinned (after a TERM the tap
#   directory is gone before the counter writes its numbers, so it ends rc 3), only that it ended by itself and not by SIGKILL.
B20="$TD/bin20"; mkdir -p "$B20"; RP=$(command -v python3)
printf '#!/bin/bash
"%s" "$@"; echo "counter rc=$?" >> "%s/c20.ends"
' "$RP" "$TD" > "$B20/python3"; chmod +x "$B20/python3"
fresh; rm -f -- "${TD:?}/c20.ends"; STUB='echo ok; exec sleep 30'
( cd "$R" && BASH_ENV= PATH="$B20:$PATH" HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec bash "${SBX:-$SB}" ) > "$TD/c20.log" 2>&1 &
w=$!; KEEP="$KEEP $w"; k=0; while [ ! -s "$TD/lake.pid" ] && [ "$k" -lt 100 ]; do sleep 0.05; k=$((k+1)); done
sleep 0.3; end TERM "$w"; wait "$w"; b=$?
k=0; while [ ! -s "$TD/c20.ends" ] && [ "$k" -lt 50 ]; do sleep 0.1; k=$((k+1)); done
e=$(LC_ALL=C command grep -c '^counter rc=' "$TD/c20.ends" 2>/dev/null); k9=$(LC_ALL=C command grep -c '^counter rc=137$' "$TD/c20.ends" 2>/dev/null)
is "C20 a TERM while the counter is READY: the wrapper ends 143 and the counter ends by itself, not by SIGKILL (ends · KILLed)" "143 1 0" "$b ${e:-0} ${k9:-0}"
}
# ── C21: a TERM before ready, and the python3 FORKS (kent's read of #172, LOW-2) ──
mk_b21(){ # a python3 that is a launcher: it forks a sleeper (bounded: 25 s), records its pid, and waits
B21="$TD/bin21"; mkdir -p "$B21"
printf '#!/bin/bash
echo $$ >> "%s/strays"
sleep 25 &
echo $! > "%s/c21.child.pid"; echo $! >> "%s/strays"
wait
' "$TD" "$TD" "$TD" > "$B21/python3"; chmod +x "$B21/python3"
}
arm_C21(){
# C19's python3 execs sleep, so killing its pid kills it. A launcher that forks and waits leaves a child in the counter's process group
#   (set -m gave it one), holding the caller's output: killed by pid, the child lived 24.8 s. Want the child gone with the wrapper.
mk_b21
fresh; rm -f -- "${TD:?}/c21.child.pid"; STUB='echo ok'
( cd "$R" && BASH_ENV= PATH="$B21:$PATH" HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec bash "${SBX:-$SB}" ) > "$TD/c21.log" 2>&1 &
w=$!; KEEP="$KEEP $w"; k=0; while [ ! -s "$TD/c21.child.pid" ] && [ "$k" -lt 100 ]; do sleep 0.05; k=$((k+1)); done
cp=$(cat "$TD/c21.child.pid" 2>/dev/null); sleep 0.2; end TERM "$w"; wait "$w"; b=$?
k=0; while alive "$cp" && [ "$k" -lt 20 ]; do sleep 0.1; k=$((k+1)); done
is "C21 a TERM while a FORKING counter is not ready: the wrapper ends 143 and the counter's child (control: it started) is gone" "started 143 gone" "$([ -n "$cp" ] && echo started || echo NOT-STARTED) $b $(alive "$cp" && echo ALIVE || echo gone)"
}
arm_C21b(){
# C21b: no signal; tap_start gives up after its 10 s wait and kills the counter the same way, so its child must go there too.
mk_b21; fresh; rm -f -- "${TD:?}/c21.child.pid"; STUB='echo ok'
( cd "$R" && BASH_ENV= PATH="$B21:$PATH" HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec bash "${SBX:-$SB}" ) > "$TD/c21b.log" 2>&1; b=$?
cp=$(cat "$TD/c21.child.pid" 2>/dev/null); k=0; while alive "$cp" && [ "$k" -lt 20 ]; do sleep 0.1; k=$((k+1)); done
is "C21b a FORKING counter that never says ready: the give-up kills its child too, lake still runs (started · rc · child · not taken)" "started 0 gone 1" "$([ -n "$cp" ] && echo started || echo NOT-STARTED) $b $(alive "$cp" && echo ALIVE || echo gone) $(LC_ALL=C command grep -a -c 'COUNTS not taken (the counter did not start)' "$TD/c21b.log")"
}
# ── C22: a HUP before ready (kent's read of #172, LOW-2: no HUP trap) ──
arm_C22(){
# INT and TERM were trapped; HUP was not, so bash died by it (its EXIT trap still ran, measured on bash 3.2) without killing the counter,
#   which ignores only INT and TERM and is in its own group. Want C19's outcome for a HUP: 129, and the counter gone.
# A shell cannot trap a signal that was ignored when it started, and nohup and some launchers ignore HUP: under one of them this arm was red with nothing
#   wrong. So the wrapper is started by a python that sets HUP (and PIPE, which python itself ignores) back to the default first.
B22="$TD/bin22"; mkdir -p "$B22"; RP=$(command -v python3)
DFL='import os, signal, sys; signal.signal(signal.SIGHUP, signal.SIG_DFL); signal.signal(signal.SIGPIPE, signal.SIG_DFL); os.execvp("bash", ["bash"] + sys.argv[1:])'
printf '#!/bin/bash
echo $$ > "%s/c22.py.pid"
echo $$ >> "%s/strays"
exec sleep 60
' "$TD" "$TD" > "$B22/python3"; chmod +x "$B22/python3"
fresh; rm -f -- "${TD:?}/c22.py.pid"; STUB='echo ok'
( cd "$R" && BASH_ENV= PATH="$B22:$PATH" HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$TD/lock.log" SALTBUILD_AUDITLOG="$TD/audit.log" SEAT=countstest STUB="$STUB" exec "$RP" -I -c "$DFL" "${SBX:-$SB}" ) > "$TD/c22.log" 2>&1 &
w=$!; KEEP="$KEEP $w"; k=0; while [ ! -s "$TD/c22.py.pid" ] && [ "$k" -lt 100 ]; do sleep 0.05; k=$((k+1)); done
pp=$(cat "$TD/c22.py.pid" 2>/dev/null); sleep 0.2; end HUP "$w"; wait "$w"; b=$?
k=0; while alive "$pp" && [ "$k" -lt 20 ]; do sleep 0.1; k=$((k+1)); done
is "C22 a HUP while the counter is not ready: the wrapper ends 129 and the counter (control: it started) is gone" "started 129 gone" "$([ -n "$pp" ] && echo started || echo NOT-STARTED) $b $(alive "$pp" && echo ALIVE || echo gone)"
}
arms(){ local a; for a in ${ONLY:-S C1 C2 C3 C5 C6 C7 C8 C9 C10 C11 C12 C13 C14 C15 C16 C17 C18 C19 C20 C21 C21b C22}; do "arm_$a"; sweep; done; }

if [ -z "${SBX:-}" ] && [ "${2:-}" != "--no-mutants" ]; then
  echo "saltbuild-counts-test: arms against $SB"
  arms
  M="$TD/mut"; J="${COUNTS_JOBS:-4}"; MP=""; MN=0; mkdir -p "$M/control"; cp "$(dirname "$SB")"/*.sh "$M/control/" 2>/dev/null
  case "$J" in ''|*[!0-9]*|0*) echo "COUNTS_JOBS must be a whole number above 0, got [$J]" >&2; exit 1 ;; esac
  arm_on(){ # arm_on <the wrapper> <arm id> <out>: that arm alone, in a shell of its own. $M in its command line is what lets cleanup find it
    ONLY="$2" SBX="$1" W_TICKS=300 bash "$0" "$SB" --no-mutants "$M" > "$3" 2>&1
  }
  said(){ command grep -a "^  $1 " "$3" | command grep -a -cF -- "  $1 $2"; }   # said <PASS|FAIL> <label> <out> -> how many arms of that label
  judge(){ # judge <folder> <name> <label> -> <folder>/res: "ok" or "no", the arm's name, and why
    #   A red control sets the pair aside, and it runs again, three times at most; the line says so. (C17 is red on macOS now and then: see the arm)
    local d="$1" v=no why t=0 set=""
    while t=$((t+1)); do
      arm_on "$M/control/saltbuild.sh" "${3%% *}" "$d/control.out" & arm_on "$d/saltbuild.sh" "${3%% *}" "$d/mutant.out"; wait
      [ "$t" -ge 3 ] || [ "$(said FAIL "$3" "$d/control.out")" = 0 ] && break
      set=" ($t set aside: the control was red)"
    done
    if [ "$(said PASS "$3" "$d/mutant.out")$(said FAIL "$3" "$d/mutant.out")" = 00 ]; then why="NOT RUN: no arm printed '$3'"
    elif [ "$(said FAIL "$3" "$d/control.out")" != 0 ] || [ "$(said PASS "$3" "$d/control.out")" = 0 ]; then
      why="the control is not green: $3 on the unchanged wrapper, beside it: $(command grep -a '^  FAIL' "$d/control.out" | cut -c1-160 | head -2 | tr '\n' '|')"
    elif [ "$(said FAIL "$3" "$d/mutant.out")" = 0 ]; then why="$3 stayed green: $(command grep -a '^  FAIL' "$d/mutant.out" | cut -c1-120 | head -3 | tr '\n' '|')"
    else v=ok; why="$3 is red$set"; fi
    printf '%s\n' "$v" "CM $2" "$why" > "$d/res.part"; mv "$d/res.part" "$d/res"
  }
  mutant(){ # mutant <name> <the red arm's label, its id first> <old> <new> [<old2> <new2>]; only that arm is run, on a copy of its own
    #   A second pair makes one mutant of two edits (a MOVE: kent's W1); each old must occur exactly once, or it is ROTTED.
    MN=$((MN+1)); local d="$M/$MN"; mkdir -p "$d"; cp "$M/control"/*.sh "$d/"
    python3 -I - "$SB" "$d/saltbuild.sh" "${@:3}" <<'PY' || { printf '%s\n' no "CM $1" "ROTTED: the target text does not occur exactly once" > "$d/res"; return; }
import sys
src = open(sys.argv[1]).read(); edits = sys.argv[3:]
if not edits or len(edits) % 2: sys.exit(1)   # a text with no partner would be dropped, and an unchanged copy would pass for a mutant
for old, new in zip(edits[0::2], edits[1::2]):
    if src.count(old) != 1: sys.exit(1)
    src = src.replace(old, new, 1)
open(sys.argv[2], "w").write(src)
PY
    while [ "$(jobs -rp | command grep -cxF -- "$MP")" -ge "$J" ]; do sleep 0.2; done
    judge "$d" "$1" "$2" & MP="$MP
$!"
  }
  mutant "the lean order is not counted"   "C2 alone: A.lean:3:4: error: x"   'if hits: n[3 * hits[0][1] + 1] += 1' 'pass'
  mutant "the lake order is not counted"   "C2 alone: warning: A.lean:3:4: x" 'if LAKE[i].search(s): n[3 * i] += 1; return' 'pass'
  mutant "no end position"                 "C2 alone: A.lean:3:4-5:6: error"  'AT = rb":[0-9]+:[0-9]+(-[0-9]+:[0-9]+)?:"' 'AT = rb":[0-9]+:[0-9]+:"'
  mutant "always two streams"              "C6"                               'if [ /dev/fd/1 -ef /dev/fd/2 ]; then _tap_how=one' 'if false; then _tap_how=one'
  mutant "a tee: it waits for end-of-file" "C8 a stray child holding"         'exec python3 -I -c "$SB_TAP" "$_tap_dir" $pairs )' ': > "$_tap_dir/ready"; exec cat "$_tap_dir/o" )'
  mutant "the counter keeps the lock fd"   "C15"                              'exec 9>&- 7>&- </dev/null; exec python3' 'exec 7>&- </dev/null; exec python3'
  mutant "no start check"                  "C10"                              'if [ ! -e "$_tap_dir/ready" ]; then' 'if false; then'
  mutant "lake keeps the control fd"       "C8 a stray child holding"         'one) "$@" 9>&- 7>&- >' 'one) "$@" 9>&- >'
  mutant "no bound after lake's exit"      "C8 bound"                         'while left > 0:' 'while True:'
  mutant "a full non-blocking pipe ends it" "C9 a NON-BLOCKING"               'except BlockingIOError: select.select([], [fd], [])' 'except ZeroDivisionError: pass'
  mutant "no terminal check"               "C11 a terminal"                   'if [ -t 1 ]; then SB_TAPNO' 'if false; then SB_TAPNO'
  mutant "a terminal stderr is tapped"     "C11 stderr alone"                 'elif [ -t 2 ]; then _tap_how=out' 'elif false; then _tap_how=out'
  mutant "a dead counter's count is used"  "C10 the counter killed"           'else SB_TAPNO="the counter ended early, rc $rc"; fi' 'fi'
  mutant "a cut count is given as a count" "C14 ...and a count"               '[ "${a[6]}" = 0 ] || SB_TAPNO=' ': || SB_TAPNO='
  mutant "only the last lake run counted"  "C12"                              '_tap_n[$i]=$(( ${_tap_n[$i]} + ${a[$i]} ))' '_tap_n[$i]=${a[$i]}'
  mutant "colour codes left in"            "C1 every bucket"                  's = COLOUR.sub(b"", s)' 'pass'
  mutant "no newline before COUNTS"        "C5 one stream"                    '[ "$_tap_open" = 0 ] || echo; echo "$_sb_cl"' 'echo "$_sb_cl"'
  mutant "one file, COUNTS through fd 2"   "C5 one file opened twice"         'then _tap_one=1; fi' 'then :; fi'
  # The test back after the early returns, the tapped path untouched (kent's W1). The mutant above deletes the test everywhere; this
  #   one is the placement C18 is about, and it turns C18 alone red (his NOTE-3: the two were one text under two names).
  mutant "the one-file test only when tapped" "C18"                           'if [ /dev/fd/1 -ef /dev/fd/2 ]; then _tap_one=1; fi
  if [ -t 1 ]' 'if [ -t 1 ]' 'if [ /dev/fd/1 -ef /dev/fd/2 ]; then _tap_how=one' 'if [ /dev/fd/1 -ef /dev/fd/2 ]; then _tap_how=one; _tap_one=1'
  mutant "a ready counter is killed too"   "C20"                              '[ -n "$_tap_pid" ] && [ ! -e "$_tap_dir/ready" ] && kill -KILL' '[ -n "$_tap_pid" ] && kill -KILL'
  mutant "the unready counter by pid"      "C21"                              'kill -KILL -- "-$_tap_pid" 2>/dev/null
  return 0' 'kill -KILL "$_tap_pid" 2>/dev/null
  return 0'
  mutant "no HUP trap"                     "C22"                              "trap '_sb_signalled=1; lake_group_kill; release; exit 129' HUP" ': no HUP trap'
  mutant "the give-up by pid"              "C21b"                             'kill -KILL -- "-$_tap_pid" 2>/dev/null; wait' 'kill -KILL "$_tap_pid" 2>/dev/null; wait'
  mutant "the count's scope not said"      "C11 stderr alone"                 '_tap_how=out; _tap_scope=' '_tap_how=out; : _tap_scope='
  mutant "an unready counter outlives a TERM" "C19"                           '[ -n "$_tap_pid" ] && [ ! -e "$_tap_dir/ready" ] && kill -KILL' '[ -n "$_tap_pid" ] && false && kill -KILL'
  mutant "the counter takes a TERM"        "C15 a TERM"                       '( trap '"''"' INT TERM; exec 9>&- 7>&- </dev/null' '( exec 9>&- 7>&- </dev/null'
  mutant "the directory is left behind"    "C16 a TERM"                       "trap 'release; tap_clean' EXIT" 'trap release EXIT'
  mutant "COUNTS on stdout"                "C5 two streams: stdout"           'else ( echo "$_sb_cl" >&2 ); fi' 'else ( echo "$_sb_cl" ); fi'
  mutant "COUNTS not in a subshell"        "C17"                              'else ( echo "$_sb_cl" >&2 ); fi' 'else echo "$_sb_cl" >&2; fi'
  mutant "the rc is not lake's"            "C17"                              '  return "$rc"' '  return 0'
  for p in $MP; do wait "$p"; done
  k=0; while [ "$k" -lt "$MN" ]; do k=$((k+1))
    { IFS= read -r v; IFS= read -r l; IFS= read -r why; } 2>/dev/null < "$M/$k/res" || { no "CM number $k" "no verdict was written"; continue; }
    if [ "$v" = ok ]; then ok "$l: $why"; else no "$l" "$why"; fi
  done
else
  arms
fi
echo "saltbuild-counts-test: $pass passed, $fail failed"
[ "$fail" = 0 ]
