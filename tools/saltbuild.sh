#!/bin/bash
# FLEET BUILD/AUDIT WRAPPER — the ONLY sanctioned way to run lake OR lean.
#   ../saltbuild.sh                    # full build of the cwd repo
#   ../saltbuild.sh Salt.HB.Foo        # targeted build
#   ../saltbuild.sh ScratchX.lean      # audit run: lake build <its header imports>, then lake env lean file (desk AHM)
#   ../saltbuild.sh --cap 100 X.lean   # audit run with a custom -M cap (MB)
#   ../saltbuild.sh --fetch update     # `lake update` under the lock (desk ACC; tools/saltbuild-fetch-test.sh)
#   ../saltbuild.sh --fetch cache      # `lake exe cache get` under the lock
# One heavy job fleet-wide (atomic lock, stale-reaped), threads capped.
# SELF-RECORDING (8/8, silicon's proposal, maestro-landed): every run
# appends one line to $AUDITLOG — timestamp, cwd, args, source sha
# (file mode), repo HEAD, EXIT. Logging is best-effort and can never
# change the exit code. The log is the replayable record that a given
# audit RAN on given bytes — green-exit-≠-verification's paper trail.
# >>> HOLD (2026-12-22): A FILE THAT IS PUT UP WHILE THE DISK IS SHORT, AND TAKEN AWAY WHEN IT IS NOT
# While the file stands, nothing here starts: no build, no fetch, no copy of a reference's packages. The file itself can let a kind through, on a line of its own:
#     ALLOW lean          a build or an audit may run        ALLOW lean 20       ...with 20 GiB or more free where it runs
#     ALLOW fetch         --fetch may run                    ALLOW clone         the copy of a reference's packages may be made (BIRTH CLONE, below)
#   Without such a line, presence alone holds; so does a file that can not be read, is no plain file or holds a NUL byte, and free space that can not be measured. Of two lines for one kind the stricter counts, and
#   a line for this kind that only looks like one (`ALLOW lean 20GB`, a space at its end, small letters) holds, also beside a good one. tools/hold-check.sh of the seat tree has the same rule.
# Asked here, before anything is written or a ticket is taken; again after each wait (the fleet lock, then the marker folder), since a hold can go up while a build waits an hour; before the
#   copy; and once more at the door, right before lake starts. The answer is exit 75, as for every build that NEVER STARTED: the same command is run again later. It does not wait: a waiter
#   would hold its place in the queue.
# TWO PLACES ARE READ, and either one holds: under $HOME, and under the home folder that the account has. A seat can run with a HOME of its own, where no such file stands.
# SALTBUILD_HOLD_FILE names another file, and then only that one is read; set and EMPTY means there is none (the suites, which must not depend on the box's disk).
# LIMITS: a sandbox that hides the file reads "no hold", and so does a folder on its path that this user may not enter. An audit that has begun to build its imports is not asked again.
SB_KIND=lean; [ "${1:-}" != --fetch ] || SB_KIND=fetch
if [ -n "${SALTBUILD_HOLD_FILE+set}" ]; then HOLD_FILES=("$SALTBUILD_HOLD_FILE")
else
  _sb_h="$(eval "printf %s ~$(id -un 2>/dev/null | tr -cd 'A-Za-z0-9._-')" 2>/dev/null)"; HOLD_FILES=()
  for _sb_d in "${HOME:-}" "$_sb_h"; do case "$_sb_d" in /*) HOLD_FILES=(${HOLD_FILES[@]+"${HOLD_FILES[@]}"} "$_sb_d/.fleet/watch/HOLD-LARGE-WRITES") ;; esac; done
fi
sb_free_gib() { # the GiB free here, whole; nothing when df does not say. Its columns are counted from the capacity (`97%`), for a device's name can hold a space
  df -Pk . 2>/dev/null | awk 'NR == 2 { for (i = 5; i <= NF; i++) if ($i ~ /^[0-9]+%$/ && $(i-1) ~ /^[0-9]+$/ && $(i-2) ~ /^[0-9]+$/ && $(i-3) ~ /^[0-9]+$/) { print int($(i-1) / 1048576); exit } }'
}
sb_hold() { # sb_hold <where in the run> [<kind>] : 0 = nothing holds this run; 1 = held, and it has said why
  local kind="${2:-$SB_KIND}" hf txt a odd min free why good
  good="^ALLOW $kind( [0-9]{1,6})?\$"
  for hf in ${HOLD_FILES[@]+"${HOLD_FILES[@]}"}; do
    [ -n "$hf" ] || continue; [ -e "$hf" ] || [ -L "$hf" ] || continue
    # The text once, each NUL as another byte: grep and bash 3.2 end a line or a word at a NUL, each in its own way, and `ALLOW lean`, NUL, anything passed (reader-gemini, on #209).
    # A file that holds a NUL anywhere is no file of ours, and holds whole (gemini, @153,955,912).
    txt=""; [ ! -f "$hf" ] || txt="$(LC_ALL=C tr '\000' '\001' < "$hf" 2>/dev/null)"
    a="$(printf '%s\n' "$txt" | LC_ALL=C grep -aE "$good" | LC_ALL=C sort -k3,3n | tail -1)"
    why="it has no line 'ALLOW $kind'"; [ -f "$hf" ] || why="it is no plain file"
    odd="$(printf '%s\n' "$txt" | LC_ALL=C grep -aiE "^[^A-Za-z0-9]*ALLOW[^A-Za-z0-9]+$kind([^A-Za-z0-9_-]|\$)" | LC_ALL=C grep -avE "$good" | head -1)"
    [ -z "$odd" ] || { a=""; why="it has a line for this kind that can not be read: '$(printf %s "$odd" | cut -c1-120)'"; }
    case "$txt" in *$'\001'*) a=""; why="it holds a NUL byte" ;; esac
    if [ -n "$a" ]; then
      min="${a#ALLOW $kind}"; min="${min# }"; [ -n "$min" ] || continue
      free="$(sb_free_gib)"
      case "$free" in ''|*[!0-9]*) why="'$a', and the free space here could not be measured" ;;
        *) [ "$free" -ge "$min" ] && continue; why="'$a', and $free GiB are free here" ;; esac      # ([ -ge ] reads 08 as 8, and what is no number holds)
    fi
    echo "saltbuild: ⛔ HELD $1 by $hf: $why"
    echo "saltbuild:    it says: $(printf '%s\n' "$txt" | head -1 | cut -c1-200)"
    echo "saltbuild EXIT=75 (HOLD: the $([ "$SB_KIND" = fetch ] && echo fetch || echo build) NEVER STARTED - this is NOT a build failure; RETRY the same command when the file is gone)"
    return 1
  done
}
sb_hold "before the queue" || exit 75
# <<< HOLD
# >>> NO-MATHLIB-BUILD CHECK (the helm's queue item, 2026-10-26 12:12; tools/saltbuild-mathlib-test.sh)
# ⛔ A BUILD THAT WOULD COMPILE MATHLIB UNDER THE FLEET LOCK IS REFUSED UNLESS IT IS ASKED FOR. paper's builds compiled mathlib under this lock twice on
#   2026-10-26 (06:3x, and ~20 min at 11:43), each in a worktree with no .lake, while its own card said "copy .lake first": a card did not stop it, the
#   wrapper does. In a tree whose lake-manifest.json lists a package named `mathlib`, the built top module must exist at
#   <packagesDir>/mathlib/.lake/build/lib/lean/Mathlib.olean, packagesDir READ FROM THE MANIFEST (default .lake/packages), never assumed. Absent: one refusing
#   line, exit 77, NO LOCK TAKEN (this runs before the lock seam below), lake never started. `--cold` (anywhere in the arguments) builds it on purpose and is
#   NOT handed on to lake. It covers the audit arm too: `lake env lean` resolves the same workspace.
# ⛔ NOT `lake env` / `lake build --no-build` AS THE CHECK: measured 2026-10-26, `lake env printenv LEAN_PATH` in a tree with no .lake starts a
#   `git clone` of mathlib4 from GitHub, which is the very cost this refuses.
# LIMITS, declared: a tree with no lake-manifest.json, or none naming mathlib, is not checked; the check reads lake-manifest.json in the CWD, so a call from a SUBDIRECTORY of a tree runs unchecked (the wrapper is used from the tree root); a manifest that does not parse, or no python3, PROCEEDS with a
#   line saying so (a doubt must not block a build); the top module's presence says mathlib finished building, not that it matches this tree's pinned revision.
# >>> FETCH MODE (desk ACC, 2026-11-18; tools/saltbuild-fetch-test.sh)
# ⛔ THE NEVER-BARE-LAKE LAW HAD NO COMPLIANT PATH FOR A FETCH: the build arm runs `lake build "$@"`, so `lake update` and
#   `lake exe cache get` could only be run bare (a seat did so, declared, on 2026-10-10). `--fetch update` and `--fetch cache`
#   run exactly those two verbs through the SAME lock, thread cap, audit record and EXIT line as a build. Anything else after
#   --fetch (no verb, another verb, a further argument) is refused here, exit 78, before the lock and before lake.
#   A fetch is exempt from the no-mathlib-build check below: fetching the cache is that check's remedy.
#   Its audit record names the mode (fetch-update / fetch-cache); the cap column reads `lakefile`, as for any non-audit run.
# LIMITS, declared: `lake exe cache` may first compile mathlib's small cache executable (a few modules, not the library);
#   `lake update` can run a package's post-update hook (mathlib's runs `cache get`). Both are network-bound, not elaboration
#   of this tree. The lock is the full heavy slot: no LIGHT class exists, so a fetch waits behind a build and blocks one.
FETCH=""
if [ "${1:-}" = "--fetch" ]; then
  case "${2:-}" in
    update|cache) FETCH="$2" ;;
    *) echo "saltbuild EXIT=78 (REFUSED: --fetch takes exactly one verb, update or cache; got '${2:-<none>}'; nothing ran, no lock taken)" >&2
       exit 78 ;;
  esac
  if [ "$#" -ne 2 ]; then
    echo "saltbuild EXIT=78 (REFUSED: --fetch $FETCH takes no further arguments; got $(( $# - 2 )) more; nothing ran, no lock taken)" >&2
    exit 78
  fi
fi
# <<< FETCH MODE
COLD=0; _sb_args=()
for _sb_a in "$@"; do if [ "$_sb_a" = "--cold" ]; then COLD=1; else _sb_args+=("$_sb_a"); fi; done
set -- ${_sb_args[@]+"${_sb_args[@]}"}
# FETCH MODE (desk ACC): a fetch skips the no-mathlib-build check below by setting COLD, the flag that check already reads,
#   so that line stays byte-identical (additive-only, the helm 11-18 17:18). COLD has no other reader in this file.
if [ -n "$FETCH" ]; then COLD=1; fi
if [ "$COLD" = 0 ] && [ -f lake-manifest.json ]; then
  _sb_ml=$(python3 -I -c '
import json
try:
    m = json.load(open("lake-manifest.json"))
    if not any(p.get("name") == "mathlib" for p in m.get("packages", [])): print("NONE")
    else: print("DIR " + str(m.get("packagesDir") or ".lake/packages"))
except Exception:
    print("BAD")
' 2>/dev/null)
  case "$_sb_ml" in
    "DIR "*)
      _sb_pk="${_sb_ml#DIR }"
      if [ ! -f "$_sb_pk/mathlib/.lake/build/lib/lean/Mathlib.olean" ]; then
        # >>> BIRTH CLONE (bus @127,244,884; tools/saltbuild-mathlib-test.sh B1-B8)
        # A new checkout's packages are CLONED from a REFERENCE checkout (copy-on-write: seconds, ~0 new bytes) instead of being
        #   refused, when every pin (name and rev, both lake-manifest.json files) and the lean-toolchain are equal, the reference
        #   holds a mathlib build, this tree has NO packages dir yet, and both sit on one volume. The reference is named OUTSIDE
        #   this repo: $SALTBUILD_REFERENCE, else the first line of ~/.config/saltbuild/reference. Otherwise the refusal below
        #   stands, unchanged, with the reason the clone was not taken printed above it.
        # LIMITS: it clones the reference AS IT IS, holding the fleet flock for the copy (B9, B10), so no sanctioned build can
        #   be writing it then; a reference left half-written by a KILLED build, or written by a bare lake, is not seen; the tree
        #   gets every package the reference holds; `cp -c` needs one APFS volume, and a failed clone refuses (its partial copy
        #   is left in place and named, so the next run refuses until it is cleaned).
        _sb_ref="${SALTBUILD_REFERENCE:-}"
        if [ -z "$_sb_ref" ] && [ -f "$HOME/.config/saltbuild/reference" ]; then _sb_ref=$(head -n 1 "$HOME/.config/saltbuild/reference"); fi
        if [ -n "$_sb_ref" ]; then
          _sb_why=$(python3 -I -c '
import json, os, sys
ref, pk = sys.argv[1], sys.argv[2]
def pins(d):
    m = json.load(open(os.path.join(d, "lake-manifest.json")))
    return m.get("packagesDir") or ".lake/packages", sorted((p.get("name"), p.get("rev")) for p in m.get("packages", []))
def tc(d):
    try:
        return open(os.path.join(d, "lean-toolchain")).read().strip()
    except OSError:
        return None
try:
    rpk, rp = pins(ref); tpk, tp = pins(".")
except Exception as e:
    print("a manifest does not parse (%s)" % type(e).__name__); sys.exit()
if not os.path.isfile(os.path.join(ref, rpk, "mathlib/.lake/build/lib/lean/Mathlib.olean")):
    print("the reference has no mathlib build"); sys.exit()
if rp != tp:
    d = sorted(set(rp) ^ set(tp)); print("the pins differ: " + ", ".join("%s@%s" % (n, str(r)[:12]) for n, r in d[:4])); sys.exit()
if tc(ref) != tc("."):
    print("the lean-toolchain differs (%s here, %s in the reference)" % (tc("."), tc(ref))); sys.exit()
if os.path.lexists(pk):
    print("this tree already has %s (clean it, or pass --cold)" % pk); sys.exit()
try:
    if os.stat(ref).st_dev != os.stat(".").st_dev:
        print("the reference is on another volume (a clone cannot cross volumes)"); sys.exit()
except OSError as e:
    print("cannot stat the reference (%s)" % e); sys.exit()
print("OK " + os.path.join(ref, rpk))
' "$_sb_ref" "$_sb_pk" 2>&1)
          case "$_sb_why" in
            "OK "*)
              # THE COPY IS TAKEN HOLDING THE FLEET FLOCK, NON-BLOCKING (the read of #159, @127,526,532): every sanctioned build,
              #   the reference's included, holds that flock, so a clone can never overlap one; a held flock, or a build's marker
              #   directory (an old-form wrapper holds only that), is "not taken" and the refusal below stands. fd 8, in a
              #   subshell: released at its end, before the build's own acquisition on fd 9. The lock path takes the LOCK seam's
              #   refusing form (below): unset is the fleet lock, an EMPTY value never falls back to it.
              _sb_lk="${SALTBUILD_LOCK-/tmp/salt-fleet-build.lock}"; _sb_fl="$(command -v flock 2>/dev/null || true)"
              if [ -z "$_sb_lk" ] || [ -z "$_sb_fl" ]; then
                echo "saltbuild: BIRTH-CLONE not taken: the fleet lock cannot be held for the copy (SALTBUILD_LOCK set but empty, or no flock(1))" >&2
              else
                sb_hold "before the copy of the packages" clone || exit 75
                ( "$_sb_fl" -n 8 || exit 3
                  [ -d "$_sb_lk" ] && exit 4
                  mkdir -p "$(dirname "$_sb_pk")" && cp -c -R "${_sb_why#OK }" "$_sb_pk" \
                    && [ -f "$_sb_pk/mathlib/.lake/build/lib/lean/Mathlib.olean" ] || exit 5
                ) 8>"$_sb_lk.flk"
                case $? in
                  0) echo "saltbuild: BIRTH-CLONE: $_sb_pk cloned from the reference ${_sb_why#OK } (copy-on-write; every pin and the toolchain equal; the fleet lock held for the copy)" >&2 ;;
                  3) echo "saltbuild: BIRTH-CLONE not taken: the fleet lock is held (a build may be writing the reference); run again when it is free" >&2 ;;
                  4) echo "saltbuild: BIRTH-CLONE not taken: a build's lock marker $_sb_lk is present (a live build, or a killed one's leftover that the next build reaps)" >&2 ;;
                  5) echo "saltbuild: BIRTH-CLONE not taken: the clone failed (cp -c needs one APFS volume); a partial copy may be left at $_sb_pk" >&2 ;;
                  *) echo "saltbuild: BIRTH-CLONE not taken: the fleet lock file $_sb_lk.flk could not be opened" >&2 ;;
                esac
              fi ;;
            *) echo "saltbuild: BIRTH-CLONE not taken: ${_sb_why:-the check printed nothing (no python3?)}" >&2 ;;
          esac
        fi
        # <<< BIRTH CLONE
        if [ ! -f "$_sb_pk/mathlib/.lake/build/lib/lean/Mathlib.olean" ]; then
          echo "saltbuild EXIT=77 (REFUSED: this tree has no mathlib build: copy .lake from a built worktree (cp -c on APFS), or pass --cold to build it on purpose)" >&2
          exit 77
        fi
      fi ;;
    NONE) : ;;
    *) echo "saltbuild: NOTE: lake-manifest.json could not be read here (or no python3), so the no-mathlib-build check did NOT run; proceeding" >&2 ;;
  esac
fi
# <<< NO-MATHLIB-BUILD CHECK
# >>> AUDIT IMPORT PRE-BUILD (desk AHM, 2026-11-25; the wrapper option in h2c's 11-23 axiom-path probe, its §3)
# ⛔ `lake env lean X.lean` LOADS THE IMPORTS' .olean FILES AS THEY ARE ON DISK AND NEVER CHECKS THEM AGAINST THEIR
#   SOURCES. An import edited after its last build is audited STALE: `#print axioms` reads the old olean's tables, in both
#   directions (a sorry added since the build is missed; a sorry removed since is still reported). The axiom receipt is a
#   triple (salt CLAUDE.md, council 11-23 ask 4) and its term 1 is THE BUILD LINE, which until now was the seat's manual step.
#   ⇒ The audit arm builds the scratch's own imports first, under the same lock and thread cap, and audits only if that
#   build exits 0. A failed import build is the audit's verdict (its exit code travels); the audit never runs on it.
# THE IMPORTS ARE READ FROM THE FILE'S HEADER here, BEFORE the lock, so a refusal takes no lock and starts no lake:
#   comments (`--`, nested `/- -/`) are skipped; `module`, `prelude`, `public`, `meta`, `private`, `all` and `runtime` are
#   header words; each `import` takes one module name; the header ends at the first other token. Toolchain modules
#   (roots Init, Std, Lean, Lake) ship prebuilt and are not lake targets, so they are dropped. A PROJECT module under one of
#   those four roots would be dropped silently (salt's roots are Salt and SaltC1; none of its packages has such a root); any
#   other toolchain root (LakeMain, Leanc, …) is not dropped and fails the import build, which is the loud direction.
#   Each name must have a module name's shape (dotted identifiers, «…» components): `import -x` or `import Salt.*` is refused
#   79, never handed to lake as an option or a glob (h2c's read, LOW 1). A leading byte-order mark is skipped.
#   An unterminated block comment in the header, or no python3, is REFUSED (exit 79): an audit whose imports could not be
#   read cannot say they were built, and a silent skip would put term 1 back on the seat's memory.
# LIMITS, declared: only the scratch's DIRECT imports are named to lake, and lake rebuilds whatever of their closure is
#   out of date (that is lake's trace check, not ours). A no-op import build still costs lake's trace walk of that closure.
SB_IMPORTS=""; SB_PREBUILD=none
_sb_af="${1:-}"; [ "$_sb_af" = "--cap" ] && _sb_af="${3:-}"
case "$_sb_af" in
  *.lean)
    if [ -f "$_sb_af" ]; then
      # ⛔ The parser is a single-quoted STRING passed to `python3 -c`, never a heredoc inside $( ): /bin/bash here is 3.2,
      #   which does not run a heredoc inside a command substitution reliably.
      SB_PY='import sys
src = open(sys.argv[1], encoding="utf-8-sig", errors="replace").read()
import re
NAME = re.compile(r"^([A-Za-z_][A-Za-z0-9_!?\x27]*|«[^«»]+»)(\.([A-Za-z_][A-Za-z0-9_!?\x27]*|«[^«»]+»))*$")
WORDS = {"module", "prelude", "public", "meta", "private", "all", "runtime"}
CORE = {"Init", "Std", "Lean", "Lake"}
i, n, mods, want = 0, len(src), [], False
while i < n:
    c = src[i]
    if c.isspace():
        i += 1; continue
    if src.startswith("--", i):
        j = src.find("\n", i); i = n if j < 0 else j; continue
    if src.startswith("/-", i):
        depth, i = 1, i + 2
        while i < n and depth:
            if src.startswith("/-", i): depth += 1; i += 2
            elif src.startswith("-/", i): depth -= 1; i += 2
            else: i += 1
        if depth:
            print("UNTERMINATED"); sys.exit(3)
        continue
    j = i
    while j < n and not src[j].isspace() and not src.startswith("--", j) and not src.startswith("/-", j):
        j += 1
    tok, i = src[i:j], j
    if tok == "import":
        want = True
    elif tok in WORDS:
        pass
    elif want:
        want = False
        if not NAME.match(tok):
            print("NOT A MODULE NAME: " + tok[:60]); sys.exit(4)
        if tok.split(".")[0] not in CORE: mods.append(tok)
    else:
        break
print(" ".join(dict.fromkeys(mods)))
'
      SB_IMPORTS=$(python3 -I -c "$SB_PY" "$_sb_af"); _sb_ip=$?
      if [ "$_sb_ip" != 0 ]; then
        echo "saltbuild EXIT=79 (REFUSED: the imports of $_sb_af could not be read (${SB_IMPORTS:-no python3?}), so the audit could not build them first; nothing ran, no lock taken)" >&2
        exit 79
      fi
    fi ;;
esac
# <<< AUDIT IMPORT PRE-BUILD (parse)
# ⛔⛔ THE SEAM IS WRITTEN IN THE REFUSING FORM, AND THAT IS NOT STYLE. Until now LOCK and
#   MAXWAIT were hardcoded, so the lock path could not be driven by a fixture at all — which
#   is half of why contention was unmeasurable. The obvious seam, `${SALTBUILD_LOCK:-<fleet>}`,
#   is THE fleet's most-paid-for defect: `:-` replaces an EMPTY value with the default, so a
#   fixture whose variable failed to expand would silently TAKE THE REAL FLEET LOCK and could
#   wedge every seat. This uses `${VAR-default}` (no colon), which HONOURS an empty value, and
#   then REFUSES it. ⇒ A FALLBACK MUST NOT TARGET THE LIVE SYSTEM: an unset variable means
#   "no override"; an EMPTY one means the caller tried to override and failed, and those two
#   must not resolve to the same place — least of all to production.
LOCK="${SALTBUILD_LOCK-/tmp/salt-fleet-build.lock}"
if [ -z "$LOCK" ]; then
  echo "saltbuild EXIT=76 (SALTBUILD_LOCK is SET BUT EMPTY — refusing rather than falling back to the FLEET lock)" >&2
  exit 76
fi
# The audit log takes the LOCKLOG seam's form (below): `-`, never `:-`, and an empty value is refused. Until
#   2026-11-14 it had no seam, so every fixture that drove this file (the orphan and lock tests) appended its
#   runs to the FLEET's audit log; a test now points it at its own file (desk AGN's lease test does).
AUDITLOG="${SALTBUILD_AUDITLOG-/Users/jyh/projects/claude/.saltbuild-audit.log}"
if [ -z "$AUDITLOG" ]; then
  echo "saltbuild EXIT=76 (SALTBUILD_AUDITLOG is SET BUT EMPTY — refusing rather than writing into the FLEET's audit log)" >&2
  exit 76
fi
# ══ ROW CK — THE LOCK LOG. CONTENTION WAS INVISIBLE ══════════════════════════════
# The FIFO lock kept no record, so waiting was unmeasurable: the 24.5-minute stall that
# put this row on the desk WAS SEEN ONLY BY LUCK, because somebody happened to be
# watching a terminal. Every build either got the lock or did not, and neither outcome
# left a trace.
# ⛔⛔ THE ABORT PATHS ARE LOGGED TOO, AND THAT IS THE POINT OF THE DESIGN. A log of
#   acquire/release alone records only the builds THAT WON — pure survivorship bias, and
#   it omits precisely the events this row exists to see: the ones that waited a long
#   time and then gave up. A contention log that only contains successes will show a
#   healthy fleet on the day the fleet is wedged.
# ⛔ THE LOAD-BEARING FIELD IS `waited`, NOT the acquisition. Contention is a DURATION;
#   "I got the lock" is not news, "I got it after 1470s" is.
# ⛔ LOGGING IS NEVER FATAL AND NEVER BLOCKS. A build must not fail, stall or change its
#   exit status because a log file is unwritable — an instrument that can break its
#   subject is worse than no instrument. Hence `2>/dev/null || true` on every write, and
#   no lock of its own: ONE short line, opened O_APPEND, which the kernel appends
#   atomically well under PIPE_BUF, so concurrent builders interleave lines and never
#   characters.
# ⛔ `-`, NOT `:-`, AND AN EMPTY VALUE IS REFUSED — the LOCK seam's rule (above), which this line broke for 18
#   days (census D, D15, 2026-09-13). With `:-`, a fixture whose log variable failed to expand wrote its lines
#   into the FLEET's contention log, the one record this block exists to keep honest. Refusing is not "logging
#   made fatal": an UNWRITABLE log is still silent (lock test D1); an EMPTY one is a caller whose override failed.
LOCKLOG="${SALTBUILD_LOCKLOG-/Users/jyh/projects/claude/.saltbuild-lock.log}"
if [ -z "$LOCKLOG" ]; then
  echo "saltbuild EXIT=76 (SALTBUILD_LOCKLOG is SET BUT EMPTY — refusing rather than writing into the FLEET's lock log)" >&2
  exit 76
fi
# ⛔ EVERY key=value IS ITS OWN TAB FIELD. The first cut joined the trailing pairs with
#   spaces into ONE column, so a WAIT-ABORT line read `stage=marker waited=2s holder=91`
#   as a single value and any TSV reader — including my own test's field extractor, which
#   is how I found it — got `stage=...` when it asked for `waited`. A log exists to be
#   PARSED; a variable last column is a log that is read by eye and therefore not read.
lock_log() { # lock_log <EVENT> <key=value>...
  local _ev="$1" _line _f
  shift
  _line=$(printf '%s\t%s\tpid=%s\tseat=%s' \
          "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$_ev" "$$" "${SB_SEAT:-unknown}")
  for _f in "$@"; do _line=$(printf '%s\t%s' "$_line" "$_f"); done
  # ⛔ The group is load-bearing. Redirections apply left to right, so `>> "$LOCKLOG" 2>/dev/null` reports a
  #   failed OPEN on the stderr it had before `2>/dev/null` took effect. Seen in a sandbox that denies the log:
  #   two "Operation not permitted" lines per build from an instrument that promises never to disturb one.
  { printf '%s\n' "$_line" >> "$LOCKLOG"; } 2>/dev/null || true
  return 0
}
MAXWAIT="${SALTBUILD_MAXWAIT-5400}"
case "$MAXWAIT" in
  ''|*[!0-9]*) echo "saltbuild EXIT=76 (SALTBUILD_MAXWAIT must be a whole number of seconds; got '$MAXWAIT')" >&2; exit 76 ;;
esac
# ══ THE LOCK: KERNEL-HELD, SO THERE IS NO CHECK-THEN-ACT WINDOW ANYWHERE ══════════
# ⛔ WHAT THIS REPLACES AND WHY. The previous design was `mkdir` + a REAPER that deleted
# a lock whose pid failed `kill -0`. Every version of that reaper is check-then-act: you
# READ the pid, JUDGE it dead, and only THEN remove — and the directory can be REPLACED
# in between. Measured 2026-08-25 over 150 trials each:
#     unguarded            6/150 clobbered a LIVE holder
#     re-verify guarded    1/150            <- a MITIGATION, not a fix
# Re-verification only moves the window from judge->act to reverify->act. It cannot close
# it, because "check the pid" and "remove the dir" are two acts. ONE surviving clobber is
# an existence proof and needs no statistics.
#
# ⭐ THE FIX IS NOT A BETTER CHECK — IT IS A PRIMITIVE THAT NEEDS NO CHECK.
# `flock(2)` is held by the KERNEL against an open file descriptor. Measured on this
# machine: a holder killed with SIGKILL — no trap, no cleanup, no code of ours able to
# run — had its lock released by the kernel and the next acquirer proceeded immediately.
#   ⇒ THERE IS NO SUCH THING AS A STALE flock. No stale lock ⇒ NO REAPER ⇒ no
#     check-then-act ⇒ the entire defect class is gone rather than narrowed.
# This also strictly improves the old failure mode: under the reaper, a SIGKILLed holder
# left a lock that survived until somebody judged it dead. Here it never exists.
#
# ⚠️ THE DIRECTORY STAYS, AND THAT IS DELIBERATE. Peers, and this seat's own probes, ask
# `[ -d /tmp/salt-fleet-build.lock ]` to see whether a build is running. Moving the lock
# to a file would leave every one of those probes reporting FREE forever — silently, and
# fleet-wide. So the DIRECTORY IS NOW A MARKER and the flock is the AUTHORITY.
#   ⇒ The marker is best-effort and its staleness is HARMLESS: it cannot cause a double
#     build, because the kernel decides. `rm -rf` on it below is safe precisely because
#     we already hold the flock, so no other builder can be in this region at all.
# ╔══ PRIORITY-AWARE BUILD QUEUE — COUNCIL 2026-08-27, minute bc381f78 ═══════════
# SUPERSEDES the TAPEOUT=1 priority lane that stood here. Two classes (P1 · P2/P3), a
# TICKET LAYER above the UNTOUCHED flock+mkdir, NO preemption, within-class FIFO by
# ticket timestamp, dead tickets reaped by pid AND process start time, NO wait-timeout,
# NO aging. Not one acquisition primitive below is changed.
#
# ⭐ THE HEAD-OF-QUEUE TEST IS CHECK-THEN-ACT AND THAT IS FINE, BECAUSE CORRECTNESS NEVER
#   DEPENDS ON TICKET ORDER. flock still provides exclusion and the 43 GB memory law; the
#   tickets buy only FAIRNESS. A lost race costs ONE out-of-order acquisition, never two
#   concurrent builds. Do NOT "harden" this into a lock.
#
# ⚠️ PARTIAL ADOPTION IS SAFE BY CONSTRUCTION, and it is why the layer is SOURCED:
#   a copy without saltqueue.sh beside it defines no-ops, tickets nothing and waits for
#   nothing — it races exactly as it did before. FAIRNESS degrades; exclusion and the
#   memory law do not. That is the degradation already ratified for the 08/27 lane.
# ⛔ RESOLVE THE SYMLINK CHAIN FIRST. Every seat invokes this as `../saltbuild.sh`, which is
#   a SYMLINK into that seat's clone — and `dirname "$0"` yields the SYMLINK's directory, not
#   the target's. Driven both ways before this line was written: direct invocation FINDS
#   saltqueue.sh, symlink invocation does NOT, and the miss is SILENT because the absent-file
#   branch below is a graceful no-op. The queue would have looked installed, passed every
#   selftest, and done NOTHING in production on all five seats.
SB_SELF="$0"
# The INVOKING path, absolutised BEFORE the loop below resolves it away. Row LK (A): every seat's
# ../saltbuild.sh links into one shared run clone, so only this path still says which seat typed it.
SB_INVOKED="$(cd -P "$(dirname "$0")" 2>/dev/null && pwd)/$(basename "$0")"
while [ -L "$SB_SELF" ]; do
  SB_DIR="$(cd -P "$(dirname "$SB_SELF")" && pwd)"
  SB_SELF="$(readlink "$SB_SELF")"
  case "$SB_SELF" in /*) ;; *) SB_SELF="$SB_DIR/$SB_SELF" ;; esac
done
# ⛔ ABSOLUTISE UNCONDITIONALLY. The loop above only runs when $0 IS a symlink, so a plain
#   relative invocation (`bash ./tools/saltbuild.sh`) left SB_SELF relative and the seat
#   `case` below could not match — it reported `seat=unknown`. compiler's catch 13:4x, and
#   the sharp half of it: via `../saltbuild.sh` the derivation LOOKED correct only because
#   that path happens to be a symlink and the readlink loop absolutised it as a side effect.
#   ⇒ ***A CRITERION THAT YOUR OWN INVOCATION SATISFIES BY ACCIDENT CANNOT CHECK ANYONE ELSE.***
#   Driven both ways before and after: relative `./tools/…` said `unknown`, now says the seat.
SB_SELF="$(cd -P "$(dirname "$SB_SELF")" && pwd)/$(basename "$SB_SELF")"
SQ="$(dirname "$SB_SELF")/saltqueue.sh"
if [ -r "$SQ" ]; then
  . "$SQ"
else
  # ⛔ SAY SO. A silent no-op here is indistinguishable from a MIS-RESOLVED PATH — which is
  #   exactly how this feature nearly shipped inert on all five seats (dirname "$0" followed
  #   the symlink's directory, not the target's). Printing the RESOLVED path is what makes the
  #   difference diagnosable. Never let the good branch and the broken branch look identical.
  echo "saltbuild: saltqueue.sh NOT FOUND at ${SQ} — running UNQUEUED (exclusion and the 43GB law are unaffected)"
  q_take(){ :; }; q_wait(){ :; }; q_release(){ :; }
  q_census(){ echo "  (saltqueue.sh not installed beside this copy — unqueued)"; }
fi

# CLASS: default P2; P1 typed per build via PRIO=P1.
PRIO_CLASS="${PRIO:-P2}"
# THE P1 LEASE (desk AGN, 2026-11-14; the mechanism is documented in saltqueue.sh): seconds a released
# P1 holds its class open for the same seat's next call. 0 turns it off. A value that is not a whole
# number is refused toward 0 (today's behaviour) and SAID, never guessed.
P1_LEASE="${SALTBUILD_P1_LEASE-120}"
case "$P1_LEASE" in
  ''|*[!0-9]*) echo "saltbuild: SALTBUILD_P1_LEASE='${P1_LEASE}' is not a whole number of seconds; NO P1 lease this run" >&2; P1_LEASE=0 ;;
esac
# ⏰ TAPEOUT=1 → P1 ALIAS, MIGRATION ONLY (helm ruling 12:0x ②). NAMED RETIREMENT: it dies
#   when the last saltbuild copy carries tickets, OR 2026-09-08 (the lane's own expiry),
#   WHICHEVER IS FIRST. It PRINTS its own deprecation so it cannot outlive its reason.
LANE_EXPIRES=20260908
if [ "${TAPEOUT:-0}" = "1" ]; then
  if [ "$(date +%Y%m%d)" -lt "$LANE_EXPIRES" ]; then
    PRIO_CLASS=P1
    echo "saltbuild: ⚠️ TAPEOUT=1 is DEPRECATED — treated as PRIO=P1 for migration only."
    echo "saltbuild:    It retires when every saltbuild copy carries tickets, or ${LANE_EXPIRES}, whichever is first. Use PRIO=P1."
  else
    echo "saltbuild: ⚠️ TAPEOUT=1 IGNORED — the alias expired ${LANE_EXPIRES}. Use PRIO=P1."
  fi
fi

# SEAT — DERIVED FROM THE RESOLVED PATH, not left to the caller. compiler's catch 13:2x: a
# caller who does not know to export SEAT logged `seat=unknown`, which is EXACTLY the column
# `q_census` prints to answer "who is queued". A queue view that cannot name the holder is the
# same defect class as a marker-holder with no ticket: the census renders, and it is a LIE.
# An explicit SEAT/SELF still wins; the path is the fallback, and "unknown" is now the last
# resort rather than the default.
# ⛔ ROW LK (A), 2026-09-13 — THE INVOKING LINK IS READ FIRST. Every seat's `seats/<seat>/saltbuild.sh`
#   now links into ONE run clone outside seats/, so the resolved path below says `root` for every seat.
#   Driven before this arm existed: a seat link into the run clone logged seat=root, and a link into
#   ANOTHER seat's clone (h2c's shape until 09-12) logged the clone's owner, not the seat that built.
#   The label is who typed the command; which clone ran it is the census's question, not this column's.
SB_SEAT="${SEAT:-${SELF:-}}"
if [ -z "$SB_SEAT" ]; then
  case "${SB_INVOKED#*/seats/}" in
    */*/*|"$SB_INVOKED") ;;
    */saltbuild.sh) SB_SEAT="${SB_INVOKED#*/seats/}"; SB_SEAT="${SB_SEAT%%/*}" ;;
  esac
fi
if [ -z "$SB_SEAT" ]; then
  case "$SB_SELF" in
    */seats/*/saltworks/tools/saltbuild.sh)
      SB_SEAT="${SB_SELF#*/seats/}"; SB_SEAT="${SB_SEAT%%/*}" ;;
    */saltworks/tools/saltbuild.sh)
      SB_SEAT="root" ;;
    *) SB_SEAT="unknown" ;;
  esac
fi
q_take "$PRIO_CLASS" "$SB_SEAT"
# ⛔ AN INT/TERM HANDLER MUST EXIT (census D #8, measured 2026-09-13). This line was
#   `trap q_release EXIT INT TERM`, and bash RESUMES after a signal trap that returns. A wrapper
#   SIGTERM'd while QUEUED deleted its own ticket, left the queue, took the flock when the holder
#   finished, RAN ITS BUILD and printed EXIT=0 -- a cancelled build that happens anyway, later,
#   holding the fleet lock (driven on a stub lake, isolated lock). tools/env_probe.sh:69 had
#   measured the mechanism on 08-22; the doctrine lived one file over.
#   A signal that lands during a FOREGROUND child (sleep, flock, lake) is deferred until that child
#   returns; the handler then exits instead of continuing. 130/143 = 128 + SIGINT/SIGTERM.
trap q_release EXIT
trap 'q_release; exit 130' INT
trap 'q_release; exit 143' TERM
q_wait
# ╚══ END QUEUE — the acquisition below is UNCHANGED ═════════════════════════════

LOCKFILE="${LOCK}.flk"
FLOCK="$(command -v flock 2>/dev/null || true)"
if [ -z "$FLOCK" ]; then
  # ⛔ REFUSE, never fall back. A fallback here would silently reinstate the exact
  # check-then-act reaper this design exists to delete, and it would do it on the one
  # box where nobody is looking. Loud beats subtly-unsafe.
  echo "saltbuild EXIT=76 (NO flock(1) ON PATH: the fleet lock cannot be held safely; refusing to fall back to the reaper form)" >&2
  exit 76
fi
exec 9>"$LOCKFILE" || { echo "saltbuild EXIT=76 (cannot open $LOCKFILE)" >&2; exit 76; }
# The clock starts BEFORE the flock, not after it: the flock wait is part of the wait.
LOCK_T0=$(date +%s)
lock_log WAIT-START stage=flock "class=$PRIO_CLASS"
if ! "$FLOCK" -w "$MAXWAIT" 9; then
  lock_log WAIT-ABORT stage=flock "waited=$(( $(date +%s) - LOCK_T0 ))s" "maxwait=${MAXWAIT}s"
  echo "saltbuild EXIT=75 (LOCK-WAIT ABORT: the build NEVER STARTED - this is NOT a build failure; RETRY the same command)"
  exit 75
fi
# The hold is asked again: it can have gone up while this build waited. The flock goes with this process, the ticket with the trap.
hold_again() { # after a wait: held now = the wait is given up, exit 75
  _sb_held="$(sb_hold "with the fleet lock in hand")" && return 0
  lock_log WAIT-ABORT stage=hold "waited=$(( $(date +%s) - LOCK_T0 ))s"
  printf '%s\n' "$_sb_held"; exit 75
}
hold_again
# ⛔⛔ WE NOW HOLD THE FLOCK, WHICH EXCLUDES EVERY *NEW* WRAPPER — AND NOTHING ELSE.
# A wrapper that has not been pulled yet acquires by `mkdir "$LOCK"` and has never heard
# of the flock. The two mechanisms DO NOT EXCLUDE EACH OTHER, so during the migration
# window a new wrapper must hold BOTH or it will build straight through a live old one.
# ⇒ MEASURED THE HARD WAY 2026-08-26 00:30: an earlier cut of this file took the flock,
#   `rm -rf`-ed the marker directory, and ran a build while math's 41-minute build was
#   live — deleting their lock on the way in. Restored by hand. THE `rm -rf` IS GONE.
#   A NEW MECHANISM DOES NOT REPLACE AN OLD ONE UNTIL EVERY PEER RUNS THE NEW ONE; until
#   then it is an ADDITIONAL mechanism, and interop is the feature, not an afterthought.
# No deadlock: an old wrapper never waits on the flock, so it always makes progress and
# always releases the directory; a new wrapper waits for the directory while holding the
# flock, and other new wrappers wait on the flock behind it.
# The start-time stamp, in saltqueue.sh's exact form (so the two layers agree on what "the same process" means).
sb_starttime() { ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ *//;s/ *$//'; }
# ps answers in the ASKER's time zone and language, so the stamp is also written, and compared first, in one of each
# (saltqueue.sh's q__starttime_utc says why; this file must work without that one beside it).
sb_starttime_utc() { local t; t="$(LC_ALL=C TZ=UTC0 sb_starttime "$1")"; [ -n "$t" ] && echo "utc $t"; }
WAITED=0
until mkdir "$LOCK" 2>/dev/null; do
  # A directory left by a CRASHED holder must still be reapable, or one dead old wrapper
  # wedges the fleet. This reap is by ATOMIC CLAIM, not re-verification: `rename(2)` is
  # atomic, so exactly one reaper can ever hold the corpse; the pid is then re-read INSIDE
  # the claim we exclusively own, and a directory that turns out LIVE is PUT BACK. That
  # restore is what defeats the objection to the atomic form in the evidence filing — the
  # naive version renames away a live lock and never gives it back.
  # ⛔⛔ ROW LK, 2026-09-12 — A REFUSED CLAIM MUST NOT HOLD THE FLOCK. Measured: a bench cell's build
  #   ran inside a sandbox that allowed $LOCK and $LOCK.flk but not $LOCK.reaping.*. Its previous
  #   build had been killed after acquiring (no trap, so a dead pid stayed in the marker). The next
  #   build took the flock, judged the holder dead, and had its rename REFUSED. This line used to read
  #   `mv ... 2>/dev/null || return 1`, which is exactly what "the holder released it" returns, so it
  #   slept and retried for the whole MAXWAIT while holding the flock. Every seat outside that sandbox
  #   could have reaped the marker in under a second, and every one of them blocked in `flock -w`,
  #   which prints nothing. The fleet lock was wedged ~60 min and no log saw it.
  #   Driven: both wrapper versions reap a dead holder in <=1 s outside the sandbox and wedge inside it.
  # ⇒ Return 2 when the rename is REFUSED and the marker is still there. The loop below then says so,
  #   logs it, and exits 75, which RELEASES the flock. Waiting cannot help, because the only processes
  #   able to reap are the ones this flock keeps out. A rename that fails because the marker is GONE
  #   (its holder released it between our read and our rename) is not a refusal: return 1 and retry.
  # ⛔ census D (D17), 2026-09-13 — LIVE MEANS PID *AND* START TIME. This read `kill -0 "$pid"` alone, which
  #   saltqueue.sh's header (the recycled-pid amendment) already calls wrong: it succeeds for ANY live process
  #   this user owns, so a dead holder whose pid was reused kept the marker until MAXWAIT and every build aborted.
  #   Driven: a live pid with a wrong stamp waited 11 s to a 10 s MAXWAIT and aborted; now it is reaped at once.
  #   A holder stamps `start` beside `pid`. A marker with NO stamp is an older wrapper's and keeps the kill -0
  #   judgement (interop, as the flock/marker pair itself is).
  # ⛔⛔ 2026-12-22 — A HOLDER THAT CAN NOT BE ASKED AFTER IS NOT A DEAD ONE. `kill -0` fails for a dead pid AND when
  #   this process may not signal the holder (a sandbox), and ps may be refused there too. Both read as DEAD here, so
  #   a build in a sandbox that allows $LOCK* removed a LIVE holder's marker and ran beside it (lock-test K1). DEAD
  #   now needs evidence: "No such process", a start time that was READ and differs, or a pid that is another user's
  #   process now. Anything else is UNMEASURED: the marker is not touched, and the build does NOT wait (it holds the
  #   flock, and nothing inside the sandbox could end that wait: row LK): exit 75, which releases it.
  holder_state() { # holder_state <marker-dir>: HS=live|dead|unmeasured; HS_WHY says why it could not be measured
    local pid st_then st_utc st_now uid
    HS=dead; HS_WHY=""
    pid="$(cat "$1/pid" 2>/dev/null)"
    case "$pid" in ''|*[!0-9]*|0*|????????*) return 0 ;; esac   # (kill -0 0 asks this process group, and says yes; 8 digits: no box gives such a pid)
    if HS_WHY="$(LC_ALL=C kill -0 "$pid" 2>&1)"; then
      case "$(ps -o stat= -p "$pid" 2>/dev/null)" in Z*) return 0 ;; esac   # ended, and its parent has not asked
      st_then="$(sed -n '1p' "$1/start" 2>/dev/null)"; st_utc="$(sed -n '2p' "$1/start" 2>/dev/null)"
      [ -n "$st_then" ] || { HS=live; return 0; }
      st_now="$(sb_starttime_utc "$pid")"
      if [ -n "$st_now" ]; then
        if [ -n "$st_utc" ]; then [ "$st_now" = "$st_utc" ] && HS=live
        # one line is an older wrapper's stamp: the same if it reads the same in UTC or here
        elif [ "$st_now" = "utc $st_then" ] || [ "$(sb_starttime "$pid")" = "$st_then" ]; then HS=live; fi
        return 0
      fi
      # No start time: it ended between the two questions, or ps is refused here. The kernel is asked again.
      HS_WHY="$(LC_ALL=C kill -0 "$pid" 2>&1)" && HS_WHY="its start time can not be read"
    fi
    case "$HS_WHY" in *"No such process"*) return 0 ;; esac
    uid="$(ps -o uid= -p "$pid" 2>/dev/null | tr -d ' ')"
    case "$uid" in ''|*[!0-9]*) ;; *) [ "$uid" = "$(id -u)" ] || return 0 ;; esac
    HS=unmeasured
  }
  claim_reap() {
    local pid claim err
    pid="$(cat "$LOCK/pid" 2>/dev/null)"
    # A live holder is refused outright: we never move a live lock in the common case.
    holder_state "$LOCK"
    case "$HS" in live) return 1 ;; unmeasured) REAP_REFUSED_PID="$pid"; return 3 ;; esac
    claim="$LOCK.reaping.$$"
    rm -rf "$claim" 2>/dev/null
    if ! err="$(mv "$LOCK" "$claim" 2>&1)"; then
      [ -d "$LOCK" ] || return 1
      REAP_REFUSED_PID="${pid:-none}"; REAP_REFUSED_ERR="$err"
      return 2
    fi
    pid="$(cat "$claim/pid" 2>/dev/null)"
    holder_state "$claim"
    if [ "$HS" != dead ]; then
      mv "$claim" "$LOCK" 2>/dev/null || rm -rf "$claim"
      return 1   # the loop asks again, and an unmeasured one then exits 75 above
    fi
    rm -rf "$claim"
    echo "saltbuild: reaped a marker whose holder (pid ${pid:-none}) is dead"
    return 0
  }
  claim_reap; _reap=$?
  [ $_reap = 0 ] && continue
  if [ $_reap = 2 ]; then
    lock_log WAIT-ABORT stage=reap-refused "waited=$(( $(date +%s) - LOCK_T0 ))s" "holder=$REAP_REFUSED_PID"
    echo "saltbuild: ⛔ the interop marker's holder (pid $REAP_REFUSED_PID) is DEAD, and this process may not remove its marker: ${REAP_REFUSED_ERR:-rename refused}"
    echo "saltbuild:    (a sandbox that allows $LOCK but not $LOCK.reaping.* does this). Releasing the fleet lock so a build that CAN reap takes it."
    echo "saltbuild EXIT=75 (REAP REFUSED on a dead holder's marker: the build NEVER STARTED - any saltbuild run outside this sandbox reaps it; then RETRY the same command)"
    exit 75
  fi
  if [ $_reap = 3 ]; then
    lock_log WAIT-ABORT stage=holder-unmeasured "waited=$(( $(date +%s) - LOCK_T0 ))s" "holder=$REAP_REFUSED_PID"
    echo "saltbuild: ⛔ the interop marker's holder (pid $REAP_REFUSED_PID) is UNMEASURED, not dead: this process may not ask after it ($HS_WHY). Its marker stands."
    echo "saltbuild EXIT=75 (HOLDER UNMEASURED: the build NEVER STARTED - run the same command outside this sandbox, or RETRY when that build is done)"
    exit 75
  fi
  if [ $WAITED -ge $MAXWAIT ]; then
    lock_log WAIT-ABORT stage=marker "waited=$(( $(date +%s) - LOCK_T0 ))s" \
      "holder=$(cat "$LOCK/pid" 2>/dev/null || echo '?')"
    echo "saltbuild EXIT=75 (LOCK-WAIT ABORT on the interop marker, holder pid $(cat "$LOCK/pid" 2>/dev/null || echo '?'): the build NEVER STARTED - RETRY the same command)"
    exit 75
  fi
  sleep 5; WAITED=$((WAITED+5)); hold_again   # (this wait is asked after too)
  [ $((WAITED % 300)) -eq 0 ] && echo "saltbuild: waiting on the fleet lock (${WAITED}s)"
done
# ⛔⛔ THE MARKER WRITE IS PART OF THE ACQUIRE, NOT A COURTESY AFTER IT. 2026-10-13 17:27:03, gemini: a fenced build
#   allowed `/tmp/salt-fleet-build.lock*` by NAME GLOB, so `mkdir "$LOCK"` succeeded and the write of `$LOCK/pid`
#   INSIDE it was DENIED ("Operation not permitted"). This line used to be a bare `echo $$ > "$LOCK/pid"`: the failed
#   redirection was swallowed, the build went on as the holder with NO pid marker, and in the same second math's
#   waiter acquired. Two heavy Lean jobs is the fleet's 08-06 OOM (64 GB + swap). Row LK made a refused RENAME exit
#   75; the refused marker WRITE still proceeded as held. A marker that cannot be written, or read back as OUR pid,
#   means THE INTEROP MECHANISM IS NOT HELD, and holding the flock alone is exactly what the interop section above
#   says is not enough. ⇒ A FAILED ACQUIRE: remove the empty directory WE just created (rmdir, never rm -rf: this is
#   not a corpse we may reap, and a directory with anything in it that we did not write is left alone), log it, and
#   exit 75, which RELEASES the flock; the build NEVER STARTED, so the caller's retry is the correct response.
_mk_why=""
{ echo $$ > "$LOCK/pid"; } 2>/dev/null || _mk_why=marker-write
[ -z "$_mk_why" ] && [ "$(cat "$LOCK/pid" 2>/dev/null)" != "$$" ] && _mk_why=marker-readback
if [ -n "$_mk_why" ]; then
  # Only OUR files go: an empty or our-own pid is ours; anything else is left (and then rmdir fails harmlessly).
  _mk_cur="$(cat "$LOCK/pid" 2>/dev/null)"
  if [ -z "$_mk_cur" ] || [ "$_mk_cur" = "$$" ]; then rm -f -- "${LOCK:?}/pid" "${LOCK:?}/start" 2>/dev/null; fi
  rmdir "$LOCK" 2>/dev/null
  _mk_left=""
  [ -d "$LOCK" ] && _mk_left=" The empty marker directory could NOT be removed (the sandbox refused rmdir too); the next wrapper reaps it."
  lock_log WAIT-ABORT "stage=$_mk_why" "waited=$(( $(date +%s) - LOCK_T0 ))s" "holder=self"
  echo "saltbuild: ⛔ the interop marker $LOCK/pid could not be $([ "$_mk_why" = marker-write ] && echo written || echo read back as this process's pid)."
  echo "saltbuild:    (a sandbox that allows the lock DIRECTORY's name but not its CONTENTS does this). Releasing the fleet lock: a build that cannot publish its marker must not run.${_mk_left}"
  echo "saltbuild EXIT=75 ($(echo "$_mk_why" | tr a-z A-Z | tr - ' ') REFUSED: the build NEVER STARTED - run it where the lock directory's contents are writable, or RETRY)"
  exit 75
fi
_sb_st="$(sb_starttime $$)"
[ -n "$_sb_st" ] && { printf '%s\n%s\n' "$_sb_st" "$(sb_starttime_utc $$)" > "$LOCK/start"; } 2>/dev/null
# ACQUIRED means BOTH mechanisms are held — the flock AND the interop marker. Logging it
# after the flock alone would have named a moment at which another (old) wrapper could
# still be building.
LOCK_HELD_FROM=$(date +%s)
lock_log ACQUIRED "waited=$(( LOCK_HELD_FROM - LOCK_T0 ))s"
# ⭐ HOLDER KEEPS ITS TICKET — ruled 16:5x, and MEASURED before adopting rather than argued.
# The old line dropped it here, which made the HOLDER INVISIBLE to the queue. Consequence,
# driven twice per variant with a private LOCK:
#   holder DROPS  → 0 "QUEUED behind" events; the FIRST waiter sees an empty queue, leaves
#                   q_wait, and blocks in flock WHERE ORDERING CANNOT REACH IT. A P1 arriving
#                   after a P2 finished LAST, both times. ⇒ THE PRIORITY CLASS WAS INERT for
#                   the common case (one holder, two waiters).
#   holder KEEPS  → the first waiter IS ordered ("QUEUED behind 1"), and the P1 finished
#                   SECOND despite arriving LAST. Both times.
# ⇒ the ticket now lives for the WHOLE run and `release()` below drops it with the marker.
# The trap releases only the MARKER. The flock needs no trap: the kernel drops it when
# this process and every descendant holding fd 9 is gone. Ownership-guarded because a trap
# fires at signal-delivery AND again at exit (6/6 ate a new holder's marker unguarded).
# ⛔ q_release HERE IS LOAD-BEARING: this trap REPLACES the earlier `trap q_release`, so
#   without it the held ticket LEAKS at exit. Measured: the naive change (drop the line
#   above and nothing else) left 1 orphan ticket per run — real, though self-healing via
#   pid+start-time reaping. The benefit and the implementation are SEPARATE questions and
#   my first experiment only tested the benefit.
# ⛔ THE LOG LINE GOES INSIDE THE OWNERSHIP GUARD'S SCOPE BUT NOT INSIDE ITS TEST: a
#   RELEASED line must be written by the process that actually held the marker, and the
#   trap fires at signal-delivery AND again at exit, so `released` is latched to keep the
#   log one-line-per-run. `return 0` is preserved exactly — this trap must never change
#   the exit status.
_lock_released=0
release() {
  if [ "$(cat "$LOCK/pid" 2>/dev/null)" = "$$" ]; then
    rm -rf "$LOCK"
    if [ "$_lock_released" = 0 ]; then
      _lock_released=1
      # ⭐ THE LEASE IS WRITTEN BEFORE MY TICKET GOES (desk AGN), so there is no instant with neither:
      #   a P2 polling q_wait between the two would otherwise take the gap the lease exists to close.
      #   Not after a signal: a cancelled P1 is a seat stopping, not a chain continuing.
      if [ "$PRIO_CLASS" = P1 ] && [ "${_sb_signalled:-0}" = 0 ] && command -v q_lease_write >/dev/null 2>&1; then
        q_lease_write "$SB_SEAT" "$P1_LEASE"
        [ -n "$Q_LEASE_PID" ] && lock_log LEASE "ttl=${Q_LEASE_TTL:-$P1_LEASE}s" "sleeper=$Q_LEASE_PID"
      fi
      # The queue as it stands at this release, my own ticket excluded: who is next, in order.
      lock_log RELEASED "held=$(( $(date +%s) - ${LOCK_HELD_FROM:-$(date +%s)} ))s" \
        "queue=$(command -v q_order_line >/dev/null 2>&1 && q_order_line || echo '?')"
    fi
  fi
  q_release
  return 0
}
# ⛔ Same rule as the queue trap above: release, then EXIT -- never resume into the build.
trap 'release; tap_clean' EXIT
# ══ THE ORPHAN GUARD — kent #311 r2 (K2), routed 2026-10-02; DRAFT for kent's read and the helm's signature ═════════════
# ⛔⛔ A CALLER THAT TIMES SALTBUILD OUT KILLS ONLY THIS SHELL. lake was a FOREGROUND child holding an inherited fd 9 — the
#   fleet flock — so the lock stayed held for as long as lake ran, and a proof that never terminates wedged every seat's
#   build. Two signals, two failures, both driven red on a stub lake (tools/saltbuild-orphan-test.sh):
#     SIGKILL (Python's subprocess.run(timeout=…) sends it): no trap runs at all; the orphan lake keeps the lock.
#     SIGTERM: bash DEFERS a trapped signal until the foreground child returns, so the handler waits on a lake that never
#              returns; same outcome.
#   ⇒ THREE PARTS, each closing one door:
#     (1) lake runs with fd 9 CLOSED, so the flock is held by THIS shell alone and the kernel drops it the moment this shell
#         dies, by any signal;
#     (2) lake runs in its OWN process group, in the background, and this shell WAITS on it, so INT/TERM reach the trap at
#         once and the trap kills the whole group;
#     (3) a WATCHDOG that holds no lock and no output pipe kills lake's group within ~1 s of this shell vanishing — the
#         SIGKILL case, where no trap can run. Between this shell's death and the watchdog's kill there is a window of up to
#         ~1 s in which lake runs without the lock; stated, not hidden.
_lake_pid=""; _watch_pid=""
lake_group_kill(){
  if [ -n "$_lake_pid" ]; then
    kill -TERM -- "-$_lake_pid" 2>/dev/null; sleep 1; kill -KILL -- "-$_lake_pid" 2>/dev/null
  fi
  [ -n "$_watch_pid" ] && kill -KILL "$_watch_pid" 2>/dev/null
  # A counter that never said ready (a python3 that hangs) ignores TERM like a ready one, and is killed only by tap_start's own 10 s
  #   give-up; a signal inside that wait ended this shell and left it holding the caller's output (gemini's guest read of #164, LOW 3;
  #   arm C19). A READY counter is not killed here: it ends when fd 7 closes, after passing on lake's last bytes (arm C20).
  #   Its whole process GROUP is killed (set -m gave it one): killed by pid, a python3 that is a launcher, forking and waiting, left
  #   its child holding the caller's output for 24.8 s (kent's read of #172, LOW-2; arm C21).
  [ -n "$_tap_pid" ] && [ ! -e "$_tap_dir/ready" ] && kill -KILL -- "-$_tap_pid" 2>/dev/null
  return 0
}
# >>> DIAGNOSTIC COUNTS (desk AKE, 2026-12-16; tools/saltbuild-counts-test.sh)
# ⛔ A NEEDLE FOR ONE ORDER READS 0 ON THE OTHER, AND 0 READS AS CLEAN. `lake build` prints `error: F:L:C:` / `warning: F:L:C:`;
#   `lake env lean` prints `F:L:C: error(tag):` / `F:L:C: warning:`. Every seat typed its own needle, and a one-order one passed
#   four linted files. This run's own output is counted as it passes, and one line is printed directly above EXIT:
#     saltbuild COUNTS err=N (lake A + lean B; plain P) warn=M (lake C + lean D; plain Q)
#   A and C: the tag leads the line. B and D: the position leads it. P and Q: the lines that contain the word at all, which is
#   what `grep -c error` reads, so err=0 beside a plain 3 says LOOK. The line carries neither word, so it moves no such grep.
#   In the audit arm the line sums the import build's diagnostics and the audited file's.
# IT GOES TO STDERR (to the one file, when stdout and stderr are one): callers read this wrapper's STDOUT as data (the HDL
#   emitters' RTL, x86lean's lean_route), and stdout is byte for byte what it was.
# HOW: lake writes into a FIFO; a small python3 counter passes every byte on, unchanged and in order, and counts whole lines.
#   One FIFO when stdout and stderr are one file, so their order holds; two otherwise.
# ⛔ NOT `tee`: a reader that waits for END-OF-FILE waits for every process holding the output, so a stray child of lake would
#   hold this shell, AND THE FLEET LOCK, for as long as it lived. The counter is TOLD that lake has exited (fd 7 closes, as it
#   also does when this shell dies), passes on what is already in the pipe, and ends. A reader slower than lake still gets
#   every byte before EXIT.
# ⛔ THE COUNTER MUST NOT BREAK ITS SUBJECT: lake starts only after the counter says it is ready; with no python3, no FIFO or no
#   answer in 10 s, lake runs exactly as it did before and the line says `not taken (why)`, never 0. The exit code is lake's.
# LIMITS, declared: nothing is counted when stdout is a terminal (a tap would change what lake prints); a message that QUOTES a
#   diagnostic is counted as one; a line is read up to its first MiB; if the counter itself is killed mid-run, lake's next
#   write fails; what a stray child writes after lake has exited is lost; a SIGKILL leaves one small directory in TMPDIR.
SB_TAP='import os, re, select, sys
d, pairs = sys.argv[1], [a.split(":") for a in sys.argv[2:]]
AT = rb":[0-9]+:[0-9]+(-[0-9]+:[0-9]+)?:"
TAG = rb"(\([^)]*\))?:"
KINDS = (b"error", b"warning")
LAKE = [re.compile(b"^" + k + TAG + b" .*" + AT) for k in KINDS]
LEAN = [re.compile(AT + b" " + k + TAG) for k in KINDS]
COLOUR = re.compile(rb"\x1b\[[0-9;]*m")
n = [0] * 6
def line(s):
    s = COLOUR.sub(b"", s)
    for i in (0, 1): n[3 * i + 2] += KINDS[i] in s
    for i in (0, 1):
        if LAKE[i].search(s): n[3 * i] += 1; return
    hits = sorted((m.start(), i) for i, m in ((i, LEAN[i].search(s)) for i in (0, 1)) if m)
    if hits: n[3 * hits[0][1] + 1] += 1
def put(fd, b):
    b = memoryview(b)
    while b:
        try: b = b[os.write(fd, b):]
        except BlockingIOError: select.select([], [fd], [])
def main():
    ctl, out, rest = os.open(d + "/c", os.O_RDONLY), {}, {}
    for name, fd in pairs:
        f = os.open(d + "/" + name, os.O_RDWR); out[f] = int(fd); rest[f] = b""
    nl, cut, done, left = {}, 0, False, 1 << 20
    open(d + "/ready", "w").close()
    while left > 0:
        r = select.select(list(out) + ([] if done else [ctl]), [], [], 0 if done else None)[0]
        if done and not r: break
        if ctl in r: done = True; r.remove(ctl)
        for f in r:
            b = os.read(f, 65536)
            if done: left -= len(b)
            parts = (rest[f] + b).split(b"\n"); rest[f] = parts.pop()[:1 << 20]
            for s in parts: line(s)
            nl[out[f]] = b[-1:] != b"\n"
            try: put(out[f], b)
            except OSError: os.close(f); del out[f]; cut = 1
    for s in rest.values():
        if s: line(s)
    with open(d + "/n", "w") as h: h.write(" ".join(str(int(x)) for x in n + [cut, nl.get(1, 0)]) + "\n")
try: main()
except BaseException: os._exit(3)
'
_tap_dir=""; _tap_pid=""; _tap_how=""; _tap_one=0; _tap_open=0; SB_TAPNO=""; _tap_n=(0 0 0 0 0 0); _tap_scope=""
tap_clean(){ if [ -n "$_tap_dir" ]; then rm -rf -- "${_tap_dir:?}" 2>/dev/null; _tap_dir=""; fi; return 0; }
tap_start(){ # -> _tap_how: one | two | out (stderr is a terminal) | "" (lake runs untapped, SB_TAPNO says why)
  local i=0 pairs="o:1"
  _tap_how=""
  # ⛔ BEFORE THE EARLY RETURNS: with `> f 2> f` (one file opened twice) and no counter, the untapped line went to fd 2 at offset 0,
  #   over lake's first line (gemini's guest read of #164, LOW 2; arm C18).
  if [ /dev/fd/1 -ef /dev/fd/2 ]; then _tap_one=1; fi
  if [ -t 1 ]; then SB_TAPNO="stdout is a terminal"; return 0; fi
  if ! command -v python3 >/dev/null 2>&1; then SB_TAPNO="no python3"; return 0; fi
  _tap_dir=$(mktemp -d "${TMPDIR:-/tmp}/sb-tap.XXXXXX" 2>/dev/null)
  if [ -z "$_tap_dir" ] || ! mkfifo "$_tap_dir/o" "$_tap_dir/e" "$_tap_dir/c" 2>/dev/null || ! { exec 7<>"$_tap_dir/c"; } 2>/dev/null; then
    SB_TAPNO="no FIFO could be made under TMPDIR"; tap_clean; return 0
  fi
  if [ /dev/fd/1 -ef /dev/fd/2 ]; then _tap_how=one
  elif [ -t 2 ]; then _tap_how=out; _tap_scope=" of stdout only (stderr is a terminal)"
  else _tap_how=two; pairs="o:1 e:2"; fi
  # its own process group, as lake and the watchdog have; INT and TERM ignored, so it can pass lake's last bytes on.
  set -m
  # shellcheck disable=SC2086  # one word per pair, split on purpose
  ( trap '' INT TERM; exec 9>&- 7>&- </dev/null; exec python3 -I -c "$SB_TAP" "$_tap_dir" $pairs ) &
  _tap_pid=$!
  set +m
  while [ ! -e "$_tap_dir/ready" ] && [ "$i" -lt 400 ] && kill -0 "$_tap_pid" 2>/dev/null; do sleep 0.025; i=$((i+1)); done
  if [ ! -e "$_tap_dir/ready" ]; then
    kill -KILL -- "-$_tap_pid" 2>/dev/null; wait "$_tap_pid" 2>/dev/null   # the group, as in lake_group_kill (C21)
    exec 7>&-; _tap_pid=""; _tap_how=""; SB_TAPNO="the counter did not start"; tap_clean
  fi
  return 0
}
tap_stop(){ # lake has exited: tell the counter, wait for its last byte, add its numbers
  local rc a i
  [ -n "$_tap_how" ] || return 0
  exec 7>&-
  wait "$_tap_pid" 2>/dev/null; rc=$?
  _tap_pid=""; _tap_how=""
  if [ "$rc" = 0 ] && read -r -a a < "$_tap_dir/n" && [ "${#a[@]}" = 8 ]; then
    for i in 0 1 2 3 4 5; do _tap_n[$i]=$(( ${_tap_n[$i]} + ${a[$i]} )); done
    [ "${a[6]}" = 0 ] || SB_TAPNO="a reader of this output went away"
    _tap_open=${a[7]}
  else SB_TAPNO="the counter ended early, rc $rc"; fi
  tap_clean
}
tap_line(){ # the COUNTS line
  local _sb_cl
  if [ -n "$SB_TAPNO" ]; then _sb_cl="saltbuild COUNTS not taken ($SB_TAPNO)"
  else _sb_cl="saltbuild COUNTS err=$(( _tap_n[0] + _tap_n[1] )) (lake ${_tap_n[0]} + lean ${_tap_n[1]}; plain ${_tap_n[2]}) warn=$(( _tap_n[3] + _tap_n[4] )) (lake ${_tap_n[3]} + lean ${_tap_n[4]}; plain ${_tap_n[5]})$_tap_scope"; fi
  # One file: through fd 1, after a newline if lake's last line had none. Otherwise stderr, and stdout is not touched.
  # ⚠️ DECLARED (kent's read of #172, LOW-3): `> f 2> f` opens the file TWICE, two offsets. Through fd 1 is right when lake writes on
  #   stdout (C18) and wrong when it writes on stderr only: then this line, like EXIT before it (base too), lands over lake's text.
  #   No write by this wrapper can be right for both; that shape never read clean. Use `> f 2>&1`.
  # ⛔ IN A SUBSHELL: before this line the wrapper wrote nothing to stderr after lake, so a stderr whose reader had gone could not
  #   touch EXIT. A write there now takes SIGPIPE, and that must end only this subshell (evidence's read of 3701221, arm C17).
  if [ "$_tap_one" = 1 ]; then ( [ "$_tap_open" = 0 ] || echo; echo "$_sb_cl" ); else ( echo "$_sb_cl" >&2 ); fi
}
# <<< DIAGNOSTIC COUNTS
run_lake(){ # run_lake <argv…> -> lake's own exit code
  local sb_pid=$$
  tap_start
  set -m
  case "$_tap_how" in
    one) "$@" 9>&- 7>&- >"$_tap_dir/o" 2>&1 & ;;
    two) "$@" 9>&- 7>&- >"$_tap_dir/o" 2>"$_tap_dir/e" & ;;
    out) "$@" 9>&- 7>&- >"$_tap_dir/o" & ;;
    *)   "$@" 9>&- & ;;
  esac
  _lake_pid=$!
  # ⛔ `set +m` comes AFTER the watchdog, not here (kent's read of 4d19cb7, driven): with it here the watchdog shared the
  #   wrapper's group while lake had its own, so a caller's killpg on the wrapper (bench's target.py escalates to it) took
  #   the watchdog and spared lake, leaving a build running with no lock and no watchdog. Both get their own groups now.
  ( exec 9>&- 7>&- >/dev/null 2>&1 </dev/null
    trap '' INT TERM
    while kill -0 "$sb_pid" 2>/dev/null; do sleep 1; done
    kill -TERM -- "-$_lake_pid" 2>/dev/null; sleep 2; kill -KILL -- "-$_lake_pid" 2>/dev/null ) &
  _watch_pid=$!
  set +m
  wait "$_lake_pid"; local rc=$?
  kill -KILL "$_watch_pid" 2>/dev/null; wait "$_watch_pid" 2>/dev/null   # KILL: the watchdog ignores INT/TERM by design
  _lake_pid=""; _watch_pid=""
  tap_stop
  return "$rc"
}
trap '_sb_signalled=1; lake_group_kill; release; exit 130' INT
trap '_sb_signalled=1; lake_group_kill; release; exit 143' TERM
# HUP as INT and TERM (kent's read of #172, LOW-2; arm C22): untrapped, bash died by it, its EXIT trap ran (release; tap_clean) and
#   lake_group_kill did not, so an unready counter lived on holding the caller's output (24.8 s), and lake's group waited for the
#   watchdog's ~1 s. The queue phase above needs no HUP trap: its EXIT trap releases the ticket (measured on bash 3.2).
trap '_sb_signalled=1; lake_group_kill; release; exit 129' HUP
# At the door: a dead holder's marker can have been reaped since the hold was last asked after, with no wait between. The EXIT trap gives back the marker and the ticket,
#   and leaves no P1 lease, as after a signal: a P1 that built nothing has no next call to keep a place for (lock-test L22).
sb_hold "at the door, with the lock in hand" || { _sb_signalled=1; lock_log HELD-AT-THE-DOOR "waited=$(( $(date +%s) - LOCK_T0 ))s"; exit 75; }
export LEAN_NUM_THREADS=4
CAP=24000
if [ "$1" = "--cap" ]; then CAP="$2"; shift 2; fi
PRESHA=""
# THE TWO ARMS DIFFER IN MORE THAN THE CAP (both 08-08/09 retractions
# misread this; comment added 08-09 at the fleet's request):
#   audit arm (*.lean): lake env lean -M $CAP  — capped (default 24000 MB, raised from 12000 at the Captain 8/9 ruling),
#     ONE lean process.
#   build arm (*): lake build — cap from lakefile.toml weakLeanArgs
#     (-M 20000 PER PROCESS), and lake runs MULTIPLE workers.
# Any bound reasoned about one arm must be RE-DERIVED for the other:
# cap, concurrency, and memory licence all differ. Measured 08-09:
# fleet peak 43.08 GB at threads=4 on 64 GiB; THIS FILE'S LOCK is the
# machine-level guard, not either cap.
# PRE-RUN TREE STATE — DATA ONLY (compiler, 08/15, helm-authorized 15:07).
# WHY: five seats share one worktree, so a repo-wide green certifies a MIXTURE.
# The existing HEAD= below is read AFTER the run, so any run ENDING after a commit
# inherits that sha whatever it built — the log said WHICH ARM ran and could not say
# ON WHAT. These two readings make the mixture readable after the fact.
# ⛔ DATA, NOT A VERDICT, AND DELIBERATELY NOT AN ALARM: salt carried 155 dirty lines
# when this was calibrated, so a tree-moved ALARM would fire on most kernel runs, be
# correct every time, and be routed around within a day. No verdict is emitted here.
# ⛔ BEST-EFFORT, PER THIS FILE'S CHARTER (:10-11): every command below is guarded and
# runs BEFORE `lake`, so it cannot touch $? and cannot change the exit code.
PRE_HEAD=$(git rev-parse --short HEAD 2>/dev/null || echo n/a)
# ⛔ NO `|| echo '?'` HERE. On a CLEAN tree `grep -c .` prints `0` AND exits 1, so the
# fallback fires IN ADDITION and the capture becomes the TWO-LINE value $'0\n?', which
# splits the audit record and breaks its one-line invariant. The fallback is supplied
# AFTER capture, at the use site, via ${PRE_DIRTY:-?} (math's find, 2026-08-25).
PRE_DIRTY=$(git status --porcelain 2>/dev/null | command grep -c .)
START=$(date '+%H:%M:%S' 2>/dev/null || echo n/a)
case "$1" in
  --fetch) MODE="fetch-$FETCH"
          if [ "$FETCH" = update ]; then run_lake ~/.elan/bin/lake update
          else run_lake ~/.elan/bin/lake exe cache get; fi ;;
  *.lean) MODE=audit
          [ -f "$1" ] && PRESHA=$(shasum -a 256 "$1" 2>/dev/null | cut -c1-12)
          # desk AHM: the imports first (term 1 of the axiom receipt), then the audit, only on a green import build.
          if [ -n "$SB_IMPORTS" ]; then
            echo "saltbuild: audit: building the imports first: $SB_IMPORTS"
            # shellcheck disable=SC2086  # one word per module, split on purpose
            set -f; run_lake ~/.elan/bin/lake build $SB_IMPORTS; SB_PREBUILD=$?; set +f
          fi
          if [ "$SB_PREBUILD" = none ] || [ "$SB_PREBUILD" = 0 ]; then
            run_lake ~/.elan/bin/lake env lean -M "$CAP" "$@"
          else
            echo "saltbuild: ⛔ the imports did NOT build (lake rc $SB_PREBUILD): the audit did NOT run, because it would read stale or missing oleans"
            ( exit "$SB_PREBUILD" )
          fi ;;
  *)      MODE=build; run_lake ~/.elan/bin/lake build "$@" ;;
esac
EXIT=$?
{ SHA=""
  if [ "$MODE" = audit ] && [ -f "$1" ]; then
    POSTSHA=$(shasum -a 256 "$1" 2>/dev/null | cut -c1-12)
    if [ "$PRESHA" = "$POSTSHA" ]; then SHA=" sha256=$PRESHA"
    else SHA=" sha256=$PRESHA->$POSTSHA UNPINNED"; fi
  fi
  # New fields are APPENDED after EXIT= and distinctly named, so every existing
  # reader keeps working: the one known consumer (docs/ledger-tools/audit_coverage.sh:220)
  # matches the SUBSTRING "sha256=<sha>", not a field position or a line end — checked
  # before this change rather than assumed.
  # SAME DEFECT, SECOND SITE — and it fires INDEPENDENTLY of the first: a tree that is
  # DIRTY before and CLEAN after spills only here, leaving a LONE `?` line (measured:
  # audit log line 3038, 2026-08-23, record `dirty=7->0`). Fixing only site 1 leaves it.
  POST_DIRTY=$(git status --porcelain 2>/dev/null | command grep -c .)
  printf '%s | %s | %s | args=%s |%s HEAD=%s | cap=%s | EXIT=%s | start=%s | pre_head=%s | dirty=%s->%s%s\n' \
    "$(date '+%Y-%m-%d %H:%M:%S')" "$MODE" "$(pwd)" "$*" "$SHA" \
    "$(git rev-parse --short HEAD 2>/dev/null || echo n/a)" \
    "$([ "$MODE" = audit ] && echo "$CAP" || echo lakefile)" "$EXIT" \
    "${START:-n/a}" "${PRE_HEAD:-n/a}" "${PRE_DIRTY:-?}" \
    "${POST_DIRTY:-?}" "$([ "$MODE" = audit ] && echo " | prebuild=$SB_PREBUILD")" >> "$AUDITLOG"
} 2>/dev/null || true
tap_line
echo "saltbuild EXIT=$EXIT"
exit $EXIT
