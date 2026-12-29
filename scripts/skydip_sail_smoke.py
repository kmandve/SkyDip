"""Opt-in Sail checks. Only generated inputs, no device access or raw response logging."""
import argparse
import asyncio
import io
import json
import os
from pathlib import Path
import sys
import time
from decimal import Decimal

from skydive_agent.skydip.providers import Profile, Provider, ProviderError, check_sail


def sample(first: bool) -> bytes:
    from PIL import Image, ImageDraw, ImageFont

    image = Image.new("RGB", (560, 270), "white")
    draw = ImageDraw.Draw(image)
    font = ImageFont.load_default(size=26)
    draw.text((18, 12), "Choose a profile", font=font, fill="#333333")
    choices = ["Avery Stone", "Sam Reed"] if first else ["Sam Reed", "Avery Stone"]
    for index, name in enumerate(choices):
        x = 20 + index * 265
        draw.rounded_rectangle((x, 72, x+246, 232), radius=14, fill="#e6f0ff")
        draw.text((x+24, 128), name, font=font, fill="#13304c")
    data = io.BytesIO()
    image.save(data, "JPEG", quality=78)
    return data.getvalue()


async def run(args, key: str):
    await check_sail(key)
    profile = Profile(provider="sail", api_key=key, account="SkyDip", enabled=True,
                      auto_billing=False, dedicated_free=True, automatic_sail=True, allow_images=True)
    provider = Provider(profile, args.ledger, max_usd="0.12", http2=args.http2)
    tasks = [
        ('Blue costs 18 and Green costs 12. Which costs less? Return only {"action":"answer","text":"color name"}.',
         (), "none", {"action": "answer", "text": "green"}),
        ('Find Avery Stone. Reply with just {"action":"click","side":"left"} or the same object with side "right".',
         (sample(False),), "none", {"action": "click", "side": "right"}),
        ('The first image is before, the second after. Where is Avery Stone NOW? '
         'Reply only with {"moved":true,"side":"left"} using the correct boolean and side.',
         (sample(False), sample(True)), "low", {"moved": True, "side": "left"}),
    ]
    try:
        for n, (prompt, images, effort, expected) in enumerate(tasks):
            start = time.monotonic()
            try:
                answer = await provider.complete(prompt, images=images, effort=effort, max_tokens=512,
                                                 timeout=15, synthetic=True)
                ok = json.loads(answer.lower()) == expected
            except (ProviderError, ValueError) as exc:
                print("sample", n + 1, "failed", type(exc).__name__, flush=True)
                return 1
            print(json.dumps({"case": n+1, "correct": ok, "ms": round(1000*(time.monotonic()-start)),
                              "estimated_usd": provider.budget()["estimated"]}), flush=True)
            if not ok or Decimal(provider.budget()["pending"]) > 0:
                return 1
        return 0
    finally:
        await provider.aclose()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--confirmed-free-sail", action="store_true", required=True)
    parser.add_argument("--http2", action="store_true")
    parser.add_argument("--ledger", type=Path, default=Path.home() / "Library/Application Support/SkyDip/usage.sqlite3")
    opts = parser.parse_args()
    if sys.stdin.isatty():
        raise SystemExit("Redirect a private key file to standard input.")
    os.umask(0o077)
    try:
        sys.exit(asyncio.run(run(opts, sys.stdin.read(1025).strip())))
    except Exception as exc:
        raise SystemExit("Check failed: " + type(exc).__name__) from None
