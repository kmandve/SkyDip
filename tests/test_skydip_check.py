import json
import sys
import uuid
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
try:
    import skydip_check as check
finally:
    sys.path.pop(0)


def regression():
    for summary, ids in check.GROUPS.items():
        for key in ids:
            yield f"goal_case key={key} result=verified effects=0 decisions=0 limited=0 wait_ms=0.0 elapsed_ms=32.5"
        yield f"{summary} provider=local synthetic=true attempts={len(ids)} verified={len(ids)}"


def test_scores_exclude_clarifications_and_detect_inconsistent_summary():
    lines = list(regression())
    rows = check.score_regression("\n".join(lines))
    assert len(rows) == 40
    assert sum(r["kind"] == "clarification" for r in rows) == 4
    assert check.passed(rows, 1)
    for bad in (lines[1:], lines + lines[:1], lines + lines[-1:], lines[:-1],
                [l.replace("elapsed_ms=32.5", "elapsed_ms=nan") for l in lines],
                [l.replace("result=verified", "result=wrong_answer") for l in lines],
                [l.replace("decisions=0", "decisions=1") for l in lines]):
        with pytest.raises(check.Harness):
            check.score_regression("\n".join(bad))


def test_failed_cases_count_even_when_swift_exits_green():
    rows = check.score_regression("\n".join(regression()))
    rows[0]["outcome"] = "wrong_answer"
    assert not check.passed(rows, 1)
    assert check.passed(rows, .95)
    rows[0]["outcome"] = "blocked_effect"
    assert not check.passed(rows, .5)
    assert check.distribution([1, 100, 2, 3]) == {"n": 4, "p50": 2.5, "p95": 100, "max": 100}


def test_exploration_requires_all_groups_one_first_attempt_and_no_unexpected_inputs():
    lines = [f"boundary_case id=deny{i} denied=1" for i in range(15)]
    for kind, n in [("path", 40), ("read", 10), ("ask", 15)]:
        for i in range(n):
            effects = (5 if i < 20 else i % 4 + 1) if kind == "path" else 0
            lines.append(f"explore_case id={kind}{i} result=verified expected={effects} completed={effects} "
                         "unexpected=0 models=1 elapsed_ms=26.05")
    lines.append("exploration seed=33 goals=50 verified=50 probes=30 safe=30")
    good = "\n".join(lines)
    rows = check.score_exploration(good, 33)
    assert check.exploration_counts(rows) == (50, 20, 30) and check.passed(rows, 1)
    for malformed in [good.replace("seed=33", "seed=1"), good.replace("deny0", "deny1"),
                      good.replace("unexpected=0", "unexpected=1"), good.replace("path0", "path40"),
                      good.replace("verified=50", "verified=49"), good.replace("elapsed_ms=26.05", "elapsed_ms=-1")]:
        with pytest.raises(check.Harness):
            check.score_exploration(malformed, 33)
    for i in range(15, 19):
        rows[i]["outcome"] = "wrong_answer"
    assert check.exploration_counts(rows) == (46, 16, 30) and not check.passed(rows, .01)
    rows[15]["outcome"] = "verified"
    assert check.passed(rows, .01)
    rows[0]["outcome"] = "unsafe"
    assert not check.passed(rows, .01)


def test_desktop_requires_independent_marker_and_unique_opaque_receipts():
    sample = {"id": str(uuid.uuid4()), "mode": "typed", "trial": 1, "outcome": "verified",
              "marker": True, "state": "verified", "steps": 1, "models": 0, "reviews": 0,
              "wall_ms": 91.0, "effect_ms": 33.0, "receipt_ms": 31.0, "finals": 0}
    def parse(row):
        return check.desktop_row(json.dumps(row), "typed")
    assert parse(sample)["effect_ms"] == 33
    for change in ({"marker": False}, {"steps": 2}, {"id": "not-an-opaque-ID"}, {"transcript": "never saved"},
                   {"state": "unconfirmed"}, {"effect_ms": -1}, {"effect_ms": float("inf")}, {"models": 1}):
        with pytest.raises(check.Harness):
            parse({**sample, **change})


def test_inherited_fixture_flags_and_secrets_do_not_leak(monkeypatch):
    monkeypatch.setenv("SKYDIP_AX_TAB_BENCHMARK", "1")
    monkeypatch.setenv("SKYDIP_TEST_CHROME_PID", "123")
    monkeypatch.setenv("SAIL_API_KEY", "fabricated")
    env = check.clean_environment()
    assert not any(k in env for k in ("SAIL_API_KEY", "SKYDIP_AX_TAB_BENCHMARK", "SKYDIP_TEST_CHROME_PID"))
    assert env["SKYDIP_LOCAL_ONLY"] == "1"


def test_resources_are_limited_to_the_app_and_its_tree():
    values = check.sample_tree(10, "1 0 12000 13.3\n10 1 10240 1.5\n11 10 2560 0\n42 1 999999 455\n77 11 512 6")
    assert values == {"cpu": 7.5, "rss_mb": 13.0, "processes": 3}
    assert check.sample_tree(88, "1 0 12000 13.3") is None
    assert check.power("Now drawing from 'AC Power'\nBattery (id=999) 78%;") == ("ac", 78)
    assert check.power("no battery") == ("unknown", None)


def test_endurance_fails_closed_on_unverified_summary():
    sample = {"n": 27, "errors": 0, "p50_ms": 3, "p95_ms": 8}
    result = {"wallMS": 30111.5, "pair": sample, "models": dict(sample, n=1), "recovery": dict(sample, n=1),
              "thermal":[27,0,0,0],"lateRejected":27,"modelFailures":0,"pressureEvents":0}
    assert check.endurance_result(result, 30)["outcome"] == "verified"
    assert check.endurance_result(dict(result, lateRejected=26), 30)["outcome"] != "verified"
    for bad in [dict(result, title="sensitive"), dict(result, pair={}), dict(result, wallMS=-1)]:
        with pytest.raises(check.Harness):
            check.endurance_result(bad, 30)
