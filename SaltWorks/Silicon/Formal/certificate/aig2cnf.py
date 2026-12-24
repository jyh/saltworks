"""aig2cnf.py IN.aig OUT.cnf : the clauses that say "some output of this AIG is 1".

IN is a binary AIGER file with no latch. Wire v of the AIG is DIMACS variable v+1; wire 0 is the constant 0.
Three clauses for each AND, one unit for the constant, one clause for the outputs. Unsatisfiable means that every output is 0
at every input. rc 2: not such a file."""
import sys


def read(b):
    """(M, I, outputs, ands) of a binary AIGER file; ands is a list of (lhs, rhs0, rhs1) literals."""
    end = b.index(b"\n")
    head = b[:end].split()
    if head[0] != b"aig" or len(head) != 6:
        raise ValueError("not a binary AIGER file of the first format")
    m, i, l, o, a = map(int, head[1:])
    if l or m != i + a or not o:
        raise ValueError(f"latches {l}, M {m}, I {i}, A {a}, O {o}: not a combinational miter")
    p, outs = end + 1, []
    for _ in range(o):
        e = b.index(b"\n", p)
        outs.append(int(b[p:e]))
        p = e + 1

    def delta():
        nonlocal p
        x = s = 0
        while True:
            c = b[p]
            p += 1
            x |= (c & 127) << s
            s += 7
            if c < 128:
                return x
    ands = []
    for k in range(a):
        lhs = 2 * (i + k + 1)
        r0 = lhs - delta()
        r1 = r0 - delta()
        if not lhs > r0 >= r1 >= 0:
            raise ValueError(f"gate {lhs}: its inputs are not below it")
        ands.append((lhs, r0, r1))
    if p < len(b) and b[p:p + 1] not in (b"c", b"i", b"o"):
        raise ValueError("something else stands where the gates should end")
    if max(outs) > 2 * m + 1:
        raise ValueError("an output is no literal of the file")
    return m, i, outs, ands


def clauses(outs, ands):
    def lit(x):
        v = (x >> 1) + 1
        return -v if x & 1 else v
    yield [-1]
    for lhs, r0, r1 in ands:
        a, b, c = lit(lhs), lit(r0), lit(r1)
        yield [-a, b]
        yield [-a, c]
        yield [a, -b, -c]
    yield [lit(x) for x in outs]


if __name__ == "__main__":
    try:
        m, i, outs, ands = read(open(sys.argv[1], "rb").read())
    except (ValueError, IndexError, OSError) as e:
        print("aig2cnf:", e, file=sys.stderr)
        sys.exit(2)
    cs = list(clauses(outs, ands))
    with open(sys.argv[2], "w") as f:
        f.write(f"p cnf {m + 1} {len(cs)}\n")
        f.writelines(" ".join(map(str, c)) + " 0\n" for c in cs)
    print(f"{len(ands)} gates, {i} inputs, {len(outs)} output(s): {m + 1} variables, {len(cs)} clauses")
