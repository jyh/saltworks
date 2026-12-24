#!/usr/bin/env python3
"""Read the log of a full `lake build` and the compiled files beside it, and say whether the build shows what the README says.

  python3 scripts/check_lean_build.py LOG       from the repository's root, after `lake build 2>&1 | tee LOG`
  python3 scripts/check_lean_build.py --self-test
  python3 scripts/check_lean_build.py --kernel  after `lake build`: sends every compiled declaration through Lean's kernel again
  python3 scripts/check_lean_build.py --self-test-walk       plants faults in small modules and asks for each; needs `lean`, not mathlib
  python3 scripts/check_lean_build.py --self-test-kernel     the same for --kernel

It fails (rc 1) on any of these, and names each:
  - the log has no `Build completed successfully` line;
  - the log says that a declaration uses `sorry`;
  - a compiled file refers to `sorryAx`, the axiom behind `sorry`, whether or not the log says so (a file can silence that warning), and
    is not on the ON_PURPOSE list below; or a file on that list does not, so that the list also shows that this search still finds one;
  - an audited declaration depends on an axiom other than propext, Classical.choice and Quot.sound, or on more than those three;
  - the log has a line about axioms that this script could not read;
  - the log holds no audited declaration at all (a check of nothing is not a pass);
  - a tracked `.lean` file has no compiled file and is not on the NOT_BUILT list below, or that list names a file that is not tracked;
  - a declaration of a compiled file, audited or not, rests on an axiom other than those three, or is such an axiom itself, and is not the
    one that ON_PURPOSE names; or that one does not, so that each run shows that the walk still finds one. scripts/axiom_walk.lean asks
    Lean for these: it goes from every constant in the compiled files through all that it uses;
  - that walk did not end, or did not see every compiled file.

All of that believes the compiled files. A module can tell Lean not to check a proof (`debug.skipKernelTC`, or a program that adds a
declaration past the kernel), and Lean then compiles it without a word. --kernel is for that: `leanchecker`, which comes with Lean, gives
each module's declarations to the kernel again, on top of what the module imports. It fails if the kernel refuses one, or if it did not
come to every compiled file. It passes over `unsafe` and `partial` declarations, which the kernel lets no checked declaration use.
(From Lean v4.38 `leanchecker` reads an export and no compiled file, so --kernel is red there; `lake check` is what comes in its place.)

What it does not see: an `example` that uses `sorry` with its warning silenced (Lean stores no example); a fault in mathlib's compiled files
or in Lean's own, which are believed. It does not judge what a statement means.
"""
import contextlib
import io
import json
import os
import pathlib
import re
import resource
import struct
import subprocess
import sys
import tempfile
import time
from unittest import mock

USUAL = {"propext", "Classical.choice", "Quot.sound"}
# Scripts and a census that are run by name; `lake build` does not reach them, and no module imports them.
NOT_BUILT = {
    "SaltWorks/Silicon/Formal/certificate/Miter.lean",
    "SaltWorks/Silicon/Formal/host_link/emit.lean",
    "SaltWorks/Silicon/Formal/host_link/rules.lean",
    "SaltWorks/Silicon/Formal/refine_link/emit.lean",
    "SaltWorks/Silicon/Formal/refine_w2/vectors.lean",
    "docs/hdl-tools/reach_census.lean",
    "scripts/axiom_walk.lean",
}
WALK = "scripts/axiom_walk.lean"
# The audit command's own test holds a broken proof, to show that the audit refuses it: the file, the declaration and its axiom.
ON_PURPOSE = {"SaltWorks/Tactic/AuditAxioms.lean": {"brokenProof": "sorryAx"}}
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


def judge_walk(walk, built, on_purpose=ON_PURPOSE):
    """(problems, summary) for what scripts/axiom_walk.lean printed about the files in `built`."""
    bad = []
    if walk["modules"] != len(built):
        bad.append(f"the walk saw {walk['modules']} of {len(built)} compiled files")
    if not walk["constants"]:
        bad.append("the walk found no constant in the compiled files: nothing was checked")
    if walk["missing"]:
        bad.append(f"the walk could not find {len(walk['missing'])} constant(s) that others use, first {walk['missing'][0]}")
    meant = {(axiom, name, f) for f, names in on_purpose.items() for name, axiom in names.items()}
    found = [(axiom, name, m.replace(".", "/") + ".lean") for axiom, resting in walk["axioms"].items() for name, m in resting]
    for axiom in walk["axioms"]:
        more = [f"{name} ({f})" for a, name, f in found if a == axiom and (a, name, f) not in meant]
        if more:
            bad.append(f"{len(more)} declaration(s) rest on {axiom}: {', '.join(more[:5])}{', ...' if len(more) > 5 else ''}")
    for axiom, name, f in sorted(meant - set(found)):
        bad.append(f"ON_PURPOSE names {name} of {f}, and the walk does not find it resting on {axiom}")
    return bad, f"{walk['constants']} constants in them, {walk['walked']} walked with those that they use"


def run_walk(files, lean=("lake", "env", "lean"), env=None):
    """What the walk of `files` printed, or None (its own words are then on the screen)."""
    start = time.time()
    run = subprocess.run([*lean, "--run", WALK, *files], capture_output=True, text=True, env=env)
    peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / (2**20 if sys.platform == "darwin" else 2**10)
    print(f"the walk: rc {run.returncode}, {time.time() - start:.0f} s, at most {peak:.0f} MB resident, compiled files that it maps included")
    try:
        return json.loads(run.stdout) if run.returncode == 0 else print(run.stdout + run.stderr)
    except ValueError:
        return print(run.stdout + run.stderr)


def judge_kernel(rc, said, built):
    """Problems in what `leanchecker -v` printed: it names each module as it comes to it, and ends with rc 0 if the kernel took them all."""
    # a program that a signal ended has the rc -N here, and 128 + N when `lake env` started it
    signal = -rc if rc < 0 else rc - 128 if 128 < rc <= 192 else 0
    bad = [f"signal {signal} ended the second reading (9 is a kill, as at the limit of memory); the last names that it printed can be lost"] if signal else []
    bad += [f"the kernel did not take every declaration again (rc {rc}): see above"] if rc and not signal else []
    seen = {m.replace(".", "/") + ".lean" for m in re.findall(r"^replaying (\S+)$", said, re.M)}
    left = sorted(set(built) - seen)
    if left:
        bad.append(f"{len(left)} of {len(built)} compiled files were not checked again, first {left[0]}")
    if not built:
        bad.append("there is no compiled file: nothing was checked")
    return bad


def run_kernel(files, lake=("lake", "env"), env=None):
    """Problems found when the kernel reads `files` again. leanchecker takes a name and all the names below it, so it is given the roots."""
    start = time.time()
    roots = sorted({f.removesuffix(".lean").split("/")[0] for f in files})
    run = subprocess.run([*lake, "leanchecker", "-v", *roots], capture_output=True, text=True, env=env)
    peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / (2**20 if sys.platform == "darwin" else 2**10)
    print(f"the kernel again, on {len(files)} files: rc {run.returncode}, {time.time() - start:.0f} s, at most {peak:.0f} MB resident")
    if run.returncode:
        # the names of the module and of the declaration come first, before types that can be long
        words, named = run.stderr, re.findall(r"^replaying (\S+)$", run.stdout, re.M)
        print(words if len(words) <= 6000 else f"{words[:3000]}\n[... {len(words) - 6000} characters ...]\n{words[-3000:]}")
        print(f"the last module that it named: {named[-1] if named else 'none'}")
    return judge_kernel(run.returncode, run.stdout, files)


# Small modules, each with one fault that no audit line names, and one without. Twin1 and Twin2 hold the same two statements, and each
# proves one of them: Lean's import keeps one proof of each and says nothing.
PLANTS = {
    "Clean": "theorem clean (p : Prop) : p ∨ ¬p := Classical.em p\npartial def loop (n : Nat) : Nat := loop (n + 1)\n"
             "unsafe def wild (n : Nat) : Nat := wild (n + 1)\ninductive Tree | leaf | node (l r : Tree)\n"
             "def half (n : Nat) : Nat := if _ : n = 0 then 0 else half (n / 2)\ntermination_by n\ndecreasing_by omega\n"
             "theorem half_zero : half 0 = 0 := by unfold half; rfl\n",
    "Native": "theorem native : (10 : Nat) < 20 := by native_decide\n",
    "Axiom": "axiom bad : (1 : Nat) = 2\n",
    "Uses": "import Axiom\ndef inValue : Nat := (fun _ : (1 : Nat) = 2 => 0) bad\ntheorem inType : inValue = inValue := rfl\ntheorem inProof : (1 : Nat) = 2 := bad\n"
            "inductive InConstructor | mk (h : inValue = 0)\ntheorem sound : (1 : Nat) = 1 := rfl\n",
    "Quiet": "set_option warn.sorry false in\ntheorem quiet : (1 : Nat) = 2 := sorry\n",
    "Twin1": "theorem twinA : (1 : Nat) = 1 := rfl\nset_option warn.sorry false in\ntheorem twinB : (2 : Nat) = 2 := sorry\n",
    "Twin2": "set_option warn.sorry false in\ntheorem twinA : (1 : Nat) = 1 := sorry\ntheorem twinB : (2 : Nat) = 2 := rfl\n",
    # Lean's module system keeps a proof, and a theorem without `public`, in a part of the compiled file that an import can leave out
    "Parts": "module\nset_option warn.sorry false in\ntheorem kept : (1 : Nat) = 2 := sorry\npublic theorem parts : (1 : Nat) = 2 := kept\n",
}
PLANTED = {
    "Native": {"native"}, "Axiom": {"bad"}, "Uses": {"inValue", "inType", "inProof", "InConstructor"}, "Quiet": {"quiet"},
    "Twin1": {"twinA", "twinB"}, "Twin2": {"twinA", "twinB"}, "Parts": {"kept", "parts"},
}


def self_test_walk():
    with tempfile.TemporaryDirectory() as tmp:
        d = pathlib.Path(tmp).resolve()
        env = {**os.environ, "LEAN_PATH": str(d)}
        for name, text in PLANTS.items():
            src = d / f"{name}.lean"
            src.write_text(text, encoding="utf-8")
            subprocess.run(["lean", f"--root={d}", "-o", src.with_suffix(".olean"), "-i", src.with_suffix(".ilean"), src], env=env, check=True)
        walk = run_walk([name + ".lean" for name in PLANTS], ("lean",), env)
    if walk is None:
        return 1
    # by module; a theorem that its module does not export is stored under a longer name; any other name with a dot is one that Lean made
    # beside a declaration (an inductive's recursor, the axiom of `native_decide`)
    resting = [(re.sub(r"^_private\..*?\.0\.", "", name), module) for found in walk["axioms"].values() for name, module in found]
    found = {m: {name for name, module in resting if module == m and "." not in name} for _, m in resting}
    red = 0
    for name in PLANTS:
        ok = found.get(name) == PLANTED.get(name)
        red += not ok
        print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f": found {found.get(name)}, planted {PLANTED.get(name)}"))
    bad, summary = judge_walk(walk, [name + ".lean" for name in PLANTS], {"Quiet.lean": {"quiet": "sorryAx"}})
    ok = len(bad) == 3 and not any("quiet" in b for b in bad)
    print(("ok    " if ok else "FAIL  ") + "the three axioms are three problems, without the one on the list" + ("" if ok else f": {bad}"))
    print(f"check_lean_build self-test of the walk: {len(PLANTS) + 1 - red - (not ok)} of {len(PLANTS) + 1}; {summary}")
    return 1 if red or not ok else 0


# Proofs of False that the kernel never saw. Lean compiles each of these modules without a word.
FORGE = "import Lean\nopen Lean\nset_option debug.skipKernelTC true in\nrun_cmd Elab.Command.liftCoreM <| addDecl <| "
FALSE = "{ name := `%s, levelParams := [], type := mkConst ``False, value := mkConst %s"
FORGED = {
    "Honest": ("theorem honest : 2 ^ 10 = 1024 := by decide\n" + PLANTS["Clean"], None),
    "Below/Its/Forged": (FORGE + ".thmDecl " + FALSE % ("forged", "``True.intro") + " }\n", "declaration type mismatch, 'forged' has type"),
    # in Lean's module system a proof is stored in a part of its own
    "ForgedParts": ("module\npublic import Lean\npublic meta import Lean\npublic section\n" + FORGE.removeprefix("import Lean\n") + ".thmDecl "
                    + FALSE % ("forgedParts", "``True.intro") + " }\n", "declaration type mismatch, 'forgedParts' has type"),
    # passed over by itself; a theorem that uses it is refused
    "Partial": (FORGE + ".defnDecl " + FALSE % ("loose", "``True.intro") + ", hints := .opaque, safety := .partial }\n", None),
    "UsesPartial": ("import Partial\n" + FORGE + ".thmDecl " + FALSE % ("usesLoose", "`loose") + " }\n", "must not contain partial declaration 'loose'"),
}


def self_test_kernel():
    red = 0
    with tempfile.TemporaryDirectory() as tmp:
        d = pathlib.Path(tmp).resolve()
        env = {**os.environ, "LEAN_PATH": str(d)}
        for name, (text, want) in FORGED.items():
            src = d / f"{name}.lean"
            src.parent.mkdir(parents=True, exist_ok=True)
            src.write_text(text, encoding="utf-8")
            subprocess.run(["lean", f"--root={d}", "-o", src.with_suffix(".olean"), "-i", src.with_suffix(".ilean"), src], env=env, check=True)
            words = io.StringIO()
            with contextlib.redirect_stdout(words):
                bad = run_kernel([f"{name}.lean"], (), env)
            ok = not bad if want is None else len(bad) == 1 and "did not take" in bad[0] and want in " ".join(words.getvalue().split())
            red += not ok
            print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f": {bad}\n{words.getvalue()}"))
    print(f"check_lean_build self-test of the kernel's second reading: {len(FORGED) - red} of {len(FORGED)}")
    return 1 if red else 0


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
    walk, listed = {"modules": 2, "constants": 9, "walked": 20, "missing": [], "axioms": {"sorryAx": [["b", "D.B"]]}}, {"D/B.lean": {"b": "sorryAx"}}
    for title, change, want in (
        ("a walk that finds the one on the list", {}, None),
        ("a module that the walk did not see", {"modules": 1}, "saw 1 of 2 compiled files"),
        ("a walk of nothing", {"constants": 0}, "nothing was checked"),
        ("a constant that is not there", {"missing": ["x"]}, "could not find 1 constant(s) that others use, first x"),
        ("a second sorry in the file on the list", {"axioms": {"sorryAx": [["b", "D.B"], ["c", "D.B"]]}}, "1 declaration(s) rest on sorryAx: c (D/B.lean)"),
        ("another axiom behind the one on the list", {"axioms": {"sorryAx": [["b", "D.B"]], "y": [["b", "D.B"]]}}, "rest on y: b (D/B.lean)"),
        ("the same name in another file", {"axioms": {"sorryAx": [["b", "D.B"], ["b", "A"]]}}, "1 declaration(s) rest on sorryAx: b (A.lean)"),
        ("a list entry that the walk does not find", {"axioms": {}}, "ON_PURPOSE names b of D/B.lean"),
        ("many at once are cut", {"axioms": {"sorryAx": [["b", "D.B"]] + [[f"c{i}", "A"] for i in range(9)]}}, "9 declaration(s) rest on sorryAx: c0 (A.lean), "),
    ):
        bad, _ = judge_walk({**walk, **change}, files, listed)
        ok = not bad if want is None else len(bad) == 1 and want in bad[0] and len(bad[0]) < 120
        red += not ok
        arms.append(title)
        print(("ok    " if ok else "FAIL  ") + title + ("" if ok else f": {bad}"))
    both = "replaying A\nreplaying D.B\n"
    for title, rc, said, compiled, want in (
        ("the kernel took both files", 0, both, ["A.lean", "D/B.lean"], None),
        ("the kernel refused one", 1, both, ["A.lean", "D/B.lean"], "did not take every declaration again (rc 1)"),
        ("the kernel did not come to one", 0, "replaying A\n", ["A.lean", "D/B.lean"], "1 of 2 compiled files were not checked again, first D/B.lean"),
        ("the kernel had no file", 0, "", [], "nothing was checked"),
    ):
        bad = judge_kernel(rc, said, compiled)
        ok = not bad if want is None else len(bad) == 1 and want in bad[0]
        red += not ok
        arms.append(title)
        print(("ok    " if ok else "FAIL  ") + title + ("" if ok else f": {bad}"))
    # main itself, with a leanchecker that says what it is told to: names of modules only with -v, and only for the roots that it was given
    names, refused = "leanchecker found a problem in D.B\nwhile replaying declaration 'D.b'\n", "the kernel did not take every declaration again (rc 1)"
    for title, rc, words, want, wants in (
        ("--kernel ends red on a refusal, and shows its first words", 1, names + "a long type " * 999 + "\nthe last word\n", 1,
         ("PROBLEM  " + refused, *names.split("\n"), "the last word\n", "the last module that it named: D.B\n")),
        ("--kernel ends red when it is killed, and says so", -9, "", 1, ("PROBLEM  signal 9 ended", "the last module that it named: D.B\n")),
        ("the same under `lake env`, which gives 137", 137, "", 1, ("PROBLEM  signal 9 ended", "the last module that it named: D.B\n")),
        ("--kernel ends green when the kernel took both", 0, "", 0, ("PASSED: the kernel took every declaration of 2 compiled files",)),
    ):
        def run(command, **_):
            if command[0] == "git":
                return subprocess.CompletedProcess(command, 0, "A.lean\nD/B.lean\n", "")
            named = "".join(f"replaying {m}\n" for m in ("A", "D.B") if m.split(".")[0] in command) if "-v" in command else ""
            return subprocess.CompletedProcess(command, rc, named, words)
        shown = io.StringIO()
        with mock.patch.object(subprocess, "run", run), mock.patch.object(pathlib.Path, "is_file", lambda _: True), contextlib.redirect_stdout(shown):
            got = main(["--kernel"])
        ok = got == want and all(w in shown.getvalue() for w in wants) and (want == 0 or rc == 1 or refused[:30] not in shown.getvalue())
        red += not ok
        arms.append(title)
        print(("ok    " if ok else "FAIL  ") + title + ("" if ok else f": rc {got}, {shown.getvalue()[:300]}"))
    print(f"check_lean_build self-test: {len(arms) - red} of {len(arms)}")
    return 1 if red else 0


def main(argv):
    if argv == ["--self-test"]:
        return self_test()
    if argv == ["--self-test-walk"]:
        return self_test_walk()
    if argv == ["--self-test-kernel"]:
        return self_test_kernel()
    if argv != ["--kernel"] and (len(argv) != 1 or argv[0].startswith("-")):
        print(__doc__)
        return 2
    tracked = subprocess.run(["git", "ls-files", "*.lean"], capture_output=True, text=True, check=True).stdout.split("\n")[:-1]
    lib = pathlib.Path(".lake/build/lib/lean")
    built = [f for f in tracked if (lib / f).with_suffix(".olean").is_file()]
    if argv == ["--kernel"]:
        bad = run_kernel(built)
        print("\n".join("PROBLEM  " + b for b in bad) or f"PASSED: the kernel took every declaration of {len(built)} compiled files again")
        return 1 if bad else 0
    # a file of Lean's module system has parts beside its .olean (.olean.private): read them too
    sorry = [f for f in built if any(SORRY_AX in p.read_bytes() for p in (lib / f).parent.glob(pathlib.Path(f).stem + ".olean*"))]
    bad, summary = judge(pathlib.Path(argv[0]).read_text(encoding="utf-8", errors="replace"), tracked, built, sorry=sorry)
    walk = run_walk(built)
    more, walked = judge_walk(walk, built) if walk else (["the walk for axioms did not end: see above"], "no axiom walk")
    bad, summary = bad + more, f"{summary}, {walked}"
    print("\n".join("PROBLEM  " + b for b in bad))
    print(("FAILED: %d problem(s); " % len(bad) if bad else "PASSED: ") + summary)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
