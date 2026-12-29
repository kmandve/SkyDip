#!/usr/bin/env python3
"""Prepare a public whispered-speech replay. No microphone, model or network access.

Source: Daniel Rosehill, Whispered Sentences, CC BY 4.0, one English speaker.
https://huggingface.co/datasets/Hebrish/Whispered-Sentences/tree/30f7625d1397cd7f1df29bf83eae2a5d730bf5e4/data
Use train-20261106T005638Z-8ihs.parquet. Requires pyarrow, soundfile, scipy.
Changes: filter for duration, resample to signed 16-bit 16 kHz mono PCM.
"""
import argparse
import base64
import hashlib
import io
import json
import os
from pathlib import Path

HASH = "02f5ba61ca4aca166c33b42c7b5690118a4baa981316869bf505ec2e8d7e03d5"


def generate(source, split):
    import numpy as np
    import pyarrow.parquet as pq
    import soundfile as sf
    from scipy.signal import resample_poly
    if hashlib.sha256(source.read_bytes()).hexdigest() != HASH:
        raise ValueError("Unexpected input file. Check the revision and the shard.")
    table = pq.read_table(source, columns=["audio", "text", "duration_s", "categories"])
    records = [r for r in table.to_pylist() if r["duration_s"] < 7.5 and r["categories"] == ["whispered"]]
    if len(records) != 96:
        raise ValueError("Unexpected corpus size.")
    for index, row in enumerate(records):
        if (index % 4 == 0) != (split == "dev"):
            continue
        wave, rate = sf.read(io.BytesIO(row["audio"]["bytes"]), dtype="float32", always_2d=True)
        pcm = resample_poly(wave.mean(axis=1), 16000, rate)
        raw = np.clip(np.rint(pcm * 32768), -32768, 32767).astype("<i2").tobytes()
        yield {"id": index, "reference": row["text"], "pcm": base64.b64encode(raw).decode("ascii")}


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("source", type=Path)
    ap.add_argument("output", type=Path, help="New file outside the checkout")
    ap.add_argument("--split", choices=["dev", "reserved"], default="dev")
    args = ap.parse_args()
    if Path(__file__).resolve().parents[1] in args.output.resolve().parents:
        ap.error("Keep downloaded audio and annotations outside the checkout.")
    records = list(generate(args.source, args.split))
    with os.fdopen(os.open(args.output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as sink:
        json.dump(records, sink, separators=(",", ":"))
    print(args.split, len(records), hashlib.sha256(args.output.read_bytes()).hexdigest())
