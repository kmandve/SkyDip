"""Private entry point for the packaged SkyDip service. Run with python -I -B."""
import asyncio
from pathlib import Path
import sys

root = Path(__file__).resolve().parent
sys.path.insert(0, str(root if (root / "skydive_agent").is_dir() else root.parent / "src"))
from skydive_agent.skydip.server import run

asyncio.run(run())
