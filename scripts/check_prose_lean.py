#!/usr/bin/env python3
"""check_prose_lean.py -- a public prose claim about a machine-checked result names its Lean statement
and carries a non-author's read of the sentence against that statement.

Council 2026-10-20, ruling 1(b) (objective O88), the Captain's "accept rec": no prose claim about a
machine-checked result goes public unless it NAMES THE LEAN STATEMENT IT PARAPHRASES and a NON-AUTHOR
HAS READ THE SENTENCE AGAINST THAT STATEMENT. Built beside check_verification_claims.py (desk AAN),
whose helpers it imports; AAN reads READMEs and abstracts and accepts any cited check, and says in its
own limits that it never asks whether the cited statement is the one the sentence paraphrases.

THE RECORD  .prose-lean-reads, one claim per line, TAB-separated:
    id  path  claim-sha12  lean-decl  stmt-sha12  author  reader  date
  claim-sha12 = sha256 of the whitespace-flattened sentence, first 12 hex.
  lean-decl   = <tracked .lean path>::<declaration name>  (unambiguous by construction), OR cite:<bibkey> for a sentence
                about ANOTHER system's result (O88 change 2): the key names exactly one entry across the tracked .bib files.
                OR result:<tracked .md path>#<anchor> for a sentence about OUR OWN result that has no Lean statement (a
                Verus run, a RESULT file's figure; O88 change 3): the anchor is one heading's md_slug in that file.
  stmt-sha12  = sha256 of the flattened declaration statement, first 12 hex: for a theorem or lemma from its
                keyword to the first ':=' or ' where'; for a def, abbrev, structure, class, inductive or instance
                THROUGH ITS BODY (the body cut, 2026-11-28). A docstring is not part of it. For cite:<bibkey>, sha256 of the flattened bib
                entry, so an edit to the entry stales the read. A cite record attests a read against the CITATION's
                entry, never the cited work, and never an x86lean statement. For result:, sha256 of the flattened
                section, from its heading to the next heading of the same or a higher level: an edit inside it stales
                the read, one outside it does not; it attests a read against the RECORD, never that the run was right.
  author, reader = names; date = YYYY-MM-DD.

THE BASELINE  .prose-lean-baseline, one accepted-debt claim per line: claim-sha12 TAB path TAB class.
  Hits that predate the gate (the 2026-10-19 census) are listed so the gate is green at birth and RED on
  the next new claim. A baseline line whose sentence no longer exists is STALE and refused: a correction
  shrinks the file and cannot be un-shrunk.

THE LEDGERS  .prose-lean-ledgers, one path prefix per line: working logs that are public in the repo.
  Their claim sentences are COUNTED beside the verdict and NOT gated. Lean docstrings are the same tier.

REFUSALS (each printed with its class):
  UNREAD           a claim sentence with no record and no baseline line
  NO-STATEMENT     a record whose lean-decl is not declared in a tracked .lean file
  STALE-STATEMENT  a record whose stmt-sha12 is no longer the declaration's text (the Lean moved)
  STALE-CLAIM      a record whose claim-sha12 matches no sentence in its path (the prose moved)
  SELF-READ        reader empty, or equal to author (case-insensitive)
  BAD-RECORD       a malformed line
  STALE-BASELINE   a baseline line whose sentence is gone

WHAT A CLAIM IS: a sentence in a carrier (tracked .tex body, README, and Markdown outside the ledger
prefixes) containing a claim word of check_verification_claims (verified, proved, proven,
machine-checked, kernel-checked; a denial passes) or one of the SHAPES below, read off paper's census of
the five Fulcrum overclaims (the 2026-10-19 public-surface census).

DECLARED LIMITS (printed beside every verdict):
  * the reader is a NAME. The gate checks it differs from the author and that the hashes of the sentence
    and of the statement are the ones read; it cannot check that anyone read;
  * it checks that a statement is NAMED and UNCHANGED since the read, never that it is the RIGHT one;
  * the shape lexicon is fixed and was read off the census it is calibrated on; a claim in other words
    is not seen; a sentence the splitter cuts differently hashes differently;
  * ledgers and Lean docstrings are counted, not gated;
  * "a machine-checked result" is not decidable from prose; carrier + shape is a proxy;
  * a TeX sentence's own \\src{...} tag and a glued alltt listing are NOT matched for claim words (they cite;
    the hash still includes them), but a \\section, \\paragraph or \\item glued to a sentence IS: its words count
    as the sentence's. Fixing that moves cut points, so hashes, and is not done here.

OVER-COVER (counted beside the verdict, never a finding): a record or baseline line whose sentence still EXISTS in
  its path but no longer claims. STALE-CLAIM and STALE-BASELINE look a hash up among ALL sentences, so a sentence
  that stops claiming (an edit, or a detection change such as the \\src strip) is over-cover, not "the prose moved".

Exit: 0 clean, 1 findings, 2 usage or a broken file.
Usage: check_prose_lean.py [--root DIR] [--verbose] [--list-claims] [--self-test]
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import contextlib
import tempfile

# A local `git replace` or .git/info/grafts shows another object, or other parents, than the public ones: no git call of this program looks at them.
os.environ.update(GIT_NO_REPLACE_OBJECTS="1", GIT_GRAFT_FILE=os.path.join(os.devnull, "none"))

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_verification_claims as aan  # noqa: E402

READS_FILE = ".prose-lean-reads"
BASELINE_FILE = ".prose-lean-baseline"
LEDGERS_FILE = ".prose-lean-ledgers"

# (class, name, regex). Read off the census; needs_word=True means the shape alone is not a claim.
SHAPES = [
    ("1", "log-chowla", re.compile(r"(?i)\b(?:log|logarithmic(?:ally)?)[- ](?:averaged[- ])?(?:two-point[- ])?chowla"), False),
    ("1", "door-only", re.compile(r"(?i)\bdoor-only\b"), False),
    ("2", "weakest", re.compile(r"(?i)\bweakest\b"), False),
    ("2", "proved-minimal", re.compile(r"(?i)\bproved minimal\b|\bminimal(?:ity)?\b[^.]{0,40}\b(?:hypothesis|fulcrum|engine)\b"), False),
    ("3", "strengthened", re.compile(r"(?i)\bstrengthened\b|\band effective\b"), False),
    ("4", "rate-census", re.compile(r"(?i)exchange[- ]rate|neutrality theorem|\bprices? every\b|parity-invariant cone|\bheadline theorems?\b"), False),
    ("5", "vmvt", re.compile(r"(?i)\bVinogradov\b"), True),
]
# ---- THE LEXICON EPOCH (desk O88, council 2026-10-22 items 3 and 5: R5 and R2, "yes adopt") --------------------------------
# The lexicon is VERSIONED. Epoch 1 is the 2026-10-20 gate (as the 10-21 splitter fix left it). Epoch 2 is R5:
#   R5a  theorem / proof / lemma are claim words in HEADLINE carriers (post-mortem section 4: blind catch 23 -> 30 of 40);
#   R5b  three shapes: main conjecture; never free / pays in / costs exactly; optimal / least / minimum ... hypothesis;
#   R5c  a RESULTS.md (the document that describes the corpus NOW) is a headline carrier.
# Epoch 3 is R2: Lean docstring claim sentences are GATED (they were counted), with today's baselined at birth.
# Epoch 4 is desk AEG G4: the docstring reader skips line comments, string literals and plain (nested) block comments, so a `/--` inside
#   one opens nothing (saltworks SaltWorks/HDL/C4.lean read a comment as a docstring opener and its docstring sentence moved: row re-keyed).
#   Epoch 4 adds no table: the lexicon at epoch 4 is epoch 3's; the epoch rises so the WIDENING arm can license the one re-keyed row.
# WHY A NUMBER: a widening makes every sentence the OLD lexicon missed a new accepted-debt row, and the ratchet refuses any added
# baseline row. The WIDENING arm of the ratchet (below) licenses such a row only if this epoch is HIGHER than the pull request's
# base, the sentence EXISTS at the same path in the BASE tree, and the BASE lexicon (this table, one epoch down) did not see it.
# ONE CONSEQUENCE, declared: a later epoch must keep every earlier epoch defined here, or the arm cannot evaluate its base.
LEXICON_EPOCH = 4
SHAPES_E2 = SHAPES + [
    ("5", "main-conjecture", re.compile(r"(?i)\bmain[- ]conjecture\b"), False),
    ("4", "never-free", re.compile(r"(?i)\bnever free\b|\bpays? in\b|\bmust pay in\b|\bcosts? exactly\b"), False),
    ("2", "optimal-hypothesis", re.compile(r"(?i)\b(?:optimal|least|minimum|smallest)\b[^.]{0,40}\bhypothes[ie]s\b"), False),
]
EPOCH_SHAPES = {1: SHAPES, 2: SHAPES_E2, 3: SHAPES_E2, 4: SHAPES_E2}
SHAPES_DECLARED = ("log-Chowla, door-only, weakest, proved-minimal / minimal+hypothesis, strengthened / "
                   "'and effective', exchange-rate / neutrality theorem / prices every / parity-invariant cone / "
                   "headline theorem, Vinogradov (only beside an AAN claim word); from epoch 2 also main conjecture, never free / pays in / "
                   "costs exactly, optimal / least / minimum / smallest ... hypothesis")


def sha12(s):
    return hashlib.sha256(s.encode("utf-8")).hexdigest()[:12]


def flat(s):
    return " ".join(s.split())


def is_headline(rel, epoch=None):
    """A headline carrier: a paper (.tex) or a README (and, from epoch 2, a RESULTS.md). Elsewhere only a census SHAPE
    makes a claim -- a bare 'proved' in a working doc is the AAN arm's business (README/abstract) and would swamp this one."""
    ep = LEXICON_EPOCH if epoch is None else epoch
    base = os.path.basename(rel).lower()
    return rel.endswith(".tex") or base.startswith("readme") or (ep >= 2 and base == "results.md")


CODE_SPAN = re.compile(r"`[^`]*`")
# claim phrasings the first census did not need but the non-author read found passing the README carrier;
# a HEADLINE carrier only (in a working doc 'formalization' is a noun, not a claim)
EXTRA_WORDS = re.compile(r"(?i)\bsorry-free\b|\bformali[sz]\w*|\bmechanically[- ]checked\b|\bformally (?:established|verified)\b"
                         r"|\bcertified by the lean kernel\b")
# epoch 2 (R5a): the three nouns the post-mortem scored out of sample; 'prove(s)' was measured and adds nothing on the holdout
NOUN_WORDS = re.compile(r"(?i)\b(?:theorems?|proofs?|lemmas?)\b")
EXTRA_DECLARED = ("sorry-free, formaliz*, mechanically checked, formally established/verified, certified by the Lean kernel; "
                  "from epoch 2 also theorem / proof / lemma (headline carriers only)")


# THE SPLITTER (desk O88, 2026-10-21, paris's measurement on x86lean's paper): `aan.sentences` splits only where a
# sentence-ending [.!?] is DIRECTLY followed by whitespace and a capital, and two shapes this gate's own carriers
# write are not that. (1) A TeX source tag rides AFTER its sentence's period -- `claim. \src{docs/X.md 1b} Next
# sentence` -- and ends in `}`, so nothing splits after it: five sentences of a paper were ONE 1,983-character span
# hashed as a single claim. (2) A closing quote after the period, `validation''. Next`, `."`, `.)`: the char before
# the whitespace is the quote, not the period. The `\src{...}` tag stays with the sentence before it, as designed
# (a citation edit moves that sentence's hash, by intent); only the span BOUNDARY moves. LIMITS: a nested brace
# inside a \src tag, a next sentence opening with a macro, `$` or a digit, and an abbreviation inside a quote are
# NOT split here (the same class `aan.sentences` already declines).
_SRC_END = re.compile(r"(\\src\{[^{}]*\})\s+(?=[\"'*_`(\[A-Z])")
_QUOTE_END = re.compile(r"([.!?](?:''|[\"')\]])+)\s+(?=[\"'*_`(\[A-Z])")


def split_sentences(flat_text, legacy=False):
    """aan.sentences, then each span cut again after a \\src{...} tag and after a closing quote that follows a period.
    legacy=True is the splitter as it stood before this fix: the ratchet reads the BASE tree with it, so a baseline row
    keyed on an old fused span can be matched to its text."""
    if legacy:
        return aan.sentences(flat_text)
    out = []
    for frag in aan.sentences(flat_text):
        cuts = sorted({m.end(1) for rx in (_SRC_END, _QUOTE_END) for m in rx.finditer(frag)})
        last = 0
        for c in cuts:
            out.append(frag[last:c].strip())
            last = c
        out.append(frag[last:].strip())
    return [x for x in out if x]


_ALLTT = re.compile(r"\\begin\{alltt\}.*?(?:\\end\{alltt\}|\Z)", re.S)


def strip_citing(sn):
    """The sentence with its own \\src{...} tags (balanced braces) and any glued alltt block removed: the text that is
    MATCHED for claim words, never the text that is hashed. A source pointer and a listing cite; they never claim
    (the rule this file already applies to an inline code span). An unbalanced \\src{ runs to the end of the sentence."""
    out, i = [], 0
    while True:
        k = sn.find("\\src{", i)
        if k < 0:
            out.append(sn[i:])
            break
        out.append(sn[i:k])
        depth, j = 1, k + 5
        while j < len(sn) and depth:
            depth += {"{": 1, "}": -1}.get(sn[j], 0)
            j += 1
        i = j
    return _ALLTT.sub(" ", "".join(out))


def claim_sentences(prose, headline=True, legacy=False, epoch=None, docstring=False):
    """-> [(sentence, [shape names], [claim words])] for the claim sentences of a prose string.
    The sentence (and so its hash) KEEPS its inline code spans -- a span is the part that names the Lean, so a
    span edited after the read must move the hash. Detection runs on the span-stripped sentence: a span can
    cite, never claim. `epoch` picks the lexicon (default: this checker's). `docstring=True` is the Lean-docstring lexicon:
    the epoch-1 headline words plus the epoch's shapes, and NOT the theorem/proof/lemma nouns -- in a docstring 'theorem' names
    the thing being documented, and counting it would make every docstring a claim."""
    ep = LEXICON_EPOCH if epoch is None else epoch
    shapes_tbl = EPOCH_SHAPES[ep]
    out = []
    for sn in split_sentences(flat(prose), legacy):
        seen = flat(strip_citing(CODE_SPAN.sub(" ", sn)))
        words = [w for w, neg in aan.claim_hits(seen) if not neg]
        if headline:
            words += [m.group(0).lower() for m in EXTRA_WORDS.finditer(seen)]
            if ep >= 2 and not docstring:
                words += [m.group(0).lower() for m in NOUN_WORDS.finditer(seen)]
        shapes = [name for _, name, rx, needs in shapes_tbl if rx.search(seen) and (not needs or words)]
        if not headline:
            words = []
        if words or shapes:
            out.append((sn, shapes, words))
    return out


def tex_body(text):
    m = re.search(r"\\begin\{document\}(.*?)(?:\\end\{document\}|\Z)", text, re.S)
    body = m.group(1) if m else text
    return aan.strip_comments_tex(body)


def prose_of(rel, text):
    if rel.endswith(".tex"):
        return [tex_body(text)]
    out = []
    for _, b in aan.md_blocks(text):
        b = aan.strip_comments_md(b)
        rest = []
        for line in b.split("\n"):
            if line.lstrip().startswith("#"):
                out.append(line.lstrip("# \t"))      # a heading is its own sentence, not a prefix of the next
            else:
                rest.append(line)
        out.append("\n".join(rest))
    return out


def lean_docstrings(text):
    return re.findall(r"/-[-!](.*?)-/", text, re.S)


def lean_mask(text, strings=True):
    """Blank out Lean comments (nested /- -/ and --) and string literals, keeping every newline and offset,
    so a declaration is looked up in CODE and never in a comment or a string."""
    out, i, n, depth = [], 0, len(text), 0
    while i < n:
        two = text[i:i + 2]
        if depth:
            if two == "/-":
                depth += 1; out.append("  "); i += 2; continue
            if two == "-/":
                depth -= 1; out.append("  "); i += 2; continue
            out.append("\n" if text[i] == "\n" else " "); i += 1; continue
        if two == "/-":
            depth = 1; out.append("  "); i += 2; continue
        if two == "--":
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i)); i = j; continue
        if text[i] == "'" and re.match(r"'(?:\\.[^']*|[^\\'])'", text[i:i + 8]):
            m = re.match(r"'(?:\\.[^']*|[^\\'])'", text[i:i + 8])
            out.append(m.group(0)); i += len(m.group(0)); continue          # a char literal such as '"' opens no string
        if text[i] == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            j = min(j + 1, n)
            out.append("".join("\n" if c == "\n" else " " for c in text[i:j]) if strings else text[i:j]); i = j; continue
        out.append(text[i]); i += 1
    return "".join(out)


DECL_HEAD = re.compile(r"(?m)^[ \t]*(?:@\[[^\]]*\][ \t]*)*(?:private[ \t]+|protected[ \t]+|noncomputable[ \t]+)*"
                       r"(?:theorem|lemma|def|abbrev|structure|class|inductive|instance)[ \t]+([^\s(:{\[]+)")
NS_LINE = re.compile(r"(?m)^[ \t]*(namespace|section|mutual|end)\b[ \t]*([^\s]*)")


def lean_decls(code):
    """-> [(qualified_name, bare_name, start_offset)] from masked Lean code, tracking namespace/section/end."""
    events = [(m.start(), "ns", m) for m in NS_LINE.finditer(code)] + [(m.start(), "decl", m) for m in DECL_HEAD.finditer(code)]
    stack, out = [], []
    for _, kind, m in sorted(events, key=lambda e: e[0]):
        if kind == "ns":
            word, nm = m.group(1), m.group(2)
            if word == "end":
                if stack:
                    stack.pop()
            else:
                stack.append(nm if word == "namespace" else "")      # section and mutual: anonymous scopes
        else:
            bare = m.group(1)
            prefix = ".".join(x for x in stack if x)
            q = bare[len("_root_."):] if bare.startswith("_root_.") else (prefix + "." + bare if prefix else bare)
            out.append((q, bare, m.start()))
    return out


def stmt_end(code, start):
    """Offset of the first ':=' or 'where' at bracket depth 0 after start (a binder default is inside brackets)."""
    depth, i, n = 0, start, len(code)
    while i < n:
        c = code[i]
        if c in "([{\u27e8":
            depth += 1
        elif c in ")]}\u27e9":
            depth = max(0, depth - 1)
        elif depth == 0 and code.startswith(":=", i):
            return i
        elif depth == 0 and code.startswith("where", i) and not (code[i - 1:i].isalnum() or code[i + 5:i + 6].isalnum()):
            return i
        i += 1
    return min(n, start + 2000)


# ---- THE BODY CUT (desk O88, STATUS-paper row 265, 2026-11-28). A theorem's hash is its statement, cut at the first depth-0
# ':=' or 'where' (the proof is the kernel's business). A DEFINITION's meaning is its body, and the same cut hashed
# `def FulcrumQualityMin (C : ℝ) : Prop` and `structure ChowlaRegime` alone, so a recorded read of what a definition
# MEANS could never go stale (the mutant: Completion's body changed, its hash stayed 483380e43763). From this cut a
# def, abbrev, structure, class, inductive or instance hashes THROUGH ITS BODY: to the next declaration head, the next
# namespace/section/mutual/end line, or the next top-level command at column 0, whichever comes first, else the end of
# the file. Theorem and lemma hashes do not move (a self-test arm, and the migration's census over every record).
# NOT covered, declared: a theorem whose statement NAMES a definition (`core32bus_refinesE : RefinesE core32bus`) still
# hashes the name, not the definition's body; a read of such a theorem goes stale when the definition's own record does
# only if the definition has one.
BODY_KINDS = frozenset({"def", "abbrev", "structure", "class", "inductive", "instance"})
DECL_KIND = re.compile(r"(theorem|lemma|def|abbrev|structure|class|inductive|instance)[ \t]")
TOP_COMMAND = re.compile(r"(?m)^(?:#[A-Za-z_]+|example\b|open\b|set_option\b|attribute\b|variable\b|universe\b|"
                         r"noncomputable[ \t]+section\b|notation\b|infixl?r?\b|prefix\b|postfix\b|macro\b|macro_rules\b|"
                         r"syntax\b|elab\b|export\b|omit\b|include\b|deriving[ \t]+instance\b|initialize\b|@\[)")
# A column-0 `open … in` or `set_option … in` is a command modifier when what follows it is a declaration or another
# command, and a TERM inside the body otherwise (`def F : Nat :=` / `open Nat in` / `succ 1`): only the first ends a
# body (kent's read of 847d4175, LOW). The one-line form `open Nat in succ 1` is read the same way from the text after
# `in` on its own line: a declaration or command there makes it a modifier, anything else a term (kent's read of
# fce7762a, LOW).
IN_MODIFIER = re.compile(r"(?:open|set_option)\b[^\n]*?\bin\b[ \t]*([^\n]*)$")


def decl_kind(code, start):
    """-> the keyword of the declaration whose head starts at `start` ('def', 'theorem', ...), or None."""
    m = DECL_HEAD.match(code, start)
    if not m:
        return None
    kinds = DECL_KIND.findall(m.group(0))
    return kinds[-1] if kinds else None


def body_end(code, start):
    """Offset where the declaration whose head starts at `start` ends: the next declaration head, namespace/section/
    mutual/end line, or top-level command after its own head, else the end of the file."""
    m = DECL_HEAD.match(code, start)
    after = m.end() if m else start + 1
    ends = [len(code)]
    for rx in (DECL_HEAD, NS_LINE):
        nxt = rx.search(code, after)
        if nxt:
            ends.append(nxt.start())
    pos = after
    while True:
        nxt = TOP_COMMAND.search(code, pos)
        if not nxt or nxt.start() >= min(ends):
            break
        eol = code.find("\n", nxt.start())
        eol = len(code) if eol < 0 else eol
        mod = IN_MODIFIER.match(code, nxt.start(), eol)
        if mod:
            rest = mod.group(1).strip()
            if rest:                                            # the one-line form: what follows `in` decides
                term = not any(rx.match(rest) for rx in (DECL_HEAD, NS_LINE, TOP_COMMAND))
            else:
                nb = len(code) - len(code[eol:].lstrip())      # the next non-blank character after the modifier
                ls = code.rfind("\n", 0, nb) + 1                # its line's start, for the ^-anchored heads
                term = nb < len(code) and not any(rx.match(code, ls) for rx in (DECL_HEAD, NS_LINE, TOP_COMMAND))
            if term:
                pos = eol                                       # a term-level `open … in` inside the body
                continue
        ends.append(nxt.start())
        break
    return min(ends)


def decl_end(code, start):
    """The hashed span's end: through the body for BODY_KINDS, the statement cut (stmt_end) for everything else."""
    return body_end(code, start) if decl_kind(code, start) in BODY_KINDS else stmt_end(code, start)


# ---- THE DRIFT REPORT (the helm, 2026-11-28, STATUS-paper row 267): NOT A GATE. A theorem record hashes its statement,
# and a statement that NAMES an in-repo definition hashes the name, not the definition's body. Hashing named bodies into
# every theorem record would re-stale most of the ledger at each edit of a shared definition, so instead this report
# lists, beside the verdict, each theorem record whose statement names an in-repo definition whose body has changed
# since the commit that introduced the record's line. It never changes the verdict or the exit code.
_IDENT = re.compile(r"[^\W\d][\w'.]*")


def _git(root, *args):
    r = subprocess.run(["git", "-C", root, *args], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


_OPEN, _CLOSE = "([{⦃", ")]}⦄"
_QUANT = re.compile(r"∀ᶠ|∃ᶠ|∀|∃!?|(?<![\w'])fun(?![\w'])|λ|∑|∏|⋃|⋂")
_HEAD_RX = re.compile(r"\s*(?:@\[[^\]]*\]\s*)*(?:(?:private|protected|noncomputable)\s+)*(?:theorem|lemma)\s+\S+")


def _bound_names(stmt):
    """Names BOUND in a theorem statement: the signature's binder groups (before the statement's own top-level ':') and
    the variables after a quantifier (∀ ∃ ∀ᶠ ∃ᶠ fun λ ∑ ∏ ⋃ ⋂) up to its ',' '=>' ':' or `in`. A parenthesised `(e : T)` anywhere
    else is a type ascription, and its words are uses (kent's read of 46ae4bcd: the first rule dropped them)."""
    n, bound = len(stmt), set()

    def group(i):                                   # stmt[i] opens a group -> (its inside, the index after its closer)
        depth, j = 0, i
        while j < n:
            if stmt[j] in _OPEN:
                depth += 1
            elif stmt[j] in _CLOSE:
                depth -= 1
                if depth == 0:
                    return stmt[i + 1:j], j + 1
            j += 1
        return stmt[i + 1:], n

    def take(opener, inside):
        if ":" in inside:
            bound.update(_IDENT.findall(inside.split(":", 1)[0]))
        elif opener in "{⦃":                        # `{x}` and `⦃x⦄` bind with no type; `[Foo α]` binds nothing
            bound.update(_IDENT.findall(inside))

    def binders(i, quant):                          # read binder groups (and, after a quantifier, bare names) from i
        while i < n:
            while i < n and stmt[i].isspace():
                i += 1
            if i < n and stmt[i] in _OPEN:
                opener = stmt[i]
                inside, i = group(i)
                take(opener, inside)
            elif quant and i < n:
                m = _IDENT.match(stmt, i)
                if not m or m.group(0) == "in":     # `∀ᶠ m in F,` / `∑ x in s,`: what follows `in` is a USE (kent, 00da31d4)
                    return i
                bound.add(m.group(0))
                i = m.end()
            else:
                return i
        return i

    m = _HEAD_RX.match(stmt)
    binders(m.end() if m else 0, False)
    for q in _QUANT.finditer(stmt):
        binders(q.end(), True)
    return bound


def _named(stmt, own):
    """Bare identifiers a statement names, without its binders, its own name and names of one or two characters."""
    head = stmt.split(None, 2)
    body = head[2] if len(head) > 2 else ""
    bound = _bound_names(stmt)
    out = set()
    for t in _IDENT.findall(body):
        parts = [x for x in t.split(".") if x]
        if not parts or parts[0] in bound:
            continue
        # every component is a candidate: `Salt.X.f` names f, and `Dfilt.succ` (dot notation on a value) names Dfilt;
        # only a component that resolves to ONE in-repo definition is followed, so a namespace part costs nothing
        out.update(x for x in parts if len(x) > 2)
    return out - {own}


def _def_span(text, name):
    """-> sha12 of the flattened body-cut span of the single in-file definition with bare or qualified `name`, or None."""
    code, stmt_code = lean_mask(text), lean_mask(text, strings=False)
    hits = [d for d in lean_decls(code) if name in (d[0], d[1], d[1].split(".")[-1]) and decl_kind(code, d[2]) in BODY_KINDS]
    return sha12(flat(stmt_code[hits[0][2]:decl_end(code, hits[0][2])])) if len(hits) == 1 else None


def drift_report(root, limit=20):
    """-> printable lines. For each record on a theorem or lemma: the in-repo definitions its statement names (a bare name
    that resolves to exactly one definition across the tracked .lean files) whose body-cut hash at the commit that
    introduced the record's current line differs from the hash now."""
    if (_git(root, "rev-parse", "--is-shallow-repository") or "").strip() == "true":
        return ["  DRIFT REPORT (not a gate): UNMEASURED: a shallow clone holds no minting history (CI needs fetch-depth: 0)"]
    log = _git(root, "log", "--reverse", "--format=commit %H", "-p", "--unified=0", "--", READS_FILE)
    if not log:
        return ["  DRIFT REPORT (not a gate): UNMEASURED: no git history for " + READS_FILE + " here"]
    mint, cur = {}, None
    for ln in log.split("\n"):
        if ln.startswith("commit "):
            cur = ln[7:].strip()
        elif ln.startswith("+") and not ln.startswith("+++") and cur:
            mint.setdefault(ln[1:], cur)
    repo = aan.Repo(root)
    defs = {}
    for rel in sorted(repo.fileset):
        if not rel.endswith(".lean"):
            continue
        raw = aan.read(root, rel)
        for m in DECL_HEAD.finditer(raw):
            if decl_kind(raw, m.start()) in BODY_KINDS:
                defs.setdefault(m.group(1).split(".")[-1], set()).add(rel)
    todo, unminted, multi = [], 0, 0
    for line in open(os.path.join(root, READS_FILE), encoding="utf-8").read().split("\n"):
        cols = line.split("\t")
        if len(cols) != 8 or "::" not in cols[3] or cols[3].startswith(("cite:", "result:")):
            continue
        st, stmt = decl_statement(repo, cols[3])
        kinds = DECL_KIND.findall(stmt[:300]) if st == "found" else []
        if not kinds or kinds[0] not in ("theorem", "lemma"):
            continue                                            # a definition's own record already hashes its body
        c = mint.get(line)
        if not c:
            unminted += 1
            continue
        for nm in sorted(_named(stmt, cols[3].split("::", 1)[1].split(".")[-1])):
            files = defs.get(nm, set())
            if len(files) == 1:
                todo.append((cols[0], cols[3], c, next(iter(files)), nm))
            elif len(files) > 1:
                multi += 1
    # one batched object lookup for every (mint commit, file) the pairs need, and one for the files as they are now
    keys = sorted({(c, rel) for _, _, c, rel, _ in todo})
    r = subprocess.run(["git", "-C", root, "cat-file", "--batch-check=%(objectname)"], input="".join(f"{c}:{rel}\n" for c, rel in keys),
                       capture_output=True, text=True)
    then = dict(zip(keys, (ln.split()[0] if ln and not ln.endswith("missing") else "" for ln in r.stdout.split("\n"))))
    rels = sorted({rel for _, _, _, rel, _ in todo})
    r = subprocess.run(["git", "-C", root, "hash-object", "--", *rels], capture_output=True, text=True) if rels else None
    now = dict(zip(rels, r.stdout.split())) if r and r.returncode == 0 else {}
    rows, cache, absent, same = [], {}, 0, 0
    for rid, decl, c, rel, nm in todo:
        tb = then.get((c, rel), "")
        if not tb:
            absent += 1                                 # the file did not exist at the mint commit (moved or new): not compared
            continue
        if tb == now.get(rel):
            same += 1
            continue
        for key, get in (((tb, nm), lambda: _git(root, "cat-file", "blob", tb)), (("NOW:" + rel, nm), lambda: aan.read(root, rel))):
            if key not in cache:
                t = get()
                cache[key] = _def_span(t, nm) if t is not None else None
        h0, h1 = cache[(tb, nm)], cache[("NOW:" + rel, nm)]
        if not (h0 and h1):
            absent += 1                                 # the definition is not found in one of the two versions: not compared
        elif h0 == h1:
            same += 1
        else:
            rows.append(f"    {rid}: {decl} names {rel}::{nm}, body {h0} at {c[:10]}, {h1} now")
    out = [f"  DRIFT REPORT (not a gate): {len(rows)} (theorem record, named definition) pair(s) moved, of {len(rows) + same} "
           f"compared ({same} unchanged); {absent} pair(s) NOT COMPARED (the file or the definition is absent at the record's "
           f"minting commit: moved, renamed or new); {multi} name use(s) NOT FOLLOWED (the bare name is defined in more than one "
           "file); a moved pair's definition changed after the record's line was written: re-read the sentence against it"]
    out += rows[:limit] + ([f"    ... and {len(rows) - limit} more"] if len(rows) > limit else [])
    out.append(f"  DRIFT LIMITS: a name is followed only when it resolves to ONE in-repo definition (bare-identifier match; the "
               f"signature's binders, quantifier variables and 1-2 character names skipped; a type ascription's words are uses); notation or coercions that unfold to a definition are not seen; {unminted} "
               "record line(s) have no introducing commit here (uncommitted or rewritten) and are not followed; a definition's body "
               "includes any proof inside it, so a proof-only edit to a tactic-built definition is reported too (re-read, then move on)")
    return out


_MASKED = {}


def _masked(root, path):
    """-> (code, stmt_code, decls) of a tracked .lean file, computed once per (root, path) in a run: masking is the gate's
    main cost, and every record on a file used to mask it twice again. A file is never edited during one scan."""
    key = (os.path.realpath(root), path)
    if key not in _MASKED:
        raw = aan.read(root, path)
        code = lean_mask(raw)                        # for FINDING declarations: no comments, no strings
        stmt_code = lean_mask(raw, strings=False)    # for HASHING one: a string inside a statement is part of it
        _MASKED[key] = (code, stmt_code, lean_decls(code))
    return _MASKED[key]


def decl_statement(repo, spec):
    """'<path>::<name>' -> (state, statement). state: 'found' | 'missing' | 'ambiguous'.
    The name may be bare or namespace-qualified; a bare name matching more than one declaration in its file is
    AMBIGUOUS (the record must then qualify it). A theorem's statement is cut at its ':='; a definition's runs through its
    body (THE BODY CUT, above)."""
    if "::" not in spec:
        return "missing", None
    path, name = spec.split("::", 1)
    if path not in repo.fileset or not path.endswith(".lean"):
        return "missing", None
    code, stmt_code, decls = _masked(repo.root, path)
    exact = [d for d in decls if d[0] == name]
    hits = exact or [d for d in decls if d[1] == name]
    if not hits:
        return "missing", None
    if len(hits) > 1:
        return "ambiguous", None
    start = hits[0][2]
    return "found", flat(stmt_code[start:decl_end(code, start)])


_BIB_HEAD = re.compile(r"@\w+\s*\{\s*([^,\s]+)\s*,")


_MD_HEADING = re.compile(r"^(#{1,6})[ \t]+(.*?)[ \t#]*$")
_MD_FENCE_OPEN = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
_MD_FENCE_CLOSE = re.compile(r"^ {0,3}(`{3,}|~{3,})[ \t]*$")
_MD_RAW_OPEN = re.compile(r"^ {0,3}<(pre|script|style|textarea)(?=[\s>]|$)", re.I)   # CommonMark HTML block type 1


def md_slug(text):
    """A heading's anchor: lowercased, every run of characters that are not letters or digits replaced by one hyphen,
    hyphens trimmed at both ends ("## 6.1 The cap, **sits**" -> "6-1-the-cap-sits")."""
    return re.sub(r"[\W_]+", "-", text.lower()).strip("-")


def result_statement(repo, spec):
    """'result:<path>#<anchor>' -> (state, section text). O88 change 3 (the helm, 2026-11-28): a sentence that reports
    OUR OWN result, with no Lean statement behind it (a Verus run, a RESULT file's figure), is read against one SECTION
    of the tracked Markdown file that records it. The section is the ATX heading whose md_slug is <anchor>, through the
    line before the next heading of the same or a higher level, else the end of the file; headings inside a fenced block
    do not count. The section's flattened text is what is hashed, so an edit inside it stales the read and an edit
    outside it does not. It attests a read against the RECORD, never that the run itself was right."""
    path, _, anchor = spec.partition("#")
    if not anchor or path not in repo.fileset or not path.endswith(".md"):
        return "missing", None
    lines = aan.read(repo.root, path).split("\n")
    heads, fence, comment, raw_block = [], None, False, None

    def comment_after(ln, state):                   # the comment state at the END of a line, read left to right
        pos = 0
        while True:
            k = ln.find("-->" if state else "<!--", pos)
            if k < 0:
                return state
            pos, state = k + (3 if state else 4), not state

    for i, ln in enumerate(lines):
        if fence:                                   # CommonMark: only the SAME character, at least as long, no info string
            m = _MD_FENCE_CLOSE.match(ln)
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= fence[1]:
                fence = None
            continue
        if raw_block:                               # an HTML <pre>/<script>/<style>/<textarea> block holds no heading
            if raw_block in ln.lower():
                raw_block = None
            continue
        if comment:                                 # a line that STARTS inside an HTML comment is no heading
            comment = comment_after(ln, True)
            continue
        m = _MD_FENCE_OPEN.match(ln)
        if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            fence = (m.group(1)[0], len(m.group(1)))
            continue
        r = _MD_RAW_OPEN.match(ln)
        if r:
            close = "</" + r.group(1).lower() + ">"
            raw_block = None if close in ln.lower()[r.end():] else close
            continue
        h = _MD_HEADING.match(ln)
        if h:
            heads.append((i, len(h.group(1)), md_slug(h.group(2))))
        comment = comment_after(ln, False)
    hits = [h for h in heads if h[2] == anchor]
    if not hits:
        return "missing", None
    if len(hits) > 1:
        return "ambiguous", None
    start, level, _ = hits[0]
    end = next((i for i, lv, _ in heads if i > start and lv <= level), len(lines))
    return "found", flat("\n".join(lines[start:end]))


def cite_statement(repo, key):
    """'cite:<bibkey>' -> (state, entry text): the one entry with that key across the tracked .bib files, flattened.
    O88 change 2 (paper's word, 2026-11-15): a sentence about ANOTHER system's result has no Lean statement here, so its
    record names the citation it was read against. The entry's text is what is hashed, so an edit to the entry stales
    the read the way a Lean edit stales a statement. It attests a read against the CITATION, never the cited work."""
    hits = []
    for rel in sorted(repo.files):
        if not rel.endswith(".bib"):
            continue
        text = aan.read(repo.root, rel)
        for m in _BIB_HEAD.finditer(text):
            if m.group(1) != key:
                continue
            depth, j = 0, text.index("{", m.start())
            k = j
            while k < len(text):
                depth += {"{": 1, "}": -1}.get(text[k], 0)
                k += 1
                if depth == 0:
                    break
            hits.append(flat(text[m.start():k]))
    if not hits:
        return "missing", None
    if len(hits) > 1:
        return "ambiguous", None
    return "found", hits[0]


def norm_name(n):
    """'Kent.' / 'kent (helm)' / 'KENT' -> kent / kent-helm / kent. An empty or '-' name names no one."""
    return re.sub(r"[^a-z0-9]+", "-", n.casefold()).strip("-")


def load_tsv(repo, name, ncols):
    path = os.path.join(repo.root, name)
    rows = []
    if not os.path.exists(path):
        return rows
    for i, line in enumerate(aan.read(repo.root, name).split("\n"), 1):
        if not line.strip() or line.startswith("#"):
            continue
        cols = [c.strip() for c in line.split("\t")]
        rows.append((i, cols if len(cols) == ncols else None, line))
    return rows


def docstring_items(text):
    """-> [(docstring_text, bare_decl_name_or_None)]: every /-- ... -/ and /-! ... -/ block of a Lean file. A `/--` block
    documents the declaration that follows it (within a few lines, past attributes and modifiers); a module doc `/-!` has none.
    AEG G4 (systems' R2 read, 2026-10-22): the first cut was a regex over the raw text, so a `/--` inside a LINE COMMENT, a plain
    block comment or a string literal opened a PHANTOM docstring that ran to the next `-/` (saltworks SaltWorks/HDL/C4.lean:97 glued
    a comment, `set_option maxRecDepth 8000` and the module doc into one sentence). The walk now follows lean_mask's lexing: a
    `--` comment, a nested plain `/- -/` comment, a string and a char literal open nothing. A docstring still ends at its first `-/`."""
    out, i, n = [], 0, len(text)
    while i < n:
        two = text[i:i + 2]
        if two == "--":
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if two == "/-":
            kind = text[i + 2:i + 3]
            if kind in ("-", "!"):
                j = text.find("-/", i + 3)
                if j < 0:
                    break
                end = j + 2
                decl = None
                if kind == "-":
                    nxt = DECL_HEAD.search(text, end)
                    if nxt and not text[end:nxt.start()].strip(" \t\r\n"):
                        decl = nxt.group(1)
                out.append((text[i + 3:j], decl))
                i = end
                continue
            depth, i = 1, i + 2                      # a plain block comment: skipped whole, nested
            while i < n and depth:
                t = text[i:i + 2]
                if t == "/-":
                    depth += 1; i += 2
                elif t == "-/":
                    depth -= 1; i += 2
                else:
                    i += 1
            continue
        if text[i] == "'":
            m = re.match(r"'(?:\\.[^']*|[^\\'])'", text[i:i + 8])
            if m:
                i += len(m.group(0))                 # a char literal such as '"' opens no string
                continue
        if text[i] == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            i = min(j + 1, n)
            continue
        i += 1
    return out


def cited_in(public_text, decl):
    """Does a public carrier NAME the declaration? A heuristic for READING ORDER ONLY (it labels a baseline class, it gates
    nothing): the bare last component, at least 5 characters, not inside a longer identifier."""
    bare = decl.split(".")[-1]
    return len(bare) >= 5 and re.search(r"(?<![\w.])" + re.escape(bare.lower()) + r"(?!\w)", public_text) is not None


def git_show_bytes(root, ref, path):
    r = subprocess.run(["git", "-C", root, "show", f"{ref}:{path}"], capture_output=True)
    return r.stdout if r.returncode == 0 else None


def epoch_of(src):
    """-> the LEXICON_EPOCH a checker source declares, or None when the shape is not the one plain line (the arm then stays CLOSED).
    No mention of the token at all is epoch 1 (the gate before epochs). Exactly ONE assignment-like occurrence is required and it must be
    `LEXICON_EPOCH = <int>` at column 0 with no annotation: an annotated, indented, doubled (a docstring that quotes the line) or
    absent-file shape fails closed (systems' F2, 2026-10-22: the first parse read a real epoch-2 base as epoch 1 for four shapes)."""
    if src is None:
        return None
    if "LEXICON_EPOCH" not in src:
        return 1
    assigns = re.findall(r"(?m)^[ \t]*LEXICON_EPOCH[ \t]*(?::[^=\n]*)?=[ \t]*\d+", src)
    plain = re.findall(r"(?m)^LEXICON_EPOCH = (\d+)[ \t]*$", src)
    if len(assigns) != 1 or len(plain) != 1:
        return None
    return int(plain[0])


def git_ls_py(root, ref, d):
    """-> the *.py file names the tree at `ref` holds directly under `d`, or None when git cannot list it."""
    r = subprocess.run(["git", "-C", root, "ls-tree", "--name-only", ref, d.rstrip("/") + "/"], capture_output=True, text=True, encoding="utf-8")
    if r.returncode != 0:
        return None
    return sorted(os.path.basename(x) for x in r.stdout.split("\n") if x.endswith(".py"))


class _Box:
    """What _base_sandbox hands back: .mod (the base module or None) and .leaked (set at exit: an import resolved outside the base tree and the stdlib)."""
    mod = None
    leaked = False


def _is_stdlib(path):
    import sysconfig
    ap = os.path.abspath(path)
    if "site-packages" in ap or "dist-packages" in ap:
        return False
    return any(ap.startswith(os.path.abspath(sysconfig.get_paths()[k]) + os.sep) for k in ("stdlib", "platstdlib"))


@contextlib.contextmanager
def _base_sandbox(root, base):
    """Import the BASE tree's own checker (with EVERY sibling script the base ships), isolated from this process's modules, and KEEP the
    isolation alive for the whole `with` block, so a LAZY import inside the base's scan() also resolves to the base's tmp tree, never to
    this checker's scripts dir (systems' F1 on the first candidate). On exit sys.path, sys.modules and the tmp dir are restored whole.
    The base lexicon is what the BASE gate computes and never what this file's tables say about it (systems' F3).
    AEG G2: every scripts/*.py of the base is copied. A module imported by the base from anywhere OUTSIDE its tmp tree and the stdlib
    (the head's scripts dir, another sys.path dir) sets box.leaked at exit; the caller then discards what it computed (systems' F2: the
    spec rule, not only 'loaded from this checker's own directory'). G1: sys.path restored WHOLE. G3: SystemExit / any exception in the
    base's import leaves box.mod None; it never crashes this checker. -> a _Box."""
    import importlib.util
    box = _Box()
    tmp = tempfile.mkdtemp(prefix="prose-lean-base-")
    tmp_abs = os.path.abspath(tmp)
    saved_path = list(sys.path)
    saved, before = {}, set(sys.modules)
    try:
        try:
            names = git_ls_py(root, base, "scripts")
            if names and "check_prose_lean.py" in names and "check_verification_claims.py" in names:
                ok = True
                for name in names:
                    src = git_show(root, base, "scripts/" + name)
                    if src is None:
                        ok = False
                        break
                    with open(os.path.join(tmp, name), "w", encoding="utf-8", newline="") as fh:
                        fh.write(src)
                if ok:
                    stems = {n[:-3] for n in names} | {"check_prose_lean_base"}
                    saved = {k: sys.modules.pop(k) for k in list(sys.modules) if k in stems}
                    sys.path.insert(0, tmp)
                    spec = importlib.util.spec_from_file_location("check_prose_lean_base", os.path.join(tmp, "check_prose_lean.py"))
                    mod = importlib.util.module_from_spec(spec)
                    sys.modules["check_prose_lean_base"] = mod
                    spec.loader.exec_module(mod)
                    box.mod = mod
        except (Exception, SystemExit):
            box.mod = None
        try:
            yield box
        except (Exception, SystemExit):
            box.mod = None
            box.leaked = True                   # a crash inside the block: whatever it computed is not trusted
    finally:
        for k in set(sys.modules) - before:
            f = getattr(sys.modules[k], "__file__", None)
            if f and not os.path.abspath(f).startswith(tmp_abs + os.sep) and not _is_stdlib(f):
                box.leaked = True
        sys.path[:] = saved_path
        for k in set(sys.modules) - before:
            sys.modules.pop(k, None)
        sys.modules.update(saved)
        shutil.rmtree(tmp, ignore_errors=True)


def base_module(root, base):
    """The base module (or None), with the process restored on return: a leak closes it (None). Used where no scan() runs; widening()
    uses _base_sandbox directly so the isolation covers the base's scan()."""
    with _base_sandbox(root, base) as box:
        pass
    return None if box.leaked else box.mod


def base_claim_shas(bm, root, base, path, text):
    """-> the claim hashes the BASE gate sees in this one file: the base module's own scan() over a one-file repo (so a base that
    gates docstrings, or not, decides for itself), with the base's ledger prefixes."""
    led = git_show(root, base, LEDGERS_FILE)
    # `d` is a repository of its own: with a caller's GIT_DIR or GIT_INDEX_FILE left in the environment, `init`, `add` and the base's scan()
    #   below act on the CALLER's (self-test W12). The caller's variables are put back; every other git call here still honours them.
    caller = {k: os.environ.pop(k) for k in list(os.environ) if k.startswith("GIT_")}
    d = tempfile.mkdtemp(prefix="prose-lean-bview-")
    try:
        subprocess.run(["git", "-C", d, "init", "-q"], check=True, capture_output=True)
        files = {path: text}
        if led is not None:
            files[LEDGERS_FILE] = led
        for rel, txt in files.items():
            p = os.path.join(d, rel)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "wb") as fh:
                fh.write(txt if isinstance(txt, bytes) else txt.encode("utf-8"))
        subprocess.run(["git", "-C", d, "add", "-A"], check=True, capture_output=True)
        try:
            return {sh for (p, sh) in bm.scan(d)[1] if p == path}
        except (Exception, SystemExit):
            return None                          # AEG G3: a crash in the BASE's scan() leaves the row UNLICENSED; it never crashes this checker
    finally:
        os.environ.update(caller)
        shutil.rmtree(d, ignore_errors=True)


def widening(root, base, added):
    """-> the set of ADDED baseline rows (sha, path) licensed by a LEXICON WIDENING (epoch 2 = R5, epoch 3 = R2). A row is licensed only if
    (i) this checker's LEXICON_EPOCH is higher than the one the PR base's copy of this file declares (epoch_of: one plain line, else the
    arm stays closed), (ii) the file is BYTE-IDENTICAL from base to head (an epoch change moves no prose: hidden TeX unhidden, a
    new sentence, a new copy, a move between files all change the file and are refused; systems' F1), (iii) the row is a head claim, and
    (iv) the BASE tree's own checker, run over that file's base text, did not already see the sentence (base_module, systems' F3).
    A sentence the base gate caught was refused debt, not widening debt. LIMIT: this proves the sentence predates the widening, not that
    it is acceptable; that is the baseline's own birth decision. ONE DECLARED EQUIVALENT MUTANT (driven 2026-10-22): removing the
    epoch test (i) changes nothing observable, because (iv) implies it (a base running the same lexicon sees everything the head
    sees). It is kept as the explicit statement of the rule; every other condition has a red arm, including F1-F3."""
    b_ep = epoch_of(git_show(root, base, "scripts/check_prose_lean.py"))
    if b_ep is None or LEXICON_EPOCH <= b_ep:
        return set()
    head_claims = scan(root)[1]
    cache, out = {}, set()
    with _base_sandbox(root, base) as box:
        bm = box.mod
        if bm is None:
            return set()
        for sh, path in added:
            if (path, sh) not in head_claims:
                continue
            hp = os.path.join(root, path)
            btxt = git_show_bytes(root, base, path)
            if btxt is None or not os.path.exists(hp):
                continue
            with open(hp, "rb") as fh:
                if fh.read() != btxt:
                    continue
            if path not in cache:
                cache[path] = base_claim_shas(bm, root, base, path, btxt)
            if cache[path] is None:
                continue                         # the base could not be read: no row is licensed (fail closed)
            if sh not in cache[path]:
                out.add((sh, path))
    return set() if box.leaked or box.mod is None else out


def scan(root):
    repo = aan.Repo(root)
    ledgers = [c[0] for _, c, _ in load_tsv(repo, LEDGERS_FILE, 1) if c]
    claims = {}                               # (path, sha) -> (sentence, shapes, words)
    sentences = set()                         # (path, sha) of EVERY sentence of a gated carrier: the stale lookups
    stats = {"carriers": 0, "ledger_files": 0, "ledger_claims": 0, "docstring_claims": 0, "tiers": {}}
    lean_files, public_prose = [], []
    for rel in repo.files:
        low = rel.lower()
        is_carrier = rel.endswith(".tex") or (rel.endswith(".md") and True)
        if rel.endswith(".lean"):
            lean_files.append(rel)
            continue
        if not is_carrier or (rel.endswith(".tex") and os.path.basename(low).startswith("readme")):
            continue
        in_ledger = any(rel.startswith(p) for p in ledgers)
        text = aan.read(repo.root, rel)
        found = 0
        for prose in prose_of(rel, text):
            if not in_ledger:
                public_prose.append(prose)
            if not in_ledger:
                sentences.update((rel, sha12(x)) for x in split_sentences(flat(prose)))
            for sn, shapes, words in claim_sentences(prose, is_headline(rel)):
                found += 1
                if in_ledger:
                    stats["ledger_claims"] += 1
                else:
                    claims[(rel, sha12(sn))] = (sn, shapes, words)
        if in_ledger:
            stats["ledger_files"] += 1
        else:
            stats["carriers"] += 1
    # ---- R2 (epoch 3): a Lean docstring claim sentence is GATED like a prose claim (it was counted). A docstring on a
    # declaration a public carrier names is tiered "docstring-cited" so the baseline's class column says which to read first.
    public_text = flat(" ".join(public_prose)).lower() if LEXICON_EPOCH >= 3 else ""
    for rel in lean_files:
        in_ledger = any(rel.startswith(p) for p in ledgers)
        for ds, decl in docstring_items(aan.read(repo.root, rel)):
            if LEXICON_EPOCH >= 3 and not in_ledger:
                sentences.update((rel, sha12(x)) for x in split_sentences(flat(ds)))
            for sn, shapes, words in claim_sentences(ds, True, docstring=True):
                stats["docstring_claims"] += 1
                if LEXICON_EPOCH >= 3 and not in_ledger:
                    key = (rel, sha12(sn))
                    claims[key] = (sn, shapes, words)
                    cited = bool(decl) and cited_in(public_text, decl)
                    if stats["tiers"].get(key) != "docstring-cited":
                        stats["tiers"][key] = "docstring-cited" if cited else "docstring"
    findings = []
    reads = load_tsv(repo, READS_FILE, 8)
    base = load_tsv(repo, BASELINE_FILE, 3)
    read_keys, base_keys, over = set(), set(), set()
    for i, cols, line in reads:
        if cols is None:
            findings.append((READS_FILE, i, "BAD-RECORD", f"expected 8 TAB columns: {line[:120]}"))
            continue
        rid, path, csha, decl, ssha, author, reader, date = cols
        if not re.fullmatch(r"\d{4}-\d\d-\d\d", date):
            findings.append((READS_FILE, i, "BAD-RECORD", f"{rid}: date {date!r} is not YYYY-MM-DD"))
            continue
        na, nr = norm_name(author), norm_name(reader)
        if not na:
            findings.append((READS_FILE, i, "BAD-RECORD", f"{rid}: the author {author!r} names no one"))
            continue
        if not nr or nr == na or nr.split("-")[0] == na.split("-")[0]:
            findings.append((READS_FILE, i, "SELF-READ", f"{rid}: reader {reader!r} is the author {author!r}"))
            continue
        is_cite, is_result = decl.startswith("cite:"), decl.startswith("result:")
        if is_result and decl[len("result:"):].partition("#")[0] == path:
            findings.append((READS_FILE, i, "BAD-RECORD", f"{rid}: {decl} names the sentence's own file -- a result record reads a "
                             "sentence against ANOTHER file's record of the run, never against itself"))
            continue
        if is_cite:
            state, stmt = cite_statement(repo, decl[len("cite:"):])
        elif is_result:
            state, stmt = result_statement(repo, decl[len("result:"):])
        else:
            state, stmt = decl_statement(repo, decl)
        if state == "found" and (is_cite or is_result):
            key = "cite_records" if is_cite else "result_records"
            stats[key] = stats.get(key, 0) + 1
        if state == "ambiguous":
            findings.append((READS_FILE, i, "AMBIGUOUS", (f"{rid}: {decl} names more than one entry across the tracked .bib files" if is_cite else
                             f"{rid}: {decl} names more than one heading with that anchor" if is_result else
                             f"{rid}: {decl} matches more than one declaration in its file -- qualify it with its namespace")))
            continue
        if state != "found":
            findings.append((READS_FILE, i, "NO-STATEMENT", (f"{rid}: {decl} names no entry in a tracked .bib file" if is_cite else
                             f"{rid}: {decl} names no heading outside a code fence in a tracked .md file" if is_result else
                             f"{rid}: {decl} is not declared in code in a tracked .lean file (a comment or string does not count)")))
            continue
        if sha12(stmt) != ssha:
            moved = "citation entry" if is_cite else "result section" if is_result else "Lean"
            findings.append((READS_FILE, i, "STALE-STATEMENT", f"{rid}: {decl} now hashes {sha12(stmt)}, the read was of {ssha} -- the {moved} moved"))
            continue
        if (path, csha) not in sentences:
            findings.append((READS_FILE, i, "STALE-CLAIM", f"{rid}: no sentence in {path} hashes {csha} -- the prose moved"))
            continue
        if (path, csha) not in claims:
            over.add(("record", path, csha))
            continue
        read_keys.add((path, csha))
    for i, cols, line in base:
        if cols is None:
            findings.append((BASELINE_FILE, i, "BAD-RECORD", f"expected 3 TAB columns: {line[:120]}"))
            continue
        if (cols[1], cols[0]) not in sentences:
            findings.append((BASELINE_FILE, i, "STALE-BASELINE", f"{cols[0]} in {cols[1]}: the sentence is gone -- delete the line"))
            continue
        if (cols[1], cols[0]) not in claims:
            over.add(("baseline", cols[1], cols[0]))
            continue
        base_keys.add((cols[1], cols[0]))
    stats["claims"], stats["read"], stats["baselined"] = len(claims), len(read_keys), len(base_keys - read_keys)
    stats["over_cover"] = sorted(over)
    for (path, csha), (sn, shapes, words) in sorted(claims.items()):
        if (path, csha) in read_keys or (path, csha) in base_keys:
            continue
        why = "+".join(shapes + words) or "claim"
        findings.append((path, 0, "UNREAD", f"[{csha}] ({why}) no record names its Lean statement and a non-author reader: {sn[:150]}"))
    return findings, claims, stats, ledgers


def git_show(root, ref, path):
    r = subprocess.run(["git", "-C", root, "show", f"{ref}:{path}"], capture_output=True)
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None


def rows_of(text, key_cols):
    out = set()
    for line in (text or "").split("\n"):
        if line.strip() and not line.startswith("#"):
            cols = [c.strip() for c in line.split("\t")]
            out.add(tuple(cols[:key_cols]))
    return out


def ratchet(root, base):
    """The baseline and the ledger prefixes may only SHRINK against BASE (the pull request's base ref): an added
    line is refused. Without this the ratchet is a habit of whoever edits the file, not a property of the gate.
    A file absent at BASE is a birth and is allowed once."""
    probe = subprocess.run(["git", "-C", root, "rev-parse", "--verify", "--quiet", f"{base}^{{commit}}"], capture_output=True)
    if probe.returncode != 0:
        print(f"usage: --base {base!r} does not resolve to a commit here -- the ratchet cannot run, and a ratchet "
              f"that cannot run must not print OK (CI needs fetch-depth: 0 and the base ref fetched)", file=sys.stderr)
        sys.exit(2)       # 2 = usage or broken, never 1 (findings): a caller must not read a missing base as findings
    findings = []
    for name, cls, key in ((BASELINE_FILE, "BASELINE-GROWN", 2), (LEDGERS_FILE, "LEDGER-GROWN", 1)):
        old = git_show(root, base, name)
        if old is None:
            continue
        head = aan.read(root, name) if os.path.exists(os.path.join(root, name)) else ""
        seen = set()
        for line in head.split("\n"):
            if line.strip() and not line.startswith("#"):
                row = tuple(c.strip() for c in line.split("\t")[:key])
                if name == BASELINE_FILE and row in seen:
                    findings.append((name, 0, cls, f"{' / '.join(row)} appears twice -- a duplicate row is a second spend of one license"))
                seen.add(row)
        added = sorted(rows_of(head, key) - rows_of(old, key))
        removed = rows_of(old, key) - rows_of(head, key)
        migrated = split_migration(root, base, added, removed) if name == BASELINE_FILE and added and removed else set()
        widened = widening(root, base, added) if name == BASELINE_FILE and added else set()
        for row in added:
            if row in migrated or row in widened:
                continue
            findings.append((name, 0, cls, f"{' / '.join(row)} is not in {base}:{name} -- the file can only shrink"))
    return findings


def split_migration(root, base, added, removed):
    """-> the set of ADDED baseline rows (sha, path) that are a SPLIT of a row the same change REMOVES (desk O88, the
    splitter fix). An added row is allowed only if its hash is a PIECE the new splitter cuts a REMOVED row's span
    into: the span is the sentence that row's hash named at BASE, read from the BASE tree's own text with the
    splitter as it stood (`legacy`) -- derived, never typed. A new claim is not a piece of an old span, and a
    sentence that merely APPEARS inside a removed span (a quotation, a half-sentence) is not a piece either, so both
    are still refused; so is a piece of a row the change KEEPS. LIMIT: this proves the added text existed inside a removed span, not that
    the removed span was acceptable debt: that was the baseline's own birth decision, unchanged here."""
    claims = scan(root)[1]
    old_text = {}                                   # (path, sha) -> the sentence at BASE
    head_by_path = {}                               # path -> the flat prose blocks of the HEAD file
    for path in {p for _, p in removed}:
        text = git_show(root, base, path)
        if text is None:
            continue
        want = {sh for sh, p in removed if p == path}
        head_prose = [flat(x) for x in prose_of(path, aan.read(root, path))] if os.path.exists(os.path.join(root, path)) else []
        head_by_path[path] = head_prose
        for prose in prose_of(path, text):
            for sn, _, _ in claim_sentences(prose, is_headline(path), legacy=True):
                # the removed span must be INTACT at HEAD: a migration moves cut points and never removes or edits text
                # (systems' A1/A2: delete the qualifier half, or edit the span, and baseline what is left)
                if sha12(sn) in want and any(flat(sn) in hp for hp in head_prose):
                    old_text[(path, sha12(sn))] = flat(sn)
    pieces = {}                                      # path -> the shas of every PIECE the new splitter cuts those spans into
    for (path, _), span in old_text.items():
        pieces.setdefault(path, set()).update(sha12(x) for x in split_sentences(span))
    out = set()
    for sh, path in added:
        if sh not in pieces.get(path, ()) or (path, sh) not in claims:
            continue
        # systems' A6/A7: the baseline keys on (path, sha), so a migrated piece licenses EVERY copy of its text in the
        # file. Allow it only if every occurrence of the piece in the head prose lies INSIDE an intact removed span:
        # the piece's total occurrences must equal its occurrences within those spans (a span counted once per place
        # it occurs at HEAD). A bare copy elsewhere, or beside a never-rendered copy of the span, makes the totals differ.
        piece = flat(claims[(path, sh)][0])
        hp = head_by_path.get(path, [])
        total = sum(b.count(piece) for b in hp)
        inside = sum(sum(b.count(span) for b in hp) * span.count(piece) for (p, _), span in old_text.items() if p == path)
        if total == inside:
            out.add((sh, path))
    return out


def limits(stats, ledgers):
    return [
        f"  population: {stats['carriers']} carrier file(s) (tracked .tex body, README, Markdown outside the ledger prefixes); "
        f"{stats['claims']} claim sentence(s): {stats['read']} READ (record), {stats['baselined']} BASELINED (accepted debt), "
        f"{stats['claims'] - stats['read'] - stats['baselined']} neither",
        f"  shapes: {SHAPES_DECLARED}; claim words: {aan.CLAIM_WORDS_DECLARED}",
        f"  lexicon epoch {LEXICON_EPOCH}: Lean docstring claim sentences are GATED (epoch 3, R2): {stats['docstring_claims']} found, "
        f"{sum(1 for v in stats.get('tiers', {}).values() if v == 'docstring-cited')} on a declaration a public carrier names (class docstring-cited, a reading ORDER and not a gate; "
        f"a heuristic on the bare name, >= 5 characters); the docstring lexicon is the headline words plus the shapes and NOT the theorem/proof/lemma nouns",
        f"  NOT GATED, counted: {stats['ledger_files']} ledger file(s) from {LEDGERS_FILE} with {stats['ledger_claims']} claim sentence(s)"
        f" ({len(ledgers)} prefix(es))",
        "  WIDENING: a baseline row is accepted past the ratchet only if LEXICON_EPOCH rose against the pull request's base copy of this file, the sentence "
        "EXISTS at the same path in the base tree (no more copies at head), and the BASE lexicon did not already see it; the epochs are defined in this file and "
        "an earlier epoch's definition must stay",
        "  RATCHET: the baseline and the ledger prefixes are diffed against the pull request's base only when --base is given "
        "(CI on a pull_request); a direct push to the default branch is NOT diffed, and branch protection is what closes that",
        f"  also a claim in a headline carrier: {EXTRA_DECLARED}; a RESULTS.md is a headline carrier from epoch 2; a bare 'machine-checked' in a working doc outside a headline carrier is NOT a claim, by design",
        "  A PR THAT TOUCHES check_prose_lean.py RUNS ITS OWN CHECKER IN CI, so the ratchet cannot bind a change to the checker itself: "
        "such a PR is reviewed by its diff. The copies are NOT one blob: at the forge on 2026-12-09, six repos (salt, saltworks, "
        "saltbench, x86lean, jas, jas-spec) carried this file in four different blobs, so a change to one copy reaches no other",
        "  A BASELINE ROW LICENSES EVERY COPY of its sentence in that file (it keys on path + hash): a baselined sentence copied elsewhere in "
        "its own file stays green, with or without a migration; and TeX that never renders (\\iffalse, a comment environment) counts as prose, "
        "because only % comments are stripped. Both are older than the migration arm and are declared here, not fixed here",
        "  NOT MATCHED for claim words: a TeX sentence's own \\src{...} tags and a glued alltt block (they cite; the hash keeps them). "
        "STILL MATCHED: a \\section, \\paragraph or \\item glued to a sentence (the splitter does not cut there; fixing it moves hashes)",
        f"  CITE RECORDS: {stats.get('cite_records', 0)} record(s) name cite:<bibkey> in place of a Lean declaration: each attests a non-author's "
        "read of the sentence against that bib entry's TEXT (hashed), never the cited work itself and never a Lean statement",
        f"  RESULT RECORDS: {stats.get('result_records', 0)} record(s) name result:<path>#<anchor>: each attests a non-author's read of "
        "the sentence against one SECTION of a tracked Markdown result file (hashed, from its heading to the next of the same or a higher "
        "level), never that the run itself was right; an anchor is the heading's md_slug, and a heading inside a code fence is not one",
        "  NOT checked: that anyone read (the reader is a name, differing from the author); that the named statement is the RIGHT one "
        "(only that it exists and is unchanged since the read); a definition a theorem's statement NAMES (the theorem's hash covers "
        "the name, not that definition's body); a claim in words outside the lexicon; a sentence the splitter cut differently",
        "  THE BODY CUT hashes a definition's WHOLE body, proofs included: a definition built in tactic mode (`: ChowlaRegime := by ...`) "
        "or carrying proof fields re-stales its record on a proof-only edit (the safe side: a re-read, never a false green)",
    ]


def main(argv=None):
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    ap = argparse.ArgumentParser(description="a prose claim about a machine-checked result names its Lean statement")
    ap.add_argument("--root", default=".")
    ap.add_argument("--verbose", action="store_true")
    ap.add_argument("--base", help="git ref of the pull request's base: refuse an added baseline line or ledger prefix")
    ap.add_argument("--list-claims", action="store_true", help="print every claim sentence with its sha (to build the baseline)")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args(argv)
    if a.self_test:
        return self_test()
    findings, claims, stats, ledgers = scan(a.root)
    if a.base:
        findings += ratchet(a.root, a.base)
    if a.list_claims:
        for (path, csha), (sn, shapes, words) in sorted(claims.items()):
            tier = stats["tiers"].get((path, csha), "prose")
            print(f"{csha}\t{path}\t{tier}:{'+'.join(shapes + words)}\t{sn[:200]}")
        return 0
    for rel, line, cls, msg in findings:
        print(f"{rel}:{line}: {cls}: {msg}")
    oc = stats.get("over_cover", [])
    print(f"check_prose_lean: {'FAIL' if findings else 'OK'} ({len(findings)} finding(s)); OVER-COVER {len(oc)} "
          f"({sum(1 for o in oc if o[0] == 'record')} record(s), {sum(1 for o in oc if o[0] == 'baseline')} baseline line(s) over a sentence that "
          f"exists and no longer claims: not a finding; --verbose lists them)")
    if a.verbose:
        for kind, path, csha in oc:
            print(f"  OVER-COVER {kind} {path} {csha}")
    try:
        print("\n".join(drift_report(a.root)))
    except Exception as e:                                     # never a gate: a crash in the report is printed, not fatal
        print(f"  DRIFT REPORT (not a gate): ERROR {type(e).__name__}: {e}; the verdict above stands")
    print("\n".join(limits(stats, ledgers)))
    return 1 if findings else 0


# ---------------------------------------------------------------- self-test

# ---------------------------------------------------------------- the self-test's git environment
# git hands a hook GIT_* variables: every commit hook gets GIT_INDEX_FILE (an absolute path under `git commit -a` and in
# a linked worktree), and in a linked worktree GIT_DIR as well; any caller can export either. A `git init`, `add`,
# `commit` or `config` that inherits them acts on THAT repository or index, whatever directory it was pointed at. So the
# self-test runs with every GIT_* variable dropped except the identity ones, and proves the drop on a victim: a scratch
# repository is planted in GIT_DIR and GIT_INDEX_FILE before the drop and must be byte-identical after the body. The
# victim's own build is proven the same way: an OUTER repository, written by hand (no git call, so no guard of its own), is
# planted in GIT_DIR first and must be byte-identical too, so that deleting the build's guard (env=clean) writes it and reds
# the self-test, with no caller of CI's own. GIT_INDEX_FILE is planted beside it only to shadow the caller's index. The
# functions under test are not changed: outside the self-test a caller's GIT_DIR is honoured as before. LIMIT: the
# victim proves the drop for git calls that read `os.environ` while the body runs. An environment copied at import, or
# bound as a default argument, is outside it: a git call handed one acts on the caller's GIT_DIR, the victim stays
# byte-identical, and the self-test can stay green. (This block is the same text in every script that carries it.)
_GIT_IDENTITY = ("GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_AUTHOR_DATE",
                 "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL", "GIT_COMMITTER_DATE",
                 "GIT_NO_REPLACE_OBJECTS", "GIT_GRAFT_FILE")      # every script with this block sets these two where it begins


def _git_free_self_test(body):
    """Run `body()` (a self-test) with no caller GIT_* variable but the identity ones and the two that a gate sets itself; red if the planted victim changed."""
    import hashlib
    import os
    import shutil
    import subprocess
    import tempfile

    def digest(top):
        h = hashlib.sha256()
        for d, dirs, files in os.walk(top):
            dirs.sort()
            for f in sorted(files):
                p = os.path.join(d, f)
                h.update(os.path.relpath(p, top).replace(os.sep, "/").encode("utf-8", "surrogateescape") + b"\0")
                with open(p, "rb") as fh:
                    h.update(hashlib.sha256(fh.read()).digest())
        return h.hexdigest()

    clean = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") or k in _GIT_IDENTITY}
    saved = {k: v for k, v in os.environ.items() if k.startswith("GIT_")}
    tmp = tempfile.mkdtemp(prefix="selftest-victim-")
    try:
        outer = os.path.join(tmp, "outer")
        os.makedirs(os.path.join(outer, ".git", "objects"))
        os.makedirs(os.path.join(outer, ".git", "refs", "heads"))
        with open(os.path.join(outer, ".git", "HEAD"), "w", encoding="utf-8") as fh:
            fh.write("ref: refs/heads/main\n")
        outer_before = digest(outer)
        os.environ["GIT_DIR"] = os.path.join(outer, ".git")
        os.environ["GIT_INDEX_FILE"] = os.path.join(outer, ".git", "index")
        victim = os.path.join(tmp, "victim")
        os.makedirs(victim)
        with open(os.path.join(victim, "precious.txt"), "w", encoding="utf-8") as fh:
            fh.write("the victim's one file\n")
        # gc.auto / maintenance.auto OFF: a commit otherwise starts `git maintenance run --auto --detach`, whose
        # objects/maintenance.lock can outlive the commit and be read by `before` (a false victim red, 2026-12-04).
        g = ["git", "-C", victim, "-c", "user.name=victim", "-c", "user.email=victim@example.invalid",
             "-c", "commit.gpgsign=false", "-c", "gc.auto=0", "-c", "maintenance.auto=false"]
        for a in (["init", "-q"], ["add", "-A"], ["commit", "-q", "-m", "the victim's only commit"]):
            r = subprocess.run(g + a, env=clean, capture_output=True)
            if r.returncode != 0:
                print("SELF-TEST FAIL: the victim repository could not be built (git " + a[0] + " rc "
                      + str(r.returncode) + "), so the self-test's git environment is unproven")
                return 1
        before = digest(victim)
        os.environ["GIT_DIR"] = os.path.join(victim, ".git")
        os.environ["GIT_INDEX_FILE"] = os.path.join(victim, ".git", "index")
        dropped = [k for k in os.environ if k.startswith("GIT_") and k not in _GIT_IDENTITY]
        for k in dropped:
            del os.environ[k]
        print("self-test git environment: " + str(len(dropped)) + " GIT_* variable(s) dropped, a victim's GIT_DIR and "
              "GIT_INDEX_FILE among them; the victim is compared after the body", flush=True)
        changed = True
        try:
            rc = body()
        finally:
            changed = digest(victim) != before
            wrote_outer = digest(outer) != outer_before
            for k in [k for k in os.environ if k.startswith("GIT_")]:
                del os.environ[k]
            os.environ.update(saved)
            if changed:
                print("SELF-TEST FAIL: the self-test WROTE to the repository GIT_DIR named (the planted victim is not "
                      "byte-identical after the body): a git call of the self-test inherited the caller's GIT_* variables",
                      flush=True)
            if wrote_outer:
                print("SELF-TEST FAIL: the self-test WROTE to the OUTER repository planted before the victim's build "
                      "(not byte-identical after the body): a git call of the victim's build inherited the caller's "
                      "GIT_* variables", flush=True)
        return (rc or 1) if changed or wrote_outer else rc
    finally:
        for k in [k for k in os.environ if k.startswith("GIT_")]:
            del os.environ[k]
        os.environ.update(saved)
        shutil.rmtree(tmp, ignore_errors=True)


def self_test():
    return _git_free_self_test(_self_test_inner)


def _self_test_inner():
    """Every scratch repository lives under ONE temporary directory, removed on every exit.
    Each mkdtemp of the old self-test was left behind: 135 directories a run, about 40,000
    on one box by 2026-11-27 (desk AHS)."""
    with tempfile.TemporaryDirectory(prefix="prose-lean-") as scratch:
        return _self_test(scratch)


def _self_test(scratch):
    """Each arm driven red against a planted defect and green against its fix, in a scratch repo;
    the census's own sentences are the mutants."""
    fails, arms = [], 0

    def git(d, *args):
        subprocess.run(["git", "-C", d, *args], check=True, capture_output=True)

    def build(files):
        d = tempfile.mkdtemp(prefix="prose-lean-", dir=scratch)
        git(d, "init", "-q")
        for rel, txt in files.items():
            p = os.path.join(d, rel)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "w", encoding="utf-8", newline="") as fh:
                fh.write(txt)
        git(d, "add", "-A")
        return d

    def classes(files):
        d = build(files)
        f, _, _, _ = scan(d)
        return sorted({c for _, _, c, _ in f}), f

    def expect(name, files, want):
        nonlocal arms
        arms += 1
        got, f = classes(files)
        if got != sorted(want):
            fails.append(f"{name}: wanted {sorted(want)}, got {got}: {[m[:80] for *_, m in f]}")

    LEAN = "theorem fulcrum_minimal (C : Nat) : C = C := rfl\n"
    stmt = decl_statement(aan.Repo(build({"Salt/Fulcrum.lean": LEAN})), "Salt/Fulcrum.lean::fulcrum_minimal")[1]
    sent_weakest = "The fixed point of that process is the weakest twin-producing Siegel hypothesis in the surveyed record."
    sent_strong = "The second horn is thus the Heath-Brown dichotomy, machine-checked and strengthened."
    sent_chowla = "As a byproduct, the logarithmic two-point Chowla statement is machine-checked conditionally on a single named uniformity hypothesis."
    sent_vmvt = "No public artifact in any proof assistant proves the Vinogradov mean value theorem, and this corpus carries machine-checked proofs of it."
    tex = "\\begin{document}\n" + " ".join([sent_weakest, sent_strong, sent_chowla]) + "\n\\end{document}\n"
    md = "# Results\n\n" + sent_vmvt + "\n"
    base = {"Salt/Fulcrum.lean": LEAN, "papers/main.tex": tex, "docs/RESULTS.md": md}

    def rec(rid, path, sn, decl="Salt/Fulcrum.lean::fulcrum_minimal", ss=None, author="author-a", reader="reader-b", date="2026-10-20"):
        return "\t".join([rid, path, sha12(flat(sn)), decl, ss or sha12(stmt), author, reader, date]) + "\n"

    # every census mutant is refused UNREAD with no record
    expect("census mutants unread", base, ["UNREAD"])
    arms += 1
    _, f = classes(base)
    n_unread = sum(1 for *_, c, _ in f if c == "UNREAD")
    if n_unread != 4:
        fails.append(f"four census sentences must each be UNREAD, saw {n_unread}")
    # a record with right hashes and a different reader clears one sentence
    allrecs = (rec("r1", "papers/main.tex", sent_weakest) + rec("r2", "papers/main.tex", sent_strong) +
               rec("r3", "papers/main.tex", sent_chowla) + rec("r4", "docs/RESULTS.md", sent_vmvt))
    expect("fully read is green", {**base, READS_FILE: allrecs}, [])
    expect("self-read", {**base, READS_FILE: allrecs.replace("\tauthor-a\treader-b\t", "\tauthor-a\tauthor-a\t", 1)}, ["SELF-READ", "UNREAD"])
    expect("no statement", {**base, READS_FILE: allrecs.replace("::fulcrum_minimal", "::absent_thm", 1)}, ["NO-STATEMENT", "UNREAD"])
    moved = {**base, READS_FILE: allrecs, "Salt/Fulcrum.lean": "theorem fulcrum_minimal (C : Nat) : C = C + 0 := rfl\n"}
    expect("lean moved", moved, ["STALE-STATEMENT", "UNREAD"])
    prose_moved = {**base, READS_FILE: allrecs, "papers/main.tex": tex.replace("weakest", "weakest known")}
    expect("prose moved", prose_moved, ["STALE-CLAIM", "UNREAD"])
    expect("bad record", {**base, READS_FILE: "r1\tonly-two\n"}, ["BAD-RECORD", "UNREAD"])
    expect("bad date", {**base, READS_FILE: allrecs.replace("2026-10-20", "yesterday", 1)}, ["BAD-RECORD", "UNREAD"])
    # ---- THE BODY CUT (row 265): a definition's BODY is in its hash, a theorem's PROOF is not. Each arm a mutant.
    DEFS = ("def F (n : Nat) : Prop :=\n  n = n\n\n"
            "structure S where\n  a : Nat\n\n"
            "theorem uses_F : F 0 := rfl\n\n#print axioms uses_F\n")
    dbase = {**base, "Salt/Defs.lean": DEFS}
    f_now = decl_statement(aan.Repo(build(dbase)), "Salt/Defs.lean::F")[1]
    s_now = decl_statement(aan.Repo(build(dbase)), "Salt/Defs.lean::S")[1]
    arms += 1
    if f_now != "def F (n : Nat) : Prop := n = n" or s_now != "structure S where a : Nat":
        fails.append(f"BODY cut spans: F {f_now!r}, S {s_now!r}")
    arms += 1
    if stmt != flat(LEAN[:LEAN.index(":=")]):
        fails.append(f"BODY cut moved a theorem's hash: {stmt!r}")
    drecs = (rec("r1", "papers/main.tex", sent_weakest, "Salt/Defs.lean::F", sha12(f_now)) +
             rec("r2", "papers/main.tex", sent_strong, "Salt/Defs.lean::S", sha12(s_now)) +
             rec("r3", "papers/main.tex", sent_chowla) + rec("r4", "docs/RESULTS.md", sent_vmvt))
    expect("BODY def and structure reads are green", {**dbase, READS_FILE: drecs}, [])
    expect("BODY a def's body moved", {**dbase, READS_FILE: drecs, "Salt/Defs.lean": DEFS.replace("  n = n\n", "  n = n + 0\n")},
           ["STALE-STATEMENT", "UNREAD"])
    expect("BODY a structure gained a field", {**dbase, READS_FILE: drecs, "Salt/Defs.lean": DEFS.replace("  a : Nat\n", "  a : Nat\n  b : Nat\n")},
           ["STALE-STATEMENT", "UNREAD"])
    expect("BODY a comment in a def's body does not move it",
           {**dbase, READS_FILE: drecs, "Salt/Defs.lean": DEFS.replace("  n = n\n", "  n = n -- the diagonal\n")}, [])
    expect("BODY the next declaration is outside a def's hash",
           {**dbase, READS_FILE: drecs, "Salt/Defs.lean": DEFS.replace("theorem uses_F : F 0 := rfl", "theorem uses_F : F 1 := rfl")}, [])
    expect("BODY a top-level command after a def is outside its hash",
           {**dbase, READS_FILE: drecs, "Salt/Defs.lean": DEFS.replace("#print axioms uses_F", "#print axioms F")}, [])
    expect("BODY a theorem's proof is still outside its hash",
           {**base, READS_FILE: allrecs, "Salt/Fulcrum.lean": LEAN.replace(":= rfl", ":= by rfl")}, [])
    # kent's LOWs on 847d4175: a column-0 `open … in` is a TERM inside a body unless a declaration follows it, and an
    # own-line attribute belongs to the declaration after it
    MODS = ("def G : Nat :=\nopen Nat in\nsucc 1\n\n"
            "def H : Nat := 1\n\nopen Nat in\ntheorem t2 : H = H := rfl\n\n"
            "def K : Nat := 2\n\n@[simp]\ntheorem t3 : K = K := rfl\n")
    mbase = {**base, "Salt/Mods.lean": MODS}
    mrepo = aan.Repo(build(mbase))
    g_now, h_now, k_now = (decl_statement(mrepo, f"Salt/Mods.lean::{n}")[1] for n in "GHK")
    arms += 1
    if (g_now, h_now, k_now) != ("def G : Nat := open Nat in succ 1", "def H : Nat := 1", "def K : Nat := 2"):
        fails.append(f"BODY modifier spans: G {g_now!r}, H {h_now!r}, K {k_now!r}")
    mrecs = (rec("r1", "papers/main.tex", sent_weakest, "Salt/Mods.lean::G", sha12(g_now)) +
             rec("r2", "papers/main.tex", sent_strong, "Salt/Mods.lean::H", sha12(h_now)) +
             rec("r3", "papers/main.tex", sent_chowla, "Salt/Mods.lean::K", sha12(k_now)) + rec("r4", "docs/RESULTS.md", sent_vmvt))
    expect("BODY modifier reads are green", {**mbase, READS_FILE: mrecs}, [])
    expect("BODY a term-level `open … in` inside a body stays in its hash",
           {**mbase, READS_FILE: mrecs, "Salt/Mods.lean": MODS.replace("succ 1", "succ 3")}, ["STALE-STATEMENT", "UNREAD"])
    expect("BODY an `open … in` before the next declaration is outside a def's hash",
           {**mbase, READS_FILE: mrecs, "Salt/Mods.lean": MODS.replace("open Nat in\ntheorem t2", "open List in\ntheorem t2")}, [])
    expect("BODY the next declaration's own-line attribute is outside a def's hash",
           {**mbase, READS_FILE: mrecs, "Salt/Mods.lean": MODS.replace("@[simp]\ntheorem t3", "@[simp, reducible]\ntheorem t3")}, [])
    # kent's read of fce7762a: the ONE-LINE form, `open Nat in succ 1` at column 0, is a term inside the body, and
    # `open Nat in theorem …` on one line is the next declaration's modifier
    ONE = ("def L : Nat :=\nopen Nat in succ 1\n\n"
           "def P : Nat := 3\n\nopen Nat in theorem t5 : P = P := rfl\n")
    obase = {**base, "Salt/One.lean": ONE}
    orepo = aan.Repo(build(obase))
    l_now, p_now = (decl_statement(orepo, f"Salt/One.lean::{n}")[1] for n in "LP")
    arms += 1
    if (l_now, p_now) != ("def L : Nat := open Nat in succ 1", "def P : Nat := 3"):
        fails.append(f"BODY one-line modifier spans: L {l_now!r}, P {p_now!r}")
    orecs = (rec("r1", "papers/main.tex", sent_weakest, "Salt/One.lean::L", sha12(l_now)) +
             rec("r2", "papers/main.tex", sent_strong, "Salt/One.lean::P", sha12(p_now)) +
             rec("r3", "papers/main.tex", sent_chowla) + rec("r4", "docs/RESULTS.md", sent_vmvt))
    expect("BODY one-line modifier reads are green", {**obase, READS_FILE: orecs}, [])
    expect("BODY a one-line term-level `open … in` stays in its hash",
           {**obase, READS_FILE: orecs, "Salt/One.lean": ONE.replace("in succ 1", "in succ 5")}, ["STALE-STATEMENT", "UNREAD"])
    expect("BODY a one-line `open … in theorem` is outside the def before it",
           {**obase, READS_FILE: orecs, "Salt/One.lean": ONE.replace("open Nat in theorem t5", "open List in theorem t5")}, [])
    # the baseline ratchet
    bl = "".join(f"{sha12(flat(s))}\t{p}\tcensus\n" for p, s in [("papers/main.tex", sent_weakest), ("papers/main.tex", sent_strong),
                                                              ("papers/main.tex", sent_chowla), ("docs/RESULTS.md", sent_vmvt)])
    expect("baseline makes it green", {**base, BASELINE_FILE: bl}, [])
    expect("baseline does not cover a NEW claim", {**base, BASELINE_FILE: bl,
           "docs/new.md": "This theorem is machine-checked and the weakest possible.\n"}, ["UNREAD"])
    expect("stale baseline", {**base, BASELINE_FILE: bl + "deadbeef0000\tdocs/RESULTS.md\tcensus\n"}, ["STALE-BASELINE"])
    # denials, ledgers and docstrings do not gate
    expect("denial passes", {"docs/a.md": "This is not machine-checked and nothing here is proven.\n"}, [])
    expect("ledger is counted not gated", {"docs/exploration/pilot.md": sent_weakest + "\n", LEDGERS_FILE: "docs/exploration/\n"}, [])
    # R2 (epoch 3): this arm said "docstring is counted not gated" and expected [] until 2026-10-22. It now expects UNREAD: see the R2 arms below.
    expect("R2 a docstring claim is GATED (was counted not gated)", {"Salt/A.lean": "/-- the weakest hypothesis, machine-checked -/\ntheorem a : True := trivial\n"}, ["UNREAD"])
    expect("vmvt alone is not a claim", {"docs/b.md": "The Vinogradov mean value theorem is a classical bound.\n"}, [])
    expect("correct scoped sentence still needs a read",
           {"docs/c.md": "The classical-exponent Vinogradov bound is machine-checked.\n"}, ["UNREAD"])
    # ---- the non-author read of PR 370 (F1-F4 and the minors), each a mutant
    def sentence_rec(rid, path, sn, decl, ss, author="author-a", reader="reader-b"):
        ssh = ss if re.fullmatch(r"[0-9a-f]{12}", ss) else sha12(ss)
        return "\t".join([rid, path, sha12(flat(sn)), decl, ssh, author, reader, "2026-10-20"]) + "\n"

    def lean_stmt(files, spec):
        return decl_statement(aan.Repo(build(files)), spec)[1]

    # F2: an inline code span is part of the hashed sentence
    rd = "A machine-checked proof of `Dich = TPC ∨ NoSiegelZeros`, conditional on one hypothesis.\n"
    rd_moved = rd.replace(" ∨ NoSiegelZeros", "")
    st = lean_stmt({"A.lean": LEAN}, "A.lean::fulcrum_minimal")
    recd = sentence_rec("f2", "README.md", rd.strip(), "A.lean::fulcrum_minimal", st)
    expect("F2 span-in-hash: unmoved is green", {"A.lean": LEAN, "README.md": rd, READS_FILE: recd}, [])
    expect("F2 span edited after the read", {"A.lean": LEAN, "README.md": rd_moved, READS_FILE: recd}, ["STALE-CLAIM", "UNREAD"])
    # F3: a binder default does not end the statement
    bd = "theorem probe (k : Nat := 3) (n : Nat) : n + k = k + n := by omega\n"
    bd2 = bd.replace("n + k = k + n", "n + k = n + k")
    sb = lean_stmt({"B.lean": bd}, "B.lean::probe")
    ok = isinstance(sb, str) and "n + k = k + n" in sb
    arms += 1
    if not ok:
        fails.append(f"F3 statement must reach the conclusion past a binder default, got {sb!r}")
    sent = "This is machine-checked."
    recb = sentence_rec("f3", "README.md", sent, "B.lean::probe", sb)
    expect("F3 conclusion edited after the read", {"B.lean": bd2, "README.md": sent + "\n", READS_FILE: recb}, ["STALE-STATEMENT", "UNREAD"])
    # F4: comments, strings and namespaces
    expect("F4a declared only in a block comment", {"C.lean": "/-\ntheorem ghost : True := trivial\n-/\n", "README.md": sent + "\n",
           READS_FILE: sentence_rec("f4a", "README.md", sent, "C.lean::ghost", "0" * 12)}, ["NO-STATEMENT", "UNREAD"])
    expect("F4d declared only in a string", {"C.lean": 'def s := "\ntheorem ghost : True := trivial\n"\n', "README.md": sent + "\n",
           READS_FILE: sentence_rec("f4d", "README.md", sent, "C.lean::ghost", "0" * 12)}, ["NO-STATEMENT", "UNREAD"])
    live = "-- theorem probe : 1 = 1 := rfl\ntheorem probe : 2 = 2 := rfl\n"
    sl = lean_stmt({"D.lean": live}, "D.lean::probe")
    arms += 1
    if sl is None or "2 = 2" not in sl:
        fails.append(f"F4b the live statement must be hashed, not the commented-out copy: {sl!r}")
    recl = sentence_rec("f4b", "README.md", sent, "D.lean::probe", sl)
    expect("F4b live edited, comment above untouched", {"D.lean": live.replace("2 = 2", "2 = 3"), "README.md": sent + "\n", READS_FILE: recl},
           ["STALE-STATEMENT", "UNREAD"])
    two = "namespace A\ntheorem probe : 1 = 1 := rfl\nend A\nnamespace B\ntheorem probe : 2 = 2 := rfl\nend B\n"
    expect("F4c bare name matching two declarations", {"E.lean": two, "README.md": sent + "\n",
           READS_FILE: sentence_rec("f4c", "README.md", sent, "E.lean::probe", "0" * 12)}, ["AMBIGUOUS", "UNREAD"])
    sa = lean_stmt({"E.lean": two}, "E.lean::A.probe")
    expect("F4c qualified name reads the right one and survives an edit to the other",
           {"E.lean": two.replace("2 = 2", "2 = 4"), "README.md": sent + "\n", READS_FILE: sentence_rec("f4c2", "README.md", sent, "E.lean::A.probe", sa)}, [])
    # minors: the author/reader comparison and an empty author
    recs = sentence_rec("m1", "README.md", sent, "A.lean::fulcrum_minimal", st)
    for label, rdr in (("trailing dot", "author-a."), ("parenthesised role", "author-a (helm)"), ("case", "AUTHOR-A")):
        expect(f"self-read via {label}", {"A.lean": LEAN, "README.md": sent + "\n",
               READS_FILE: sentence_rec("m1", "README.md", sent, "A.lean::fulcrum_minimal", st, reader=rdr)}, ["SELF-READ", "UNREAD"])
    expect("empty author", {"A.lean": LEAN, "README.md": sent + "\n",
           READS_FILE: sentence_rec("m2", "README.md", sent, "A.lean::fulcrum_minimal", st, author="-")}, ["BAD-RECORD", "UNREAD"])
    # lexicon: phrasings the read found passing the README carrier
    for ph in ("A sorry-free Lean proof of the bound.", "The dichotomy is formally established in Lean.", "Every step is mechanically checked."):
        expect(f"README phrasing: {ph[:30]}", {"README.md": ph + "\n"}, ["UNREAD"])
    expect("the same phrasing in a working doc is not a claim", {"docs/w.md": "A sorry-free Lean proof of the bound.\n"}, [])
    # F1: the baseline and the ledger prefixes only shrink against the base
    def ratchet_case(base_files, head_files):
        d = build(base_files)
        git(d, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "base")
        for rel, txt in head_files.items():
            with open(os.path.join(d, rel), "w", encoding="utf-8", newline="") as fh:
                fh.write(txt)
        git(d, "add", "-A")
        return sorted({c for _, _, c, _ in ratchet(d, "HEAD")})

    bl0 = f"{sha12('old claim')}\tREADME.md\tpredates\n"
    bl1 = bl0 + f"{sha12('new claim')}\tREADME.md\tpredates\n"
    nm = {BASELINE_FILE: bl0, LEDGERS_FILE: "docs/exploration/\n"}
    for name, head, want in (
            ("F1 a baseline line added", {BASELINE_FILE: bl1}, ["BASELINE-GROWN"]),
            ("F1 a ledger prefix added", {LEDGERS_FILE: "docs/exploration/\npapers/new/\n"}, ["LEDGER-GROWN"]),
            ("F1 a baseline line removed (shrink)", {BASELINE_FILE: ""}, []),
            ("F1 a class edit only", {BASELINE_FILE: bl0.replace("predates", "shape")}, []),
            ("F1 unchanged", {}, [])):
        arms += 1
        got = ratchet_case(nm, head)
        if got != want:
            fails.append(f"{name}: wanted {want}, got {got}")
    arms += 1
    if ratchet_case({"x": "1"}, {BASELINE_FILE: bl1, LEDGERS_FILE: "docs/\n"}):
        fails.append("F1 a file absent at the base is a birth and must be allowed once")
    # ---- the second read (N1-N4)
    d = build({"x": "1"})
    arms += 1
    try:
        ratchet(d, "origin/nonexistent")
        fails.append("N1 an unresolvable --base must refuse, not print OK")
    except SystemExit as e:
        if e.code != 2:
            fails.append(f"N1 an unresolvable --base must exit 2 (usage/broken), got {e.code!r}")
    sq = 'theorem q (h : s = "abc") : True := trivial\n'
    s1 = lean_stmt({"S.lean": sq}, "S.lean::q")
    s2 = lean_stmt({"S.lean": sq.replace("abc", "abcd")}, "S.lean::q")
    arms += 1
    if s1 == s2:
        fails.append("N2 a string literal inside a statement must be part of the hash")
    ch = "def q : Char := '\"'\ndef r : String := \"\ntheorem ghost : True := trivial\n\"\n"
    expect("N3 char literal does not open a string", {"T.lean": ch, "README.md": sent + "\n",
           READS_FILE: sentence_rec("n3", "README.md", sent, "T.lean::ghost", "0" * 12)}, ["NO-STATEMENT", "UNREAD"])
    mu = "namespace Outer\nnamespace A\nmutual\ntheorem u : True := trivial\nend\ntheorem probe : 1 = 1 := rfl\nend A\nend Outer\n"
    sm = lean_stmt({"M.lean": mu}, "M.lean::Outer.A.probe")
    arms += 1
    if sm is None:
        fails.append("N4 a `mutual ... end` must not pop the enclosing namespace")
    # ---- THE SPLITTER (desk O88, 2026-10-21): the shapes paris measured on x86lean's paper, red against the old split
    def n_claims(files):
        return len(scan(build(files))[1])

    ca, cb = "The first result is machine-checked in Lean.", "The second result is machine-checked in Lean."
    texf = lambda body: {"paper/p.tex": "\\begin{document}\n" + body + "\n\\end{document}\n"}
    # S1 a \src tag rides after its sentence's period and ends in `}`: it is a boundary
    arms += 1
    if n_claims(texf(ca + " \\src{docs/X.md 1b} " + cb + " \\src{docs/Y.md 2}")) != 2:
        fails.append("S1 a sentence after a \\src{...} tag must be its own claim, not fused into the one before it")
    # S2 a closing quote after the period (TeX `''`, ASCII `"`) and a closing bracket are boundaries
    for label, q in (("tex quote", "''"), ("ascii quote", '"'), ("paren", ")")):
        arms += 1
        if n_claims(texf(ca[:-1] + "." + q + " " + cb)) != 2:
            fails.append(f"S2 {label}: a sentence after a closing {label} must be its own claim")
    # S3 the \src tag stays WITH the sentence before it: editing the tag moves THAT sentence's hash and no other
    def hashes(files):
        return {k[1] for k in scan(build(files))[1]}
    h1 = hashes(texf(ca + " \\src{docs/X.md 1b} " + cb))
    h2 = hashes(texf(ca + " \\src{docs/X.md 1c} " + cb))
    arms += 1
    if len(h1 & h2) != 1 or len(h1) != 2:
        fails.append(f"S3 a \\src edit must move exactly the sentence it rides with: {sorted(h1)} vs {sorted(h2)}")
    # S4 CONTROLS: an abbreviation and a plain one-sentence paragraph are not over-split
    arms += 1
    if n_claims(texf("It is machine-checked, e.g. in the Lean kernel, and nothing else.")) != 1:
        fails.append("S4 a sentence with an inner 'e.g.' must stay ONE claim")

    # ---- THE MIGRATION ARM of the ratchet: a split of a REMOVED baseline row is allowed, nothing else is
    fused = texf(ca + " \\src{docs/X.md 1b} " + cb)
    def old_hash_of_fused():
        t = fused["paper/p.tex"]
        prose = next(iter(prose_of("paper/p.tex", t)))
        return sha12([sn for sn, _, _ in claim_sentences(prose, is_headline("paper/p.tex"), legacy=True)][0])
    hf = old_hash_of_fused()
    hnew = sorted(hashes(fused))
    bl_fused = f"{hf}\tpaper/p.tex\tpredates\n"
    bl_split = "".join(f"{h}\tpaper/p.tex\tpredates\n" for h in hnew)
    bl_extra = bl_fused + f"{hnew[0]}\tpaper/p.tex\tpredates\n"
    arms += 1
    if len(hnew) != 2 or hf in hnew:
        fails.append("M0 the fixture must be a fused span under the old split and two claims under the new")
    for name, head_bl, want in (
            ("M1 a fused row replaced by its split pieces is a MIGRATION", bl_split, []),
            ("M2 an unrelated added row is still refused", bl_split + f"{sha12('a brand new claim')}\tpaper/p.tex\tpredates\n", ["BASELINE-GROWN"]),
            ("M3 a sub-span row added while the fused row is KEPT is still refused", bl_extra, ["BASELINE-GROWN"]),
            ("M4 a row for a path whose base row was not removed is still refused", bl_split.replace("paper/p.tex", "paper/q.tex"), ["BASELINE-GROWN"])):
        arms += 1
        got = ratchet_case({BASELINE_FILE: bl_fused, **fused}, {BASELINE_FILE: head_bl})
        if got != want:
            fails.append(f"{name}: wanted {want}, got {got}")
    # systems' attacks A1, A2, A5 (desk O88): the migration moves cut points and never removes or edits text
    arms += 1
    edit = texf(ca + " \\src{docs/X.md 1b} " + cb.replace("second", "second, unconditional,"))
    got = ratchet_case({BASELINE_FILE: bl_fused, **fused}, {BASELINE_FILE: "".join(f"{h}\tpaper/p.tex\tpredates\n" for h in sorted(hashes(edit))), **edit})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"A1 an EDITED removed span must not migrate: {got}")
    arms += 1
    dropq = texf(cb)
    got = ratchet_case({BASELINE_FILE: bl_fused, **fused}, {BASELINE_FILE: f"{sorted(hashes(dropq))[0]}\tpaper/p.tex\tpredates\n", **dropq})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"A2 deleting the qualifier half of a removed span and baselining the rest must be refused: {got}")
    arms += 1
    two = {**fused, "paper/q.tex": fused["paper/p.tex"]}
    got = ratchet_case({BASELINE_FILE: bl_fused, **two}, {BASELINE_FILE: "".join(f"{h}\tpaper/q.tex\tpredates\n" for h in hnew)})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"A5a a removed row in file A must not license rows in file B: {got}")
    arms += 1
    got = ratchet_case({BASELINE_FILE: bl_fused, **fused}, {BASELINE_FILE: bl_split + bl_split})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"A5b a duplicate row (one license spent twice) must be refused: {got}")
    arms += 1
    if not any("TOUCHES check_prose_lean.py" in x and "reviewed by its diff" in x and "NOT one blob" in x and "reaches no other" in x
               for x in limits({"carriers": 0, "claims": 0, "read": 0, "baselined": 0, "ledger_files": 0, "ledger_claims": 0, "docstring_claims": 0}, [])):
        fails.append("A4 the limits line must say a PR touching the checker is reviewed by its diff and that its copies are not one blob")
    # systems' A6 and A7 (blob 820e3b8ee95a FAIL): a bare copy of a migrated piece must not ride in on the migration
    bare = cb
    a6 = texf(ca + " \\src{docs/X.md 1b} " + cb + "\n\n" + bare)
    arms += 1
    got = ratchet_case({BASELINE_FILE: bl_fused, **fused}, {BASELINE_FILE: "".join(f"{h}\tpaper/p.tex\tpredates\n" for h in sorted(hashes(a6))), **a6})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"A6 an intact span migrated AND its claim piece copied alone elsewhere in the file must be refused: {got}")
    a7 = texf("\\iffalse " + ca + " \\src{docs/X.md 1b} " + cb + " \\fi\n\n" + bare)
    arms += 1
    got = ratchet_case({BASELINE_FILE: bl_fused, **texf("\\iffalse " + ca + " \\src{docs/X.md 1b} " + cb + " \\fi")}, {BASELINE_FILE: "".join(f"{h}\tpaper/p.tex\tpredates\n" for h in sorted(hashes(a7))), **a7})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"A7 the intact span inside \\iffalse and its claim piece in the visible prose must be refused: {got}")
    arms += 1
    if not any("LICENSES EVERY COPY" in x for x in limits({"carriers": 0, "claims": 0, "read": 0, "baselined": 0, "ledger_files": 0, "ledger_claims": 0, "docstring_claims": 0}, [])):
        fails.append("A6b the limits line must declare that a baseline row licenses every copy of its sentence and that \\iffalse counts as prose")
    # M5 (systems' A3) the removed span stays INTACT at HEAD and a NEW standalone sentence that merely APPEARS inside it is added: still refused
    quoted = "Note that the claim is machine-checked in Lean proves nothing."
    inner = "Note that the claim is machine-checked in Lean"
    arms += 1
    got = ratchet_case({BASELINE_FILE: f"{sha12(quoted)}\tpaper/p.tex\tpredates\n", **texf(quoted)},
                       {BASELINE_FILE: f"{sha12(inner)}\tpaper/p.tex\tpredates\n", **texf(quoted + "\n\n" + inner)})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"M5 a sentence that only appears inside a removed span must be refused: {got}")

    # ---- R5 + R2 (desk O88, council 2026-10-22 items 3 and 5): the widened lexicon, the gated docstrings, the WIDENING arm of the ratchet
    def epoch_claims(prose, rel="README.md", epoch=None, **kw):
        return len(claim_sentences(prose, is_headline(rel, epoch), epoch=epoch, **kw))

    # R5a the three nouns are claim words in a HEADLINE carrier at epoch 2 and were not at epoch 1; a working doc is untouched
    nouns = "The theorem holds for every prime in the range."
    arms += 1
    if not (epoch_claims(nouns, epoch=2) == 1 and epoch_claims(nouns, epoch=1) == 0):
        fails.append("R5a 'theorem' must be a claim word in a README at epoch 2 and not at epoch 1")
    for noun in ("proof", "lemma"):
        arms += 1
        if not (epoch_claims(f"The {noun} is complete and short.", epoch=2) == 1 and epoch_claims(f"The {noun} is complete and short.", epoch=1) == 0):
            fails.append(f"R5a '{noun}' must be a claim word in a README at epoch 2 and not at epoch 1")
    expect("R5a a working doc is not a headline carrier for the nouns", {"docs/w.md": nouns + "\n"}, [])
    expect("R5a a README is", {"README.md": nouns + "\n"}, ["UNREAD"])
    # R5c a RESULTS.md is a headline carrier at epoch 2 (the same sentence is a claim there, not in a working doc)
    expect("R5c RESULTS.md is a headline carrier", {"docs/RESULTS.md": nouns + "\n"}, ["UNREAD"])
    arms += 1
    if is_headline("docs/RESULTS.md", 1) or not is_headline("docs/RESULTS.md", 2):
        fails.append("R5c RESULTS.md must be a headline carrier from epoch 2 and not before")
    # R5b the three shapes, each in a WORKING doc (a shape needs no headline carrier)
    for label, sn in (("main conjecture", "This is the main conjecture of the programme."),
                      ("never free", "The exchange is never free and its price is a sum."),
                      ("pays in", "Every derivation pays in pretense."),
                      ("costs exactly", "The step costs exactly one hypothesis."),
                      ("optimal hypothesis", "This is the least hypothesis that suffices.")):
        expect(f"R5b shape: {label}", {"docs/w.md": sn + "\n"}, ["UNREAD"])
        arms += 1
        if epoch_claims(sn, "docs/w.md", epoch=1):
            fails.append(f"R5b '{label}' must NOT be a claim at epoch 1")
    # R2 the docstring lexicon: the headline words and the shapes, and NOT the nouns (a docstring names its theorem)
    expect("R2 a docstring that only says theorem is not a claim", {"Salt/B.lean": "/-- this theorem bounds the error term -/\ntheorem bound_b : True := trivial\n"}, [])
    ds_sn = "the weakest hypothesis, machine-checked"
    ds_files = {"Salt/A.lean": "/-- " + ds_sn + " -/\ntheorem a : True := trivial\n"}
    ds_bl = f"{sha12(flat(ds_sn))}\tSalt/A.lean\tdocstring\n"
    expect("R2 a baselined docstring claim is green", {**ds_files, BASELINE_FILE: ds_bl}, [])
    expect("R2 a docstring baseline row whose sentence is gone is stale", {"Salt/A.lean": "/-- nothing here -/\ntheorem a : True := trivial\n", BASELINE_FILE: ds_bl}, ["STALE-BASELINE"])
    expect("R2 a NEW docstring claim is not covered by the baseline", {"Salt/A.lean": "/-- " + ds_sn + " -/\ntheorem a : True := trivial\n/-- sorry-free and the weakest of all -/\ntheorem a2 : True := trivial\n", BASELINE_FILE: ds_bl}, ["UNREAD"])
    # R2 the cited tier: a README that names the declaration marks its docstring claim for reading first
    cite_files = {"Salt/Cited.lean": "/-- the weakest hypothesis, machine-checked -/\ntheorem fulcrum_gap_cited : True := trivial\n",
                  "README.md": "See `fulcrum_gap_cited` for the statement.\n"}
    arms += 1
    tiers = scan(build(cite_files))[2]["tiers"]
    if sorted(tiers.values()) != ["docstring-cited"]:
        fails.append(f"R2 a docstring on a declaration a README names must be tiered docstring-cited: {tiers}")
    arms += 1
    tiers = scan(build({**cite_files, "README.md": "Nothing is named here.\n"}))[2]["tiers"]
    if sorted(tiers.values()) != ["docstring"]:
        fails.append(f"R2 a docstring on a declaration no carrier names must be tiered docstring: {tiers}")
    # ---- THE WIDENING ARM. The base copy of this file carries LEXICON_EPOCH; the fixtures write one into the base tree.
    CHK = "scripts/check_prose_lean.py"
    OLD = f"{sha12('an older accepted claim')}\tREADME.md\tpredates\n"      # a baseline must EXIST at the base, or the change is a birth
    # A BASE CHECKER IS REAL: this file's own source with the epoch line rewritten (the code keeps every earlier epoch, which is the
    # declared invariant), plus its check_verification_claims. widening() imports it and asks it, so the fixtures exercise the real path.
    SELF_SRC = open(os.path.abspath(__file__), encoding="utf-8").read()
    VSRC = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "check_verification_claims.py"), encoding="utf-8").read()

    def base_checker(n, patch=None, raw=None):
        t = raw if raw is not None else re.sub(r"(?m)^LEXICON_EPOCH = \d+$", f"LEXICON_EPOCH = {n}", SELF_SRC, count=1)
        if patch:
            assert patch[0] in t, patch[0]
            t = t.replace(*patch)
        return {CHK: t, "scripts/check_verification_claims.py": VSRC, BASELINE_FILE: OLD}

    base_e1, base_e2, base_e3 = base_checker(1), base_checker(2), base_checker(3)
    dbase = {"docs/w.md": "A line.\n\n" + nouns + "\n"}                       # a README-free tree: a noun in a working doc is NOT a claim
    rbase = {"README.md": "Intro.\n\n" + nouns + "\n"}                            # the same sentence in a README: a claim at epoch 2 only
    wl = OLD + f"{sha12(flat(nouns))}\tREADME.md\tlexicon-e2\n"
    for name, base_f, head_f, want in (
            ("W1 a debt sentence that predates the widening is licensed", {**rbase, **base_e1}, {BASELINE_FILE: wl}, []),
            ("W2 the epoch NOT raised: the same row is refused", {**rbase, **base_e2}, {BASELINE_FILE: wl}, ["BASELINE-GROWN"]),
            ("W3 a NEW sentence added in the same change is refused", {**rbase, **base_e1},
             {"README.md": "Intro.\n\n" + nouns + "\n\nThe lemma is short and clean.\n",
              BASELINE_FILE: wl + f"{sha12(flat('The lemma is short and clean.'))}\tREADME.md\tlexicon-e2\n"}, ["BASELINE-GROWN"]),
            ("W4 a COPY of a licensed sentence added elsewhere in its file is refused", {**rbase, **base_e1},
             {"README.md": "Intro.\n\n" + nouns + "\n\n" + nouns + "\n", BASELINE_FILE: wl}, ["BASELINE-GROWN"]),
            ("W5 a sentence the OLD lexicon already caught is refused", {"README.md": "It is machine-checked.\n", **base_e1},
             {BASELINE_FILE: OLD + f"{sha12('It is machine-checked.')}\tREADME.md\tlexicon-e2\n"}, ["BASELINE-GROWN"]),
            ("W6 a row for a path the sentence is not in is refused", {**rbase, **base_e1, "docs/other.md": "x\n"},
             {BASELINE_FILE: OLD + f"{sha12(flat(nouns))}\tdocs/other.md\tlexicon-e2\n"}, ["BASELINE-GROWN"]),
            ("W6b a row for a sentence that is NOT a claim even at head is refused", {"README.md": "Intro.\n\nThis is a plain sentence.\n", **base_e1},
             {BASELINE_FILE: OLD + f"{sha12('This is a plain sentence.')}\tREADME.md\tlexicon-e2\n"}, ["BASELINE-GROWN"]),
            ("W7 an unrelated added row is still refused", {**rbase, **base_e1}, {BASELINE_FILE: wl + f"{sha12('a brand new claim')}\tREADME.md\tx\n"}, ["BASELINE-GROWN"])):
        arms += 1
        got = ratchet_case(base_f, head_f)
        if got != want:
            fails.append(f"{name}: wanted {want}, got {got}")
    # W8 a docstring row: licensed when the docstring sentence existed at the base and the base (epoch 1) did not gate docstrings
    dsb = {"Salt/A.lean": "/-- " + ds_sn + " -/\ntheorem a : True := trivial\n", **base_e2}
    arms += 1
    got = ratchet_case(dsb, {BASELINE_FILE: OLD + ds_bl})
    if got != []:
        fails.append(f"W8 a docstring claim that existed at an epoch-2 base (docstrings counted, not gated) is licensed by the widening: {got}")
    arms += 1
    got = ratchet_case({**dsb, **base_e3}, {BASELINE_FILE: OLD + ds_bl})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"W9 the same docstring row at an epoch-3 base (already gated) is refused: {got}")
    arms += 1
    got = ratchet_case({"Salt/A.lean": "/-- nothing -/\ntheorem a : True := trivial\n", **base_e2},
                       {"Salt/A.lean": "/-- " + ds_sn + " -/\ntheorem a : True := trivial\n", BASELINE_FILE: OLD + ds_bl})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"W10 a docstring claim WRITTEN in the same change is not predating debt: {got}")
    # ---- systems' F1-F3 (non-author read of the R5 widening arm, 2026-10-22): each driven red first
    # F1 hidden at base, unhidden at the epoch change: the file CHANGED, so the row is refused (TeX \\iffalse counts as prose at base)
    hid = "Intro.\n\n\\iffalse " + nouns + " \\fi\n"
    unh = "Intro.\n\n" + nouns + "\n"
    arms += 1
    got = ratchet_case({"papers/p.tex": "\\begin{document}\n" + hid + "\\end{document}\n", **base_e1},
                       {"papers/p.tex": "\\begin{document}\n" + unh + "\\end{document}\n",
                        BASELINE_FILE: OLD + f"{sha12(flat(nouns))}\tpapers/p.tex\tlexicon-e2\n"})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"F1 a sentence hidden at the base and unhidden in the epoch change must be refused: {got}")
    # F2 the epoch token must be ONE plain column-0 line; every other shape closes the arm
    for label, src, want in (("plain", "LEXICON_EPOCH = 2\n", 2), ("absent token = epoch 1", "x = 1\n", 1),
                             ("annotated", "LEXICON_EPOCH: int = 2\n", None), ("indented", "    LEXICON_EPOCH = 2\n", None),
                             ("a docstring quotes a column-0 line above the real one", '"""\nLEXICON_EPOCH = 1\n"""\nLEXICON_EPOCH = 2\n', None),
                             ("no file", None, None)):
        arms += 1
        if epoch_of(src) != want:
            fails.append(f"F2 epoch_of({label}) must be {want!r}, got {epoch_of(src)!r}")
    arms += 1
    got = ratchet_case({**rbase, **base_checker(2, raw=SELF_SRC.replace("LEXICON_EPOCH = 4", "LEXICON_EPOCH: int = 2", 1)), }, {BASELINE_FILE: wl})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"F2 a base whose epoch line is annotated must close the arm, not open it: {got}")
    # F3 the base lexicon is the BASE checker's own: a base that already saw the nouns (epoch line 1, nouns on) refuses the row,
    # whatever this file's epoch-1 table says
    arms += 1
    got = ratchet_case({**rbase, **base_checker(1, patch=("if ep >= 2 and not docstring:", "if ep >= 1 and not docstring:"))}, {BASELINE_FILE: wl})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"F3 a row the BASE gate already refused must not be licensed, whatever the head's epoch table says: {got}")
    # ---- systems' G1-G2 (non-author read of R2, 2026-10-22; desk AEG): the base checker is imported in ISOLATION from this process.
    # A base checker that imports a THIRD sibling module must get the BASE tree's copy, never this process's (from a head directory on
    # sys.path, or from sys.modules), and an import resolved outside the base tree and the stdlib closes the arm. THIRD is the sibling.
    import types
    THIRD = "prose_g2_third"
    imp_line = "import check_verification_claims as aan  # noqa: E402\n"
    gate_line = "if ep >= 2 and not docstring:"

    def third_base(base_on, lazy=False, carried=True):
        if lazy:
            patch_src = SELF_SRC.replace(gate_line, f"if (ep >= 2 or __import__({THIRD!r}).NOUNS_ON) and not docstring:", 1)
        else:
            patch_src = SELF_SRC.replace(imp_line, imp_line + f"import {THIRD}  # noqa: E402\n", 1).replace(
                gate_line, f"if (ep >= 2 or {THIRD}.NOUNS_ON) and not docstring:", 1)
        f = base_checker(1, raw=re.sub(r"(?m)^LEXICON_EPOCH = \d+$", "LEXICON_EPOCH = 1", patch_src, count=1))
        if carried:
            f[f"scripts/{THIRD}.py"] = f"NOUNS_ON = {base_on}\n"
        return f

    def with_head_third(fn, route):
        """Run fn() with THIS process holding a HEAD copy of THIRD that says NOUNS_ON = False, by `route`: 'path' (a directory on
        sys.path, as the head's own scripts/ is) or 'modules' (already imported). Restores both afterwards."""
        hd = tempfile.mkdtemp(prefix="prose-lean-headthird-")
        saved_path, had = list(sys.path), sys.modules.pop(THIRD, None)
        try:
            if route == "here":
                hd2 = os.path.join(os.path.dirname(os.path.abspath(__file__)), THIRD + ".py")
                with open(hd2, "w", encoding="utf-8", newline="") as fh:
                    fh.write("NOUNS_ON = False\n")
            elif route == "path":
                with open(os.path.join(hd, THIRD + ".py"), "w", encoding="utf-8", newline="") as fh:
                    fh.write("NOUNS_ON = False\n")
                sys.path.insert(0, hd)
            else:
                m = types.ModuleType(THIRD)
                m.NOUNS_ON = False
                sys.modules[THIRD] = m
            return fn()
        finally:
            sys.path[:] = saved_path
            sys.modules.pop(THIRD, None)
            if had is not None:
                sys.modules[THIRD] = had
            shutil.rmtree(hd, ignore_errors=True)
            if route == "here":
                os.remove(os.path.join(os.path.dirname(os.path.abspath(__file__)), THIRD + ".py"))

    for name, kw, route, want in (
            ("G2-control the base's own THIRD says nouns OFF: the row is licensed (the base loaded and was asked)", {"base_on": False}, "path", []),
            ("G2a path route: the head's THIRD on sys.path must not stand in for the base's", {"base_on": True}, "path", ["BASELINE-GROWN"]),
            ("G2b sys.modules route: the head's imported THIRD must not stand in for the base's", {"base_on": True}, "modules", ["BASELINE-GROWN"]),
            ("G2c a THIRD the base tree does not carry, resolved from the head: the arm closes", {"base_on": True, "carried": False}, "path", ["BASELINE-GROWN"]),
            ("G2c-here the same, the head copy in THIS checker's own scripts dir (production shape)", {"base_on": True, "carried": False}, "here", ["BASELINE-GROWN"]),
            ("G2d-here a LAZY import, the head copy in THIS checker's own scripts dir", {"base_on": True, "lazy": True}, "here", ["BASELINE-GROWN"]),
            ("G2d a LAZY import inside the base's scan() gets the base's THIRD", {"base_on": True, "lazy": True}, "path", ["BASELINE-GROWN"])):
        arms += 1
        got = with_head_third(lambda: ratchet_case({**rbase, **third_base(**kw)}, {BASELINE_FILE: wl}), route)
        if got != want:
            fails.append(f"{name}: wanted {want}, got {got}")
    # G1 the base import leaves this process's sys.path and sys.modules exactly as it found them (no stale tmp entry, no base module)
    arms += 1
    p0, m0 = list(sys.path), set(sys.modules)
    with_head_third(lambda: ratchet_case({**rbase, **third_base(base_on=True)}, {BASELINE_FILE: wl}), "modules")
    if sys.path != p0 or {k for k in set(sys.modules) - m0 if k in (THIRD, "check_prose_lean_base")}:
        fails.append(f"G1 sys.path/sys.modules must be restored whole: path +{[x for x in sys.path if x not in p0]} -{[x for x in p0 if x not in sys.path]}")
    # G1b/G1c (systems, on kent's candidate): after ONE base_module call, no module the base loaded from its tmp tree survives in this
    # process (a base-only sibling must not become what a later head import gets), and every head module it popped is the SAME object again.
    dg = build({**rbase, **third_base(base_on=True)})
    git(dg, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "base")
    sys.modules.pop(THIRD, None)
    aan_before = sys.modules.get("check_verification_claims")
    bm_g = base_module(dg, "HEAD")
    arms += 1
    leaked = [k for k, m in list(sys.modules.items()) if "prose-lean-base-" in (getattr(m, "__file__", None) or "")]
    if bm_g is None or THIRD in sys.modules or leaked:
        fails.append(f"G1b no base module may survive the call: loaded={bm_g is not None} third-in-sys.modules={THIRD in sys.modules} leaked={leaked}")
    arms += 1
    if sys.modules.get("check_verification_claims") is not aan_before:
        fails.append("G1c the head's check_verification_claims must be the same object after the call")
    arms += 1
    if not any("WIDENING" in x for x in limits({"carriers": 0, "claims": 0, "read": 0, "baselined": 0, "ledger_files": 0, "ledger_claims": 0, "docstring_claims": 0, "tiers": {}}, [])):
        fails.append("W11 the limits line must declare the widening arm")
    # W12: the one-file repository of base_claim_shas is made in ITS OWN directory, whatever GIT_DIR and GIT_INDEX_FILE the caller exports
    #   (a hook's do): its `init` and `add -A` wrote in the caller's repository and left the caller's index naming one scratch file.
    vic = build(rbase); bare_view = base_claim_shas(sys.modules[__name__], dg, "HEAD", "README.md", rbase["README.md"])
    look = lambda: [open(os.path.join(vic, ".git", f), "rb").read() for f in ("index", "config", "HEAD")]
    before, planted = look(), {"GIT_DIR": os.path.join(vic, ".git"), "GIT_INDEX_FILE": os.path.join(vic, ".git", "index")}
    os.environ.update(planted)
    try:
        view = base_claim_shas(sys.modules[__name__], dg, "HEAD", "README.md", rbase["README.md"])
        kept = {k: os.environ.get(k) for k in planted}
    finally:
        for k in planted:
            os.environ.pop(k, None)
    arms += 1
    if not bare_view or view != bare_view or look() != before or kept != planted:
        fails.append(f"W12 a caller's GIT_DIR: view {view} want {bare_view}, planted repository {'unchanged' if look() == before else 'WRITTEN'}, the caller's variables kept {kept == planted}")
    # W12b (reader-gemini's LOW on saltbench #557): the ledger list is read BEFORE the caller's variables are put aside, so it is the one of the
    #   repository they name, as for every other git call here. Only the planted repository holds a list, and it takes README.md out of the claims.
    vled = build({**rbase, LEDGERS_FILE: "README.md\n"})
    git(vled, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "base")
    os.environ.update(GIT_DIR=os.path.join(vled, ".git"), GIT_INDEX_FILE=os.path.join(vled, ".git", "index"))
    try:
        view = base_claim_shas(sys.modules[__name__], dg, "HEAD", "README.md", rbase["README.md"])
    finally:
        for k in planted:
            os.environ.pop(k, None)
    arms += 1
    if view != set():
        fails.append(f"W12b the ledger list of the repository a caller's GIT_DIR names is the one that counts: view {view}, want none")
    # ---- AEG G1-G3 + G5 (systems' R2 read, 2026-10-22, seat fab693d3d; desk AEG): the base-module hardening, each arm RED before its fix
    def commit(d):
        git(d, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "base")

    here_dir = os.path.dirname(os.path.abspath(__file__))
    sib_base = base_checker(1)
    third = {**sib_base, CHK: sib_base[CHK].replace("import re\n", "import re\nimport third_sibling\nTHIRD = third_sibling.MARK\n", 1),
             "scripts/third_sibling.py": "MARK = 'BASE-COPY'\n"}
    assert third[CHK] != sib_base[CHK]
    d = build(third); commit(d)
    arms += 1
    bm = base_module(d, "HEAD")
    got = getattr(bm, "THIRD", None) if bm is not None else None
    if got != "BASE-COPY":
        fails.append(f"G2 a base that ships a THIRD sibling module must import ITS copy of it, not the head's: got {got!r}")
    # G2b: a base whose import resolves to a sibling of THIS (head) checker, which the base does not ship. The head directory is a FAKE one built here, so
    # the arm cannot be skipped in a checkout that happens to hold no other script (its first cut chose a real sibling and silently ran in none of my mutants).
    fake_head = tempfile.mkdtemp(prefix="prose-lean-head-")
    with open(os.path.join(fake_head, "zz_head_sibling.py"), "w", encoding="utf-8", newline="") as fh:
        fh.write("MARK = 'HEAD-COPY'\n")
    leak = {**sib_base, CHK: sib_base[CHK].replace("import re\n", "import re\nimport zz_head_sibling\n", 1)}
    assert leak[CHK] != sib_base[CHK]
    d = build(leak); commit(d)
    _real_file, _real_path = globals()["__file__"], list(sys.path)
    globals()["__file__"] = os.path.join(fake_head, "check_prose_lean.py")
    sys.path.insert(0, fake_head)
    try:
        arms += 1
        got = base_module(d, "HEAD")
    finally:
        globals()["__file__"] = _real_file
        sys.path[:] = _real_path
        sys.modules.pop("zz_head_sibling", None)
        shutil.rmtree(fake_head, ignore_errors=True)
    if got is not None:
        fails.append("G2 a base whose import resolves to a sibling of the HEAD checker (the base ships none) must CLOSE the arm (None): it fails open")
    before_path = list(sys.path)
    ins = {**sib_base, CHK: sib_base[CHK].replace("import re\n", "import re\nimport sys as _s, os as _o\n_s.path.insert(0, _o.path.dirname(_o.path.abspath(__file__)))\n", 1)}
    assert ins[CHK] != sib_base[CHK]
    d = build(ins); commit(d)
    arms += 1
    base_module(d, "HEAD")
    if sys.path != before_path:
        fails.append("G1 base_module must leave sys.path exactly as it found it (a base that inserts its own dir a second time left a deleted tmp dir at sys.path[0])")
    sys.path[:] = before_path
    boom = {**sib_base, CHK: sib_base[CHK].replace("import re\n", "import re\nraise SystemExit(3)\n", 1)}
    assert boom[CHK] != sib_base[CHK]
    d = build(boom); commit(d)
    arms += 1
    try:
        got = base_module(d, "HEAD")
    except BaseException as e:
        got = "CRASHED " + type(e).__name__
    if got is not None:
        fails.append(f"G3 a SystemExit in the base's import must CLOSE the arm (None), not escape: {got!r}")
    # G3b a crash INSIDE the sandbox block (the caller's code, e.g. a scan() that dies) must not escape and must distrust the result
    d = build(sib_base); commit(d)
    arms += 1
    try:
        with _base_sandbox(d, "HEAD") as _bx:
            raise RuntimeError("caller crashed inside the sandbox")
        got = (_bx.mod is None, _bx.leaked)
    except BaseException as e:
        got = "CRASHED " + type(e).__name__
    if got != (True, True):
        fails.append(f"G3b a crash inside the sandbox block must close the result (mod None, leaked True) and not escape: {got!r}")
    arms += 1
    try:
        got = ratchet_case({**rbase, **base_checker(1, patch=("def scan(root):\n", "def scan(root):\n    raise RuntimeError('base scan crashed')\n"))}, {BASELINE_FILE: wl})
    except BaseException as e:
        got = "CRASHED " + type(e).__name__
    if got != ["BASELINE-GROWN"]:
        fails.append(f"G3 an exception in the BASE's scan() must leave the row UNLICENSED (arm closed), not crash the checker: {got}")
    # G5 the F2 ratchet arm, rebuilt so it is LOAD-BEARING: a base of epoch 1 whose epoch line is ANNOTATED. If epoch_of read it (as 1), (i) 3 > 1 holds and
    # (iv) the epoch-1 base does not see the nouns, so the row would be LICENSED; only epoch_of's fail-closed parse refuses it. The arm drives its own mutant.
    ann = re.sub(r"(?m)^LEXICON_EPOCH = \d+$", "LEXICON_EPOCH: int = 1", SELF_SRC, count=1)
    assert ann != SELF_SRC and "LEXICON_EPOCH: int = 1" in ann
    ann_base = {CHK: ann, "scripts/check_verification_claims.py": VSRC, BASELINE_FILE: OLD}
    arms += 1
    got = ratchet_case({**rbase, **ann_base}, {BASELINE_FILE: wl})
    if got != ["BASELINE-GROWN"]:
        fails.append(f"G5 a base of epoch 1 whose epoch line is annotated must close the arm: {got}")
    _real_epoch_of = epoch_of
    globals()["epoch_of"] = lambda src: int(re.search(r"LEXICON_EPOCH\D*=\s*(\d+)", src).group(1)) if src else None
    try:
        arms += 1
        got = ratchet_case({**rbase, **ann_base}, {BASELINE_FILE: wl})
    finally:
        globals()["epoch_of"] = _real_epoch_of
    if got != []:
        fails.append(f"G5 MUTANT (epoch_of reads the first assignment of ANY shape) must LICENSE the row, proving the arm above can see the difference: {got}")
    # ---- AEG G4: docstring openers are found by LEXING, not by a regex over the raw text (systems' G4; saltworks SaltWorks/HDL/C4.lean:97)
    for name, txt, want in (
            ("a /-- in a LINE COMMENT opens nothing (the C4.lean shape: comment, set_option, module doc)",
             "-- the fifth costume of the reflex for `/--` before `#check`,\nset_option maxRecDepth 8000\n\n/-! # Heading\n\nThe module doc sentence.\n-/\n\n/-- doc of foo. -/\ntheorem foo : True := trivial\n",
             [(" # Heading\n\nThe module doc sentence.\n", None), (" doc of foo. ", "foo")]),
            ("a /-- in a STRING LITERAL opens nothing",
             'def s : String := "a /-- b"\n/-- real -/\ndef t := 1\n', [(" real ", "t")]),
            ("a /-- inside a NESTED plain block comment opens nothing",
             "/- a plain /-- note -/ end -/\n/-- real2 -/\ndef u := 1\n", [(" real2 ", "u")]),
            ("a char literal '\"' opens no string (guard)", "def c := '\"'\n/-- after char -/\ndef w := 1\n", [(" after char ", "w")]),
            ("a -- inside a string starts no comment (guard)", 'def s := "x -- y"\n/-- doc -/\ndef z := 1\n', [(" doc ", "z")]),
            ("ordinary docstrings are unchanged", "/-- one. -/\ntheorem a : True := trivial\n/-! mod -/\n/-- two. -/\n@[simp] def b := 2\n",
             [(" one. ", "a"), (" mod ", None), (" two. ", "b")])):
        arms += 1
        got = docstring_items(txt)
        if got != want:
            fails.append(f"G4 {name}: wanted {want!r}, got {got!r}")
    # ---- O88 change 1 (paris, 2026-11-15; paper's word): a sentence's own \src{} and a glued alltt block cite, never claim;
    # the stale lookups search EVERY sentence, so a sentence that stops claiming is OVER-COVER, never "the prose moved".
    def tex_of(*sents):
        return "\\begin{document}\n" + " ".join(sents) + "\n\\end{document}\n"
    s_src_only = r"The archive resolves to its latest version. \src{docs/CLAIMS.tsv[proof\_sample\_routines]; VERIFIED at its README}"
    s_src_claim = r"The theorem pins the halt. \src{X86/Theorems.lean step\_refuses}"
    s_alltt = r"The arm is shown. {\scriptsize \begin{alltt} theorem t : True := trivial \end{alltt} }"
    o1 = {"Salt/Fulcrum.lean": LEAN, "papers/main.tex": tex_of(s_src_only)}
    expect("O88-1 a claim word only inside the sentence's own \\src{} is not a claim", o1, [])
    o2 = {"Salt/Fulcrum.lean": LEAN, "papers/main.tex": tex_of(s_src_claim)}
    expect("O88-2 a claim word in the prose still claims", o2, ["UNREAD"])
    expect("O88-2 its record clears it (the hash includes the \\src{})", {**o2, READS_FILE: rec("p2", "papers/main.tex", s_src_claim)}, [])
    expect("O88-2 an edit INSIDE the \\src{} moves the hash", {**o2, READS_FILE: rec("p2", "papers/main.tex", s_src_claim.replace("step", "stp"))},
           ["STALE-CLAIM", "UNREAD"])
    expect("O88-3 a claim word only inside a glued alltt listing is not a claim", {"papers/main.tex": tex_of(s_alltt)}, [])
    o4 = {**o1, READS_FILE: rec("p4", "papers/main.tex", s_src_only)}
    expect("O88-4 a record over a sentence that exists and no longer claims is not STALE-CLAIM", o4, [])
    arms += 1
    _, _, st4, _ = scan(build(o4))
    if [k for k, *_ in st4.get("over_cover", [])] != ["record"]:
        fails.append(f"O88-4 the record must be counted OVER-COVER once, saw {st4.get('over_cover')}")
    expect("O88-4 a baseline line over it is not STALE-BASELINE", {**o1, BASELINE_FILE: f"{sha12(flat(s_src_only))}\tpapers/main.tex\tcensus\n"}, [])
    expect("O88-5 a record whose sentence is GONE is still STALE-CLAIM", {**o1, READS_FILE: rec("p5", "papers/main.tex", "A sentence nobody wrote.")},
           ["STALE-CLAIM"])
    expect("O88-5 a baseline line whose sentence is GONE is still STALE-BASELINE", {**o1, BASELINE_FILE: "deadbeef0000\tpapers/main.tex\tcensus\n"},
           ["STALE-BASELINE"])
    # ---- O88 change 2: a record may name cite:<bibkey>, read against that bib entry's text
    s_other = "Its proof development is far stronger than ours: eight verified program families carry the theorems."
    BIB = "@inproceedings{goel-x86isa,\n  title = {Engineering a Formal, Executable x86 ISA Simulator},\n  year = {2014}\n}\n"
    c_entry = flat(BIB.rstrip("\n"))
    c_base = {"papers/main.tex": tex_of(s_other), "papers/refs.bib": BIB}
    def crec(rid, key="goel-x86isa", ss=None, author="author-a", reader="reader-b"):
        return "\t".join([rid, "papers/main.tex", sha12(flat(s_other)), "cite:" + key, ss or sha12(c_entry), author, reader, "2026-11-15"]) + "\n"
    expect("O88-C0 a sentence about another system's proofs is a claim", c_base, ["UNREAD"])
    expect("O88-C1 a cite record over its bib entry clears it", {**c_base, READS_FILE: crec("c1")}, [])
    arms += 1
    _, _, stc, _ = scan(build({**c_base, READS_FILE: crec("c1")}))
    if stc.get("cite_records") != 1:
        fails.append(f"O88-C1 the cite record must be counted beside the verdict, saw {stc.get('cite_records')}")
    expect("O88-C2 a cite key with no entry is NO-STATEMENT", {**c_base, READS_FILE: crec("c2", key="nobody-2099")}, ["NO-STATEMENT", "UNREAD"])
    expect("O88-C3 an edited entry is STALE-STATEMENT", {**c_base, READS_FILE: crec("c3"), "papers/refs.bib": BIB.replace("2014", "2015")},
           ["STALE-STATEMENT", "UNREAD"])
    expect("O88-C4 a key in two .bib files is AMBIGUOUS", {**c_base, READS_FILE: crec("c4"), "papers/more.bib": BIB}, ["AMBIGUOUS", "UNREAD"])
    expect("O88-C5 a cite record still refuses a self-read", {**c_base, READS_FILE: crec("c5", reader="author-a")}, ["SELF-READ", "UNREAD"])
    expect("O88-C6 with no .bib in the tree a cite key names nothing", {"papers/main.tex": tex_of(s_other), READS_FILE: crec("c6")},
           ["NO-STATEMENT", "UNREAD"])
    # ---- THE DRIFT REPORT (row 267, not a gate): a planted body change to a definition a theorem record NAMES shows in the
    # report, the verdict does not move, and a definition the statement does not name stays out of it
    DR = ("def Dweak (n : Nat) : Prop :=\n  n = n\n\ndef Eother (n : Nat) : Prop :=\n  n = n\n\n"
          "theorem uses_D (n : Nat) : Dweak n := rfl\n")
    dfiles = {**base, "Salt/Dr.lean": DR}
    dd = build(dfiles)
    u_stmt = decl_statement(aan.Repo(dd), "Salt/Dr.lean::uses_D")[1]
    with open(os.path.join(dd, READS_FILE), "w", encoding="utf-8") as fh:
        fh.write(rec("d1", "papers/main.tex", sent_weakest, "Salt/Dr.lean::uses_D", sha12(u_stmt)) +
                 rec("d2", "papers/main.tex", sent_strong) + rec("d3", "papers/main.tex", sent_chowla) + rec("d4", "docs/RESULTS.md", sent_vmvt))
    git(dd, "add", "-A")
    arms += 1
    if not any("UNMEASURED" in x for x in drift_report(dd)):
        fails.append("DRIFT with no commit the report must say UNMEASURED")
    git(dd, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "mint")
    arms += 1
    if any("::Dweak," in x for x in drift_report(dd)):
        fails.append("DRIFT an unchanged named definition must not be reported")
    with open(os.path.join(dd, "Salt/Dr.lean"), "w", encoding="utf-8") as fh:
        fh.write(DR.replace("def Eother (n : Nat) : Prop :=\n  n = n", "def Eother (n : Nat) : Prop :=\n  n = n + 0"))
    arms += 1
    if any("::Eother," in x for x in drift_report(dd)):
        fails.append("DRIFT a definition the statement does not name must not be reported")
    with open(os.path.join(dd, "Salt/Dr.lean"), "w", encoding="utf-8") as fh:
        fh.write(DR.replace("def Dweak (n : Nat) : Prop :=\n  n = n", "def Dweak (n : Nat) : Prop :=\n  n = n + 0"))
    _MASKED.clear()
    rep = drift_report(dd)
    arms += 1
    if not any("d1: Salt/Dr.lean::uses_D names Salt/Dr.lean::Dweak," in x for x in rep):
        fails.append(f"DRIFT a planted body change to a NAMED definition must be reported: {rep[:2]}")
    arms += 1
    f_after, _, _, _ = scan(dd)
    if f_after:
        fails.append(f"DRIFT the report must never move the verdict: {[m[:80] for *_, m in f_after]}")
    _MASKED.clear()
    # kent's read of 46ae4bcd (MED): a parenthesised `(e : T)` that is a type ASCRIPTION is a use, not a binder; and (LOW) a
    # shallow clone has no minting history, so the report must say UNMEASURED rather than read 0
    DA = ("def Dweak (n : Nat) : Prop :=\n  n = n\n\n"
          "theorem uses_Da (n : Nat) {m : Nat} [inst : Inhabited Nat] : ∀ k : Nat, (Dweak k : Prop) := fun _ => rfl\n")
    da = build({**base, "Salt/Da.lean": DA})
    ua = decl_statement(aan.Repo(da), "Salt/Da.lean::uses_Da")[1]
    with open(os.path.join(da, READS_FILE), "w", encoding="utf-8") as fh:
        fh.write(rec("a1", "papers/main.tex", sent_weakest, "Salt/Da.lean::uses_Da", sha12(ua)) +
                 rec("a2", "papers/main.tex", sent_strong) + rec("a3", "papers/main.tex", sent_chowla) + rec("a4", "docs/RESULTS.md", sent_vmvt))
    git(da, "add", "-A")
    git(da, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "mint")
    shallow = os.path.join(scratch, "prose-lean-shallow-" + os.path.basename(da))
    subprocess.run(["git", "clone", "-q", "--depth", "1", "file://" + da, shallow], check=True, capture_output=True)
    arms += 1
    if not any("UNMEASURED" in x for x in drift_report(shallow)):
        fails.append(f"DRIFT a shallow clone must read UNMEASURED: {drift_report(shallow)[:1]}")
    with open(os.path.join(da, "Salt/Da.lean"), "w", encoding="utf-8") as fh:
        fh.write(DA.replace("  n = n\n", "  n = n + 0\n"))
    _MASKED.clear()
    rep = drift_report(da)
    arms += 1
    if not any("a1: Salt/Da.lean::uses_Da names Salt/Da.lean::Dweak," in x for x in rep):
        fails.append(f"DRIFT a named definition inside a type ascription must be followed: {rep[:2]}")
    # kent's read of 00da31d4 (LOW): in `∀ᶠ m in F, …` only m is bound; F is a USE
    DF = ("def Dfilt : Nat := 7\n\n"
          "theorem uses_Df (n : Nat) : ∀ᶠ m in Dfilt, m = m := sorry\n\n"
          "theorem uses_Dg (n : Nat) : Dfilt.succ = 8 := rfl\n")
    df = build({**base, "Salt/Df.lean": DF})
    uf = decl_statement(aan.Repo(df), "Salt/Df.lean::uses_Df")[1]
    ug = decl_statement(aan.Repo(df), "Salt/Df.lean::uses_Dg")[1]
    with open(os.path.join(df, READS_FILE), "w", encoding="utf-8") as fh:
        fh.write(rec("f1", "papers/main.tex", sent_weakest, "Salt/Df.lean::uses_Df", sha12(uf)) +
                 rec("f2", "papers/main.tex", sent_strong, "Salt/Df.lean::uses_Dg", sha12(ug)) +
                 rec("f3", "papers/main.tex", sent_chowla) + rec("f4", "docs/RESULTS.md", sent_vmvt))
    git(df, "add", "-A")
    git(df, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "mint")
    with open(os.path.join(df, "Salt/Df.lean"), "w", encoding="utf-8") as fh:
        fh.write(DF.replace("def Dfilt : Nat := 7", "def Dfilt : Nat := 8"))
    _MASKED.clear()
    rep = drift_report(df)
    arms += 1
    if not any("f1: Salt/Df.lean::uses_Df names Salt/Df.lean::Dfilt," in x for x in rep):
        fails.append(f"DRIFT the filter of a ∀ᶠ … in F must be followed, not bound: {rep[:2]}")
    arms += 1
    if not any("f2: Salt/Df.lean::uses_Dg names Salt/Df.lean::Dfilt," in x for x in rep):
        fails.append(f"DRIFT a definition used with dot notation (Dfilt.succ) must be followed: {rep[:3]}")
    _MASKED.clear()
    _MASKED.clear()
    # ---- O88 change 3 (the helm, 2026-11-28, STATUS-paper row 267): a record may name result:<path>#<anchor>, read against
    # one SECTION of a tracked Markdown result file, as cite: is read against a bib entry. Each arm a mutant.
    RES = ("# Result\n\nPreamble.\n\n## 6.1 The cap sits in the shoulder\n\nThe measured 9 is a LOWER BOUND under a raised cap.\n\n"
           "### a sub-note\n\nOne obligation short.\n\n## 6.2 Search dominates\n\n81 % of tokens before the first clean run.\n\n"
           "```\n## 6.9 not a heading inside a fence\n```\n")
    r_spec = "result:RESULT-x.md#6-1-the-cap-sits-in-the-shoulder"
    r_sec = flat("## 6.1 The cap sits in the shoulder\n\nThe measured 9 is a LOWER BOUND under a raised cap.\n\n### a sub-note\n\nOne obligation short.\n")
    r_base = {"papers/main.tex": tex_of(s_other), "RESULT-x.md": RES}
    def rrec(rid, spec=r_spec, ss=None, author="author-a", reader="reader-b"):
        return "\t".join([rid, "papers/main.tex", sha12(flat(s_other)), spec, ss or sha12(r_sec), author, reader, "2026-11-28"]) + "\n"
    expect("O88-R1 a result record over its anchored section clears the sentence", {**r_base, READS_FILE: rrec("r1")}, [])
    arms += 1
    _, _, str_, _ = scan(build({**r_base, READS_FILE: rrec("r1")}))
    if str_.get("result_records") != 1:
        fails.append(f"O88-R1 the result record must be counted beside the verdict, saw {str_.get('result_records')}")
    expect("O88-R2 an edit inside the anchored section is STALE-STATEMENT",
           {**r_base, READS_FILE: rrec("r2"), "RESULT-x.md": RES.replace("LOWER BOUND", "lower bound")}, ["STALE-STATEMENT", "UNREAD"])
    expect("O88-R3 an edit in a subsection of the anchored section is STALE-STATEMENT",
           {**r_base, READS_FILE: rrec("r3"), "RESULT-x.md": RES.replace("One obligation short.", "Two obligations short.")},
           ["STALE-STATEMENT", "UNREAD"])
    expect("O88-R4 an edit outside the anchored section is not",
           {**r_base, READS_FILE: rrec("r4"), "RESULT-x.md": RES.replace("81 %", "82 %").replace("Preamble.", "Preamble, edited.")}, [])
    expect("O88-R5 a missing anchor is NO-STATEMENT", {**r_base, READS_FILE: rrec("r5", spec="result:RESULT-x.md#6-3-absent")},
           ["NO-STATEMENT", "UNREAD"])
    expect("O88-R6 a heading inside a code fence is not an anchor",
           {**r_base, READS_FILE: rrec("r6", spec="result:RESULT-x.md#6-9-not-a-heading-inside-a-fence")}, ["NO-STATEMENT", "UNREAD"])
    expect("O88-R7 two headings with one slug are AMBIGUOUS",
           {**r_base, READS_FILE: rrec("r7"), "RESULT-x.md": RES + "\n## 6.1 The cap sits in the shoulder!\n\nA copy.\n"}, ["AMBIGUOUS", "UNREAD"])
    expect("O88-R8 an untracked result file names nothing (the file is present, and ignored)",
           {**r_base, ".gitignore": "RESULT-x.md\n", READS_FILE: rrec("r8")}, ["NO-STATEMENT", "UNREAD"])
    expect("O88-R8b a result record over the sentence's OWN file is refused",
           {"RESULT-y.md": "# R\n\n## Sec\n\n" + s_other + "\n",
            READS_FILE: "\t".join(["r8b", "RESULT-y.md", sha12(flat(s_other)), "result:RESULT-y.md#sec",
                                   sha12(flat("## Sec\n\n" + s_other + "\n")), "author-a", "reader-b", "2026-11-28"]) + "\n"},
           ["BAD-RECORD"])                          # a non-headline .md: the sentence is not itself a claim here
    # kent's read of 7accdb8b (MED): four shapes that cut the section short at a FAKE heading, so an edit inside read CLEAN
    for tag, construct in (("4-backtick fence holding a 3-backtick block", "````\n```\n## fake inside\n```\n````\n"),
                           ("backtick fence holding a ~~~ line", "```\n~~~\n## fake inside\n~~~\n```\n"),
                           ("a fence line with an info string does not close", "```\n```python\n## fake inside\n```\n"),
                           ("an HTML comment holding a # line", "<!--\n## fake inside\n-->\n"),
                           # kent's read of 00da31d4 (LOW): three rarer shapes
                           ("a closed comment, then an unclosed one on the same line", "<!-- a --> x <!-- b\n## fake inside\n-->\n"),
                           ("a --> line that reopens a comment", "<!--\nc\n--> <!--\n## fake inside\n-->\n"),
                           ("a <pre> block holding a # line", "<pre>\n## fake inside\n</pre>\n")):
        RES2 = "# Result\n\n## Anchor\n\nHead text.\n\n" + construct + "\nTail text.\n\n## Next\n\nOther.\n"
        sec2 = flat(RES2[RES2.index("## Anchor"):RES2.index("## Next")])
        r2 = "\t".join(["rk", "papers/main.tex", sha12(flat(s_other)), "result:RESULT-z.md#anchor", sha12(sec2),
                        "author-a", "reader-b", "2026-11-28"]) + "\n"
        z = {"papers/main.tex": tex_of(s_other), "RESULT-z.md": RES2, READS_FILE: r2}
        expect(f"O88-R11 {tag}: the read clears", z, [])
        expect(f"O88-R11 {tag}: an edit after it, inside the section, is STALE",
               {**z, "RESULT-z.md": RES2.replace("Tail text.", "Tail text, edited.")}, ["STALE-STATEMENT", "UNREAD"])
    expect("O88-R9 a result record still refuses a self-read", {**r_base, READS_FILE: rrec("r9", reader="author-a")}, ["SELF-READ", "UNREAD"])
    expect("O88-R10 a result record names a Markdown file, never a .lean or .tex one",
           {**r_base, "Salt/A.lean": "/-! ## 6.1 The cap sits in the shoulder -/\ntheorem a : True := trivial\n",
            READS_FILE: rrec("r10", spec="result:Salt/A.lean#6-1-the-cap-sits-in-the-shoulder")}, ["NO-STATEMENT", "UNREAD"])
    if fails:
        print("check_prose_lean --self-test: FAIL")
        print("\n".join("  " + x for x in fails))
        return 1
    print(f"check_prose_lean --self-test: OK ({arms} arms)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
