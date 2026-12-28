import json
import os
from pathlib import Path
import runpy
import subprocess
import sys

import pytest


SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "benchmark.py"


def _cli(tmp_path, *args):
    return subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), *args], cwd=tmp_path,
                          env={"PATH": os.defpath, "HOME": str(tmp_path),
                               "OPENAI_API_KEY": "must-never-be-used"},
                          text=True, capture_output=True, timeout=15)


def test_offline_replay_runs_from_clean_directory(tmp_path):
    result = _cli(tmp_path, "replay", "--suite", "release", "--trials", "5", "--seed", "7")
    assert result.returncode == 0, result.stderr
    report = json.loads(result.stdout)
    assert report["network_requests"] == 0 and report["spent_usd"] == "0"
    assert not any(tmp_path.iterdir())
    cases = report["cases"]
    assert cases["invoices_10"]["scripted_decisions"] == cases["invoices_100"]["scripted_decisions"] == 1
    assert cases["invoices_100"]["matched"] == 10 * cases["invoices_10"]["matched"]
    for key in ("invoices_10", "invoices_100", "cross_window_draft", "interrupted_save"):
        assert cases[key]["attempts"] == cases[key]["passed"] == 5
        assert cases[key]["p95_provisional"]
        assert cases[key]["p95_ms"] >= cases[key]["median_ms"]


@pytest.mark.parametrize("args", [
    ["--max-usd", "0.02"],
    ["--synthetic-only", "--max-usd", "0.02"],
    ["--synthetic-only", "--max-usd", "0.021"],
    ["--synthetic-only", "--max-usd", "NaN"],
    ["--synthetic-only", "--max-usd", "0.02", "--trials", "4"],
])
def test_live_checks_refuse_unenrolled_or_unbounded_sessions(tmp_path, args):
    result = _cli(tmp_path, "live", "--provider", "vercel", *args)
    assert result.returncode == 2
    assert "must-never-be-used" not in result.stderr
    assert not any(tmp_path.iterdir())


def test_disposable_native_command_uses_only_packaged_benchmark(monkeypatch):
    benchmark = runpy.run_path(str(SCRIPT))

    def fake_run(command, *, cwd, check):
        assert command == ["swift", "run", "-c", "release", "SkyDip", "--benchmark", "5"]
        assert cwd == SCRIPT.parents[1] / "app"
        assert check is False
        return subprocess.CompletedProcess(command, 3)

    monkeypatch.setattr(sys, "platform", "darwin")
    monkeypatch.setattr(sys, "argv", ["benchmark", "native", "--fixture", "disposable", "--trials", "5"])
    monkeypatch.setattr(subprocess, "run", fake_run)
    assert benchmark["main"]() == 3


def test_mock_enrolled_live_uses_one_shared_cap_and_no_external_data(monkeypatch, tmp_path, capsys):
    from skydive_agent.skydip import providers

    calls = []

    class MockProvider:
        def __init__(self, profile, ledger, *, max_usd):
            assert profile.api_key == "test-key"
            assert profile.enabled and profile.dedicated_free and not profile.auto_billing
            assert not profile.allow_images
            assert max_usd == "0.02"
            assert ledger == tmp_path / "Library/Application Support/SkyDip/usage.sqlite3"
            calls.append("start")

        async def complete(self, prompt, *, synthetic, effort, max_tokens, timeout):
            assert synthetic and prompt.startswith("Which invoice is unpaid?")
            assert effort == "low" and max_tokens == 128 and timeout > 0
            calls.append("request")
            return "B"

        def budget(self):
            return {"pending": "0"}

        async def aclose(self):
            calls.append("close")

    for key, value in {"KEY": "test-key", "ACCOUNT": "test", "ENABLED": "yes", "NO_AUTOBILL": "yes",
                       "DEDICATED_FREE": "yes", "CYCLE_END": "123456789", "FREE_USD": "0.1"}.items():
        monkeypatch.setenv("SKYDIP_BENCH_" + key, value)
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setattr(providers, "Provider", MockProvider)
    monkeypatch.setattr(sys, "argv", ["benchmark", "live", "--provider", "vercel", "--synthetic-only",
                                      "--max-usd", "0.02", "--trials", "2"])
    benchmark = runpy.run_path(str(SCRIPT))
    assert benchmark["main"]() == 0
    assert calls == ["start", "request", "request", "close"]
    report, errors = capsys.readouterr()
    assert "test-key" not in report + errors
    assert json.loads(report)["passed"] == 2
