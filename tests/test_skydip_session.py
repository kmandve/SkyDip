import asyncio
import json
import os
import sys
from pathlib import Path

import pytest
from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed, InvalidStatus

from skydive_agent.skydip.server import Invalid, Session


def test_owned_child_auth_protocol_dedup_disconnect(tmp_path):
    async def exercise():
        process = await asyncio.create_subprocess_exec(
            sys.executable, "-I", "-B", str(Path("scripts/skydip_service.py").resolve()),
            env={"PATH": os.defpath, "HOME": str(tmp_path), "OPENAI_API_KEY": "never-inherit"},
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, cwd=tmp_path)
        try:
            hello = json.loads(await asyncio.wait_for(process.stdout.readline(), 5))
            url = f'ws://127.0.0.1:{hello["port"]}/v1/session'
            with pytest.raises(InvalidStatus):
                async with connect(url, origin="https://example.invalid"):
                    pytest.fail("Browser origin must not connect.")
            async with connect(url) as ws:
                await ws.send("wrong")
                with pytest.raises(ConnectionClosed):
                    await ws.recv()
            async with connect(url) as ws:
                await ws.send(hello["token"])
                assert json.loads(await ws.recv()) == {"v": 1, "ready": True, "drive": False}
                request = dict(id="a", v=1, method="execute", payload={})
                await ws.send(json.dumps(request))
                assert "error" in json.loads(await ws.recv())
                await ws.send(json.dumps(request))
                with pytest.raises(ConnectionClosed):
                    await ws.recv()
        finally:
            process.stdin.close()
            assert await asyncio.wait_for(process.wait(), 5) == 0
        assert not list(tmp_path.iterdir())
    asyncio.run(exercise())


def test_reject_bad_csv_fields_before_processing():
    from skydive_agent.skydip.server import _text
    for bad in (" ", "x"*11, [], None):
        with pytest.raises(Invalid):
            _text({"value": bad}, "value", 10)
