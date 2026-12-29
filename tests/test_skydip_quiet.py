"""No downloads, user folders, or real microphones are used by these checks."""
import hashlib
from pathlib import Path
import sys
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
try:
    import skydip_quiet as pack
finally:
    sys.path.pop(0)


def test_manifest_checks_are_pinned_and_exclude_extra_files():
    assert set(pack.MODEL) == {"model.safetensors", "config.json", "generation_config.json", "vocab.json", "merges.txt"}
    assert {"qwen_asr.c", "qwen_asr.h", "LICENSE"} <= set(pack.SOURCE)
    assert "main.c" not in pack.SOURCE
    assert len(pack.MODEL_REV) == len(pack.SOURCE_REV) == 40
    for bad in ("bad  main.c", "f"*64+"  ../model", "0"*64+"  /tmp/out",
                "a"*64+"  a.c\n"+"b"*64+"  a.c"):
        with pytest.raises(ValueError):
            pack.manifest(bad)


def test_offline_staging_never_fetches_or_compiles_untrusted_files(tmp_path, monkeypatch):
    monkeypatch.setattr(pack.subprocess, "run", lambda *a, **kw: pytest.fail("external access"))
    source = tmp_path / "cache"
    source.mkdir()
    (source / "extra.c").write_bytes(b"unexpected")
    expected = {"test.c": hashlib.sha256(b"verified").hexdigest()}
    for i in range(3):
        dest = tmp_path / f"dest-{i}"
        if i == 1:
            (source / "test.c").write_bytes(b"wrong")
        if i == 2:
            (source / "test.c").unlink()
            (source / "test.c").symlink_to(source / "extra.c")
        with pytest.raises((OSError, ValueError)):
            pack.stage(dest, source, expected, "https://example.invalid/")
    (source / "test.c").unlink()
    (source / "test.c").write_bytes(b"verified")
    dest = tmp_path / "ok"
    pack.stage(dest, source, expected, "https://example.invalid/")
    assert [f.name for f in dest.iterdir()] == ["test.c"]
    assert (dest / "test.c").read_bytes() == b"verified"
    assert (dest / "test.c").stat().st_mode & 0o077 == 0
    (source / "test.c").write_bytes(b"corrupt")
    assert (dest / "test.c").read_bytes() == b"verified"
