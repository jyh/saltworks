#!/bin/bash
# saltbuild-mathlib-test.sh — A BUILD THAT WOULD COMPILE MATHLIB UNDER THE FLEET LOCK IS REFUSED UNLESS IT IS ASKED FOR (helm queue item, 2026-10-26 12:12).
#
# paper's builds compiled MATHLIB under the fleet lock twice on 2026-10-26 (06:3x, and ~20 min at 11:43), each time in a worktree with no .lake,
# and the one heavy slot is shared. Its own card said "copy .lake first" both times: a card did not stop it. THE WRAPPER NOW DOES.
#   Before the lock is taken, in a tree whose lake-manifest.json lists a package named `mathlib`, the built top module must exist at
#   <packagesDir>/mathlib/.lake/build/lib/lean/Mathlib.olean — packagesDir READ FROM THE MANIFEST (default .lake/packages), never assumed.
#   Absent: one refusing line, exit 77, NO lock taken, lake never started. `--cold` says "build it on purpose"; it is not passed on to lake.
#   ⛔ NOT `lake env` / `lake build --no-build` AS THE CHECK: measured 2026-10-26, `lake env printenv LEAN_PATH` in a tree with no .lake starts
#     `git clone https://github.com/leanprover-community/mathlib4` — the very cost this refuses.
#
# The arms (every lock and log under a scratch dir; a STUB lake under a scratch HOME — saltbuild calls ~/.elan/bin/lake by absolute path):
#   R1  no mathlib build            ⇒ rc 77, the refusing line, lake NEVER started, no lock file made   (red on the pre-check wrapper)
#   R2  the same with --cold        ⇒ proceeds, lake runs, and lake is NOT handed --cold
#   R3  a built tree                ⇒ proceeds untouched
#   R4  CONTROL: no lake-manifest.json at all (the lock tests' trees) ⇒ proceeds
#   R5  a custom packagesDir in the manifest: olean there ⇒ proceeds; olean only at the DEFAULT dir ⇒ refused (the path is derived, not guessed)
#   R6  the audit arm (X.lean) in a no-mathlib tree ⇒ refused too (`lake env lean` resolves the same workspace)
#   R7  a manifest that does not parse ⇒ proceeds, saying so (a doubt must not block a build; the limit is declared)
#   RM  MUTANT: the check removed from a copy ⇒ R1's case starts lake (R1 is load-bearing)
set -u
export SALTBUILD_HOLD_FILE=""   # (a hold that stands on this box must not decide an arm; the lock test's section L makes its own)
SB="${1:-$(cd "$(dirname "$0")" && pwd)/saltbuild.sh}"
# ⛔ A SKIP IS NOT A PASS: exit 3, so a caller that reads only the return code cannot take "nothing ran" for green (the helm's read of #125, LOW 1).
FLOCK="$(command -v flock)" || { echo "SKIP: no flock(1) on PATH — saltbuild itself refuses to run here (exit 3: NOT a pass)"; exit 3; }
TD="$(mktemp -d "${TMPDIR:-/tmp}/sb-mathlib.XXXXXX")" || { echo "no scratch folder: nothing was run" >&2; exit 1; }; [ -d "$TD" ] || exit 1
pass=0; fail=0
ok(){ printf '  PASS %s\n' "$1"; pass=$((pass+1)); }
no(){ printf '  FAIL %s — %s\n' "$1" "$2"; fail=$((fail+1)); }
cleanup(){ rm -rf -- "${TD:?}"; }
trap cleanup EXIT
H="$TD/home"; mkdir -p "$H/.elan/bin"
# the stub lake: records its pid and argv, then exits with STUB_RC (default 0)
printf '#!/bin/bash\necho $$ > "%s/lake.pid"\nprintf "%%s\\n" "$*" > "%s/lake.args"\nexit "${STUB_RC:-0}"\n' "$TD" "$TD" > "$H/.elan/bin/lake"
chmod +x "$H/.elan/bin/lake"
manifest(){ # manifest <dir> [packagesDir]  — a lake-manifest.json naming mathlib (and one other package)
  mkdir -p "$1"
  if [ -n "${2:-}" ]; then
    printf '{"version":"1.1.0","packagesDir":"%s","packages":[{"name":"mathlib","type":"git"},{"name":"aesop","type":"git"}],"name":"salt","lakeDir":".lake"}\n' "$2" > "$1/lake-manifest.json"
  else
    printf '{"version":"1.1.0","packagesDir":".lake/packages","packages":[{"name":"mathlib","type":"git"},{"name":"aesop","type":"git"}],"name":"salt","lakeDir":".lake"}\n' > "$1/lake-manifest.json"
  fi
}
olean(){ mkdir -p "$1/$2/mathlib/.lake/build/lib/lean"; : > "$1/$2/mathlib/.lake/build/lib/lean/Mathlib.olean"; }
n=0
run(){ # run <repo-dir> [saltbuild args…] -> OUT (stdout+stderr), RC, and lake.pid/lake.args reset first
  local d="$1"; shift; n=$((n+1)); rm -f -- "${TD:?}/lake.pid" "${TD:?}/lake.args"
  LK="${LKX:-$TD/lock-$n}"; LOG="$TD/lock-$n.log"
  OUT=$(cd "$d" && HOME="$H" SALTBUILD_LOCK="$LK" SALTBUILD_LOCKLOG="$LOG" SALTBUILD_MAXWAIT="${MAXW:-5400}" SEAT=mathlibtest bash "${SBX:-$SB}" "$@" 2>&1); RC=$?
}
started(){ [ -s "$TD/lake.pid" ]; }

# R1 — no mathlib build
manifest "$TD/r1"; run "$TD/r1"
if [ "$RC" = 77 ] && printf '%s' "$OUT" | command grep -q 'this tree has no mathlib build' && ! started && [ ! -e "$LK.flk" ] && [ ! -d "$LK" ]; then
  ok "R1 no mathlib build ⇒ rc 77, the refusing line, lake never started, no lock taken"
else no "R1 refuse" "rc=$RC started=$(started && echo yes || echo no) lock=$([ -e "$LK.flk" ] && echo made || echo none) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
printf '%s' "$OUT" | command grep -q -- '--cold' && ok "R1' the refusal names --cold and the copy remedy" || no "R1'" "the refusing line does not name --cold: $OUT"

# R2 — --cold proceeds, and is not handed to lake
run "$TD/r1" --cold Salt.Foo
if [ "$RC" = 0 ] && started && ! command grep -q -- '--cold' "$TD/lake.args" && command grep -q 'Salt.Foo' "$TD/lake.args"; then ok "R2 --cold proceeds, lake runs with the target and WITHOUT --cold ($(cat "$TD/lake.args"))"
else no "R2 cold" "rc=$RC started=$(started && echo yes || echo no) args=$(cat "$TD/lake.args" 2>/dev/null) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi

# R3 — a built tree
manifest "$TD/r3"; olean "$TD/r3" ".lake/packages"; run "$TD/r3" Salt.Foo
if [ "$RC" = 0 ] && started && command grep -q 'Salt.Foo' "$TD/lake.args"; then ok "R3 a built tree proceeds untouched"
else no "R3 built" "rc=$RC started=$(started && echo yes || echo no) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi

# R4 — control: no manifest at all
mkdir -p "$TD/r4"; run "$TD/r4" Salt.Foo
if [ "$RC" = 0 ] && started; then ok "R4 CONTROL: a tree with no lake-manifest.json proceeds"
else no "R4 control" "rc=$RC started=$(started && echo yes || echo no) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi

# R5 — packagesDir from the manifest
manifest "$TD/r5a" "vendor/pkgs"; olean "$TD/r5a" "vendor/pkgs"; run "$TD/r5a" Salt.Foo
if [ "$RC" = 0 ] && started; then ok "R5a a custom packagesDir with the olean THERE proceeds"
else no "R5a" "rc=$RC started=$(started && echo yes || echo no) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
manifest "$TD/r5b" "vendor/pkgs"; olean "$TD/r5b" ".lake/packages"; run "$TD/r5b" Salt.Foo
if [ "$RC" = 77 ] && ! started; then ok "R5b a custom packagesDir with the olean only at the DEFAULT dir is refused (the path is derived, not guessed)"
else no "R5b" "rc=$RC started=$(started && echo yes || echo no)"; fi

# R6 — the audit arm
run "$TD/r1" Scratch.lean
if [ "$RC" = 77 ] && ! started; then ok "R6 the audit arm (X.lean) in a no-mathlib tree is refused too"
else no "R6 audit" "rc=$RC started=$(started && echo yes || echo no)"; fi
run "$TD/r1" --cap 100 --cold Scratch.lean
if [ "$RC" = 0 ] && started && ! command grep -q -- '--cold' "$TD/lake.args"; then ok "R6' --cold with --cap on the audit arm proceeds, not handed to lake"
else no "R6'" "rc=$RC started=$(started && echo yes || echo no) args=$(cat "$TD/lake.args" 2>/dev/null)"; fi

# R7 — a manifest that does not parse
mkdir -p "$TD/r7"; printf '{ this is not json\n' > "$TD/r7/lake-manifest.json"; run "$TD/r7" Salt.Foo
if [ "$RC" = 0 ] && started && printf '%s' "$OUT" | command grep -q -i 'manifest'; then ok "R7 an unparseable manifest proceeds and SAYS so (a doubt must not block a build)"
else no "R7 unparseable" "rc=$RC started=$(started && echo yes || echo no) :: $(printf '%s' "$OUT" | head -3 | tr '\n' '|')"; fi

# RM — the mutant: the check removed from a copy (the block between the two marker comments), R1's case must now START lake
MUT="$(dirname "$SB")/.saltbuild-mathlib-mutant.$$.sh"
awk '/# >>> NO-MATHLIB-BUILD CHECK/{skip=1} !skip{print} /# <<< NO-MATHLIB-BUILD CHECK/{skip=0}' "$SB" > "$MUT"
if ! cmp -s "$SB" "$MUT" && bash -n "$MUT" 2>/dev/null; then
  ok "RM0 the mutation landed and parses"
  SBX="$MUT" run "$TD/r1" Salt.Foo
  if [ "$RC" = 0 ] && started; then ok "RM1 with the check removed R1's case STARTS lake: R1 is load-bearing"
  else no "RM1 mutant" "rc=$RC started=$(started && echo yes || echo no) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
else no "RM0" "the mutation did not land or does not parse — control VOID"; fi
rm -f -- "${MUT:?}"

# ══ B-ARMS — THE BIRTH CLONE (bus @127,244,884: a new checkout's packages are cloned from a REFERENCE checkout at birth, the same
#   pins and the same toolchain, instead of being refused here or fetched). The reference is named OUTSIDE this repo: the env var
#   SALTBUILD_REFERENCE, else the first line of ~/.config/saltbuild/reference. RED FIRST: written against the wrapper that refused.
pinned(){ # pinned <dir> <mathlib-rev> <aesop-rev> [toolchain] — a manifest with revs, and a lean-toolchain
  mkdir -p "$1"
  printf '{"version":"1.1.0","packagesDir":".lake/packages","packages":[{"name":"mathlib","type":"git","rev":"%s"},{"name":"aesop","type":"git","rev":"%s"}],"name":"salt","lakeDir":".lake"}\n' "$2" "$3" > "$1/lake-manifest.json"
  printf '%s\n' "${4:-leanprover/lean4:v4.0.0}" > "$1/lean-toolchain"
}
REF="$TD/ref"; pinned "$REF" m1 a1; olean "$REF" ".lake/packages"; mkdir -p "$REF/.lake/packages/aesop"; : > "$REF/.lake/packages/aesop/A.olean"
brun(){ SALTBUILD_REFERENCE="$1"; export SALTBUILD_REFERENCE; shift; run "$@"; unset SALTBUILD_REFERENCE; }
# B1 — everything matches, the tree has no packages dir ⇒ cloned, then the build proceeds
pinned "$TD/b1" m1 a1; brun "$REF" "$TD/b1" Salt.Foo
if [ "$RC" = 0 ] && started && [ -f "$TD/b1/.lake/packages/mathlib/.lake/build/lib/lean/Mathlib.olean" ] && [ -f "$TD/b1/.lake/packages/aesop/A.olean" ] \
   && printf '%s' "$OUT" | command grep -q 'BIRTH-CLONE'; then ok "B1 a matching reference ⇒ its packages are CLONED and the build proceeds, saying so"
else no "B1 clone" "rc=$RC started=$(started && echo yes || echo no) :: $(printf '%s' "$OUT" | tail -3 | tr '\n' '|')"; fi
[ -d "$TD/b1/.lake/packages" ] && [ ! -L "$TD/b1/.lake/packages" ] && ok "B1' the tree's packages are its OWN files (a clone, never a symlink to the reference)" || no "B1'" "packages absent or a symlink"
# B2 — mathlib pinned differently ⇒ not taken: rc 77, nothing created
pinned "$TD/b2" m2 a1; brun "$REF" "$TD/b2" Salt.Foo
if [ "$RC" = 77 ] && ! started && [ ! -e "$TD/b2/.lake" ] && printf '%s' "$OUT" | command grep -q 'not taken'; then ok "B2 a different mathlib rev ⇒ rc 77, no clone, the reason named"
else no "B2 rev" "rc=$RC started=$(started && echo yes || echo no) lake=$([ -e "$TD/b2/.lake" ] && echo made || echo none) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
# B3 — ANOTHER package pinned differently ⇒ not taken (the clone carries every package)
pinned "$TD/b3" m1 a2; brun "$REF" "$TD/b3" Salt.Foo
if [ "$RC" = 77 ] && ! started && [ ! -e "$TD/b3/.lake" ]; then ok "B3 a different rev of another package ⇒ rc 77, no clone"
else no "B3 other rev" "rc=$RC started=$(started && echo yes || echo no)"; fi
# B4 — a different toolchain ⇒ not taken
pinned "$TD/b4" m1 a1 "leanprover/lean4:v9.9.9"; brun "$REF" "$TD/b4" Salt.Foo
if [ "$RC" = 77 ] && ! started && [ ! -e "$TD/b4/.lake" ]; then ok "B4 a different lean-toolchain ⇒ rc 77, no clone"
else no "B4 toolchain" "rc=$RC started=$(started && echo yes || echo no)"; fi
# B5 — the reference has no mathlib build ⇒ not taken
pinned "$TD/ref5" m1 a1; pinned "$TD/b5" m1 a1; brun "$TD/ref5" "$TD/b5" Salt.Foo
if [ "$RC" = 77 ] && ! started && [ ! -e "$TD/b5/.lake" ]; then ok "B5 a reference with no mathlib build ⇒ rc 77, no clone"
else no "B5 unbuilt ref" "rc=$RC started=$(started && echo yes || echo no)"; fi
# B6 — the tree already HAS a packages dir (a half fetch) ⇒ not taken, and nothing is written into it
pinned "$TD/b6" m1 a1; mkdir -p "$TD/b6/.lake/packages/aesop"; brun "$REF" "$TD/b6" Salt.Foo
if [ "$RC" = 77 ] && ! started && [ "$(ls -A "$TD/b6/.lake/packages")" = aesop ]; then ok "B6 an existing packages dir ⇒ rc 77, nothing written into it"
else no "B6 existing" "rc=$RC started=$(started && echo yes || echo no) contents=$(ls -A "$TD/b6/.lake/packages" | tr '\n' ' ')"; fi
# B7 — the reference named by the CONFIG FILE (no env var) ⇒ cloned
pinned "$TD/b7" m1 a1; mkdir -p "$H/.config/saltbuild"; printf '%s\n' "$REF" > "$H/.config/saltbuild/reference"; run "$TD/b7" Salt.Foo
if [ "$RC" = 0 ] && started && [ -f "$TD/b7/.lake/packages/mathlib/.lake/build/lib/lean/Mathlib.olean" ]; then ok "B7 the reference named by ~/.config/saltbuild/reference ⇒ cloned"
else no "B7 config file" "rc=$RC started=$(started && echo yes || echo no) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
rm -f -- "${H:?}/.config/saltbuild/reference"
# B8 — CONTROL: no reference configured ⇒ exactly R1 (rc 77, the same refusing line)
pinned "$TD/b8" m1 a1; run "$TD/b8" Salt.Foo
if [ "$RC" = 77 ] && ! started && printf '%s' "$OUT" | command grep -q 'this tree has no mathlib build'; then ok "B8 CONTROL: no reference configured ⇒ R1's refusal, unchanged"
else no "B8 control" "rc=$RC started=$(started && echo yes || echo no)"; fi
# B9/B10 — kent's read of #159 (@127,526,532): the clone ran BEFORE the lock, so a reference mid-build (the declared limit) was
#   open exactly while another seat builds in it. The copy is now taken HOLDING the fleet flock, non-blocking: a held lock or a
#   live marker is "not taken" and R1's refusal stands. LKX names the lock the run uses; MAXW bounds a wrapper that would wait.
# B9 — the fleet flock HELD by another process (a build in the reference) ⇒ not taken: rc 77, nothing created, lake never started
LKX="$TD/held9"; "$FLOCK" "$LKX.flk" sleep 60 & hpid=$!
i=0; while "$FLOCK" -n "$LKX.flk" true 2>/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done
if "$FLOCK" -n "$LKX.flk" true 2>/dev/null; then no "B9 fixture" "the holder never took the flock: arm VOID"
else
  pinned "$TD/b9" m1 a1; MAXW=2 brun "$REF" "$TD/b9" Salt.Foo
  if [ "$RC" = 77 ] && ! started && [ ! -e "$TD/b9/.lake" ] && printf '%s' "$OUT" | command grep -q 'not taken: the fleet lock is held'; then ok "B9 the fleet lock HELD ⇒ not taken, rc 77, nothing created, lake never started"
  else no "B9 lock held" "rc=$RC started=$(started && echo yes || echo no) lake=$([ -e "$TD/b9/.lake" ] && echo made || echo none) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
fi
kill "$hpid" 2>/dev/null; wait "$hpid" 2>/dev/null; unset LKX
# B10 — the flock free but a build's MARKER present (an old-form wrapper holds only the marker) ⇒ not taken, as B9
LKX="$TD/held10"; mkdir -p "$LKX"; echo $$ > "$LKX/pid"
pinned "$TD/b10" m1 a1; MAXW=2 brun "$REF" "$TD/b10" Salt.Foo
if [ "$RC" = 77 ] && ! started && [ ! -e "$TD/b10/.lake" ] && printf '%s' "$OUT" | command grep -q 'not taken: a build.s lock marker'; then ok "B10 a build's MARKER present ⇒ not taken, rc 77, nothing created"
else no "B10 marker" "rc=$RC started=$(started && echo yes || echo no) lake=$([ -e "$TD/b10/.lake" ] && echo made || echo none) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
unset LKX
# B11: a hold on large writes (tools/saltbuild.sh, HOLD) that lets a build through lets no copy through; the copy has a word of its own, `clone` (reader-gemini, on #209)
for w in "ALLOW lean|held" "ALLOW lean,ALLOW clone 999999|held" "ALLOW lean,ALLOW clone|cloned"; do
  rm -rf -- "${TD:?}/b11"; pinned "$TD/b11" m1 a1; printf 'HOLD, a test\n%s\n' "$(printf '%s' "${w%|*}" | tr , '\n')" > "$TD/hold11"
  SALTBUILD_HOLD_FILE="$TD/hold11"; brun "$REF" "$TD/b11" Salt.Foo; SALTBUILD_HOLD_FILE=""
  if [ "${w#*|}" = held ]; then [ "$RC" = 75 ] && ! started && [ ! -e "$TD/b11/.lake" ] && printf '%s' "$OUT" | command grep -q 'HELD before the copy of the packages' && ok "B11 a hold with [${w%|*}]: rc 75, no copy, lake never started" || no "B11 [${w%|*}]" "rc=$RC lake=$([ -e "$TD/b11/.lake" ] && echo made || echo none) :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"
  else [ "$RC" = 0 ] && started && [ -f "$TD/b11/.lake/packages/mathlib/.lake/build/lib/lean/Mathlib.olean" ] && ok "B11b CONTROL: with [${w%|*}] the copy is made and the build runs" || no "B11b [${w%|*}]" "rc=$RC :: $(printf '%s' "$OUT" | tail -2 | tr '\n' '|')"; fi
done
echo "saltbuild-mathlib-test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
