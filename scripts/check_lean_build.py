#!/usr/bin/env python3
"""Read the log of a full `lake build` and the compiled files beside it, and say whether the build shows what the README says.

  python3 scripts/check_lean_build.py LOG       from the repository's root, after `lake build 2>&1 | tee LOG`
  python3 scripts/check_lean_build.py --self-test

It fails (rc 1) on any of these, and names each:
  - the log has no `Build completed successfully` line;
  - the log says that a declaration uses `sorry`;
  - a compiled file refers to `sorryAx`, the axiom behind `sorry`, whether or not the log says so (a file can silence that warning), and
    is not on the ON_PURPOSE list below; or a file on that list does not, so that the list also shows that this search still finds one;
  - an audited declaration depends on an axiom other than propext, Classical.choice and Quot.sound, or on more than those three;
  - the log has a line about axioms that this script could not read;
  - the log holds no audited declaration at all (a check of nothing is not a pass);
  - a tracked `.lean` file has no compiled file and is not on the NOT_BUILT list below, or that list names a file that is not tracked.

What it does not see: an axiom behind a declaration that nobody audits; an `example` that uses `sorry` with its warning silenced (Lean
stores no example); a second `sorry` in a file on the ON_PURPOSE list. The axioms are those that the tree's own audit lines print (`✓ name [n axioms]`,
which stop the build themselves on any other axiom, and `#print axioms`). It does not judge what a statement means.
"""
import pathlib
import re
import struct
import subprocess
import sys

USUAL = {"propext", "Classical.choice", "Quot.sound"}
# Scripts and a census that are run by name; `lake build` does not reach them, and no module imports them.
NOT_BUILT = {
    "SaltWorks/Silicon/Formal/refine_link/emit.lean",
    "SaltWorks/Silicon/Formal/refine_w2/vectors.lean",
    "docs/hdl-tools/reach_census.lean",
}
# The audit command's own test holds a broken proof, to show that the audit refuses it.
ON_PURPOSE = {"SaltWorks/Tactic/AuditAxioms.lean"}
# A name's last part as Lean stores it in a compiled file: a string object, its size and room in bytes (with the closing 0), its length, its
# text. A docstring that speaks of sorryAx is one longer string, so it does not match.
SORRY_AX = struct.pack("<QQQ", 8, 8, 7) + b"sorryAx\0"


def judge(log, tracked, built, not_built=NOT_BUILT, sorry=(), on_purpose=ON_PURPOSE):
    """(problems, summary) for the log's text, the tracked `.lean` files, those that have a compiled file, and those whose file has SORRY_AX."""
    flat, bad = " ".join(log.split()), []
    if "Build completed successfully" not in log:
        bad.append("the log has no `Build completed successfully` line")
    for m in re.finditer(r"(\S+\.lean:\d+:\d+): declaration uses .?sorry", flat):
        bad.append(f"{m.group(1)} uses sorry")
    for f in sorted(set(sorry) - set(on_purpose)):
        bad.append(f"the compiled file of {f} refers to sorryAx: something in it uses sorry")
    for f in sorted(set(on_purpose) - set(sorry)):
        bad.append(f"ON_PURPOSE names {f}, whose compiled file does not refer to sorryAx")
    printed = re.findall(r"'(\S+)' depends on axioms: \[([^\]]*)\]", flat)
    for name, axioms in printed:
        more = {a.strip() for a in axioms.split(",")} - USUAL
        if more:
            bad.append(f"{name} depends on {', '.join(sorted(more))}")
    free = re.findall(r"'(\S+)' does not depend on any axioms", flat)
    said = len(re.findall(r"depends on axioms: \[|does not depend on any axioms", flat))
    if said != len(printed) + len(free):
        bad.append(f"{said - len(printed) - len(free)} of {said} lines about axioms could not be read")
    ticks = re.findall(r"✓ (\S+) \[(\d+) axioms?\]", flat)
    for name, n in ticks:
        if int(n) > len(USUAL):
            bad.append(f"{name} depends on {n} axioms, more than the usual three")
    names = {n for n, _ in printed} | set(free) | {n for n, _ in ticks}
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
    more = files + ["t.lean"]
    doc = "This one speaks of sorryAx."
    arms = [(*a, (), ()) for a in arms] + [
        ("a sorry that the log does not show", good, more, files, tool, "compiled file of B.lean refers to sorryAx", ("B.lean",), ()),
        ("the broken proof on the list passes", good, more, files, tool, None, ("B.lean",), ("B.lean",)),
        ("a list entry without one", good, more, files, tool, "ON_PURPOSE names B.lean", (), ("B.lean",)),
        ("a tick with four axioms", good.replace("[2 axioms]", "[4 axioms]"), more, files, tool, "A.x depends on 4 axioms", (), ()),
        ("a tick with three passes", good.replace("[2 axioms]", "[3 axioms]"), more, files, tool, None, (), ()),
        ("other quotes, with axioms", good.replace("'A.y'", "`A.y`"), more, files, tool, "1 of 2 lines about axioms could not be read", (), ()),
        ("other quotes, without axioms", good.replace("'A.z'", "`A.z`"), more, files, tool, "1 of 2 lines about axioms could not be read", (), ()),
        ("a primed name without axioms", good.replace("'A.z'", "'A.z''"), more, files, tool, None, (), ()),
        ("a stray quote before a name", "it's " + "a long line " * 12 + "\n" + good.replace("[propext,", "[foo, propext,"), more, files, tool, "A.y depends on foo", (), ()),
    ]
    red = 0
    for title, log, tracked, built, skip, want, sorry, on_purpose in arms:
        bad, _ = judge(log, tracked, built, skip, sorry, on_purpose)
        ok = not bad if want is None else len(bad) == 1 and want in bad[0] and len(bad[0]) < 120
        red += not ok
        print(("ok    " if ok else "FAIL  ") + title + ("" if ok else f": {bad}"))
    stored = struct.pack("<QQQ", len(doc) + 1, len(doc) + 1, len(doc)) + doc.encode() + b"\0"
    for title, data, want in (("the stored name is found", b"\1\2" + SORRY_AX + b"\3", True), ("a docstring is not", stored, False)):
        ok = (SORRY_AX in data) == want
        red += not ok
        arms.append(title)
        print(("ok    " if ok else "FAIL  ") + title)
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
    # a file of Lean's module system has parts beside its .olean (.olean.private): read them too
    sorry = [f for f in built if any(SORRY_AX in p.read_bytes() for p in (lib / f).parent.glob(pathlib.Path(f).stem + ".olean*"))]
    bad, summary = judge(pathlib.Path(argv[0]).read_text(encoding="utf-8", errors="replace"), tracked, built, sorry=sorry)
    print("\n".join("PROBLEM  " + b for b in bad))
    print(("FAILED: %d problem(s); " % len(bad) if bad else "PASSED: ") + summary)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
