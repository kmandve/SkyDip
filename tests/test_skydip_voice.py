import io
import struct
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
try:
    import skydip_voice as voice
finally:
    sys.path.pop(0)


def message(raw):
    return struct.pack("<I", len(raw)) + raw


def test_isolated_decoder_only_writes_framed_utf8():
    samples = struct.pack("<hhhh", 0, 32767, -32768, 42)
    received = []
    def decode(raw):
        received.append(raw)
        return "Café." if len(received) == 1 else "next tab"
    result = io.BytesIO()
    voice.serve(decode, io.BytesIO(message(samples) * 2), result)
    assert received == [samples, samples]
    assert result.getvalue() == message(b"READY") + message("Café.".encode()) + message(b"next tab")


@pytest.mark.parametrize("bad", [b"\x04", message(b""), message(b"odd"),
                                  struct.pack("<I", 0xffffffff), message(b"0" * 10)[:-1]])
def test_reject_unbounded_or_partial_audio(bad):
    out = io.BytesIO()
    with pytest.raises(ValueError):
        voice.serve(lambda _: pytest.fail("incomplete input reached decoder"), io.BytesIO(bad), out)
    assert out.getvalue() == message(b"READY")


def test_missing_or_incomplete_voice_pack_is_not_loaded(tmp_path):
    for name in voice.FILES:
        (tmp_path / name).write_bytes(b"not a model")
    with pytest.raises(ValueError, match="integrity"):
        voice.verify(tmp_path)


def test_second_pass_cannot_leak_failure_or_unbounded_text():
    out = io.BytesIO()
    voice.serve(lambda _: "x" * 4097, io.BytesIO(message(b"\0\0")), out)
    assert out.getvalue() == message(b"READY") + message(b"")


def test_reject_symlink_even_with_matching_bytes(tmp_path, monkeypatch):
    from hashlib import sha256
    (tmp_path / "outside").write_bytes(b"sample")
    (tmp_path / "model").symlink_to("outside")
    monkeypatch.setattr(voice, "FILES", {"model": sha256(b"sample").hexdigest()})
    with pytest.raises(ValueError, match="integrity"):
        voice.verify(tmp_path)


def test_silence_normalization_never_cuts_onset_or_a_quiet_consonant():
    from array import array

    phrase = [0] * 4800 + [42, -45, 900, 0, -512] + [0] * 4000
    handled = voice.context(array("h", phrase))
    assert handled[160:165].tolist() == [42, -45, 900, 0, -512]
    assert len(handled) == 165 + 4000
    assert voice.context(array("h", [5000, -2000])).tolist() == [5000, -2000] + [0] * 3200
    assert voice.context(array("h", [0] * 500)) == array("h", [0] * 500)
    # A very quiet first word longer than the 320 ms pre-roll is speech.
    assert voice.context(array("h", [1] * 5200 + [900]))[:200] == array("h", [1] * 200)
