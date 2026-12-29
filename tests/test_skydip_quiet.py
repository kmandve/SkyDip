"""No downloads, user folders, or real microphones are used by these checks."""
import hashlib
import os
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


def test_no_duplicate_or_unpinned_sources_in_quiet_worker(tmp_path, monkeypatch):
    folder = tmp_path / "source"
    folder.mkdir()
    (folder / "LICENSE").write_text("license")
    (folder / "surprise.c").write_text("not part of the build")
    commands = []

    def record(argv, **kwargs):
        commands.append(argv)
        if argv[1] == "clang":
            Path(argv[-1]).write_bytes(b"binary")

    monkeypatch.setattr(pack.subprocess, "run", record)
    monkeypatch.setattr(pack, "verify", lambda *_: None)
    pack.compile_pack(tmp_path)
    modules = [Path(p).name for p in commands[0] if str(p).endswith(".c")]
    assert set(modules) == {f for f in pack.SOURCE if f.endswith(".c") and f != "qwen_asr.c"} | {"skydip_qwen.c"}
    assert len(set(modules)) == len(modules)
    assert '#include "qwen_asr.c"' in (pack.ROOT / "scripts/skydip_qwen.c").read_text()
    assert (tmp_path / "LICENSE.qwen-asr").read_text() == "license"


def test_offline_staging_never_fetches_or_compiles_untrusted_files(tmp_path, monkeypatch):
    monkeypatch.setattr(pack.subprocess, "run", lambda *a, **kw: pytest.fail("external access"))
    source = tmp_path / "cache"
    source.mkdir()
    (source / "extra.c").write_bytes(b"unexpected")
    expected = {"test.c": hashlib.sha256(b"verified").hexdigest()}
    for i in range(3 if os.name == "posix" else 2):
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
    if os.name == "posix":
        assert (dest / "test.c").stat().st_mode & 0o077 == 0
    (source / "test.c").write_bytes(b"corrupt")
    assert (dest / "test.c").read_bytes() == b"verified"
