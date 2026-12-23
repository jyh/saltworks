#!/usr/bin/env python3
"""Read the log of a full `lake build` and the compiled files beside it, and say whether the build shows what the README says.

  python3 scripts/check_lean_build.py LOG       from the repository's root, after `lake build 2>&1 | tee LOG`
  python3 scripts/check_lean_build.py --self-test

It fails (rc 1) on any of these, and names each:
  - the log has no `Build completed successfully` line;
  - a declaration uses `sorry`;
  - an audited declaration depends on an axiom other than propext, Classical.choice and Quot.sound;
  - the log holds no audited declaration at all (a check of nothing is not a pass);
  - a tracked `.lean` file has no compiled file and is not on the NOT_BUILT list below, or that list names a file that is not tracked.

What it does not see: a declaration that nobody audits. The axioms are those that the tree's own audit lines print (`✓ name [n axioms]`,
which stop the build themselves on any other axiom, and `#print axioms`). It does not judge what a statement means.
"""
import pathlib
import re
import subprocess
import sys

USUAL = {"propext", "Classical.choice", "Quot.sound"}
# Scripts and a census that are run by name; `lake build` does not reach them, and no module imports them.
NOT_BUILT = {
    "SaltWorks/Silicon/Formal/refine_link/emit.lean",
    "SaltWorks/Silicon/Formal/refine_w2/vectors.lean",
    "docs/hdl-tools/reach_census.lean",
}


def judge(log, tracked, built, not_built=NOT_BUILT):
    """(problems, summary) for the log's text, the tracked `.lean` files and those of them that have a compiled file."""
    flat, bad = " ".join(log.split()), []
    if "Build completed successfully" not in log:
        bad.append("the log has no `Build completed successfully` line")
    for m in re.finditer(r"(\S+\.lean:\d+:\d+): declaration uses .?sorry", flat):
        bad.append(f"{m.group(1)} uses sorry")
    printed = re.findall(r"'([^']+(?:'+[^' ]*)*)' depends on axioms: \[([^\]]*)\]", flat)
    for name, axioms in printed:
        more = {a.strip() for a in axioms.split(",")} - USUAL
        if more:
            bad.append(f"{name} depends on {', '.join(sorted(more))}")
    names = ({n for n, _ in printed} | set(re.findall(r"'([^']+)' does not depend on any axioms", flat))
             | set(re.findall(r"✓ (\S+) \[\d+ axioms?\]", flat)))
    if not names:
        bad.append("the log holds no audited declaration: nothing was checked")
    for f in sorted(set(tracked) - set(built) - set(not_built)):
        bad.append(f"{f} is tracked and has no compiled file")
    for f in sorted(set(not_built) - set(tracked)):
        bad.append(f"NOT_BUILT names {f}, which is not tracked")
    return bad, f"{len(built)} of {len(tracked)} tracked .lean files compiled, {len(names)} audited declarations"


def self_test():
    good = ("info: A.lean:9:0: ✓ A.x [2 axioms]\ninfo: A.lean:10:0: 'A.y' depends on axioms: [propext,\n Classical.choice,\n Quot.sound]\n"
            "info: A.lean:11:0: 'A.z' does not depend on any axioms\nBuild completed successfully (3 jobs).\n")
    files, tool = ["A.lean", "B.lean"], {"t.lean"}
    arms = [
        ("a good build passes", good, files + ["t.lean"], files, tool, None),
        ("no last line", good.replace("Build completed", "Build stopped"), files + ["t.lean"], files, tool, "no `Build completed"),
        ("sorry, new quotes", good + "warning: B.lean:7:8: declaration uses `sorry`\n", files + ["t.lean"], files, tool, "B.lean:7:8 uses sorry"),
        ("sorry, old quotes", good + "warning: B.lean:7:8: declaration uses 'sorry'\n", files + ["t.lean"], files, tool, "B.lean:7:8 uses sorry"),
        ("sorryAx", good.replace("propext,", "propext, sorryAx,"), files + ["t.lean"], files, tool, "A.y depends on sorryAx"),
        ("a native axiom over a line's end", good.replace("Quot.sound]", "Quot.sound,\n Lean.ofReduceBool]"), files + ["t.lean"], files, tool,
         "A.y depends on Lean.ofReduceBool"),
        ("a primed name", good + "info: B.lean:1:0: 'B.w'' depends on axioms: [foo]\n", files + ["t.lean"], files, tool, "B.w' depends on foo"),
        ("nothing audited", "Build completed successfully (3 jobs).\n", files + ["t.lean"], files, tool, "nothing was checked"),
        ("a module left out", good, files + ["C.lean", "t.lean"], files, tool, "C.lean is tracked and has no compiled file"),
        ("a stale exception", good, files, files, tool, "NOT_BUILT names t.lean"),
    ]
    red = 0
    for title, log, tracked, built, skip, want in arms:
        bad, _ = judge(log, tracked, built, skip)
        ok = not bad if want is None else len(bad) == 1 and want in bad[0]
        red += not ok
        print(("ok    " if ok else "FAIL  ") + title + ("" if ok else f": {bad}"))
    print(f"check_lean_build self-test: {len(arms) - red} of {len(arms)}")
    return 1 if red else 0


def main(argv):
    if argv == ["--self-test"]:
        return self_test()
    if len(argv) != 1 or argv[0].startswith("-"):
        print(__doc__)
        return 2
    tracked = subprocess.run(["git", "ls-files", "*.lean"], capture_output=True, text=True, check=True).stdout.split("\n")[:-1]
    lib = pathlib.Path(".lake/build/lib/lean")
    built = [f for f in tracked if (lib / f).with_suffix(".olean").is_file()]
    bad, summary = judge(pathlib.Path(argv[0]).read_text(encoding="utf-8", errors="replace"), tracked, built)
    print("\n".join("PROBLEM  " + b for b in bad))
    print(("FAILED: %d problem(s); " % len(bad) if bad else "PASSED: ") + summary)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
