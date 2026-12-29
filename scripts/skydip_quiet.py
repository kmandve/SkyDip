"""Install the optional local word check for held English speech on Apple silicon."""
from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile


def manifest(text):
    files = {}
    for row in text.strip().splitlines():
        match = re.fullmatch(r"([a-f0-9]{64})  ([A-Za-z0-9_][A-Za-z0-9_.-]{0,63})", row)
        if not match or match[2] in files:
            raise ValueError("Invalid speech pack manifest.")
        files[match[2]] = match[1]
    if not files:
        raise ValueError("Missing manifest.")
    return files


ROOT = Path(__file__).resolve().parents[1]
SOURCE_REV = "924694251d9e0f18e5d86bbd06aa3ab5f870002d"
MODEL_REV = "5eb144179a02acc5e5ba31e748d22b0cf3e303b0"
SOURCE = manifest((ROOT / "app/scripts/skydip-qwen-asr.sha256").read_text())
MODEL = manifest("""76d3ae4601ce939830b2517f4a6cadb86cc51316c3900af6b020b051c21a478c  config.json
1da527824d81e07118facff437e03f2e24a23311e3bdeb2368973fe77e5f275c  generation_config.json
8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5  merges.txt
79d6cbd4c98c7bbffe9db2edac07f56cd6637d0d5944b27f6c2b8353840323ea  model.safetensors
ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910  vocab.json""")
SOURCE_URL = f"https://raw.githubusercontent.com/antirez/qwen-asr/{SOURCE_REV}/"
MODEL_URL = f"https://huggingface.co/Qwen/Qwen3-ASR-0.6B/resolve/{MODEL_REV}/"
DEFAULT = Path.home() / "Library/Application Support/SkyDip/Quiet"
VERSION = "qwen3-asr-0.6b-v1"


def digest(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Expected a regular file for {path.name}.")
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def stage(dest, offline, files, base):
    dest.mkdir(mode=0o700)
    if offline and (offline.is_symlink() or not offline.is_dir()):
        raise ValueError("Choose a local, unlinked source folder.")
    for name, expected in files.items():
        target = dest / name
        if offline is None:
            subprocess.run(["/usr/bin/curl", "-q", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
                            "--connect-timeout", "15", "--max-time", "1800", "--retry", "2",
                            "--output", str(target), base + name], check=True)
        else:
            source = offline / name
            if source.is_symlink() or not source.is_file():
                raise ValueError("Offline pack is missing a regular file.")
            shutil.copyfile(source, target)
        target.chmod(0o600)
        if digest(target) != expected:
            raise ValueError(f"Integrity check failed for {name}.")


def verify(root):
    if root.is_symlink() or not root.is_dir() or root.stat().st_uid != os.getuid() or root.stat().st_mode & 0o077:
        raise ValueError("Choose a private speech pack folder.")
    flag = root / ".ready"
    exe = root / "skydip-qwen"
    model = root / "model"
    if model.is_symlink() or flag.is_symlink() or flag.read_text() != VERSION + "\n" + digest(exe) + "\n":
        raise ValueError("Unrecognized speech pack. Existing files have been left untouched.")
    for name, expected in MODEL.items():
        if digest(model / name) != expected:
            raise ValueError(f"Unexpected contents for {name}.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", exe], check=True)
    # Initialize the real model once without capturing any audio.
    result = subprocess.run([exe, model], input=b"", capture_output=True, timeout=40, check=True)
    if result.stdout != b"\x05\x00\x00\x00READY":
        raise ValueError("The local decoder did not start.")


def compile_pack(root):
    folder = root / "source"
    exe = root / "skydip-qwen"
    # skydip_qwen.c includes the pinned qwen_asr.c to retain the tokenizer
    # across holds. Do not link a second copy of that translation unit.
    modules = [folder / f for f in SOURCE if f.endswith(".c") and f != "qwen_asr.c"]
    # Compile only pinned CPU sources, never run downloaded build scripts.
    subprocess.run(["/usr/bin/xcrun", "clang", "-O3", "-march=native", "-ffast-math",
                    "-DUSE_BLAS", "-DACCELERATE_NEW_LAPACK", "-I", folder,
                    ROOT / "scripts/skydip_qwen.c", *modules,
                    "-framework", "Accelerate", "-lm", "-lpthread", "-o", exe], check=True)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", exe], check=True)
    exe.chmod(0o700)
    shutil.copyfile(folder / "LICENSE", root / "LICENSE.qwen-asr")
    shutil.copyfile(ROOT / "LICENSE", root / "LICENSE.Qwen3-ASR")
    shutil.rmtree(folder)
    (root / ".ready").write_text(VERSION + "\n" + digest(exe) + "\n")
    verify(root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    choice = parser.add_mutually_exclusive_group(required=True)
    choice.add_argument("--install", action="store_true")
    choice.add_argument("--cache", type=Path, help="Prepare a new directory for offline installations")
    parser.add_argument("--destination", type=Path, default=DEFAULT)
    parser.add_argument("--source", type=Path, help="Verified local qwen-asr tree, requires --model")
    parser.add_argument("--model", type=Path, help="Verified local weights directory, requires --source")
    args = parser.parse_args()
    if sys.version_info < (3, 11) or sys.platform != "darwin" or platform.machine() != "arm64" or not os.getuid():
        parser.error("Use arm64 Python 3.11 or newer as your Mac user.")
    if bool(args.source) != bool(args.model) or (args.source and args.cache):
        parser.error("For offline installation pass --install --source DIR --model DIR together.")
    os.umask(0o077)
    dest = (args.cache or args.destination).absolute()
    dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if dest.is_symlink() or dest.parent.is_symlink() or dest.parent.stat().st_uid != os.getuid():
        parser.error("Choose an ordinary folder owned by your Mac user.")
    if dest.exists():
        if args.cache:
            parser.error("Choose a fresh directory for the cache.")
        verify(dest)
        print("Verified existing local Qwen speech pack.")
        return
    print("Verifying local files…" if args.source else "Downloading Qwen3-ASR-0.6B (~1.88 GB) and decoder source…", flush=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as private:
        pending = Path(private) / "Quiet"
        pending.mkdir(mode=0o700)
        stage(pending / "source", args.source, SOURCE, SOURCE_URL)
        stage(pending / "model", args.model, MODEL, MODEL_URL)
        if not args.cache:
            compile_pack(pending)
        if dest.exists() or dest.is_symlink():
            raise ValueError("Destination changed during setup.")
        pending.rename(dest)
    print("Offline cache ready." if args.cache else "Local Qwen speech pack ready. Choose Whisper mode in SkyDip.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit(f"Speech setup stopped: {exc}")
