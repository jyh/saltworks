#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Jason Hickey
# SPDX-License-Identifier: Apache-2.0
"""EXPAND against the proved cell models: one truth table for each row.

`import_netlist.py` makes every imported netlist from its own table, `EXPAND`: a
small gate program for each sky130 cell. `SaltWorks/Silicon/Cells/Sky130.lean`
models the same cells as Lean functions and proves each model equal to the cell's
Liberty formula. They are two encodings of one cell. This script compares them: it
runs every row of `EXPAND` beside the Lean definition of the same cell, on every
input. It needs no Lean and takes a second. `Cells/ExpandRows.lean`, written by
`expand_lean.py`, states the same in Lean, for the gates that the importer writes.

    python3 expand_vs_sky130.py              compare; exit 1 on any difference
    python3 expand_vs_sky130.py --self-test  plant five faults; each must be refused

It REFUSES (exit 1), and does not skip: a row that computes another function, a row
with no model of its name, a definition that it cannot read, a row that reads a pin
which its model does not have, and a model with no `_liberty` theorem.

What it does not see:
  * the NAME of an output pin (a Lean model has none). `readback.py` reads that from
    Liberty, on the netlist that is imported.
  * whether a `_liberty` theorem says what its name says: Lean checks the proof, and
    a reader the statement.
  * the flops (`SEQ_MODELS`).
  * that the importer writes a gate `and` where the row says `and`. The meaning of
    the seven operations is written below a second time.
This is a comparison by a program, not a proof.
"""
import ast
import itertools
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TABLE = os.path.join(HERE, "import_netlist.py")
MODELS = os.path.join(HERE, "..", "Cells", "Sky130.lean")

OPS = {
    "not": lambda a, b: not a,
    "buf": lambda a, b: a,
    "and": lambda a, b: a and b,
    "or": lambda a, b: a or b,
    "xor": lambda a, b: a != b,
}


class Unreadable(Exception):
    pass


# ── the Lean side: Bool terms of  ! && || == != if-then-else ( ) true false name
TOKEN = re.compile(r"\s*(&&|\|\||==|!=|!|\(|\)|[A-Za-z_][A-Za-z_0-9]*)")


def parse(text, args):
    toks, i = [], 0
    while text[i:].strip():
        m = TOKEN.match(text, i)
        if not m:
            raise Unreadable(f"cannot read {text[i:i + 30]!r}")
        toks.append(m[1])
        i = m.end()
    pos = 0

    def peek():
        return toks[pos] if pos < len(toks) else None

    def take(want=None):
        nonlocal pos
        t = peek()
        if t is None or (want is not None and t != want):
            raise Unreadable(f"expected {want or 'a term'}, found {t!r}")
        pos += 1
        return t

    def term():
        if peek() == "if":
            take()
            c = term()
            take("then")
            a = term()
            take("else")
            b = term()
            return lambda e: a(e) if c(e) else b(e)
        return binary(0)

    # loosest first, as in Lean: || (30), && (35), then == and != (50)
    LEVELS = ({"||": lambda x, y: x or y}, {"&&": lambda x, y: x and y},
              {"==": lambda x, y: x == y, "!=": lambda x, y: x != y})

    def binary(k):
        if k == len(LEVELS):
            return unary()
        left = binary(k + 1)
        while peek() in LEVELS[k]:
            f = LEVELS[k][take()]
            right = binary(k + 1)
            left = (lambda f, l, r: lambda e: f(l(e), r(e)))(f, left, right)
        return left

    def unary():
        t = take()
        if t == "!":
            a = binary(2)  # Lean's `!` takes a term of level 40: `!a == b` is `!(a == b)`
            return lambda e: not a(e)
        if t == "(":
            a = term()
            take(")")
            return a
        if t in ("true", "false"):
            return lambda e: t == "true"
        if t in args:
            return lambda e: e[t]
        raise Unreadable(f"unknown name {t!r}")

    f = term()
    if pos != len(toks):
        raise Unreadable(f"text left over at {toks[pos]!r}")
    return f


def models(text):
    """-> {name: (args, function or Unreadable)}, and the names with a theorem."""
    out = {}
    code = re.sub(r"/-.*?-/", "", text, flags=re.S)
    code = re.sub(r"--[^\n]*", "", code)
    heads = list(re.finditer(r"^(def|theorem|end|namespace|#\w+|open)\b", code, re.M))
    for k, h in enumerate(heads):
        if h[1] != "def":
            continue
        body = code[h.start():heads[k + 1].start() if k + 1 < len(heads) else len(code)]
        m = re.match(r"def\s+(\w+)((?:\s*\([\w\s]+:\s*Bool\s*\))*)\s*:\s*Bool\s*:=(.*)", body, re.S)
        if not m:
            out[body.split()[1]] = ([], Unreadable("a definition of another form"))
            continue
        args = [a for g in re.findall(r"\(([\w\s]+):", m[2]) for a in g.split()]
        try:
            out[m[1]] = (args, parse(m[3], args))
        except Unreadable as e:
            out[m[1]] = (args, e)
    return out, set(re.findall(r"^theorem\s+(\w+)_liberty\b", code, re.M))


# ── the importer's side ────────────────────────────────────────────────────────
def table(text):
    for n in ast.parse(text).body:
        if isinstance(n, ast.Assign) and getattr(n.targets[0], "id", None) == "EXPAND":
            keys = [ast.literal_eval(k) for k in n.value.keys]
            dup = sorted({k for k in keys if keys.count(k) > 1})
            return ast.literal_eval(n.value), dup
    raise SystemExit("expand_vs_sky130: no EXPAND table in import_netlist.py")


def base(cell):
    return re.sub(r"_\d+$", "", cell)


def run(ops, env):
    w = dict(env)
    for name, op, a, b in ops:
        w[name] = a if op == "const" else OPS[op](w[a], w[b] if b is not None else None)
    return w


def compare(table_text, models_text):
    """-> (faults, rows compared, models)."""
    rows, dup = table(table_text)
    defs, proved = models(models_text)
    faults = [f"{c}: the table has this row twice, and the second one wins" for c in dup]
    faults += [f"model {d}: {f[1]}" for d, f in defs.items() if isinstance(f[1], Unreadable)]
    faults += [f"model {d}: no theorem {d}_liberty" for d in defs if d not in proved]
    done = 0
    for cell, (ops, outs) in rows.items():
        outs = outs if isinstance(outs, list) else [outs]
        many = len(outs) > 1
        for pin, wire in outs:
            # the importer resolves a cell by its exact name, else without its drive
            # strength; so a row must agree with EVERY model of its base name
            want = f"{base(cell)}_{pin}" if many else None
            mine = [d for d in defs if (d == want if many else base(d) == base(cell))]
            if not mine:
                faults.append(f"{cell}: no model of this name in Sky130.lean")
            for d in mine:
                args, f = defs[d]
                if isinstance(f, Unreadable):
                    continue  # already a fault above
                made = {o[0] for o in ops}
                used = {x for o in ops if o[1] != "const" for x in o[2:] if x is not None}
                extra = sorted(used - made - set(args))
                if extra:
                    faults.append(f"{cell}: reads {extra}, which {d} does not have")
                    continue
                bad = [v for v in itertools.product((False, True), repeat=len(args))
                       if run(ops, dict(zip(args, v)))[wire] != f(dict(zip(args, v)))]
                if bad:
                    faults.append(f"{cell}: differs from {d} on {len(bad)} of "
                                  f"{2 ** len(args)} inputs, first {dict(zip(args, bad[0]))}")
        done += 1
    return faults, done, len(defs)


def read(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def self_test():
    t, m = read(TABLE), read(MODELS)

    def swap(s, a, b):
        assert s.count(a) == 1, (s.count(a), a)
        return s.replace(a, b)

    row = '"and2_0":              ([("t", "and", "A", "B")], ("X", "t")),'
    model = "def and2_0 (A B : Bool) : Bool := A && B"
    plants = [
        ("a wrong row", swap(t, row, row.replace('"and"', '"or"')), m,
         "and2_0: differs from and2_0"),
        ("a row with no model", swap(t, row, row + '\n    "zz9_1": ([("t", "buf", "A", None)], ("X", "t")),'), m,
         "zz9_1: no model of this name"),
        ("a definition that cannot be read", t, swap(m, model, model.replace("A && B", "Nat.land A B")),
         "model and2_0: cannot read"),
        ("a pin that the model does not have", swap(t, row, row.replace('"B"', '"C"')), m,
         "and2_0: reads ['C'], which and2_0 does not have"),
        ("a model with no theorem", t, swap(m, "theorem and2_0_liberty", "theorem and2_0_librty"),
         "model and2_0: no theorem and2_0_liberty"),
    ]
    clean, _, _ = compare(t, m)
    ok = True
    for what, tt, mm, want in plants:
        new = [f for f in compare(tt, mm)[0] if f not in clean]
        hit = any(want in f for f in new)
        ok &= hit
        print(f"  {'caught' if hit else 'MISSED'}  {what}: {new[:1]}")
    print(f"expand_vs_sky130 --self-test: {'OK' if ok else 'FAIL'}, {len(plants)} plants")
    return 0 if ok else 1


def main():
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    if sys.argv[1:]:
        print(__doc__)
        return 2
    faults, rows, defs = compare(read(TABLE), read(MODELS))
    for f in faults:
        print(f"  FAULT  {f}")
    print(f"expand_vs_sky130: {'FAIL' if faults else 'OK'}: {rows} rows of EXPAND beside "
          f"{defs} models of Sky130.lean, every input of each; {len(faults)} fault(s)")
    return 1 if faults or not rows else 0


if __name__ == "__main__":
    sys.exit(main())
