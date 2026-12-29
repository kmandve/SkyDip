"""Isolated, local English speech second pass. PCM and transcripts go through pipes only."""

from __future__ import annotations

import hashlib
import os
import struct
import sys
from array import array
from pathlib import Path
from typing import BinaryIO, Callable

MODEL = "sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8"
ARCHIVE_HASH = "32138e576b4f074155bb3c51f3a7c242c741948b5fce2c6e670cfbf43ccd4775"
FILES = {
    "encoder.int8.onnx": "742e2e690c0e3c4196a7563c78152828e6c11a8c91f8c9152844ea8541355837",
    "decoder.int8.onnx": "4d097bae3bac5c96018d5293ba39f1b657296102b142affda40378f38b020f41",
    "joiner.int8.onnx": "77a29f3e5ac7d37074e0af465391b80f314015d5b97f0f90c6c7767f1d56f428",
    "tokens.txt": "ec182b70dd42113aff6c5372c75cac58c952443eb22322f57bbd7f53977d497d",
    "encoder.int8.weights": "b6678f0e972a038eb45f0f891c3a6be4a810131570e1d4b4702112a7b5aacfbb",
}
MAX_BYTES = 2 * 16_000 * 8
FRAME = struct.Struct("<I")


def check_file(path: Path, digest: str) -> None:
    if path.is_file() and not path.is_symlink():
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() == digest:
                return
    raise ValueError(f"Voice pack integrity check failed for {path.name}")


def verify(directory: Path) -> None:
    for name, digest in FILES.items():
        check_file(directory / name, digest)


def context(pcm: array) -> array:
    """Drop only near-silent lead-in. Keep consonants and all original trailing audio."""
    first = next((i for i in range(min(len(pcm), 5120)) if abs(pcm[i]) > 32), None)
    if first is None:
        return pcm
    trimmed = pcm[max(0, first - 160):]
    last = next((n for n, sample in enumerate(reversed(trimmed)) if abs(sample) > 32 or n == 3200), 3200)
    if last < 3200:
        trimmed.extend(array("h", [0]) * (3200 - last))
    return trimmed


def decoder(directory: Path) -> Callable[[bytes], str]:

    import sherpa_onnx

    recognizer = sherpa_onnx.OfflineRecognizer.from_transducer(
        encoder=str(directory / "encoder.int8.onnx"),
        decoder=str(directory / "decoder.int8.onnx"),
        joiner=str(directory / "joiner.int8.onnx"),
        tokens=str(directory / "tokens.txt"),
        num_threads=2,
        model_type="nemo_transducer",
    )

    def decode(raw: bytes) -> str:
        stream = recognizer.create_stream()
        pcm = context(array("h", raw))
        stream.accept_waveform(16_000, [v / 32768.0 for v in pcm])
        recognizer.decode_stream(stream)
        return stream.result.text.strip()

    return decode


def serve(decode: Callable[[bytes], str], source: BinaryIO, sink: BinaryIO) -> None:
    """Use buffered files. An empty read between complete messages is a normal shutdown."""
    def send(raw: bytes) -> None:
        sink.write(FRAME.pack(len(raw)))
        sink.write(raw)
        sink.flush()

    send(b"READY")
    while header := source.read(FRAME.size):
        if len(header) != FRAME.size:
            raise ValueError("Incomplete header")
        size, = FRAME.unpack(header)
        if size < 2 or size % 2 or size > MAX_BYTES:
            raise ValueError("Invalid sample count")
        raw = source.read(size)
        if len(raw) != size:
            raise ValueError("Incomplete audio")
        text = decode(raw).encode("utf-8")
        send(text if len(text) <= 4096 else b"")
        del text, raw


def unpack(archive: Path, directory: Path) -> None:
    import shutil
    import tarfile

    check_file(archive, ARCHIVE_HASH)
    directory.mkdir(mode=0o700)
    with tarfile.open(archive, "r|bz2") as tar:
        for info in tar:
            path = Path(info.name)
            if path.parent != Path(MODEL) or path.name not in FILES or not info.isfile():
                continue
            with tar.extractfile(info) as src, (directory / path.name).open("xb") as out:
                shutil.copyfileobj(src, out)
    verify(directory)


def install_source(wheelhouse: Path | None, archive: Path | None) -> tuple[Path | None, list[str]]:
    """A requested local install must never fall through to a network download."""
    if wheelhouse is None:
        return archive, []
    if not wheelhouse.is_dir() or wheelhouse.is_symlink():
        raise ValueError("Choose a local wheelhouse directory.")
    archive = archive or wheelhouse / (MODEL + ".tar.bz2")
    if not archive.is_file() or archive.is_symlink():
        raise ValueError("Missing voice archive. Pass --archive or prepare the voice cache.")
    return archive, ["--no-index", "--no-cache-dir", "--find-links", str(wheelhouse.absolute())]


def cache_archive(folder: Path) -> Path:
    import subprocess
    import tempfile

    target = folder / (MODEL + ".tar.bz2")
    if target.exists() or target.is_symlink():
        check_file(target, ARCHIVE_HASH)
        return target
    print("Downloading NVIDIA Parakeet TDT 0.6B v2 (482 MB, CC BY 4.0)…", flush=True)
    url = f"https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/{MODEL}.tar.bz2"
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        archive = Path(tmp) / "partial"
        subprocess.run(["/usr/bin/curl", "-q", "-fL", "--proto", "=https", "--retry", "2",
                        "--connect-timeout", "20", "--max-time", "1200", "-o", archive, url], check=True)
        check_file(archive, ARCHIVE_HASH)
        os.link(archive, target)
    return target


def install() -> None:
    import argparse
    import platform
    import shutil
    import subprocess
    import tempfile
    import venv

    parser = argparse.ArgumentParser(description="Install verified Parakeet voice files for SkyDip.")
    command = parser.add_mutually_exclusive_group(required=True)
    command.add_argument("--install", action="store_true")
    command.add_argument("--cache", type=Path, help="Download verified voice wheels and archive for later use")
    parser.add_argument("--wheelhouse", type=Path, default=os.environ.get("SKYDIP_WHEELHOUSE") or None,
                        help="Install offline using this directory, or SKYDIP_WHEELHOUSE")
    parser.add_argument("--archive", type=Path, help="Use a cached .tar.bz2 instead of downloading")
    parser.add_argument("--destination", type=Path,
                        default=Path.home() / "Library/Application Support/SkyDip/Voice")
    args = parser.parse_args()
    if (sys.version_info < (3, 11) or sys.platform != "darwin" or
            platform.machine() != "arm64" or os.getuid() == 0):
        parser.error("Run as your Mac user with arm64 Python 3.11 or newer.")
    os.umask(0o077)
    if args.cache:
        folder = args.cache.absolute()
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        if folder.is_symlink() or folder.stat().st_uid != os.getuid():
            parser.error("Choose a local cache directory you own.")
        with tempfile.TemporaryDirectory(dir=folder) as stage:
            requirements = Path(stage) / "voice.txt"
            requirements.write_text(WHEELS)
            subprocess.run([sys.executable, "-I", "-m", "pip", "--isolated", "--disable-pip-version-check",
                            "--no-input", "download", "--only-binary=:all:", "--require-hashes",
                            "--dest", folder, "-r", requirements], check=True)
        cache_archive(folder)
        print("Voice cache ready.")
        return
    root = args.destination.absolute()
    weights = root / "parakeet-v2"
    python = root / "venv/bin/python"
    ready = root / ".ready"
    if root.is_symlink() or root.parent.is_symlink():
        parser.error("Choose an ordinary folder.")
    if root.exists():
        if not ready.is_file() or ready.read_text() != MODEL:
            parser.error("The destination is occupied. Move it aside before installing a new pack.")
        verify(weights)
        subprocess.run([python, "-I", "-B", __file__, "--check", weights], check=True)
        print("Verified existing English voice pack.")
        return
    try:
        archive, flags = install_source(args.wheelhouse, args.archive)
    except ValueError as error:
        parser.error(str(error))
    root.mkdir(parents=True, mode=0o700)
    try:
        with tempfile.TemporaryDirectory(dir=root) as stage:
            if archive is None:
                archive = cache_archive(Path(stage))
            unpack(archive, weights)
            venv.EnvBuilder(with_pip=True).create(root / "venv")
            requirements = Path(stage) / "voice.txt"
            requirements.write_text(WHEELS)
            subprocess.run([python, "-I", "-m", "pip", "--isolated", "--disable-pip-version-check",
                            "--no-input", "install", "--only-binary=:all:", "--require-hashes",
                            *flags, "-r", requirements], check=True)
        subprocess.run([python, "-I", "-B", __file__, "--check", weights], check=True)
        ready.write_text(MODEL)
    except BaseException:
        shutil.rmtree(root)
        raise
    print("English voice pack ready. Enable the microphone in SkyDip to use it.")


# macOS arm64 wheels, CPython 3.11–3.15. Never build a dependency from source.
WHEELS = """sherpa-onnx-core==2.0.4 --hash=sha256:e5ee190b0ec1ffb00b8bacb1b4b3aed1ad6ae4d4d16b9a4f245244cfe9c18e4a
sherpa-onnx==2.0.4 \\
    --hash=sha256:4b6715f0e7ba7af53173d58437d3168ce2d46db15d7b2a06597829f10df1a07b \\
    --hash=sha256:78749e5e696ab34ba624890faa74c675f5d665aab4c74cc9f0edd0d17d8185f4 \\
    --hash=sha256:64f2aec8f62cc26ce3c70575325e87fe1ecbfc17d83ba07c3eaa426b7364e812 \\
    --hash=sha256:f3dec490de335c4d6003f3d9891339577147338c693d63d2854d4304f0bf9b77 \\
    --hash=sha256:52953a1e25a34b4e3d42f0502c5c001bfc3b135923d2c14d99846dfdea22fef6
"""


if __name__ == "__main__":
    if any(flag in sys.argv for flag in ("--install", "--cache", "--help")):
        install()
    elif len(sys.argv) == 3 and sys.argv[1] == "--check":
        decoder(Path(sys.argv[2]))(bytes(16_000))
    elif len(sys.argv) == 3 and sys.argv[1] == "--serve":
        try:
            serve(decoder(Path(sys.argv[2])), sys.stdin.buffer, sys.stdout.buffer)
        except Exception:
            # Do not include decodes or samples in errors, including broken pipes on Escape.
            sys.exit(1)
    else:
        sys.exit("Use --install to add SkyDip's English speech pack.")
