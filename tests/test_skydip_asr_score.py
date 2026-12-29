import base64
import json
import os
from pathlib import Path
import struct
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
try:
    import skydip_asr_score as scorer
finally:
    sys.path.pop(0)


def test_score_preserves_denominators_and_redacts_text():
    pcm = struct.pack("<hh", 10, 200) * 4000
    results = iter(["An example", "", "some other word"])
    metrics = scorer.score([(pcm, ["an", "example"], 12)] * 3, lambda raw: next(results))
    assert metrics["n"] == 3 and metrics["exact"] == metrics["missing"] == 1
    assert metrics["words"] == 6 and metrics["errors"] == 5
    assert metrics["first_word_errors"] == metrics["last_word_errors"] == 2
    assert metrics["mic_ready_ms"]["p95"] == 12
    assert "example" not in json.dumps(metrics) and "other" not in json.dumps(metrics)


def test_acoustic_comparisons_are_bounded_and_preserve_clean_edges():
    pcm = struct.pack("<hhhh", -32768, 0, 32767, 200) * 1000
    assert scorer.prepare(pcm, "raw") == pcm
    assert scorer.prepare(pcm, "padded") == bytes(5120) + pcm + bytes(3840)
    for method in scorer.METHODS:
        sample = scorer.prepare(pcm, method)
        assert 8000 <= len(sample) <= 256000
        assert not any(scorer.prepare(bytes(8000), method))
        assert scorer.prepare(bytes(256000), method) == bytes(256000)
    with pytest.raises(ValueError):
        scorer.prepare(pcm, "unrecognized")


@pytest.mark.skipif(os.name != "posix", reason="The private Mac recording store requires POSIX ownership and modes")
def test_private_scorer_requires_owned_regular_file(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path))
    directory = tmp_path / "Library/Application Support/SkyDip/VoiceSamples"
    directory.mkdir(parents=True, mode=0o700)
    path = directory / ("hold-" + "A" * 36 + ".json")
    pcm = bytes(8000)
    row = dict(id=0, audio=base64.b64encode(pcm).decode(), prompt="abc", readyMS=34)
    path.write_text(json.dumps([row]))
    path.chmod(0o644)
    with pytest.raises(ValueError):
        list(scorer.corpus(path, True))
    path.chmod(0o600)
    assert list(scorer.corpus(path, True)) == [(pcm, ["abc"], 34)]
    other = path.with_name(path.name.replace("A", "B"))
    other.symlink_to(path)
    with pytest.raises(ValueError):
        list(scorer.corpus(other, True))
    path.write_text(json.dumps([row, row]))
    with pytest.raises(ValueError):
        list(scorer.corpus(path, True))
