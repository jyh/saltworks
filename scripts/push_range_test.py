#!/usr/bin/env python3
# PORTED (2026-12-24) from saltbench scripts/push_range_test.py at d227ea39 (saltbench #637 and #639; first ported in row 297,
#   2026-12-20). Each #NNN below is a saltbench pull request; the workflow it reads is this repo's.
#   Since row 560 (2026-12-24) it is no longer that file byte for byte: a branch's range begins at the merge-base, as in salt's row 747.
"""push_range_test.py -- drive the "scan the pushed delta" steps of .github/workflows/scrub.yml on scratch repos.

WHY THIS EXISTS (row 280, 2026-12-20). The range those steps compute was reasoned about and driven once by hand (rewind and no-op,
"driven red-first in a scratch repo", says the comment above it), and nothing kept the drive. On saltbench #270 an old branch merged the
default branch in (`gh pr update-branch`); the push's range BEFORE..HEAD then spanned 1,132 mainline commits, and the private-paths step
went red on three October lines the mainline's own ratchets (--tree, --history) hold as ACCEPTED. The pull_request run, over the
merge-base range, passed. A push that brings the mainline in must scan what the BRANCH adds over it, never the mainline again.

HOW: the run block of EVERY step named "scan the pushed delta" is cut out of the workflow file BY ITS OWN BYTES (never retyped), the
`${{ github.event.repository.default_branch }}` expression is replaced by `main`, and the block runs under `bash -e` (the runner's shell)
in a scratch clone, with `python` on PATH a stub that records its arguments and exits 0. Each case asserts the `--range` every
check_* call received. The blocks must also agree with each other: a fix that lands on one job is the defect this file's header names.
No network: the "origin" is a bare repo under a temp dir.

ROW 289 (kent's read of saltbench #532, @145,127,383): (2) the clone keeps NO local default branch, as a runner's checkout of a feature
branch holds none, so a block that names the bare "$DEF" instead of a remote-tracking ref cannot pass on a local main the runner lacks;
(1) a TAG named origin/<default> on the push's first new commit outranks refs/remotes/origin/<default> in `git merge-base`, and the
range then starts at that commit, which no delta gate reads.

ROW 289, kent's read of #533 (@145,165,583, and his worker's report): F1, the SECOND arm (`elif`:
a before-sha that is zeros, unreachable, or EMPTY as on a pull_request event) named "origin/$DEF" too, so a tag or a local head of that
name still decided its range: his K2 K3 K4 K5 K8 are the cases marked F1 below. F2: no case reached the last arm (no reachable before-sha,
no merge-base, no parent), so `exit 1` made `true` survived; the root-commit case below reaches it. And `merge-base --fork-point`
survived because this clone's reflog of refs/remotes/origin/main held every commit it ever pointed at; a runner's checkout fetches that
ref once, so its reflog holds the tip only (inferred from actions/checkout's init-then-fetch, not read on a runner), and there
--fork-point finds no fork point for a branch cut before the tip. The fixture now re-fetches that ref to the same state and checks it.
On the FIRST arm --fork-point still passed every case, because each merge-in case merged main's current tip; the last phase moves main on
after the merge (m1 <- m2 before the run), where the merge-base is m1, not the tip, and only that case tells the two apart.

Not driven, declared: a merge of a sibling branch that had merged main (his note 3 on #532); refs/remotes/origin/<default> absent on the runner, where the step takes BEFORE..HEAD with its ordinary log line (his note 4; the real actions/checkout ref state is
not driven by anyone). ROW 292 (kent's F4): the prose-lean job's `--base`, the same name shape, is now driven below on the PR-shaped
merge with each decoy, and passes refs/remotes/origin/<base_ref>.

ROW 329 (the twin of the pre-push hook's fast-forward case): a branch whose new tip is ALREADY ON the default branch (fast-forwarded along
it, or cut at one of its commits) adds no commit to the forge, and its range was the mainline's own commits again. Such a push is
scanned for its NAME only, so every case below also asks that `--ref <the branch>` was called. The default branch's own push is always
scanned, and so is a run that does not say which ref it is for.

ROW 346 (reader-gemini's MED-2 and LOW-1 on salt #1037). (1) WHAT A BRANCH'S PUSH LEAVES TO THE DEFAULT BRANCH'S OWN RUN. Two shapes were
driven nowhere: a push that merges main in AND adds a commit, and a push with no merge whose first commits stand on main by the time it
runs. In both the range starts at the merge-base: a commit that main holds is not read again here, and a line that main holds may come
back. That is the rule of rows 280 and 329, not an exception to it: main's own push reads its commits (the control beside the second
shape), and so did the pull request that brought them. The hole that is left: a run on main that a later push cancels. The whole-history
steps read the trailers, private paths and subjects again; lane names in a commit's BODY and infrastructure names in a message are not.
(2) EVERY SCANNER THAT TAKES A RANGE IS GIVEN IT: each scripts/check_*.py whose text holds the argument "--range" must be called with it
exactly once over the two steps. Deleting such a call passed every case; and saltbench's own steps never called check_infra_names.py,
whose --range is the only arm that reads commit messages.

ROW 560 (salt's row 747; gemini's read): A SECOND PUSH READS WHAT THE FIRST ONE BROUGHT. On a branch that is not the default one the range was
BEFORE..HEAD, so a leak was red at the push that brought it and green at the next, and no scan of the whole history reads a host name in a
message, a lane name in a body, or a file with a NUL byte. Now the range of such a branch starts at the merge-base with the default branch,
whatever the before-sha says; the default branch's own push keeps BEFORE..HEAD. A branch with no commit in common with it is refused.

usage: python3 scripts/push_range_test.py [workflow]   (rc 0 all pass, 1 a case failed, 2 the blocks could not be found)
"""
import hashlib
import os, re, shutil, subprocess, sys, tempfile

WF = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".github", "workflows", "scrub.yml")


def blocks(path, step="scan the pushed delta", D="main"):
    """The literal run blocks of the steps named STEP, dedented, in file order."""
    lines = open(path, encoding="utf-8").read().split("\n")
    out = []
    for i, l in enumerate(lines):
        if l.strip() == f"- name: {step}":
            ind = len(l) - len(l.lstrip())
            j = i + 1
            while j < len(lines) and not lines[j].strip().startswith("run: |"):
                t = lines[j].strip()
                if t and not t.startswith("#") and len(lines[j]) - len(lines[j].lstrip()) <= ind:
                    j = len(lines)   # row 333: the step has ended (the next step, or the job's end) and it held no block
                j += 1
            if j >= len(lines):
                continue
            run_ind = len(lines[j]) - len(lines[j].lstrip())
            body, k = [], j + 1
            while k < len(lines) and (lines[k].strip() == "" or len(lines[k]) - len(lines[k].lstrip()) > run_ind):
                body.append(lines[k]); k += 1
            bi = min(len(b) - len(b.lstrip()) for b in body if b.strip())
            text = "\n".join(b[bi:] if b.strip() else "" for b in body)
            out.append(text.replace("${{ github.event.repository.default_branch }}", D)
                       .replace("${{ github.event_name }}", "pull_request").replace("${{ github.base_ref }}", D))
    return out


PROSE_STEP = "every prose claim about a machine-checked result is read against its Lean statement"


def git(cwd, *a, env=None, inp=None):
    return subprocess.run(["git", *a], cwd=cwd, capture_output=True, text=True, check=True, env=env, input=inp).stdout.strip()


def commit(cwd, msg, fname, text):
    with open(os.path.join(cwd, fname), "a") as f:
        f.write(text + "\n")
    git(cwd, "add", fname)
    git(cwd, "commit", "-q", "-m", msg)
    return git(cwd, "rev-parse", "HEAD")


def range_scanners():
    """Every scripts/check_*.py whose own text holds the argument "--range": the population is read, not listed (row 346)."""
    d = os.path.dirname(os.path.abspath(__file__))
    return sorted(f for f in os.listdir(d) if re.fullmatch(r"check_\w+\.py", f) and '"--range"' in open(os.path.join(d, f), encoding="utf-8").read())


def default_takers():
    """The gates that ask what the default branch has, and can be told its name: read from their own text, as range_scanners() is (row 454)."""
    d = os.path.dirname(os.path.abspath(__file__))
    return sorted(f for f in range_scanners() + ["../.githooks/gate_scan.py"] if '"--default"' in open(os.path.join(d, f), encoding="utf-8").read())


def scenario(D):
    """Every case below, with the default branch named D (row 300: kent's MED on row 295 and his LOW on #534, no case drove master)."""
    bs, takers = blocks(WF, D=D), sorted(os.path.basename(f) for f in default_takers())
    if len(bs) < 2:
        print(f"FAIL: found {len(bs)} 'scan the pushed delta' run block(s) in {WF}; want the two (trailers, private paths)")
        return 2
    td = tempfile.mkdtemp(prefix="push-range-")
    env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid", GIT_COMMITTER_NAME="t",
               GIT_COMMITTER_EMAIL="t@example.invalid", GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
               GIT_CEILING_DIRECTORIES=td)
    os.environ.update({k: v for k, v in env.items() if k.startswith("GIT_")})
    stub = os.path.join(td, "bin"); os.makedirs(stub)
    for py in ("python", "python3"):
        with open(os.path.join(stub, py), "w") as f:
            f.write('#!/bin/bash\nprintf "%s\\n" "$*" >> "$PYLOG"\nexit 0\n')
        os.chmod(os.path.join(stub, py), 0o755)
    try:
        bare = os.path.join(td, "origin.git"); w = os.path.join(td, "w")
        git(td, "init", "-q", "--bare", "-b", D, bare)
        git(td, "clone", "-q", bare, w)
        git(w, "checkout", "-q", "-b", D)
        c1 = commit(w, "c1", "base.txt", "base")
        git(w, "push", "-q", "origin", D)
        # the branch: c1 <- f1 <- f2
        git(w, "checkout", "-q", "-b", "feat")
        f1 = commit(w, "f1", "feat.txt", "f1"); f2 = commit(w, "f2", "feat.txt", "f2")
        # the mainline moves on: c1 <- m1 (m1 is what a merge of main brings in)
        git(w, "checkout", "-q", D); m1 = commit(w, "m1", "main.txt", "mainline line, ACCEPTED residue"); git(w, "push", "-q", "origin", D)
        # the branch merges main in: f2 + m1 -> M ; then one more branch commit: M <- f3
        git(w, "checkout", "-q", "feat"); git(w, "merge", "-q", "--no-edit", D); M = git(w, "rev-parse", "HEAD")
        f3 = commit(w, "f3", "feat.txt", "f3")
        git(w, "fetch", "-q", "origin")
        # row 289 (2): no local default branch, as on a runner that checked out a feature branch; only refs/remotes/origin/main remains.
        git(w, "checkout", "-q", "--detach", f3); git(w, "branch", "-q", "-D", D)
        # row 289 F2: the remote-tracking ref as ONE fetch leaves it (a runner's checkout): deleting a ref deletes its reflog, and the
        # fetch writes one entry, the tip. The clone's own pushes had logged c1 and m1, which let `merge-base --fork-point` pass.
        git(w, "update-ref", "-d", f"refs/remotes/origin/{D}"); git(w, "fetch", "-q", "origin")
        # row 289 F1 (K8): a pull_request run checks out a merge of the PR head into the base tip, first parent the base.
        git(w, "checkout", "-q", "--detach", m1); git(w, "merge", "-q", "--no-ff", "--no-edit", f2); PM = git(w, "rev-parse", "HEAD")
        # row 289 F2 (K13): a root commit with no common history: no reachable before-sha, no merge-base, no parent.
        R0 = git(w, "commit-tree", git(w, "hash-object", "-t", "tree", "-w", "--stdin", inp=""), "-m", "r0")
        R1 = git(w, "commit-tree", R0 + "^{tree}", "-p", R0, "-m", "r1")   # row 560: that history's second push
        Z = "0" * 40
        T, B = "tag", "branch"
        MAIN = f"refs/heads/{D}"
        cases = [
            # (label, HEAD to check out, BEFORE, the range every check_* call must receive ("-": none, and the step exits 1),
            #  a decoy ref NAMED origin/main: None, or (tag|branch, the commit it names),
            #  the pushed ref, GITHUB_REF: refs/heads/feat when the case names none; None: unset; "": set and empty). Range "none": no range scan, and rc 0.
            ("⭐ the second push of a branch: the first push's commit is read again (row 560)", f2, f1, f"{c1}..HEAD", None),
            ("⭐ the second push of a tag's ref, not a branch's (row 560)", f2, f1, f"{c1}..HEAD", None, "refs/tags/v1"),
            ("the same push in a run that names no ref: the before-sha (control, row 560)", f2, f1, f"{f1}..HEAD", None, None),
            ("a new branch (before-sha zeros)", f2, Z, f"{c1}..HEAD", None),
            ("a before-sha that is not in the repo", f2, "1" * 40, f"{c1}..HEAD", None),
            ("a rewind (before is not under HEAD)", f1, f2, f"{c1}..HEAD", None),
            ("a no-op push (before == HEAD)", f2, f2, f"{c1}..HEAD", None),
            ("⭐ a push that MERGES the mainline in (row 280)", M, f2, f"{m1}..HEAD", None),
            ("⭐ the push after that merge: the branch's first commits too, and no mainline commit (row 560)", f3, M, f"{m1}..HEAD", None),
            ("⭐ a push that merges the mainline in AND adds a commit (row 346)", f3, f2, f"{m1}..HEAD", None),
            ("an ordinary push to the default branch (control)", m1, c1, f"{c1}..HEAD", None, MAIN),
            ("a rewritten default branch (the declared tip-only fallback)", m1, "1" * 40, "HEAD~1..HEAD", None, MAIN),
            ("the default branch's push, a dead before-sha, a tip that origin no longer holds (row 560)", f2, "1" * 40, f"{c1}..HEAD", None, MAIN),
            ("the default branch's push of a merge: the before-sha, not the merge-base (control, row 560)", M, f1, f"{f1}..HEAD", None, MAIN),
            # the arms below stood on a branch's cases until row 560; a branch never reaches them now, so the default branch has its own.
            ("the default branch rewound: a before-sha that is there and not under HEAD (row 560)", f1, f2, f"{c1}..HEAD", None, MAIN),
            ("the default branch, a no-op push (before == HEAD, row 560)", m1, m1, "HEAD~1..HEAD", None, MAIN),
            ("the default branch, a dead before-sha, a tag named origin/main on the first new commit (row 560)", f2, "1" * 40, f"{c1}..HEAD", (T, f1), MAIN),
            # row 329: the new tip is on the default branch. The branch adds no commit; the default branch's own push is read as before.
            ("⭐ a branch fast-forwarded to the default branch's tip (row 329)", m1, c1, "none", None),
            ("⭐ a new branch cut at the default branch's tip (row 329)", m1, Z, "none", None),
            ("the same push in a run that names no ref: read, not skipped (row 329)", m1, c1, f"{c1}..HEAD", None, None),
            ("the same push in a run whose ref is EMPTY: read, not skipped (row 329)", m1, c1, f"{c1}..HEAD", None, ""),
            ("a branch whose name ENDS in the default branch's, fast-forwarded (row 329)", m1, c1, "none", None, f"refs/heads/feat/{D}"),
            # row 289 (1): a tag NAMED origin/main on f1, the first commit of a push that adds f1 and f2 over c1. Want BEFORE..HEAD.
            ("⭐ a tag named origin/main on the push's first new commit (row 289)", f2, c1, f"{c1}..HEAD", (T, f1)),
            # row 289 F1: the second arm, reached by a before-sha that is zeros or empty, with the same decoys (kent's K2 K3 K4 K5 K8).
            ("⭐ F1 a new branch, a tag named origin/main on its first commit", f2, Z, f"{c1}..HEAD", (T, f1)),
            ("⭐ F1 a pull_request-shaped run (empty before-sha), the same tag", f2, "", f"{c1}..HEAD", (T, f1)),
            ("⭐ F1 a new branch, a tag named origin/main on its head", f2, Z, f"{c1}..HEAD", (T, f2)),
            ("⭐ F1 a new branch, a local head named origin/main at its head", f2, Z, f"{c1}..HEAD", (B, f2)),
            ("⭐ F1 a pull_request merge commit (empty before-sha), a tag named origin/main on the PR head", PM, "", f"{m1}..HEAD", (T, f2)),
            ("a pull_request merge commit, no decoy (control)", PM, "", f"{m1}..HEAD", None),
            # row 289 F2: the last arm, fail-closed: no reachable before-sha, no merge-base, no parent. Want exit 1 and no scan.
            ("⭐ F2 a root commit with no common history (the fail-closed arm)", R0, Z, "-", None),
            ("⭐ the second push of a history with no common commit: refused, not read from the before-sha (row 560)", R1, R0, "-", None),
            ("F2 the default branch, a root commit and no before-sha (the last arm, fail-closed)", R0, Z, "-", None, MAIN),
        ]
        fails = 0
        scanners = range_scanners()

        def run(label, head, before, want, decoy, ref="refs/heads/feat"):
            git(w, "checkout", "-q", "--detach", head)
            if decoy: git(w, decoy[0], f"origin/{D}", decoy[1])
            got, names, called, told = [], [], [], []
            short = re.sub(r"^refs/(heads|tags)/", "", ref or "refs/heads/feat")
            for n, b in enumerate(bs):
                log = os.path.join(td, f"py-{n}.log")
                if os.path.exists(log): os.remove(log)
                e = dict(os.environ, BEFORE=before, PYLOG=log, PATH=stub + ":" + os.environ["PATH"], GITHUB_REF_NAME=short)
                e.pop("GITHUB_HEAD_REF", None); e.pop("GITHUB_REF", None)
                if ref is not None: e["GITHUB_REF"] = ref
                # row 292: a child bash sources $BASH_ENV (on this box ~/.bashrc, which puts /opt/homebrew/bin ahead of the stub), so a
                #   scanner that exists there ran FOR REAL; `python` passed only because Homebrew has none. The runner's shell has neither.
                e.pop("BASH_ENV", None); e.pop("ENV", None)
                r = subprocess.run(["bash", "-e", "-c", b], cwd=w, env=e, capture_output=True, text=True)
                calls = open(log).read() if os.path.exists(log) else ""
                rs = sorted(set(re.findall(r"--range (\S+)", calls))); names += re.findall(r"--ref (\S+)", calls)
                called += re.findall(r"scripts/(\S+) --range ", calls)
                told += [f"{os.path.basename(c.split()[0])} {' '.join(re.findall(r'--default (.*?)(?: |$)', c)) or '-'}" for c in calls.splitlines()
                         if os.path.basename(c.split()[0]) in takers and (" --range " in c or " push " in c)]
                got.append(f"rc{r.returncode}:{','.join(rs) or '-'}")
            if decoy: git(w, decoy[0], "-d" if decoy[0] == T else "-D", f"origin/{D}")
            want_s = {"-": "rc1:-", "none": "rc0:-"}.get(want, f"rc0:{want}")
            want_n = [] if want == "-" else [short]   # row 329: the branch's name is asked whatever the range is; one step asks it
            want_c = [] if want in ("-", "none") else scanners   # row 346: each scanner once, over the two steps
            want_t = [] if want in ("-", "none") else [f"{f} {D}" for f in takers]   # row 454: with no word, a branch under the other usual name counts too
            ok = all(g == want_s for g in got) and names == want_n and sorted(called) == want_c and sorted(told) == want_t
            print(f"  {'PASS' if ok else 'FAIL'} [{D}] {label}: want [{want_s}] got {got}" + ("" if names == want_n else f"; the name asked: {names}, want {want_n}")
                  + ("" if sorted(called) == want_c else f"; the scanners given a range: {sorted(called)}, want {want_c}")
                  + ("" if sorted(told) == want_t else f"; the default branch named to: {sorted(told)}, want {want_t}"))
            return not ok

        def fixture(tip, phase):
            """The premise every case above stands on, checked, so it cannot silently lapse (row 289)."""
            heads = git(w, "for-each-ref", "--format=%(refname)", f"refs/heads/{D}"); rmain = git(w, "for-each-ref", "--format=%(refname)", f"refs/remotes/origin/{D}")
            rlog = git(w, "reflog", "show", "--format=%H", f"refs/remotes/origin/{D}").split()
            decoys = git(w, "for-each-ref", "--format=%(refname)", "refs/tags/origin", "refs/heads/origin")
            fx = heads == "" and rmain == f"refs/remotes/origin/{D}" and rlog == [tip] and decoys == ""
            print(f"  {'PASS' if fx else 'FAIL'} [{D}] ({phase}) the clone holds no local main, holds refs/remotes/origin/main with one reflog entry "
                  f"(its tip), and no decoy is left ([{heads}] [{rmain}] reflog {len(rlog)} {'tip' if rlog == [tip] else rlog} decoys [{decoys}])")
            return not fx

        for c in cases:
            fails += run(*c)
        fails += fixture(m1, "main at m1")
        # row 292 (kent's F4 on #533): the prose-lean job's ratchet base, `--base origin/<base_ref>` on a pull_request, is the same name
        #   shape: a decoy tag or head NAMED origin/main chose the commit the baseline may only shrink against. Its run block is cut from the
        #   workflow as the delta steps' are, run on the PR-shaped merge PM, and the --base it passes must resolve to refs/remotes/origin/main.
        pb = blocks(WF, PROSE_STEP, D)
        want_mb = git(w, "rev-parse", f"refs/remotes/origin/{D}")
        for label, decoy in (("the prose-lean --base, no decoy (control)", None),
                             ("⭐ F4 the prose-lean --base, a tag named origin/main on the PR head", (T, f2)),
                             ("⭐ F4 the prose-lean --base, a local head named origin/main at the PR head", (B, f2))):
            git(w, "checkout", "-q", "--detach", PM)
            if decoy: git(w, decoy[0], f"origin/{D}", decoy[1])
            log = os.path.join(td, "py-prose.log")
            if os.path.exists(log): os.remove(log)
            got = "-"
            if len(pb) == 1:
                e = dict(os.environ, PYLOG=log, PATH=stub + ":" + os.environ["PATH"])
                e.pop("BASH_ENV", None); e.pop("ENV", None)
                r = subprocess.run(["bash", "-e", "-c", pb[0]], cwd=w, env=e, capture_output=True, text=True)
                bases = re.findall(r"--base (\S+)", open(log).read()) if os.path.exists(log) else []
                res = subprocess.run(["git", "rev-parse", "--verify", "--quiet", bases[0] + "^{commit}"], cwd=w,
                                     capture_output=True, text=True).stdout.strip() if len(bases) == 1 else ""
                got = f"rc{r.returncode}:{('refs/remotes/origin/' + D) if res == want_mb else (res[:12] or 'unresolved')}"
            if decoy: git(w, decoy[0], "-d" if decoy[0] == T else "-D", f"origin/{D}")
            ok = got == f"rc0:refs/remotes/origin/{D}"
            fails += not ok
            print(f"  {'PASS' if ok else 'FAIL'} [{D}] {label}: want [rc0:refs/remotes/origin/{D}] got [{got}] ({len(pb)} block)")
        # row 289: MAIN MOVES ON after the branch merged it (m1 <- m2 lands before the push's run), so the merged commit is no longer
        # the tip. The first arm's merge-base is still m1; `merge-base --fork-point` finds none there (m1 is not in a one-fetch
        # reflog) and the range fell back to BEFORE..HEAD, the mainline again: the shape that tells the two apart on the first arm.
        git(w, "checkout", "-q", "--detach", m1); m2 = commit(w, "m2", "main.txt", "mainline moves on")
        git(w, "push", "-q", "origin", f"{m2}:refs/heads/{D}")
        x1 = commit(w, "x1", "feat.txt", "x1")   # row 346: m1 <- m2 <- x1, no merge commit; m2 is on the default branch
        git(w, "update-ref", "-d", f"refs/remotes/origin/{D}"); git(w, "fetch", "-q", "origin")
        moved = [
            ("⭐ a push that merges the mainline in, main moved on before the run (row 289)", M, f2, f"{m1}..HEAD", None),
            ("⭐ the push after that merge, main moved on (row 560)", f3, M, f"{m1}..HEAD", None),
            ("a new branch, main moved on (control)", f2, Z, f"{c1}..HEAD", None),
            ("⭐ a branch fast-forwarded to a commit under the default branch's tip (row 329)", m1, c1, "none", None),
            ("the default branch's own push, moved on again before the run (control, row 329)", m1, c1, f"{c1}..HEAD", None, MAIN),
            ("⭐ a push with no merge whose first commit is on the default branch by now (row 346)", x1, m1, f"{m2}..HEAD", None),
            ("the default branch's own push reads that commit (control, row 346)", m2, m1, f"{m1}..HEAD", None, MAIN),
        ]
        for c in moved:
            fails += run(*c)
        fails += fixture(m2, "main moved to m2")
        # positive control of the extraction: the blocks are the workflow's bytes, and they call the scanners
        needle = '--range "$RANGE"'
        passes_range = all(needle in b for b in bs)
        print(f"  {'PASS' if passes_range else 'FAIL'} [{D}] the extracted blocks pass $RANGE to a scanner ({len(bs)} blocks)")
        fails += not passes_range
        fine = "check_private_paths.py" in scanners and "check_commit_trailers.py" in scanners   # row 346: a known member of each step
        print(f"  {'PASS' if fine else 'FAIL'} [{D}] the scanners that take a range, read from scripts/: {scanners}")
        fails += not fine
        both = takers == ["check_pr_descriptions.py", "check_private_paths.py", "gate_scan.py"]
        print(f"  {'PASS' if both else 'FAIL'} [{D}] the gates that can be told the default branch's name, read from their own text: {takers}")
        fails += not both
        print(f"push_range_test [{D}]: {len(cases) + len(moved) + 3 + 3 + 2 - fails} passed, {fails} failed")
        return 1 if fails else 0
    finally:
        shutil.rmtree(td, ignore_errors=True)



def digest(d):
    """every file under d, by path and bytes"""
    h = hashlib.sha256()
    for root, ds, fs in os.walk(d):
        ds.sort()
        for f in sorted(fs):
            q = os.path.join(root, f); h.update(os.path.relpath(q, d).encode() + b"\0")
            with open(q, "rb") as fh:
                h.update(fh.read())
    return h.hexdigest()


def main():
    # row 300 (kent's MED on row 295): the workflow names no branch (DEF comes from the event), so every case runs for both names a
    #   default branch has in this fleet; a range test written against "main" alone passed a workflow that hardcoded it.
    # row 318: git hands a hook GIT_DIR and GIT_INDEX_FILE, and any caller can export them; a git call here that inherits them builds these
    #   scratch repositories inside the CALLER's. So a repository is planted under those two names, and it must not change.
    #   The victim's own build could write there as well, so a second repository, `outer`, stands under the two names while it is built.
    td = tempfile.mkdtemp(prefix="push-range-victim-")
    try:
        return max(planted(td), step_cases(td))
    finally:
        shutil.rmtree(td, ignore_errors=True)


def step_cases(td):
    """ROW 333 (reader-gemini's LOW on x86lean #287): blocks() reads the step it was asked for and no other. A step with no block of its
    own gives none, so scenario()'s count refuses it (rc 2); it used to hand back the NEXT step's block."""
    S, N = "      - name: scan the pushed delta\n", "      - name: another step\n        run: |\n          not this one\n"
    fails, cases = 0, [
        ("a one-line run, then a step with a block", S + "        run: python one-line.py\n" + N, []),
        ("a step that only `uses:`, then a step with a block", S + "        uses: some/action@v1\n" + N, []),
        ("the last step of its job, then a job whose steps stand further left", S + "        run: python one-line.py\n  other:\n    steps:\n" + N.replace("      - ", "    - "), []),
        ("the last step of the file, with no block", S + "        run: python one-line.py\n", []),
        ("its own block, under an env and a comment at column 0 (control)",
         S + "        env:\n          A: b\n# a comment\n\n        run: |\n          one\n            two\n" + N, ["one\n  two"]),
    ]
    for label, text, want in cases:
        p = os.path.join(td, "steps.yml")
        with open(p, "w", encoding="utf-8") as f:
            f.write("jobs:\n  a:\n    steps:\n" + text)
        try:
            got = [b.strip("\n") for b in blocks(p)]
        except IndexError:
            got = "IndexError"
        fails += got != want
        print(f"  {'PASS' if got == want else 'FAIL'} [steps] {label}: want {want} got {got}")
    print(f"push_range_test [steps]: {len(cases) - fails} passed, {fails} failed")
    return 1 if fails else 0


def build(d, env):
    for a in (["init", "-q", d], ["-C", d, "-c", "user.name=v", "-c", "user.email=v@example.invalid", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=" + os.devnull,
                                 "-c", "gc.auto=0", "-c", "maintenance.auto=false", "commit", "-q", "--allow-empty", "-m", "the victim's only commit"]):
        subprocess.run(["git", *a], check=True, env=env, stdout=subprocess.DEVNULL)
    return digest(d)


def planted(td):
    o, v = os.path.join(td, "outer"), os.path.join(td, "v")
    outer = build(o, {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR", "SYSTEMROOT") if k in os.environ})   # nothing of the caller's but these
    os.environ.update(GIT_DIR=os.path.join(o, ".git"), GIT_INDEX_FILE=os.path.join(o, ".git", "index"))
    try:
        before = build(v, {k: x for k, x in os.environ.items() if not k.startswith("GIT_")})
    except (subprocess.CalledProcessError, OSError) as e:
        print("FAIL: the victim could not be built under a caller's GIT_DIR:", e)
        return 1
    if digest(o) != outer or not os.path.isdir(os.path.join(v, ".git")):
        print("FAIL: building the victim WROTE to the repository the caller's GIT_DIR named")
        return 1
    os.environ.update(GIT_DIR=os.path.join(v, ".git"), GIT_INDEX_FILE=os.path.join(v, ".git", "index"))
    for k in [k for k in os.environ if k.startswith("GIT_")]:   # THE DROP: every case below sets the GIT_* it needs itself
        del os.environ[k]
    try:
        rcs = [scenario(D) for D in ("main", "master")]
    except subprocess.CalledProcessError as e:
        print("FAIL: a git call of a case failed under a caller's GIT_DIR:", e); rcs = [1]
    if digest(v) != before:
        print("FAIL: this test WROTE to the repository the caller's GIT_DIR named (the planted victim changed)"); rcs.append(1)
    else:
        print("push_range_test: the repository planted in GIT_DIR and GIT_INDEX_FILE is unchanged")
    return 2 if 2 in rcs else (1 if 1 in rcs else 0)

if __name__ == "__main__":
    sys.exit(main())
