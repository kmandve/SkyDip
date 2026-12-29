"""Score a local speech worker. Commands cannot run. Print only aggregates."""
from __future__ import annotations

import argparse
from array import array
import base64
from contextlib import contextmanager
import json
import math
import os
from pathlib import Path
import re
import signal
import stat
import struct
import subprocess
import time


def words(text):
    return re.findall(r"[^\W_]+", text.lower())


def errors(reference, heard):
    row = list(range(len(heard) + 1))
    for i, left in enumerate(reference):
        nxt = [i + 1]
        for j, right in enumerate(heard):
            nxt.append(min(row[j] + (left != right), row[j + 1] + 1, nxt[j] + 1))
        row = nxt
    return row[-1]


def metrics(values):
    items = sorted(values)
    return {k: round(items[math.ceil(q * len(items)) - 1], 2)
            for k, q in (("median", 0.5), ("p95", 0.95), ("max", 1))}


def energy(raw):
    """10 ms frame levels. A hot edge can suggest a clipped word, never prove it."""
    samples = array("h", raw)
    levels = []
    for i in range(0, len(samples), 160):
        frame = samples[i:i+160]
        levels.append(math.sqrt(sum(x*x for x in frame)/len(frame)))
    peak = max(levels)
    active = [i for i, v in enumerate(levels) if v > max(10, 0.12 * peak)]
    if not active:
        return -96, False, False
    return (round(20 * math.log10(peak/32768), 1), active[0] < 5, active[-1] >= len(levels) - 5)


def corpus(path, private):
    if private:
        parent = Path.home() / "Library/Application Support/SkyDip/VoiceSamples"
        if path.parent != parent or re.fullmatch(r"hold-[A-F0-9-]{36}\.json", path.name) is None:
            raise ValueError
        for item in (path, parent):
            check = item.lstat()
            if stat.S_ISLNK(check.st_mode) or check.st_uid != os.getuid() or check.st_mode & 0o077:
                raise ValueError
    if not path.is_file() or path.stat().st_size > 32_000_000:
        raise ValueError
    rows = json.loads(path.read_bytes())
    if not 1 <= len(rows) <= (32 if private else 128):
        raise ValueError
    if len(set(row["id"] for row in rows)) != len(rows):
        raise ValueError
    for slot, row in enumerate(rows):
        if private and row["id"] != slot:
            raise ValueError
        audio = base64.b64decode(row["audio" if private else "pcm"], validate=True)
        expected = words(row["prompt" if private else "reference"])
        if not 8000 <= len(audio) <= 256000 or len(audio) % 2 or not 1 <= len(expected) <= 96:
            raise ValueError
        yield audio, expected, row.get("readyMS")


def read(stream):
    size, = struct.unpack("<I", stream.read(4))
    if size > 4096:
        raise ValueError
    data = stream.read(size)
    if len(data) != size:
        raise ValueError
    return data.decode("utf-8")


def timeout(*args):
    raise TimeoutError


@contextmanager
def decoder(executable, model, vocabulary=None):
    old = signal.signal(signal.SIGALRM, timeout)
    cmd = [str(executable.resolve(strict=True)), str(model.resolve(strict=True))]
    if vocabulary:
        cmd.append("--vocabulary")
    with subprocess.Popen(cmd,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          env={"LC_ALL": "C", "VECLIB_MAXIMUM_THREADS": "4", "OPENBLAS_NUM_THREADS": "4"}) as process:
        try:
            signal.alarm(20)
            if read(process.stdout) != "READY":
                raise ValueError
            if vocabulary:
                raw = vocabulary.encode("utf-8")
                if len(raw) > 1024:
                    raise ValueError
                process.stdin.write(struct.pack("<I", len(raw)) + raw)
                process.stdin.flush()
            signal.alarm(0)

            def transcribe(raw):
                signal.alarm(45)  # Full-context Whisper can take 15–20 s on a CPU-only host.
                process.stdin.write(struct.pack("<I", len(raw)) + raw)
                process.stdin.flush()
                text = read(process.stdout)
                signal.alarm(0)
                return text

            yield transcribe
        finally:
            signal.alarm(0)
            signal.signal(signal.SIGALRM, old)
            if process.poll() is None:
                process.kill()


METHODS = ("raw", "padded", "slow", "shelf", "combined", "level")


def prepare(pcm, method):
    """Comparisons for a short quiet utterance. No reference or word hints."""
    if method not in METHODS or len(pcm) % 2:
        raise ValueError
    if method == "raw" or not 8000 <= len(pcm) <= 256000 - 8960:
        return pcm
    samples = array("h", pcm)
    if method in ("shelf", "combined"):
        # Mild de-emphasis of high-frequency breath noise.
        y = 0
        for i, x in enumerate(samples):
            y = (3*x + y) // 4
            samples[i] = y
    if method in ("slow", "combined"):
        # Interpolate uniformly at 15/16 speed without changing the decoder.
        n = (len(samples)-1) * 16 // 15 + 1
        if 2*n + 8960 <= 256000:
            output = array("h")
            for t in range(n):
                i, phase = divmod(15*t, 16)
                output.append((samples[i]*(16-phase) + samples[min(i+1, len(samples)-1)]*phase) // 16)
            samples = output
    if method == "level":
        peak = max(map(abs, samples))
        if 0 < peak < 16384:
            gain = min(12, 16384 / peak)
            samples = array("h", (int(x * gain) for x in samples))
    return bytes(5120) + samples.tobytes() + bytes(3840)


def score(rows, transcribe):
    total = misses = exact = empty = head = tail = clipped_start = clipped_end = 0
    times, connects, levels = [], [], []
    for pcm, reference, ready in rows:
        if ready is not None:
            connects.append(ready)
        db, first, last = energy(pcm)
        clipped_start += first
        clipped_end += last
        levels.append(db)
        start = time.monotonic()
        heard = words(transcribe(pcm))
        times.append((time.monotonic() - start) * 1000)
        total += len(reference)
        misses += errors(reference, heard)
        exact += reference == heard
        empty += not heard
        head += reference[:1] != heard[:1]
        tail += reference[-1:] != heard[-1:]
    if not times:
        raise ValueError
    return dict(n=len(times), exact=exact, words=total, errors=misses, missing=empty,
                first_word_errors=head, last_word_errors=tail, energy_at_start=clipped_start,
                energy_at_end=clipped_end, peak_frame_dbfs=metrics(levels), decoder_ms=metrics(times),
                cold_ms=round(times[0], 2), warm_ms=metrics(times[1:]) if len(times) > 1 else None,
                mic_ready_ms=metrics(connects) if connects else None)


def main():
    args = argparse.ArgumentParser(description=__doc__)
    source = args.add_mutually_exclusive_group(required=True)
    source.add_argument("--fixture", type=Path, help="Public reference corpus")
    source.add_argument("--samples", type=Path, help="A set explicitly saved by this Mac user")
    args.add_argument("--worker", type=Path, required=True)
    args.add_argument("--model", type=Path, required=True)
    args.add_argument("--desktop", action="store_true", help="Common app names and desktop terms")
    args.add_argument("--acoustics", nargs="+", choices=METHODS, help="Compare local PCM variants on the same worker")
    options = args.parse_args()
    if os.name != "posix":
        args.error("The audio worker requires a POSIX host.")
    import resource
    rows = list(corpus(options.fixture or options.samples, bool(options.samples)))
    launch = time.monotonic()
    vocab = None
    if options.desktop:
        # No corpus-derived terms. Never put the login name in argv, output or environment.
        import pwd
        name = pwd.getpwuid(os.getuid()).pw_gecos.split(",")[0][:60] if options.samples else ""
        owner = " ".join(re.findall(r"[^\W_]+", name))
        vocab = ((owner + ", " if owner else "") +
                 "Mac, Safari, Chrome, Finder, Notes, Calendar, Mail, Photos, Messages, Zoom, "
                 "Maps, Music, Preview, Pages, TextEdit, Slack, Settings, SkyDip, Dock, "
                 "menu, window, profile, tab, link, sidebar, toolbar, folder, shortcut, screen.")
    with decoder(options.worker, options.model, vocab) as recognize:
        startup = (time.monotonic() - launch) * 1000
        if options.acoustics:
            result = {}
            for method in dict.fromkeys(options.acoustics):
                result[method] = score(rows, lambda raw: recognize(prepare(raw, method)))
        else:
            result = score(rows, recognize)
    result["startup_ms"] = round(startup, 2)
    result["peak_child_rss_native_units"] = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("No score. Check the local input, decoder and model.") from None
