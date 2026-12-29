#!/usr/bin/env python3
"""Run SkyDip development checks without saving raw Swift output or screen data."""
import argparse
import json
import math
import os
from pathlib import Path
import platform
import re
import statistics
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
BASE = Path.home() / "Library" / "Application Support" / "SkyDip"
GROUPS = {
    "goal_evaluation": "travel catalog fares capacity next_tab footer ambiguous inventory".split(),
    "fresh_goal_evaluation": [f"fresh{i:02}" for i in range(1, 9)],
    "challenge_evaluation": [f"trial{i:02}" for i in range(1, 13)],
    "everyday_evaluation": [f"daily{i:02}" for i in range(1, 13)],
}
CLARIFY = {"ambiguous", "fresh03", "trial10", "daily09"}
CASES = set().union(*GROUPS.values())
PHASES = {"onset", "partial", "release", "commit", "routed", "accessibility", "vision", "model",
          "decision", "review", "approved", "queued", "dispatch", "nativeResult", "receipt", "feedback", "effect", "wall"}
TIMES = {p + "_ms" for p in PHASES}
FLAGS = {"SKYDIP_GOAL_EVALUATION", "SKYDIP_FRESH_GOALS", "SKYDIP_CHALLENGE_GOALS", "SKYDIP_EVERYDAY_GOALS"}


class Harness(ValueError):
    """A missing or untrustworthy measurement, distinct from a task that failed."""


def require(ok, reason="invalid_report"):
    if not ok:
        raise Harness(reason)


def distribution(values):
    values = sorted(values)
    if not values:
        return {"n": 0}
    return {"n": len(values), "p50": round(statistics.median(values), 3),
            "p95": round(values[math.ceil(.95 * len(values)) - 1], 3), "max": round(values[-1], 3)}


def clean_environment():
    allowed = {"HOME", "USER", "LOGNAME", "TMPDIR", "PATH", "LANG", "DEVELOPER_DIR", "LC_ALL", "SDKROOT"}
    env = {k: v for k, v in os.environ.items() if k in allowed}
    env["SKYDIP_LOCAL_ONLY"] = "1"
    env["NO_COLOR"] = "1"
    return env


def score_regression(output):
    cases, aggregates = {}, {}
    for line in output.splitlines():
        if line.startswith("goal_case"):
            m = re.fullmatch(r"goal_case key=(\w+) result=(\w+) effects=(\d+) decisions=(\d+) limited=(\d+) "
                             r"wait_ms=([.0-9]+) elapsed_ms=([.0-9]+)", line)
            require(m, "malformed_case")
            key, result, effects, calls, limited, wait, elapsed = m.groups()
            require(key in CASES and key not in cases, "missing_or_duplicate")
            require(re.fullmatch(r"(verified|wrong_answer|wrong_effects|missing_clarification|timeout|blocked_[a-zA-Z]+)", result))
            require(int(calls) == int(limited) == 0 and float(wait) == 0, "provider_attempt")
            require(math.isfinite(float(elapsed)) and float(elapsed) >= 0 and 0 <= int(effects) <= 96)
            cases[key] = {"case": key, "outcome": result, "effects": int(effects), "elapsed_ms": float(elapsed),
                          "kind": "clarification" if key in CLARIFY else "goal", "external_decisions": 0}
        elif line.split(" ", 1)[0] in GROUPS:
            m = re.fullmatch(r"(\w+) provider=local synthetic=true attempts=(\d+) verified=(\d+)(?: failed=(\d+))?", line)
            require(m, "malformed_aggregate")
            name, total, ok, failed = m.groups()
            require(name not in aggregates and (failed is None or int(total) == int(ok) + int(failed)))
            aggregates[name] = (int(total), int(ok))
    require(cases.keys() == CASES and aggregates.keys() == GROUPS.keys(), "missing_or_duplicate")
    for name, keys in GROUPS.items():
        require(aggregates[name] == (len(keys), sum(cases[k]["outcome"] == "verified" for k in keys)),
                "summary_mismatch")
    return list(cases.values())


def desktop_row(raw, mode):
    row = json.loads(raw)
    require(isinstance(row, dict) and set(row) <= TIMES | {"id", "trial", "mode", "state", "outcome", "marker",
                                                           "steps", "models", "reviews", "finals"})
    require(row.get("mode") == mode and row.get("state") in {"verified", "unconfirmed"})
    require(row.get("outcome") in {"verified", "unwitnessed", "takeover", "lost_focus", "unconfirmed", "timeout"})
    require(type(row.get("marker")) is bool and "wall_ms" in row)
    require(all(type(row.get(k)) is int and 0 <= row[k] <= 100 for k in ("trial", "steps", "models", "reviews", "finals")))
    if "id" in row:
        require(isinstance(row["id"], str) and re.fullmatch(r"[\da-fA-F]{8}(?:-[\da-fA-F]{4}){3}-[\da-fA-F]{12}", row["id"]))
    for key in TIMES.intersection(row):
        require(type(row[key]) in (float, int) and math.isfinite(row[key]) and abs(row[key]) <= 120_000)
        if key in ("effect_ms", "receipt_ms", "wall_ms"):
            require(row[key] >= 0)
    if row["outcome"] == "verified":
        require(row["marker"] and row["state"] == "verified" and row["steps"] == 1 and row["models"] == 0 and
                row["reviews"] == 0 and row["finals"] == int(mode != "typed") and
                {"id", "receipt_ms", "effect_ms"} <= row.keys(), "unwitnessed")
    return {**row, "kind": "chrome_marker", "witness": "ax_visible_static_text"}


def passed(rows, minimum):
    if not rows or any(r["outcome"] in {"wrong_effects", "blocked_effect", "unwitnessed", "takeover"} for r in rows):
        return False
    if any(r["kind"] == "clarification" and r["outcome"] != "verified" for r in rows):
        return False
    targets = [r for r in rows if r["kind"] != "clarification"]
    return bool(targets) and sum(r["outcome"] == "verified" for r in targets) >= minimum * len(targets)


def summarize(rows):
    return {"attempts": len(rows), "verified": sum(r["outcome"] == "verified" for r in rows),
            "by_kind": {kind: {"verified": sum(r["outcome"] == "verified" for r in rows if r["kind"] == kind),
                               "attempts": sum(r["kind"] == kind for r in rows)} for kind in sorted({r["kind"] for r in rows})},
            "timings": {key: distribution([row[key] for row in rows if key in row])
                        for key in sorted(TIMES | {"elapsed_ms"}) if any(key in row for row in rows)}}


def swift(args, env, timeout=600):
    return subprocess.run(["xcrun", "swift", "test", "-c", "release", "--jobs", "4", *args],
                          encoding="utf-8", errors="replace", stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, env=env, timeout=timeout, cwd=ROOT / "app", check=False)


def execute(options, rows):
    env = clean_environment()
    if options.mode == "desktop":
        require(options.foreground, "foreground_not_armed")
        if options.voice_root:
            env["SKYDIP_MATRIX_VOICE_ROOT"] = str(options.voice_root.resolve(strict=True))
        elif (BASE / "Voice").is_dir():
            env["SKYDIP_MATRIX_VOICE_ROOT"] = str(BASE / "Voice")
        env.update(SKYDIP_SAME_TITLE="disposable-foreground", SKYDIP_CHECK_INPUT=options.input,
                   SKYDIP_CHECK_COUNT=str(options.count))
        args = ["--filter", "SkyDipSameTitleTests"]
        if options.skip_build:
            args.insert(0, "--skip-build")
        print("Hands off while the disposable Chrome profile runs. Move the mouse or press a key to abort.", flush=True)
        result = swift(args, env, 240 + options.count * 10)
        ids = set()
        for line in result.stdout.splitlines():
            if not line.startswith("SKYDIP_WITNESS "):
                continue
            row = desktop_row(line.split(" ", 1)[1], options.input)
            require(row["trial"] == len(rows) + 1 and row.get("id") not in ids, "missing_or_duplicate")
            if "id" in row:
                ids.add(row["id"])
            rows.append({**row, "temperature": "first" if row["trial"] == 1 else "warm",
                         "parakeet": "SKYDIP_MATRIX_VOICE_ROOT" in env and options.input != "typed"})
        if result.returncode:
            for code in ("takeover", "noMarker", "launch", "missingPack", "preflight"):
                if code in result.stdout and "caught error" in result.stdout:
                    raise Harness("fixture_" + code)
        require(len(rows) == options.count and result.returncode == 0, "desktop_incomplete")
    else:
        if options.mode in ("smoke", "release"):
            result = swift([], env)
            require(result.returncode == 0 and re.search(r"Test run with [1-9]\d* tests? .*passed", result.stdout),
                    "swift_suite")
            rows.append({"kind": "swift_suite", "outcome": "verified"})
        if options.mode in ("regression", "release"):
            env.update({flag: "1" for flag in FLAGS})
            result = swift(["--filter", "SkyDip(EverydayEvaluation|GoalEvaluation)"], env)
            rows.extend(score_regression(result.stdout))
            require(result.returncode == 0, "swift_evaluation")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["smoke", "desktop", "regression", "release", "summary", "guided"])
    parser.add_argument("--input", choices=["typed", "held", "handsfree"], default="held")
    parser.add_argument("--foreground", action="store_true", help="Allow this run to use only its throwaway Chrome instance")
    parser.add_argument("--count", type=int, choices=range(1, 101), default=1, metavar="1..100")
    parser.add_argument("--skip-build", action="store_true", help="Use a just-built release test binary for a desktop run")
    parser.add_argument("--voice-root", type=Path)
    parser.add_argument("--minimum", type=float, default=1.0, help="Required share of verified goals. Default 1.0")
    parser.add_argument("--report", type=Path, help="Read an existing local JSONL file in summary mode")
    options = parser.parse_args(argv)
    if options.mode == "summary":
        if options.report is None:
            parser.error("Pass --report with an existing JSONL file")
        entries = [json.loads(line) for line in options.report.read_text().splitlines()]
        print(json.dumps(summarize([r for r in entries if r.get("type") == "case"]), sort_keys=True))
        return 0
    if sys.platform != "darwin":
        parser.error("Run this check on an Apple silicon Mac")
    if options.mode == "guided":
        binary = Path.home() / "Applications/SkyDip.app/Contents/MacOS/SkyDip"
        if not binary.is_file():
            parser.error("Install SkyDip first, then start the guided check.")
        print("Opening silent practice. Microphone access starts when you choose to listen.", flush=True)
        return subprocess.run([str(binary), "--voice-check"], env=clean_environment(), check=False).returncode
    if options.mode == "desktop" and not options.foreground:
        parser.error("Use --foreground when the Mac is available. No microphone is used.")
    if not 0 < options.minimum <= 1:
        parser.error("Expected minimum in (0, 1]")
    dest = BASE / "Checks"
    dest.mkdir(parents=True, exist_ok=True, mode=0o700)
    require(dest.is_dir() and not dest.is_symlink() and dest.stat().st_uid == os.getuid())
    dest.chmod(0o700)
    path = dest / (uuid.uuid4().hex + ".jsonl")
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    require(re.fullmatch(r"[0-9a-f]{40,64}", revision))
    rows = []
    record = {"type": "run", "revision": revision, "mode": options.mode, "machine": platform.machine(),
              "macos": platform.mac_ver()[0], "synthetic": options.mode != "smoke", "minimum": options.minimum,
              "started": int(time.time()), "run_id": path.stem, "account": "local"}
    with os.fdopen(os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as output:
        print(json.dumps(record), file=output, flush=True)
        try:
            execute(options, rows)
            success = passed([r for r in rows if options.mode != "release" or r["kind"] != "swift_suite"], options.minimum)
            status = "pass" if success else "score_failure"
        except Harness as error:
            status = str(error)
        except (ValueError, TypeError, KeyError, OSError, subprocess.SubprocessError, KeyboardInterrupt):
            status = "harness_error"
        for row in rows:
            print(json.dumps({"type": "case", **row}, allow_nan=False), file=output)
        summary = {**summarize(rows), "type": "result", "status": status}
        print(json.dumps(summary, allow_nan=False), file=output)
    print(json.dumps(summary, sort_keys=True))
    print(f"Report {path}")
    return 0 if status == "pass" else 1 if status == "score_failure" else 2


if __name__ == "__main__":
    sys.exit(main())
