#!/usr/bin/env python3
"""Self-test for the ledger tools. `python3 selftest.py` — exit 0 or die.

These are the tests that matter for a published number, so they are
written as the failure they prevent:

  * every harness-injected `role: "user"` record is rejected, one test per
    injection class (the Amendment-2 family plus the two classes found on
    2026-08-06: loop ticks and cron pings);
  * every genuine human touch is kept, including the ones the leg-1
    harvest dropped (slash commands, interrupts);
  * one API response written as three assistant records counts ONCE;
  * the contamination regression itself: the same commit measured against
    a contaminated touch list and a filtered one, showing the filtered
    answer is the long silence and the naive answer is ~zero.

Run it before believing any table this directory prints.
"""

from __future__ import annotations

import json
import os
import sys
import tempfile
from datetime import datetime, timedelta
from pathlib import Path
# a caller's GIT_DIR or GIT_INDEX_FILE (a commit hook in a linked worktree has both) would send every git call below into THAT repository
for _gv in [k for k in os.environ if k.startswith("GIT_") and not k.startswith(("GIT_AUTHOR_", "GIT_COMMITTER_"))]: del os.environ[_gv]

import ledger_common as lc
from ledger_common import TZ, classify_user_record, human_touches, usage_events

FAILURES: list[str] = []
CHECKS = 0


def check(cond, msg):
    global CHECKS
    CHECKS += 1
    if not cond:
        FAILURES.append(msg)


def ts(day: int, hour: int, minute: int = 0) -> str:
    """A UTC timestamp string for 2026-08-<day> <hour>:<minute> LOCAL."""
    local = datetime(2026, 8, day, hour, minute, tzinfo=TZ)
    return local.astimezone(lc.ZoneInfo("UTC")).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def urec(content, **kw):
    rec = {
        "type": "user",
        "isSidechain": False,
        "userType": "external",
        "timestamp": ts(1, 12),
        "message": {"role": "user", "content": content},
    }
    rec.update(kw)
    return rec


# --------------------------------------------------------------------------
# 1. classification
# --------------------------------------------------------------------------

REJECT_CASES = [
    ("task-notification (Amendment 2's class)",
     urec("<task-notification>\n<task-id>abc</task-id>\n</task-notification>",
          origin={"kind": "task-notification"}, promptSource="system"),
     "task-notification"),
    ("task-notification, legacy client (no provenance fields)",
     urec("<task-notification>\n<task-id>abc</task-id>"),
     "task-notification"),
    ("loop tick, dynamic pacing",
     urec("# Autonomous loop tick (dynamic pacing)\n\nRun the autonomous check…",
          isMeta=True, promptSource="system"),
     "harness-injection"),
    ("loop tick carrying the human's own words verbatim",
     urec("15-MINUTE UPDATE PING (JYH-requested while attentive): compose a brief…",
          isMeta=True, promptSource="system"),
     "harness-injection"),
    ("loop sentinel in the body",
     urec("do the thing <<autonomous-loop-dynamic>> again"),
     "loop-tick"),
    ("peer seat message",
     urec("Another Claude session sent a message:\n<agent-message from=\"Explore\">…",
          origin={"kind": "peer"}, isMeta=True),
     "peer"),
    ("coordinator message",
     urec("carry on", origin={"kind": "coordinator"}),
     "coordinator"),
    ("context-compaction summary",
     urec("This session is being continued from a previous conversation that ran out…"),
     "compaction-summary"),
    ("tool result carried back to the model",
     urec([{"type": "tool_result", "content": "ok"}], toolUseResult={"ok": True}),
     "tool-result"),
    ("subagent prompt (sidechain)",
     urec("You are a REFUTER for the SILICON seat…", isSidechain=True, agentId="a1"),
     "sidechain"),
    ("system reminder",
     urec("<system-reminder>remember to…</system-reminder>"),
     "system-reminder"),
]

HUMAN_CASES = [
    ("typed message", urec("go", origin={"kind": "human"}, promptSource="typed"), "typed"),
    ("queued message", urec("keep going, my friend", origin={"kind": "human"},
                            promptSource="queued"), "typed"),
    ("suggestion accepted", urec("yes", origin={"kind": "human"},
                                 promptSource="suggestion_accepted"), "typed"),
    ("slash command (leg-1 dropped these; we keep them)",
     urec("<command-name>/model</command-name>"), "slash-command"),
    ("ESC interrupt", urec([{"type": "text", "text": "[Request interrupted by user]"}]),
     "interrupt"),
    ("pasted image", urec([{"type": "image", "source": {}}]), "legacy-fallback"),
    ("plain legacy message", urec("prove the class-A Brun blueprint nodes"),
     "legacy-fallback"),
]

for name, rec, label in REJECT_CASES:
    v, l = classify_user_record(rec)
    check(v == "reject", f"CLASSIFY: {name} was NOT rejected (got {v}/{l})")
    check(l == label, f"CLASSIFY: {name} labelled {l!r}, expected {label!r}")

for name, rec, label in HUMAN_CASES:
    v, l = classify_user_record(rec)
    check(v == "human", f"CLASSIFY: {name} was NOT counted as human (got {v}/{l})")
    check(l == label, f"CLASSIFY: {name} labelled {l!r}, expected {label!r}")

# --------------------------------------------------------------------------
# 2. end-to-end over a synthetic project directory
# --------------------------------------------------------------------------

with tempfile.TemporaryDirectory() as tmp:
    # ⛔ THE FIXTURE MUST PASS THE REAL FENCE, NOT A BYPASS. Under deny-by-default
    #   (ruled 2026-09-11) the old name `-…-claude-fixture` is refused, correctly —
    #   it is on no allowlist. The repair is to make the fixture a PERSONAL-LANE name
    #   rather than to give the suite an escape hatch: a control that goes round the
    #   gate tests a pipeline the production caller never runs.
    pdir = Path(tmp) / "-Users-jyh-projects-claude-saltworks-fixture"
    (pdir / "sess" / "subagents" / "workflows" / "wf_x").mkdir(parents=True)
    session = pdir / "sess.jsonl"

    records = [
        # a human types at 08:00, then goes quiet until 20:00
        urec("go", origin={"kind": "human"}, promptSource="typed", timestamp=ts(1, 8)),
        # everything in between is machine noise that LOOKS like a human
        urec("<task-notification>done</task-notification>",
             origin={"kind": "task-notification"}, timestamp=ts(1, 10)),
        urec("# Autonomous loop tick (dynamic pacing)\n\nRun…",
             isMeta=True, promptSource="system", timestamp=ts(1, 12)),
        urec("15-MINUTE UPDATE PING (JYH-requested…): status",
             isMeta=True, promptSource="system", timestamp=ts(1, 14)),
        urec("Another Claude session sent a message:", origin={"kind": "peer"},
             isMeta=True, timestamp=ts(1, 16)),
        urec("This session is being continued from a previous conversation…",
             timestamp=ts(1, 18)),
        urec("woohoo", origin={"kind": "human"}, promptSource="typed",
             timestamp=ts(1, 20)),
        # an interleaved sidechain record, as older clients wrote them
        urec("You are a scout…", isSidechain=True, agentId="a9", timestamp=ts(1, 15)),
        # one API response, three records, one usage block
        *[
            {
                "type": "assistant",
                "timestamp": ts(1, 9),
                "requestId": "req_1",
                "isSidechain": False,
                "message": {
                    "id": "msg_1",
                    "model": "claude-opus-5",
                    "usage": {
                        "input_tokens": 10,
                        "output_tokens": 100,
                        "cache_creation_input_tokens": 1000,
                        "cache_read_input_tokens": 10000,
                    },
                },
            }
            for _ in range(3)
        ],
        {
            "type": "assistant",
            "timestamp": ts(1, 9, 30),
            "requestId": "req_synth",
            "message": {"id": "msg_s", "model": "<synthetic>",
                        "usage": {"input_tokens": 0, "output_tokens": 0}},
        },
        # a queued message: the transcript writes it late, enqueue is the truth
        {"type": "queue-operation", "operation": "enqueue",
         "timestamp": ts(1, 19, 50), "content": "queued words"},
        urec("queued words", origin={"kind": "human"}, promptSource="queued",
             timestamp=ts(1, 20, 5)),
    ]
    session.write_text("\n".join(json.dumps(r) for r in records) + "\n")

    # a subagent transcript: its prompt is NOT a human touch, its tokens ARE
    sub = pdir / "sess" / "subagents" / "workflows" / "wf_x" / "agent-a1.jsonl"
    sub.write_text("\n".join(json.dumps(r) for r in [
        urec("You are a refuter…", isSidechain=True, agentId="a1", timestamp=ts(1, 13)),
        {"type": "assistant", "timestamp": ts(1, 13), "requestId": "req_2",
         "isSidechain": True,
         "message": {"id": "msg_2", "model": "claude-fable-5",
                     "usage": {"input_tokens": 5, "output_tokens": 50,
                               "cache_creation_input_tokens": 0,
                               "cache_read_input_tokens": 0}}},
    ]) + "\n")

    touches, stats = human_touches([pdir])
    kinds = [t.kind for t in touches]
    check(len(touches) == 3,
          f"TOUCHES: expected 3 human touches, got {len(touches)} ({kinds})")
    check(stats.rejected["task-notification"] == 1, "TOUCHES: task-notification not rejected")
    check(stats.rejected["harness-injection"] == 2, "TOUCHES: loop/cron not rejected")
    check(stats.rejected["peer"] == 1, "TOUCHES: peer not rejected")
    check(stats.rejected["compaction-summary"] == 1, "TOUCHES: compaction not rejected")
    check(stats.rejected["sidechain"] == 1, "TOUCHES: interleaved sidechain counted")
    check(all("agent-" not in t.session for t in touches),
          "TOUCHES: a subagent transcript contributed a human touch")
    check(stats.queue_corrections == 1,
          f"TOUCHES: queue correction not applied ({stats.queue_corrections})")
    check(any(t.when.hour == 19 and t.when.minute == 50 for t in touches),
          "TOUCHES: queued message not moved back to its enqueue time")

    # THE REGRESSION: a commit at 13:00 sits inside a 12h silence (08:00→20:00).
    # Count the injections as human and the same commit reads as ~1h.
    from silence_windows import enclosing_window, longest_run

    commit = datetime(2026, 8, 1, 13, 0, tzinfo=TZ)
    filtered = [t.when for t in touches]
    e = enclosing_window(commit, filtered, datetime(2026, 8, 2, tzinfo=TZ),
                         stats.corpus_start)
    check(abs(e.length_s - 11.833 * 3600) < 120,
          f"SILENCE: filtered window should be ~11h50m, got {e.length_s/3600:.2f}h")

    contaminated = sorted(filtered + [
        datetime(2026, 8, 1, h, tzinfo=TZ) for h in (10, 12, 14, 16, 18)])
    e2 = enclosing_window(commit, contaminated, datetime(2026, 8, 2, tzinfo=TZ),
                          stats.corpus_start)
    check(abs(e2.length_s - 2 * 3600) < 60,
          f"SILENCE: contaminated window should be 2h, got {e2.length_s/3600:.2f}h")
    check(e.length_s > 5 * e2.length_s,
          "SILENCE: the contamination regression does not reproduce")

    # a commit before any transcript record is UNOBSERVED, not silent
    early = enclosing_window(datetime(2026, 7, 1, tzinfo=TZ), filtered,
                             datetime(2026, 8, 2, tzinfo=TZ), stats.corpus_start)
    check(not early.observed, "SILENCE: pre-transcript commit was not marked unobserved")

    # ---- record coverage: a HOLE IN THE MIDDLE, the migration failure -----
    # §E of the charter modelled "unobserved ≠ silent" only for commits
    # PREDATING the record. The 2026-08-06 laptop→Mini migration produced the
    # other direction, and these checks pin the detector that closes it.
    trace = lc.activity_trace([pdir])
    check(len(trace) > len(filtered),
          "COVERAGE: activity_trace should see every record, not only human ones")
    check(trace == sorted(trace), "COVERAGE: activity_trace is not sorted")

    class FakeCommit:
        def __init__(self, when, sha):
            self.when = when
            self.sha = sha
            self.subject = sha
            self.insertions = 0
            self.ext_insertions = 0

    inside = FakeCommit(trace[len(trace) // 2], "inside")
    # a hole one full day past the fixture's last record
    hole = FakeCommit(trace[-1] + timedelta(days=1), "hole")

    holes = lc.unrecorded_commits([inside, hole], trace)
    check([c.sha for c, _ in holes] == ["hole"],
          f"COVERAGE: expected only the hole to flag, got {[c.sha for c, _ in holes]}")

    # the boundary is a real boundary, checked on BOTH sides of it
    near = FakeCommit(trace[-1] + timedelta(seconds=lc.RECORD_TOL_S - 30), "near")
    far = FakeCommit(trace[-1] + timedelta(seconds=lc.RECORD_TOL_S + 30), "far")
    check([c.sha for c, _ in lc.unrecorded_commits([near, far], trace)] == ["far"],
          "COVERAGE: the tolerance boundary does not bind on both sides")

    # AND THE GUARD ON THE SCANNER ITSELF: if the record format ever changes,
    # the scan must RAISE, not return an empty trace that reads as "clean".
    # (The first version of activity_trace did exactly that on these fixtures.)
    blind = Path(tmp) / "-Users-jyh-projects-claude-blindtest"
    blind.mkdir()
    (blind / "x.jsonl").write_text('{"type":"user","stamp":"2026-08-01T00:00:00Z"}\n')
    try:
        lc.activity_trace([blind])
        check(False, "COVERAGE: a scanner that extracted ZERO stamps did not raise")
    except ValueError:
        check(True, "")

    # AN EMPTY TRACE MUST FLAG EVERYTHING. A detector that reports "no holes"
    # when it has no record at all is the day-1 failure mode exactly: an
    # instrument reporting success it has not verified.
    check(len(lc.unrecorded_commits([inside, hole], [])) == 2,
          "COVERAGE: an EMPTY trace reported no holes — the green-tick failure")

    # the live calibration must SEE the two populations separate, and must
    # refuse to bless a tolerance that no longer separates them
    sep = lc.separation([d for _, d in lc.record_distances([inside, hole], trace)])
    check(sep["n_below"] == 1 and sep["n_above"] == 1,
          f"COVERAGE: separation miscounted, got {sep}")
    check(sep["best_above"] > sep["worst_below"],
          "COVERAGE: separation reports an inverted gap")

    # ---- the bus parser, which had NO coverage and was wrong -------------
    # Backtesting 2026-08-06 found it blind to 26% of FLEET.md: it required
    # `]` immediately after the seat name, so every `date`-verified post was
    # invisible, and it never knew the maestro's dash convention at all.
    # math's last post read 12:22 when it was 15:52. These pin both.
    import fleet_hygiene as fhy

    def seat_of(line):
        m = fhy.POST_RE.match(line)
        if m:
            return m.group(4)
        m = fhy.DASH_RE.match(line)
        return m.group(5) if m else None

    check(seat_of("[8/6 14:30, evidence] x") == "evidence", "BUS: plain post missed")
    check(seat_of("[8/6 13:58, math — `date`-verified] x") == "math",
          "BUS: an ANNOTATED seat name is still invisible — the 3.5 h defect")
    check(seat_of("[8/6 15:49, evidence — `date`-verified] x") == "evidence",
          "BUS: annotated evidence post missed")
    check(seat_of("- 08-06 13:52 MAESTRO: x") == "MAESTRO",
          "BUS: the maestro's dash convention is not parsed")
    check(seat_of("random prose about [8/6 whatever]") is None,
          "BUS: parser matched a non-post line")

    # the calibration must REFUSE to bless a threshold nothing came near
    day = datetime(2026, 8, 6, 12, tzinfo=TZ)
    tight = {"a": [day + timedelta(minutes=10 * i) for i in range(6)]}
    cal = fhy.post_gap_calibration(tight, day)
    check(cal["headroom"] is not None and cal["headroom"] > 2,
          f"CALIBRATION: a 10-min-gap day should show large headroom, got {cal}")
    wide = {"a": [day, day + timedelta(hours=7)]}
    cal2 = fhy.post_gap_calibration(wide, day)
    check(cal2["headroom"] < 1,
          f"CALIBRATION: a gap PAST the threshold should show headroom < 1, got {cal2}")

    # ---- import-closure: the GATE must not open when it cannot read -------
    # Landed by the compiler seat 20:50; its first version returned exit 0
    # with "OUTSIDE: 0" when `git ls-files` failed, i.e. a clean green from a
    # tool that had read nothing — and its docstring says it gates a commit.
    import subprocess as _sp
    _ic = str(Path(__file__).parent / "import-closure.py")

    # ⛔⛔ REPAIRED 2026-08-08 14:3x BY THE EVIDENCE SEAT, AND THE BREAKAGE WAS
    # ONLY VISIBLE BECAUSE THE NIGHTLY WAS DRY-RUN SIX HOURS EARLY.
    # `import-closure.py` gained MULTI-ROOT discovery (roots read from
    # lakefile.toml, so the tool's model of the build comes from the build's own
    # declaration). It fails CLOSED — no lakefile.toml => exit 2 — which is
    # correct. But these fixtures predate that upgrade and none of them has a
    # lakefile.toml, so every fixture hit the new guard: 6 of 134 checks failed,
    # and `nightly.sh` runs this file FIRST under `set -e`, so TONIGHT'S LEDGER
    # WOULD NOT HAVE RUN AT ALL.
    #
    # ⭐ AND FIXING IT EXPOSED A SECOND, OLDER DEFECT: the two exit-2 checks below
    # asserted ONLY the exit code, never the REASON. Measured, both states:
    #     empty repo, NO lakefile  -> exit 2 "NO BUILD ROOTS DISCOVERED"
    #     empty repo, WITH lakefile-> exit 2 "ZERO tracked .lean files"   <- intended
    # Both are 2, so the check passed while testing a guard it never reached. It
    # would still pass with the zero-tracked-.lean guard DELETED. A check that
    # cannot fail for the reason it exists is not a check.
    # ⇒ Fixtures now declare a lakefile; every exit-2 assertion names its REASON;
    # and the no-lakefile path gets its own explicit check instead of being the
    # accidental cause of everyone else's green.
    LAKE = '[[lean_lib]]\nname = "SaltWorks"\n'

    def closure(root, roots=None):
        env = dict(os.environ, CLOSURE_ROOT=str(root))
        if roots:                      # documented override, for the git-read guard
            env["CLOSURE_ROOTS"] = roots
        else:
            env.pop("CLOSURE_ROOTS", None)
        r = _sp.run([sys.executable, _ic], capture_output=True, text=True, env=env)
        return r.returncode, r.stdout + r.stderr

    # roots supplied, so discovery SUCCEEDS and the git-read guard is the one tested
    rc, out = closure(Path(tmp) / "does-not-exist-at-all", roots="SaltWorks")
    check(rc == 2, f"CLOSURE: unreadable repo returned {rc}, must be 2 (not 0, not 1)")
    # the expected string is QUOTED FROM THE TOOL, not guessed — my first version
    # of this assertion listed three plausible phrasings and the real one
    # ("CANNOT READ REPO") was none of them, which is the same
    # belief-for-a-measurement error the corpus records elsewhere.
    check("CANNOT READ REPO" in out,
          f"CLOSURE: unreadable repo exited 2 for an UNSTATED reason — the check must "
          f"reach the git-read guard, not the root-discovery guard:\n{out}")

    empty = Path(tmp) / "empty-repo"
    (empty / "SaltWorks").mkdir(parents=True)
    (empty / "lakefile.toml").write_text(LAKE)
    _sp.run(["git", "init", "-q", str(empty)], capture_output=True)
    _sp.run(["git", "-C", str(empty), "add", "-A"], capture_output=True)
    rc, out = closure(empty)
    check(rc == 2, f"CLOSURE: repo with ZERO tracked .lean returned {rc}, must be 2 — "
                   f"'nothing outside an empty set' is not 'everything covered'")
    check("ZERO tracked" in out,
          f"CLOSURE: exited 2 without reaching the zero-tracked-.lean guard — this "
          f"check passed for the WRONG REASON before 8/8:\n{out}")

    # a fixture where the answer is known: hub imports A, B is orphaned
    fix = Path(tmp) / "fixture-repo"
    (fix / "SaltWorks").mkdir(parents=True)
    (fix / "SaltWorks.lean").write_text("import SaltWorks.A\n")
    (fix / "SaltWorks" / "A.lean").write_text("#audit_axioms foo\n")
    (fix / "SaltWorks" / "B.lean").write_text("#audit_axioms bar\n#audit_axioms baz\n")
    _sp.run(["git", "init", "-q", str(fix)], capture_output=True)
    _sp.run(["git", "-C", str(fix), "add", "-A"], capture_output=True)

    # NEW 8/8: the no-lakefile path, pinned explicitly. Tracked .lean files exist,
    # so ONLY the missing build declaration can produce this exit — the exact
    # state that silently broke every fixture above.
    rc, out = closure(fix)
    check(rc == 2, f"CLOSURE: tracked .lean but NO lakefile.toml returned {rc}, must "
                   f"be 2 — roots must come from the build's own declaration")
    check("NO BUILD ROOTS" in out,
          f"CLOSURE: missing lakefile.toml must SAY so — a tool that guesses the "
          f"build when it cannot read it is the defect this guard exists for:\n{out}")

    (fix / "lakefile.toml").write_text(LAKE)
    _sp.run(["git", "-C", str(fix), "add", "-A"], capture_output=True)
    rc, out = closure(fix)
    check("lakefile.toml" in out,
          f"CLOSURE: must report WHERE its roots came from, so a reader can tell a "
          f"declared build from a guessed one:\n{out}")
    check(rc == 1, f"CLOSURE: an orphaned module must exit 1 (the gate), got {rc}")
    check("SaltWorks.B" in out, "CLOSURE: did not name the orphaned module")
    check("SaltWorks.A" not in out.split("OUTSIDE")[-1],
          "CLOSURE: reported an IMPORTED module as outside")
    check("outside the default build: 2" in out,
          f"CLOSURE: miscounted audit sites (expected 2 from B), got:\n{out}")

    # ⚠️ A standalone .lean TOOL is not a library module and must not inflate the
    # OUTSIDE count. On 8/7 `docs/hdl-tools/reach_census.lean` landed and the count
    # read 8 -> 10 modules; the audit-SITE total was unaffected (a tool carries no
    # sites), which is why the wrong number survived being quoted on the bus.
    (fix / "docs").mkdir(exist_ok=True)
    (fix / "docs" / "some_tool.lean").write_text("-- a metaprogram, not a module\n")
    _sp.run(["git", "-C", str(fix), "add", "-A"], capture_output=True)
    rc, out = closure(fix)
    check("SaltWorks.B" in out, "CLOSURE: lost the real orphan after adding a tool file")
    check("some_tool" not in out.split("OUTSIDE")[-1],
          "CLOSURE: a non-library .lean tool was counted as an OUTSIDE module")
    check("outside the default build: 2" in out,
          f"CLOSURE: a tool file changed the audit-site total, got:\n{out}")
    check("excluded as NON-LIBRARY" in out,
          "CLOSURE: the exclusion must be PRINTED, not silent — a filter nobody "
          "can see is how the population becomes wrong without anyone noticing")

    # ---- the three tools the README lists as UNCOVERED ---------------------
    # Both of 2026-08-06's worst defects (the swap threshold, nudge_detect's
    # empty matcher) lived in the untested region. These are the properties
    # each tool's own docstring says it depends on.

    # token_meter: DEDUP BY requestId. ADDENDUM 1 §D — one API response is
    # written as several assistant records, each repeating the whole usage
    # block; summing records inflates every published figure ~2.3x.
    ev, ustats = usage_events([pdir])
    check(ustats.dedup_dropped > 0,
          "TOKENS: the fixture has duplicate requestIds and none was dropped — "
          "the dedup rule is the difference between a true figure and a ~2.3x one")
    seen_ids = [getattr(e, "request_id", None) for e in ev]
    seen_ids = [i for i in seen_ids if i]
    check(len(seen_ids) == len(set(seen_ids)),
          "TOKENS: a requestId appears twice in the deduplicated events")

    # cache must never be folded into output — the charter forbids it in a
    # headline, and the only structural guarantee is that they are separate
    # fields that never sum into one another
    tot_out = sum(e.output_tokens for e in ev)
    tot_cr = sum(e.cache_read for e in ev)
    check(tot_out != tot_cr or tot_out == 0,
          "TOKENS: output and cache_read are indistinguishable in the fixture — "
          "the separation cannot be checked")

    # human_time: an ORPHANED tag must be REPORTED, never silently dropped.
    # Measured 2026-08-06: the morning's six tags produced four blocks with
    # three orphaned and nothing said about it.
    import human_time as ht
    tagf = Path(tmp) / "orphan-tags.tsv"
    tagf.write_text("20990101T0000\tDIRECTING\ta tag that can match nothing\n")
    loaded = ht.load_tags(tagf)
    check("20990101T0000" in loaded,
          "HUMAN_TIME: a well-formed tag line did not load")
    check(loaded["20990101T0000"][0] == "DIRECTING",
          "HUMAN_TIME: tag category was not read")

    # an unknown category must ABORT, not be silently coerced
    bad = Path(tmp) / "bad-cat.tsv"
    bad.write_text("20990101T0000\tPRODUCTIVE\tnot a charter category\n")
    try:
        ht.load_tags(bad)
        check(False, "HUMAN_TIME: an unknown category was accepted silently")
    except SystemExit:
        check(True, "")

    # landed: lane attribution is a PATH HEURISTIC and must be total —
    # every path lands somewhere, and an unknown path must not vanish
    import landed as ld
    for p, expect_known in (("SaltWorks/HDL/ISA.lean", True),
                            ("docs/ledger-tools/x.py", True),
                            ("some/unmapped/path.txt", False)):
        lane = ld.lane_of(p)
        check(isinstance(lane, str) and lane != "",
              f"LANDED: lane_of({p!r}) returned no lane — a path that vanishes "
              f"is a commit missing from every per-lane total")

    # ---- META-TIME: the classification is FROZEN, so pin it ---------------
    # docs/EVIDENCE-metatime-design.md §4 forbids publishing a fraction below
    # 5 days of data. These checks exist so the DEFINITION cannot drift while
    # those days accumulate — a measure that changes under you is a measure
    # chosen by the data.
    for p, expect in (("SaltWorks/HDL/ISA.lean", "DESIGN"),
                      ("Salt/HB/X.lean", "DESIGN"),
                      ("papers/x.tex", "DESIGN"),
                      ("docs/ledger-tools/landed.py", "META"),
                      ("docs/EVIDENCE-campaign.md", "META"),
                      ("docs/measurement-preregistration.md", "META"),
                      ("docs/silicon-design-v1.md", "AMBIGUOUS"),
                      ("docs/hdl-codegen-freeze-v1.md", "AMBIGUOUS")):
        check(ld.metatime_of(p) == expect,
              f"METATIME: {p!r} classified {ld.metatime_of(p)!r}, frozen value is "
              f"{expect!r} — the definition must not drift while data accumulates")

    # AMBIGUOUS must never be silently folded into either of the other two
    check(ld.metatime_of("docs/silicon-design-v1.md") != "DESIGN"
          and ld.metatime_of("docs/silicon-design-v1.md") != "META",
          "METATIME: a gating design doc was folded into DESIGN or META — the "
          "design says it is reported as its own column, never split")

    # fmt_dur_h must never round a sub-threshold window UP across a bucket
    check(lc.fmt_dur_h(59.14 * 60) == "59 min",
          f"FORMAT: 59.14 min printed as {lc.fmt_dur_h(59.14*60)!r} — the 1.0 h defect")
    check(lc.fmt_dur_h(3599) == "59 min",
          f"FORMAT: 3599 s printed as {lc.fmt_dur_h(3599)!r}, must not read as an hour")
    check(lc.fmt_dur_h(20.9 * 3600).startswith("20h"),
          f"FORMAT: the 20.9 h exhibit now prints as {lc.fmt_dur_h(20.9*3600)!r}")

    # dedup + subagent inclusion
    events, ustats = usage_events([pdir])
    check(len(events) == 2, f"USAGE: expected 2 requests, got {len(events)}")
    check(ustats.dedup_dropped == 2,
          f"USAGE: expected 2 duplicate records dropped, got {ustats.dedup_dropped}")
    check(ustats.synthetic_dropped == 1, "USAGE: <synthetic> record not dropped")
    check(sum(e.output_tokens for e in events) == 150,
          "USAGE: output tokens wrong (dedup or subagent inclusion is broken)")
    check(sum(e.cache_read for e in events) == 10000, "USAGE: cache_read wrong")
    check(any(e.subagent for e in events), "USAGE: subagent transcript not read")

    events_main, _ = usage_events([pdir], include_subagents=False)
    check(len(events_main) == 1, "USAGE: --no-subagents did not exclude the sidechain")

    # longest run
    class C:
        def __init__(self, h):
            self.when = datetime(2026, 8, 1, h, tzinfo=TZ)
    cs = [C(9), C(10), C(11), C(12), C(21), C(22)]
    i, n, span = longest_run(cs, filtered)
    check(n == 4 and i == 0,
          f"RUN: expected the 4-commit run before the 20:00 touch, got i={i} n={n}")

# --------------------------------------------------------------------------
# 3. the firewall
# --------------------------------------------------------------------------

# ⚖️ DENY BY DEFAULT (ruled 2026-09-11). The belt still holds...
check(lc.is_employer_lane("-Users-jyh-projects-claude-loca"), "FIREWALL: loca not blocked")
check(lc.is_employer_lane("-Users-jyh-projects-claude-holl"), "FIREWALL: holl not blocked")
check(lc.is_personal_lane("-Users-jyh-projects-claude-salt"), "FIREWALL: salt not on the allowlist")

# ⛔⛔ ...AND THIS IS THE ARM THAT COULD NOT EXIST BEFORE. The old suite asserted
#   the fence on `loca`, `holl` and `salt` -- THE TWO NAMES IN THE TUPLE and one
#   that must pass. It was GREEN through four expansions of the employer lane.
#   ⇒ 🔑 AN ARM KEYED TO A LIST CANNOT DETECT AN ABSENCE FROM THAT LIST. An arm
#     that cannot fail for the reason you care about is a decoration with a tick.
#   The subject is a SYNTHETIC name on NO list, and it names no private tree --
#   which is the whole point: the fence must refuse what nobody thought to name.
SYNTH = "-Users-jyh-projects-claude-zzz-not-a-real-tree"
check(lc.lane_refusal(SYNTH) is not None, "FIREWALL: an UNLISTED name was admitted")
check("allowlist" in (lc.lane_refusal(SYNTH) or ""), "FIREWALL: unlisted refused for the wrong reason")
check(lc.lane_refusal("-Users-jyh-projects-claude-salt") is None, "FIREWALL: salt refused")
check("employer" in (lc.lane_refusal("-Users-jyh-projects-claude-loca") or ""),
      "FIREWALL: loca refused by the generic reason, not the belt")

# all three parameterised readers FAIL CLOSED, on the SYNTHETIC name
# ⛔ ALL THREE, AND THE THIRD WAS ADDED AT THE HELM'S DIFF READ. The comment above
#   this loop said "all three parameterised readers FAIL CLOSED" and the loop drove
#   TWO — `usage_events` was unarmed. It is the same shape as the defect this whole
#   PR repairs, one level down: A CLAIM ABOUT A POPULATION, CHECKED OVER A SUBSET.
#   ⇒ 🔑 WHEN A COMMENT SAYS "ALL N", COUNT THE ARMS.
for fn, label in ((lambda: human_touches([Path("/tmp/" + SYNTH)]), "human_touches"),
                  (lambda: usage_events([Path("/tmp/" + SYNTH)]), "usage_events"),
                  (lambda: lc.activity_trace([Path("/tmp/" + SYNTH)]), "activity_trace")):
    try:
        fn()
        check(False, f"FIREWALL: {label} admitted an unlisted dir")
    except ValueError:
        check(True, "")
    except Exception as exc:                     # a wrong exception is NOT a pass
        check(False, f"FIREWALL: {label} raised {type(exc).__name__}, not ValueError")

# the refusal must be RECORDED, not merely raised (the ruling's amendment)
check("excluded:" in lc.exclusions_report(), "FIREWALL: exclusions_report says nothing")
check(SYNTH in lc.exclusions_report(), "FIREWALL: an allowlist miss was not NAMED")

for d in lc.discover_personal_projects():
    check(lc.is_personal_lane(d.name), f"FIREWALL: discovery returned {d.name}")

# --------------------------------------------------------------------------
# 4. provenance_replay — the bundle-binding check
#
# Written as the failures it prevents. The one that would have been a real
# bug is WRONG-TARGET: it yields zero matching ops, and the obvious
# implementation then replays nothing and compares an empty string — which
# in the variant where "unchanged" means "fine" is a PASS from a tool that
# located nothing. It must REFUSE. Every case below is the red, not the green.
# --------------------------------------------------------------------------

import provenance_replay as pr  # noqa: E402

_T = "/x/Program.lean"


def _line(name, inp):
    return json.dumps({"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "name": name, "input": inp}]}})


def _bundle(lines, tmp, fname="b.jsonl"):
    p = os.path.join(tmp, fname)
    with open(p, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    return p


with tempfile.TemporaryDirectory() as _tmp:
    _w = _line("Write", {"file_path": _T, "content": "alpha\nbeta\n"})
    _e = _line("Edit", {"file_path": _T, "old_string": "beta", "new_string": "gamma"})

    # the happy path: Write then Edit replays to the expected text
    text, _ = pr.replay(pr.read_ops(_bundle([_w, _e], _tmp), _T))
    check(text == "alpha\ngamma\n", f"REPLAY: expected alpha/gamma, got {text!r}")

    # ops aimed at ANOTHER file must not leak into this file's replay
    _other = _line("Write", {"file_path": "/x/Other.lean", "content": "NOPE"})
    text, _ = pr.replay(pr.read_ops(_bundle([_w, _other, _e], _tmp), _T))
    check(text == "alpha\ngamma\n", "REPLAY: an op for a different file leaked in")

    # ⛔ wrong target => REFUSE, never a silent empty replay
    try:
        pr.replay(pr.read_ops(_bundle([_w, _e], _tmp), "/x/Nowhere.lean"))
        check(False, "REPLAY: wrong target did not refuse (this is the false green)")
    except pr.Unreadable:
        check(True, "")

    # ⛔ an Edit whose old_string is absent => the file moved outside the bundle
    _bad = _line("Edit", {"file_path": _T, "old_string": "absent", "new_string": "x"})
    try:
        pr.replay(pr.read_ops(_bundle([_w, _bad], _tmp), _T))
        check(False, "REPLAY: absent old_string did not refuse")
    except pr.Unreadable:
        check(True, "")

    # ⛔ an ambiguous Edit (2 matches, no replace_all) => refuse, do not guess
    _dup = _line("Write", {"file_path": _T, "content": "aa\naa\n"})
    _amb = _line("Edit", {"file_path": _T, "old_string": "aa", "new_string": "bb"})
    try:
        pr.replay(pr.read_ops(_bundle([_dup, _amb], _tmp), _T))
        check(False, "REPLAY: ambiguous old_string did not refuse")
    except pr.Unreadable:
        check(True, "")
    # ...and with replace_all it is unambiguous, so it must SUCCEED
    _all = _line("Edit", {"file_path": _T, "old_string": "aa",
                          "new_string": "bb", "replace_all": True})
    text, _ = pr.replay(pr.read_ops(_bundle([_dup, _all], _tmp), _T))
    check(text == "bb\nbb\n", f"REPLAY: replace_all did not apply, got {text!r}")

    # ⛔ an Edit with no preceding Write => the bundle lacks the file's creation
    try:
        pr.replay(pr.read_ops(_bundle([_e], _tmp), _T))
        check(False, "REPLAY: Edit-before-Write did not refuse")
    except pr.Unreadable:
        check(True, "")

    # ⛔ one unparseable line => holes in the op sequence, refuse the whole bundle
    try:
        pr.read_ops(_bundle([_w, "{ not json", _e], _tmp), _T)
        check(False, "REPLAY: unparseable line did not refuse")
    except pr.Unreadable:
        check(True, "")

    # ⛔ empty bundle => refuse (exit 2), never "nothing to compare, so fine"
    _empty = os.path.join(_tmp, "empty.jsonl")
    open(_empty, "w").close()
    for _arg, _why in ((_empty, "empty bundle"), (_tmp + "/nope.jsonl", "missing bundle")):
        try:
            pr.read_ops(_arg, _T)
            check(False, f"REPLAY: {_why} did not refuse")
        except pr.Unreadable:
            check(True, "")

    # ⛔ desk row LP: a missing bundle that is DECLARED WITHHELD still refuses (exit 2), and its
    #   refusal must SAY it is declared, or a public reader cannot tell this hole from an
    #   undeclared one. An undeclared missing bundle must not borrow that wording.
    _decl_b = os.path.join(_tmp, "declared.jsonl")
    _decl_w = os.path.join(_tmp, "WITHHELD.tsv")
    with open(_decl_w, "w", encoding="utf-8") as _fh:
        _fh.write("# kind\tpath\tsha256\treason\tdeclared\n")
        _fh.write("sha256\t" + os.path.relpath(_decl_b, pr.REPO) + "\t" + "a" * 64
                  + "\ta reason long enough to be a reason, for the fixture\t2026-09-13\n")
    _saved_w = getattr(pr, "WITHHELD", None)
    pr.WITHHELD = _decl_w
    try:
        for _arg, _want in ((_decl_b, True), (_tmp + "/undeclared.jsonl", False)):
            try:
                pr.read_ops(_arg, _T)
                check(False, f"REPLAY: missing bundle {_arg} did not refuse")
            except pr.Unreadable as _ex:
                check(("DECLARED WITHHELD" in str(_ex)) == _want,
                      f"REPLAY: missing bundle {os.path.basename(_arg)} "
                      f"{'did not say' if _want else 'wrongly said'} it is declared withheld: {_ex}")
    finally:
        pr.WITHHELD = _saved_w

# integration: the real S2 manifest must still bind. A red here is a FINDING
# (the artifact drifted from its birth record), not a broken test.
_man = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                    "..", "provenance", "REPLAY-MANIFEST.tsv")
if os.path.exists(_man):
    _rows = [l.split("\t") for l in open(_man, encoding="utf-8").read().splitlines()
             if l.strip() and not l.lstrip().startswith("#")]
    check(len(_rows) >= 1, "MANIFEST: no rows — a manifest nobody adds to is not a gate")
    # ⚖️ A MISSING BUNDLE IS A FAILURE **UNLESS IT IS DECLARED WITHHELD**, and the
    #   declaration is itself checked. Ruled by the saltworks lead 2026-09-11 on row
    #   KB: `s2-executor-transcript.jsonl` was removed at the 2026-08-16 public flip
    #   and cannot come back — it carries two live chat-service session URLs, which
    #   this repo's own `check_commit_trailers.py` forbids, so restoring it would be
    #   refused by our own Scrub CI. Driven with both controls before ruling it.
    #
    # ⛔ THE DECLARATION IS NOT A MUTE BUTTON, AND THIS IS THE WHOLE DESIGN. Deleting
    #   the manifest row would have made this green by destroying a provenance
    #   binding — the trade this directory exists to refuse. So the row STAYS, the
    #   artifact is declared WITHHELD **with its sha256**, and a reader who obtains a
    #   copy can still prove it is the same bytes.
    #   ⇒ THE GATE GOES GREEN FOR A REASON A READER CAN DISAGREE WITH, NEVER BECAUSE
    #     THE QUESTION WAS FORGOTTEN.
    #
    # ⛔ AND A MALFORMED DECLARATION MUST FAIL LOUDER THAN NO DECLARATION. A blank
    #   reason or a non-sha256 would otherwise be the cheapest way to silence any
    #   red in this suite — an escape hatch shaped exactly like the defect it is
    #   supposed to document.
    _withheld = {}
    _wpath = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                          "..", "provenance", "WITHHELD.tsv")
    if os.path.exists(_wpath):
        for _wl in open(_wpath, encoding="utf-8").read().splitlines():
            if not _wl.strip() or _wl.lstrip().startswith("#"):
                continue
            _wf = _wl.split("\t")
            check(len(_wf) >= 5,
                  f"WITHHELD: row has {len(_wf)} fields, needs 5 "
                  "(kind, path, sha256, reason, declared)")
            if len(_wf) < 5:
                continue
            _ok_sha = len(_wf[2]) == 64 and all(c in "0123456789abcdef" for c in _wf[2])
            check(_ok_sha, f"WITHHELD: {_wf[1]} carries no 64-hex sha256 — a withheld "
                           "artifact without a fingerprint is just a missing one")
            check(len(_wf[3].strip()) >= 40,
                  f"WITHHELD: {_wf[1]} carries no substantive reason — a declaration "
                  "a reader cannot disagree with is a mute button")
            if _ok_sha and len(_wf[3].strip()) >= 40:
                _withheld[_wf[1]] = _wf[2]

    # ⛔ A PRESENT FILE MUST NOT BE DECLARED WITHHELD — and this sweep is keyed to
    #   the DECLARATION's rows, not to the manifest's. The first version of this
    #   guard lived inside the manifest loop, so it only ever saw paths that were
    #   ALSO replay-manifest rows; a withheld declaration for any other present
    #   file passed unchecked. Caught by the mutation control that planted exactly
    #   that, which is the whole reason the control exists.
    #   ⇒ 🔑 A GUARD IS ONLY AS WIDE AS THE POPULATION IT ITERATES, AND THE
    #     TEMPTING POPULATION IS WHICHEVER LOOP YOU ARE ALREADY INSIDE.
    #   The direction that costs something is a stale declaration outliving a
    #   restored artifact: it would keep asserting an absence a reader can see is
    #   false, in the one file whose job is to be believed about absences.
    for _wp in _withheld:
        check(not os.path.exists(os.path.join(pr.REPO, _wp)),
              f"WITHHELD: {_wp} is declared withheld but the file is PRESENT — "
              "one of the two is stale")

    # ⛔ desk row LP: EVERY ROW MUST NAME AN OBJECT REACHABLE FROM HEAD. This is the one part of a
    #   withheld row a public clone CAN check, and it is the check that was missing: the S2 row named
    #   `bf2de34:…` for four weeks after the 08-16 purge had orphaned that sha, and nothing noticed,
    #   because the bundle was absent and the WITHHELD branch below skips everything else.
    #   A rev:path must resolve and its rev must be an ancestor of HEAD; a bare blob id must appear
    #   in HEAD's object walk. A SHALLOW clone cannot answer, and that is a failure, never a pass
    #   (verify.sh's `born` row takes the same position).
    import subprocess as _sp

    def _git(*args):
        return _sp.run(["git", "-C", pr.REPO, *args], capture_output=True, text=True)

    _shallow = _git("rev-parse", "--is-shallow-repository").stdout.strip()
    _objects = None
    for _r in _rows:
        if len(_r) < 3:
            continue
        _ag = _r[2]
        if _shallow != "false":
            check(False, f"MANIFEST: {_ag} -- COULD NOT CHECK reachability: not a full-history "
                         f"checkout (is-shallow={_shallow or '?'})")
            continue
        if ":" in _ag:
            _ok = (_git("cat-file", "-e", _ag).returncode == 0
                   and _git("merge-base", "--is-ancestor", _ag.split(":", 1)[0], "HEAD").returncode == 0)
        else:
            if _objects is None:
                _objects = {l.split(" ", 1)[0] for l in _git("rev-list", "--objects", "HEAD").stdout.splitlines()}
            _ok = _ag in _objects
        check(_ok, f"MANIFEST: {_r[0]} names {_ag}, which is NOT reachable from HEAD -- the birth "
                   "binding is orphaned (re-key it by blob content; see REPLAY-MANIFEST.tsv)")

    for _r in _rows:
        _b = os.path.join(pr.REPO, _r[0])
        if not os.path.exists(_b):
            if _r[0] in _withheld:
                check(True, "")   # declared, fingerprinted, and reasoned
                continue
            check(False, f"MANIFEST: bundle missing and NOT declared in "
                         f"provenance/WITHHELD.tsv: {_r[0]}")
            continue
        try:
            _rc = pr.check_one(_b, _r[1], _r[2], None, quiet=True)
        except pr.Unreadable as _ex:
            _rc = 2
            check(False, f"MANIFEST: {_r[0]} could not be checked: {_ex}")
        check(_rc == 0, f"MANIFEST: {_r[0]} does NOT bind {_r[2]} (exit {_rc}) "
                        "— the artifact has drifted from its birth record")

# --------------------------------------------------------------------------
# 5. model_integrity — which model actually served each message
#
# Written as the failures it prevents. The date filter is here because the
# first version filtered on the FILE's mtime, and a session file spans days:
# it printed a run reading "11:22 -> 09:06", start after end, which is what a
# lost date looks like when two days are averaged into one.
# --------------------------------------------------------------------------

import model_integrity as mi  # noqa: E402


def _mrec(hour, model, day=7, typ="assistant", minute=0):
    local = datetime(2026, 8, day, hour, minute, tzinfo=TZ)
    return json.dumps({
        "type": typ,
        "timestamp": local.astimezone(lc.ZoneInfo("UTC")).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
        "message": {"model": model},
    })


with tempfile.TemporaryDirectory() as _tmp:
    def _mk(recs, name="s.jsonl"):
        p = os.path.join(_tmp, name)
        with open(p, "w", encoding="utf-8") as fh:
            fh.write("\n".join(recs) + "\n")
        return p

    # contiguous same-model records collapse to ONE run
    r = mi.runs_for(_mk([_mrec(9, "claude-opus-5"), _mrec(10, "claude-opus-5")]), "2026-08-07")
    check(len(r) == 1 and r[0][3] == 2, f"MODEL: same model did not collapse ({r})")

    # a change splits into runs, in order, and is what the tool reports
    r = mi.runs_for(_mk([_mrec(9, "claude-opus-5"), _mrec(13, "claude-opus-4-8"),
                         _mrec(15, "claude-opus-5")]), "2026-08-07")
    check(len(r) == 3, f"MODEL: a mid-session change was not split ({len(r)} runs)")
    check([x[2] for x in r] == ["claude-opus-5", "claude-opus-4-8", "claude-opus-5"],
          "MODEL: runs are not in timestamp order")

    # ⛔ the date filter is on the MESSAGE, not the file: yesterday must not leak in
    r = mi.runs_for(_mk([_mrec(9, "claude-opus-5", day=6), _mrec(10, "claude-opus-5", day=7)]),
                    "2026-08-07")
    check(len(r) == 1 and r[0][3] == 1,
          f"MODEL: a record from another day leaked into the day's runs ({r})")
    # ...and every run must have start <= end, the shape that exposed the bug
    for _s, _e, _m, _n in r:
        check(_s <= _e, f"MODEL: run start after end ({_s} > {_e}) — a lost date")

    # synthetic and non-assistant records are not evidence of a model
    r = mi.runs_for(_mk([_mrec(9, "<synthetic>"), _mrec(10, "claude-opus-5", typ="user"),
                         _mrec(11, "claude-opus-5")]), "2026-08-07")
    check(len(r) == 1 and r[0][3] == 1, f"MODEL: synthetic/user records were counted ({r})")

    # an unparseable line is skipped, not fatal — a transcript is append-only and
    # its last line can be a partial write while a session is live
    r = mi.runs_for(_mk(["{ not json", _mrec(9, "claude-opus-5")]), "2026-08-07")
    check(len(r) == 1, "MODEL: a partial final line broke the read")

    # ⛔ THE FIREWALL RAISES, and does not silently skip
    for _lane in ("-Users-jyh-projects-claude-loca", "-Users-jyh-projects-claude-holl"):
        try:
            mi._guard(_lane)
            check(False, f"MODEL FIREWALL: {_lane} was not refused")
        except mi.Unreadable:
            check(True, "")
    try:
        mi._guard("-Users-jyh-projects-claude-saltworks")
        check(True, "")
    except mi.Unreadable:
        check(False, "MODEL FIREWALL: a personal-lane path was refused")

# --------------------------------------------------------------------------
# f5_port_test.py — THE CONTROLS, MADE RE-RUNNABLE.
#
# ⛔ WHY THIS SECTION EXISTS: I ran a negative and a positive control before
# landing that tool, and wrote the results into a COMMIT MESSAGE. The positive
# fixture lived in a session scratchpad and died with the session — so the
# controls existed as a CLAIM about a past run that nobody could reproduce.
# A result kept only in prose has the same durability problem as a result kept
# only in context. The fixtures are synthesised here so the controls are a
# COMMAND, not a memory.
#
# The fixtures are SYNTHETIC and self-contained deliberately: a selftest that
# depends on SaltWorks/Silicon/RTL/mac_cell.v would go red the day silicon
# regenerates it, which is legitimate development. The real artifact is read
# BESIDE them as an integration row whose failure is a FINDING, not a broken
# test — the pattern provenance_replay already uses in this file.

# ⛔⛔ NOTE ON THE "GOOD" FIXTURES BELOW — they all carry `extra=[("i2", "n0")]`,
# a non-xor2 consumer of the sign net, and that is NOT decoration. Without it they
# are the TIED-LOW design: 32 xor2 on the sign and nothing reaching the carry
# chain, computing acc + ~v. They passed (a)+(b) and were labelled CORRECT here for
# two hours, until compiler's (d) falsified them. A control that models a broken
# design and is called the positive case is worse than no control.
def _f5_netlist(xor_specs, extra=(), ports=3):
    """A minimal emitS-shaped netlist. xor_specs: list of (a_net, b_net)."""
    lines = ["`default_nettype none", "", "module fixture ("]
    lines += [f"    input  wire i{k}," for k in range(ports)]
    lines += ["    output wire o0", ");"]
    # net names follow emitS: n<index>. The XOR bank sits BELOW the fixture's
    # scMOff (150); `extra` gates sit ABOVE it, so they are the boundary crossing.
    for k, (a, b) in enumerate(xor_specs):
        lines.append(f"  sky130_fd_sc_hd__xor2_1 gx{k} (.A({a}), .B({b}), .X(n{100 + k}));")
    for k, (a, b) in enumerate(extra):
        lines.append(f"  sky130_fd_sc_hd__and2_1 ga{k} (.A({a}), .B({b}), .X(n{200 + k}));")
    lines += ["  assign o0 = n100;", "endmodule", ""]
    return "\n".join(lines)


def _run_f5(text, port=None):
    import subprocess as _sp
    import tempfile as _tf
    tool = Path(__file__).with_name("f5_port_test.py")
    with _tf.NamedTemporaryFile("w", suffix=".v", delete=False) as fh:
        fh.write(text)
        p = fh.name
    try:
        cmd = [sys.executable, str(tool), p] + ([port] if port else [])
        r = _sp.run(cmd, capture_output=True, text=True, timeout=60)
        return r.returncode, r.stdout + r.stderr
    finally:
        os.unlink(p)


if Path(__file__).with_name("f5_port_test.py").is_file():
    # NEGATIVE: 40 xor2, every one on a distinct net — no bank. Expect EXIT=1.
    neg = _f5_netlist([(f"n{k}", f"m{k}") for k in range(40)])
    rc, out = _run_f5(neg, port="i2")
    check(rc == 1, f"F5 NEGATIVE: no-bank netlist gave exit {rc}, expected 1")
    check("ABSENT" in out, "F5 NEGATIVE: did not report the bank ABSENT")

    # POSITIVE: 32 xor2 sharing i2 (the carry-in port). Expect EXIT=0.
    pos = _f5_netlist([(f"n{k}", "i2") for k in range(32)], extra=[("i2", "n0")])
    rc, out = _run_f5(pos, port="i2")
    check(rc == 0, f"F5 POSITIVE: 32-wide bank on i2 gave exit {rc}, expected 0")
    check("PRESENT" in out, "F5 POSITIVE: did not report the bank PRESENT")

    # ⭐ THE DISCRIMINATOR THE POSITIVE CONTROL ALONE CANNOT MAKE: a bank that is
    # present but tied to the WRONG net must FAIL (b). Without this row, a tool
    # that ignored the carry-in port entirely would pass both controls above.
    wrong = _f5_netlist([(f"n{k}", "i1") for k in range(32)], extra=[("i1", "n0")])
    rc, out = _run_f5(wrong, port="i2")
    check(rc == 1, f"F5 (b): bank on the WRONG net gave exit {rc}, expected 1")
    check("NOT MET" in out, "F5 (b): wrong-net bank was not reported NOT MET")
    # and the SAME netlist passes when told the carry-in really is i1
    rc, _ = _run_f5(wrong, port="i1")
    check(rc == 0, "F5 (b): argv[2] port override did not take effect")

    # (c) must be refused IN THE OUTPUT even on a fully green run.
    rc, out = _run_f5(pos, port="i2")
    check("NOT ANSWERED BY THIS TOOL" in out,
          "F5 (c): a green run did not refuse (c) in its own output")

    # Unreadable and non-netlist both exit 2, and never 0 or 1.
    import subprocess as _sp2
    _tool = str(Path(__file__).with_name("f5_port_test.py"))
    rc = _sp2.run([sys.executable, _tool, "/nonexistent-f5.v"],
                  capture_output=True, text=True).returncode
    check(rc == 2, f"F5 UNREADABLE: missing file gave exit {rc}, expected 2")
    rc = _sp2.run([sys.executable, _tool, __file__],
                  capture_output=True, text=True).returncode
    check(rc == 2, f"F5 WRONG-TYPE: a non-netlist gave exit {rc}, expected 2")

    # ⭐⭐ (d) THE TIED-LOW DESIGN — the case that passes (a) AND (b) and is WRONG.
    # This is the row the whole criterion exists for: 32 xor2 on the sign net and
    # NOTHING ELSE, so the carry-in never reaches the adder and the cell computes
    # acc + ~v, off by one. (a) sees the bank; (b) sees the right port; only (d)
    # catches it. Compiler's discriminator, routed by silicon.
    tied_low = _f5_netlist([(f"n{k}", "i2") for k in range(32)])
    rc, out = _run_f5(tied_low, port="i2")
    check(rc == 1, f"F5 (d) TIED-LOW: gave exit {rc}, expected 1")
    check("OFF BY ONE" in out or "proxy-grade" in out,
          "F5 (d) TIED-LOW: neither the off-by-one nor the proxy fallback was named")
    check("(a) XOR BANK" in out and "PRESENT" in out,
          "F5 (d) TIED-LOW: (a) should still PASS — that is the point of the row")

    # and the same design WITH a non-xor2 consumer of the sign passes (d)
    carried = _f5_netlist([(f"n{k}", "i2") for k in range(32)],
                          extra=[("i2", "n0")])
    rc, out = _run_f5(carried, port="i2")
    check(rc == 0, f"F5 (d) CARRIED: gave exit {rc}, expected 0")
    check("non-xor2 consumer" in out, "F5 (d) CARRIED: did not name the consumer")

    # ⭐ REFUSAL ROWS — the distinction silicon's 19:07 hazard turns on:
    # "the port map moved" and "criterion (b) failed" are DIFFERENT facts, and a
    # tool that returns 1 for the first manufactures a false FAIL.
    rc, out = _run_f5(pos)                      # outside a repo, no override
    check(rc == 2, f"F5 REFUSAL: underivable index gave exit {rc}, expected 2")
    check("no longer defaults to i2" in out,
          "F5 REFUSAL: did not say it refuses to default the index")

    # ⭐⭐ DERIVATION HAPPY PATH + THE PORT-COUNT GUARD, in an ISOLATED temp repo.
    # ⛔ Deliberately NOT by writing a fixture into the shared tree: five seats
    # share it and compiler is mid-wave. A test that needs a repo builds its own.
    import subprocess as _sp4
    with tempfile.TemporaryDirectory() as _td:
        _root = Path(_td)
        (_root / "SaltWorks/HDL").mkdir(parents=True)
        (_root / "SaltWorks/HDL/MacCell.lean").write_text(
            # ⛔ DELIBERATELY NOT (2, 67) — those are the LIVE artifact's values,
            # and a fixture that copies reality cannot catch a tool that ASSUMES
            # reality. Mutation-verified: hardcoding (2,67) survives a (2,67)
            # fixture and dies against this one.
            "def ccX : Net := 0\ndef ccLoad : Net := 1\n"
            "def ccCin : Net := 5\ndef ccIn : Nat := 40\ndef scMOff : Nat := 150\n")
        _q = {"capture_output": True, "text": True, "cwd": _root}
        _sp4.run(["git", "init", "-q"], **_q)
        _sp4.run(["git", "add", "-A"], **_q)
        _sp4.run(["git", "-c", "user.email=t@t", "-c", "user.name=t",
                  "commit", "-qm", "fixture"], **_q)

        _tool = str(Path(__file__).with_name("f5_port_test.py"))

        def _in_repo(text, name, after_commit=False):
            f = _root / name
            f.write_text(text)
            if after_commit:
                # the netlist must be NEWER than the source commit, or the
                # staleness guard correctly refuses and the row measures the
                # guard instead of the thing it meant to measure
                import time as _t
                os.utime(f, (_t.time() + 2, _t.time() + 2))
            r = _sp4.run([sys.executable, _tool, str(f)],
                         capture_output=True, text=True, timeout=60)
            return r.returncode, r.stdout + r.stderr

        # 67 input ports, matching ccIn — derivation SUCCEEDS and the bank passes
        _good = _f5_netlist([(f"n{k}", "i5") for k in range(32)], extra=[("i5", "n0")], ports=40)
        rc, out = _in_repo(_good, "good.v", after_commit=True)
        check(rc == 0, f"F5 DERIVE: matching netlist gave exit {rc}, expected 0")
        check("MEASURED, not assumed" in out,
              "F5 DERIVE: index was not reported as derived")
        check("ccCin = 5" in out, "F5 DERIVE: did not name the derived ccCin")

        # 3 input ports vs ccIn = 67 — the two objects disagree, so REFUSE (2)
        _bad = _f5_netlist([(f"n{k}", "i5") for k in range(32)], extra=[("i5", "n0")], ports=3)
        rc, out = _in_repo(_bad, "bad.v", after_commit=True)
        check(rc == 2, f"F5 PORT-COUNT: disagreement gave exit {rc}, expected 2")
        check("PORT-COUNT DISAGREEMENT" in out,
              "F5 PORT-COUNT: the disagreement was not named")

        # ⭐ STALENESS: a netlist whose mtime PREDATES the last commit to
        # MacCell.lean must REFUSE, not judge. This row exists because the guard
        # was mutation-tested and SURVIVED — the integration row PRINTS the
        # finding instead of CHECKing it, so nothing failed when the guard was
        # deleted. A guard whose only witness is a printed line is unguarded.
        _stale = _root / "stale.v"
        _stale.write_text(_good)
        os.utime(_stale, (1, 1))          # 1970 — older than any commit
        _r = _sp4.run([sys.executable, _tool, str(_stale)],
                      capture_output=True, text=True, timeout=60)
        check(_r.returncode == 2,
              f"F5 STALENESS: stale netlist gave exit {_r.returncode}, expected 2")
        check("STALE NETLIST" in _r.stdout + _r.stderr,
              "F5 STALENESS: the staleness was not named")

        # ⭐⭐ (d) EXACT FORM vs PROXY — the rows that make the difference visible.
        # scMOff = 150 in this fixture; the bank sits at n100.., crossings at n200...
        _cross = _f5_netlist([(f"n{k}", "i5") for k in range(32)],
                             extra=[("i5", "n100")], ports=40)   # and2 -> n200
        rc, out = _in_repo(_cross, "cross.v", after_commit=True)
        check(rc == 0, f"F5 (d) EXACT: a crossing gave exit {rc}, expected 0")
        check("crosses into the accumulator" in out,
              "F5 (d) EXACT: the crossing was not reported in the exact form")
        check("EXACT form" in out, "F5 (d) EXACT: fell back to the proxy")

        # bank only, nothing at/above scMOff -> NOT MET, and it must say OFF BY ONE
        _nocross = _f5_netlist([(f"n{k}", "i5") for k in range(32)], ports=40)
        rc, out = _in_repo(_nocross, "nocross.v", after_commit=True)
        check(rc == 1, f"F5 (d) EXACT: no crossing gave exit {rc}, expected 1")
        check("OFF BY ONE" in out, "F5 (d) EXACT: did not name the off-by-one")

        # ⛔ emitS NAMING DEPENDENCY: if nets stop being n<k>, the boundary cannot
        # be applied and the tool must REFUSE rather than silently degrade to the
        # proxy. Silicon named this dependency; this row holds it.
        _renamed = _cross.replace(".X(n200)", ".X(wire_alpha)")
        rc, out = _in_repo(_renamed, "renamed.v", after_commit=True)
        check(rc == 2, f"F5 NAMING: renamed nets gave exit {rc}, expected 2")
        check("NET NAMING BROKEN" in out, "F5 NAMING: the broken naming was not named")

        # ⭐ PORT-NAME SPLIT: the tool is correct on the SIGNED cell only because
        # `scSign_eq_ccCin := rfl`. If that equality ever breaks, deriving from
        # ccCin silently reads the wrong port — and the port count (67 for BOTH
        # cells, frozen) cannot tell them apart. Must REFUSE, not guess.
        (_root / "SaltWorks/HDL/MacCell.lean").write_text(
            "def ccCin : Net := 5\ndef scSign : Net := 7\ndef ccIn : Nat := 40\n"
            "def scMOff : Nat := 150\n")
        _sp4.run(["git", "add", "-A"], **_q)
        _sp4.run(["git", "-c", "user.email=t@t", "-c", "user.name=t",
                  "commit", "-qm", "split"], **_q)
        _g = _root / "good.v"; _g.write_text(_good)
        import time as _t2; os.utime(_g, (_t2.time() + 2, _t2.time() + 2))
        _r = _sp4.run([sys.executable, _tool, str(_g)],
                      capture_output=True, text=True, timeout=60)
        check(_r.returncode == 2,
              f"F5 NAME-SPLIT: divergent scSign/ccCin gave exit {_r.returncode}, expected 2")
        check("PORT-NAME SPLIT" in _r.stdout + _r.stderr,
              "F5 NAME-SPLIT: the split was not named")
        # and agreement is accepted, so the guard is not just always-refuse
        (_root / "SaltWorks/HDL/MacCell.lean").write_text(
            "def ccCin : Net := 5\ndef scSign : Net := 5\ndef ccIn : Nat := 40\n"
            "def scMOff : Nat := 150\n")
        _sp4.run(["git", "add", "-A"], **_q)
        _sp4.run(["git", "-c", "user.email=t@t", "-c", "user.name=t",
                  "commit", "-qm", "agree"], **_q)
        _g = _root / "good.v"; _g.write_text(_good)
        import time as _t2; os.utime(_g, (_t2.time() + 2, _t2.time() + 2))
        _r = _sp4.run([sys.executable, _tool, str(_g)],
                      capture_output=True, text=True, timeout=60)
        check(_r.returncode == 0,
              f"F5 NAME-SPLIT: agreeing scSign/ccCin gave exit {_r.returncode}, expected 0")

        # the source moved: ccCin gone -> refuse, and say WHICH name is missing
        (_root / "SaltWorks/HDL/MacCell.lean").write_text(
            "def ccIn : Nat := 40\ndef scMOff : Nat := 150\n")
        _sp4.run(["git", "add", "-A"], **_q)
        _sp4.run(["git", "-c", "user.email=t@t", "-c", "user.name=t",
                  "commit", "-qm", "moved"], **_q)
        rc, out = _in_repo(_good, "good.v", after_commit=True)
        check(rc == 2, f"F5 SOURCE-MOVED: gave exit {rc}, expected 2")
        check("ccCin NOT FOUND" in out, "F5 SOURCE-MOVED: did not name ccCin")

    # INTEGRATION ROW — the real emitted cell, if it is on this machine.
    # ⚠️ Its failure is a FINDING (the complement path landed, or the emit moved),
    # never a broken test. Stated so a red here is read correctly.
    _real = Path(__file__).resolve().parents[2] / "SaltWorks/Silicon/RTL/mac_cell.v"
    if _real.is_file():
        import subprocess as _sp3
        _r = _sp3.run([sys.executable, str(Path(__file__).with_name("f5_port_test.py")),
                       str(_real)], capture_output=True, text=True, timeout=60)
        rc, out = _r.returncode, _r.stdout + _r.stderr
        # ⚠️ ALL THREE OUTCOMES ARE LEGITIMATE STATES OF THE LIVE TREE. This row
        # reports WHICH ONE, and only a crash (any other code) is a test failure.
        # It was written expecting 0 or 1 and went red the moment the staleness
        # guard landed — the row whose whole design is "a failure here is a
        # FINDING" was itself asserting a state of the world. Findings get
        # PRINTED; only impossible outcomes get CHECKED.
        check(rc in (0, 1, 2), f"F5 INTEGRATION: real mac_cell.v gave exit {rc}")
        if rc == 2:
            _why = "STALE NETLIST" if "STALE NETLIST" in out else out.strip().splitlines()[-1][:80]
            print(f"  ⚠️ F5 INTEGRATION: cannot check the real mac_cell.v — {_why}. "
                  "Not a failure: re-emit, then the fence can run.")
        elif rc == 0:
            print("  ⚠️ F5 INTEGRATION: the real mac_cell.v now PASSES (a)+(b) — "
                  "the complement path has landed AND been emitted. A FINDING, not "
                  "a failure; (c) is still owed to a hand.")
        else:
            # only meaningful when the tool actually got as far as deriving
            check("MEASURED, not assumed" in out,
                  "F5 INTEGRATION: the carry-in index was not derived from the source")

# --------------------------------------------------------------------------
# citecheck — A CITATION THE LOCATOR CANNOT SEE MUST BE COUNTED, NOT DROPPED.
# Found 2026-09-16 by evidence while citing `docs/compiler-doublecode-COMPARE-0813.txt` in a
# draft: four citations added, two counted. The locator's extension list had no `txt`,
# so a `.txt` citation produced NO ROW AT ALL — not OK, not MISS, not UNCHECKED — and the
# summary line ("N citation(s) — N OK") read as complete. That is the defect this tool's own
# header names: "a tool that silently drops what it cannot read reports N-1 greens as N".
# The arms below drive a doc with one citation of each kind and assert EVERY one is a row.
# ⚠️ The wrong-line arm quotes a MULTI-WORD payload on purpose: only a distinctive payload may
#   convict (`is_strong`), so `(278/388)` at a wrong line is honestly UNCHECKED, not MISS.
if True:
    import citecheck as _cc
    with tempfile.TemporaryDirectory() as _d:
        _root = Path(_d) / "repo"; _root.mkdir()
        (_root / "note.md").write_text("line one\nthe strict gate STANDS here\n")
        (_root / "data.txt").write_text("rows 388\nagreements 110\nrate 0.7165  (278/388)\n")
        (_root / "thing.xyz").write_text("a distinctive payload sits here\n")
        _doc = Path(_d) / "doc.md"
        _doc.write_text(
            "A control [R: `note.md:2`, `the strict gate STANDS`].\n"
            "A text file, right line [R: `data.txt:3`, `(278/388)`].\n"
            "A text file, WRONG line [R: `data.txt:1`, `rate 0.7165`].\n"
            "An extension no list names [R: `thing.xyz:1`, `a distinctive payload`].\n"
            "Prose that must not parse: a ratio of 3.5:1, version 1.2:3, the host example.com:8080.\n")
        _roots = [("repo", str(_root), _cc.build_index(str(_root)))]
        _rows = _cc.check_doc(str(_doc), _roots, 40, 0, 0)
        _by = {(r[2], r[3]): r[0] for r in _rows}
        check(len(_rows) == 4, f"citecheck: expected 4 rows (one per citation), got {len(_rows)}: {_rows}")
        check(_by.get(("note.md", 2)) == "OK", f"citecheck CONTROL: note.md:2 -> {_by.get(('note.md', 2))}")
        check(_by.get(("data.txt", 3)) == "OK",
              f"citecheck: a CORRECT .txt citation must verify OK, got {_by.get(('data.txt', 3))}")
        check(_by.get(("data.txt", 1)) == "MISS",
              f"citecheck: a WRONG .txt locator must be CONVICTED (MISS), got {_by.get(('data.txt', 1))}")
        check(_by.get(("thing.xyz", 1)) == "UNCHECKED",
              f"citecheck: an unlisted extension must be COUNTED as UNCHECKED, got {_by.get(('thing.xyz', 1))}")
        _why = next((r[4] for r in _rows if r[2] == "thing.xyz"), "")
        check("extension" in _why, f"citecheck: the UNCHECKED row must say WHY (the extension): {_why!r}")
        check(not any(r[2].startswith(("3.", "1.", "example")) for r in _rows),
              f"citecheck: a prose ratio or version parsed as a citation: {_rows}")

# --------------------------------------------------------------------------
# bus_snapshot.sh — a failed push leaves the archive committed locally; the next run
# must push it (or fail if still unreachable), never report "already current" rc 0.
if True:
    import shutil as _sh, subprocess as _sp
    _bs = Path(__file__).resolve().parent / "bus_snapshot.sh"
    with tempfile.TemporaryDirectory() as _d:
        _tp = Path(_d)
        _bin = _tp / "bin"; _bin.mkdir()
        _gh = _bin / "gh"; _gh.write_text("#!/bin/sh\necho PRIVATE\n"); _gh.chmod(0o755)
        _bare = _tp / "o.git"; _bare2 = _tp / "o2.git"
        _seat = _tp / "seat"; _dest = _tp / "dest"; _dest.mkdir()
        _bus = _tp / "bus.md"
        _env = {k: v for k, v in os.environ.items()
                if not k.startswith("GIT_") and k not in ("BASH_ENV", "ENV")}
        _env.update({
            "PATH": f"{_bin}:/usr/bin:/bin",
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_NOSYSTEM": "1",
            "GH_HOST": "example.invalid",
            "BUS": str(_bus),
            "DEST": str(_dest),
            "SEAT": str(_seat),
            "ARCHIVE": "1",
            "REL": "archive/B.md",
        })
        check(_sh.which("gh", path=_env["PATH"]) == str(_gh), "bus_snapshot arm: stand-in gh must resolve first on PATH")
        _g = lambda *a, cwd=_seat: _sp.run(["git", *a], cwd=cwd, env=_env, check=True, capture_output=True)
        _sp.run(["git", "init", "-q", "--bare", str(_bare)], env=_env, check=True)
        _sp.run(["git", "init", "-q", "-b", "master", str(_seat)], env=_env, check=True)
        _g("config", "user.name", "t"); _g("config", "user.email", "t@t")
        _g("remote", "add", "origin", str(_bare))
        (_seat / "archive").mkdir(); (_seat / "s").write_text("s\n")
        _g("add", "s"); _g("commit", "-qm", "s"); _g("push", "-q", "origin", "master")
        def _snap():
            _r = _sp.run(["sh", str(_bs)], env=_env, capture_output=True, text=True)
            _out = _r.stdout + _r.stderr
            _rm = _sp.run(["git", "--git-dir", str(_bare), "show", "master:archive/B.md"],
                          env=_env, capture_output=True)
            _same = (_rm.returncode == 0 and _rm.stdout == _bus.read_bytes())
            return _r.returncode, _out, _same
        _bus.write_text("one line\n")
        _rc1, _o1, _s1 = _snap()
        check(_rc1 == 0 and "archive pushed" in _o1 and _s1, f"bus_snapshot first archive: rc={_rc1} same={_s1}")
        _rc2, _o2, _s2 = _snap()
        check(_rc2 == 0 and "already current" in _o2 and _s2, f"bus_snapshot repeat unchanged: rc={_rc2} same={_s2}")
        _bus.write_text("one line\ntwo\n")
        _bare.rename(_bare2)
        _rc3, _o3, _ = _snap()
        check(_rc3 != 0 and "COMMIT/PUSH FAILED" in _o3, f"bus_snapshot remote away must fail: rc={_rc3}")
        _rc4, _o4, _ = _snap()
        check(_rc4 != 0 and "PUSH FAILED" in _o4 and "already current" not in _o4,
              f"bus_snapshot remote still away must not claim already current: rc={_rc4}")
        _bare2.rename(_bare)
        _rc5, _o5, _s5 = _snap()
        check(_rc5 == 0 and "archive pushed" in _o5 and _s5,
              f"bus_snapshot after remote returns must push pending commit: rc={_rc5} same={_s5} out={_o5!r}")
        _rc6, _o6, _s6 = _snap()
        check(_rc6 == 0 and "already current" in _o6 and _s6, f"bus_snapshot after recovery repeat: rc={_rc6} same={_s6}")
        # nothing is owed, and the remote is away: the run fails, and does not say that the archive is missing there
        _bare.rename(_bare2)
        _rc8, _o8, _ = _snap()
        check(_rc8 != 0 and "could not be asked" in _o8 and "not at the remote" not in _o8 and "already current" not in _o8,
              f"bus_snapshot nothing owed and the remote away must say that it could not ask: rc={_rc8} out={_o8!r}")
        _bare2.rename(_bare)
        # another clone pushes ANOTHER file and nobody has fetched here: the remote still holds the bus, so nothing is owed
        _oth = _tp / "other"
        _g("clone", "-q", "-b", "master", str(_bare), str(_oth), cwd=_tp)
        (_oth / "t").write_text("t\n")
        _g("add", "t", cwd=_oth); _g("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "another clone", cwd=_oth)
        _g("push", "-q", "origin", "master", cwd=_oth)
        _rc7, _o7, _s7 = _snap()
        check(_rc7 == 0 and "already current" in _o7 and _s7,
              f"bus_snapshot remote moved on by another clone must read current: rc={_rc7} same={_s7} out={_o7!r}")

if FAILURES:
    print(f"selftest: {len(FAILURES)} FAILURE(S) out of {CHECKS} checks\n")
    for f in FAILURES:
        print("  ✗", f)
    sys.exit(1)
print(f"selftest: OK — {CHECKS} checks passed "
      f"(classification, dedup, silence math, contamination regression, firewall, "
      f"F5 port test)")
