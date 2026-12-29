import asyncio
import base64
import json
import os
import sys
import time
from pathlib import Path

import httpx
import pytest
from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed, InvalidStatus

from skydive_agent.skydip.providers import Provider, ProviderError
from skydive_agent.skydip.server import Invalid, Session


@pytest.mark.skipif(sys.platform == 'win32', reason='Mac child watches a POSIX stdin pipe with add_reader')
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
            for bad in (
                b'{"id":"a","v":true,"method":"reason","payload":{}}',
                b'{"id":"a","v":1,"method":"reason","payload":{"confirmed":false,"confirmed":true}}',
                b'{"id":"a","v":1,"method":"reason","payload":[]}',
                b'{"id":"a","v":1,',
            ):
                async with connect(url) as ws:
                    await ws.send(hello["token"])
                    await ws.recv()
                    await ws.send(bad)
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


def _reason():
    return {
        "profile": {"provider": "vercel", "consent": True, "dedicated_free": True,
                    "auto_billing": False, "cycle_end": int(time.time()) + 7200,
                    "account": "disposable", "api_key": "synthetic-key", "free_usd": "4.50"},
        "confirmed": True, "prompt": "Which row is red?", "effort": "low",
    }


@pytest.fixture
def calls(monkeypatch):
    requests = []

    async def offline(*args, **kwargs):
        pytest.fail("Session tests must never contact a provider.")

    async def complete(self, prompt, **options):
        requests.append((self, prompt, options))
        return '{"candidate":2}'

    monkeypatch.setattr(httpx.AsyncClient, "send", offline)
    monkeypatch.setattr(Provider, "complete", complete)
    return requests


def test_only_automatic_text_requests_can_use_vultr(tmp_path, calls):
    async def exercise():
        session = Session(tmp_path / "db")
        data = _reason()
        data["profile"] = dict(provider="vultr", consent=True, dedicated_free=True, auto_billing=False,
                               api_key="synthetic-key", automatic_vultr=True, allow_images=False)
        try:
            result = await session.handle("reason", data)
            assert result["answer"] == '{"candidate":2}'
            assert result["budget"]["remaining"] == "0"
            assert calls[0][2] == dict(images=(), effort="low", max_tokens=1024, timeout=12.0)
            with pytest.raises(Invalid):
                await session.handle("reason", {**data, "jpeg": "/9j/2Q=="})
            for edits in ({"allow_images": True}, {"automatic_sail": True}, {"automatic_vultr": False},
                          {"provider": "sail"}, {"provider": "vercel"}):
                with pytest.raises(Invalid):
                    await session.handle("reason", {**data, "profile": {**data["profile"], **edits}})
            assert len(calls) == 1
        finally:
            await session.close()
    asyncio.run(exercise())


def test_sail_respects_rate_limit_and_leaves_space_for_reasoning(tmp_path, monkeypatch):
    from skydive_agent.skydip.providers import RateLimit
    from skydive_agent.skydip.server import Limited

    async def refused(self, prompt, **options):
        assert options == dict(images=(), effort="low", max_tokens=1024, timeout=12.0)
        raise RateLimit(42)

    async def exercise():
        session = Session(tmp_path / "db")
        data = _reason()
        data["profile"] = dict(provider="sail", consent=True, dedicated_free=True, auto_billing=False,
                               api_key="synthetic-key", automatic_sail=True, allow_images=False)
        try:
            with pytest.raises(Limited) as failure:
                await session.handle("reason", data)
            assert failure.value.seconds == 42
            assert "synthetic-key" not in str(failure.value)
        finally:
            await session.close()

    monkeypatch.setattr(Provider, "complete", refused)
    asyncio.run(exercise())


def test_reason_reuses_a_confirmed_profile_and_isolates_key_changes(tmp_path, calls):
    async def exercise():
        session = Session(tmp_path / "ledger")
        data = _reason()
        try:
            answer = await session.handle("reason", data)
            assert answer["answer"] == '{"candidate":2}'
            assert answer["budget"]["remaining"] == "4.5"
            initial, prompt, options = calls[0]
            assert prompt == data["prompt"]
            assert options == dict(images=(), effort="low", max_tokens=256, timeout=6.0)
            with pytest.raises(Invalid):
                await session.handle("reason", {**data, "confirmed": False})
            await session.handle("reason", {**data, "effort": "high"})
            assert len(calls) == 2 and calls[-1][0] is initial
            assert calls[-1][2] == dict(images=(), effort="high", max_tokens=2048, timeout=18.0)
            data["profile"]["api_key"] = "synthetic-rotated"
            await session.handle("reason", data)
            assert calls[-1][0] is not initial and initial._client.is_closed
        finally:
            await session.close()
        assert session.provider is None and session._profile is None
        assert calls[-1][0]._client.is_closed
    asyncio.run(exercise())


def test_reason_sail_images_and_approval_are_independent(tmp_path, calls):
    async def exercise():
        session = Session(tmp_path / "ledger")
        data = _reason()
        data["profile"].update(provider="sail", sail_rates_verified=True)
        image = b"\xff\xd8synthetic\xff\xd9"
        data.update(jpeg=base64.b64encode(image).decode(), effort="none")
        try:
            with pytest.raises(Invalid, match="sharing"):
                await session.handle("reason", data)
            data["profile"]["allow_images"] = True
            await session.handle("reason", data)
            assert len(calls) == 1
            assert calls[0][2] == dict(images=(image,), effort="none", max_tokens=256, timeout=6.0)
            data["profile"]["sail_rates_verified"] = 1
            with pytest.raises(Invalid):
                await session.handle("reason", data)
            assert len(calls) == 1
        finally:
            await session.close()
    asyncio.run(exercise())


@pytest.mark.parametrize(("fields", "account"), [
    ({"profile": None}, {}), ({"profile": []}, {}), ({}, {"consent": 1}),
    ({}, {"auto_billing": True}), ({}, {"auto_billing": 0}),
    ({}, {"dedicated_free": False}), ({}, {"provider": "vultr"}),
    ({}, {"provider": "sail"}), ({}, {"cycle_end": True}), ({}, {"cycle_end": 1}),
    ({}, {"free_usd": "NaN"}), ({}, {"account": " "}), ({}, {"api_key": ""}),
    ({"confirmed": 1}, {}), ({"prompt": " "}, {}), ({"prompt": "é" * 6001}, {}),
    ({"effort": "max"}, {}), ({"effort": None}, {}), ({"effort": []}, {}),
    ({"jpeg": "!malformed!"}, {"allow_images": True}),
    ({"jpeg": "YQ=="}, {"allow_images": True}),
])
def test_reason_blocks_bad_requests_before_provider_use(tmp_path, calls, fields, account):
    data = _reason()
    data["profile"].update(account)
    data.update(fields)
    with pytest.raises(Invalid) as failure:
        asyncio.run(Session(tmp_path / "ledger").handle("reason", data))
    assert "synthetic-key" not in str(failure.value)
    assert not calls and not list(tmp_path.iterdir())


def test_reason_forwards_only_safe_provider_error(tmp_path, monkeypatch):
    async def reject(*args, **kwargs):
        raise ProviderError("Balance unavailable.")

    async def exercise():
        session = Session(tmp_path / "ledger")
        try:
            with pytest.raises(Invalid, match="^Balance unavailable[.]$"):
                await session.handle("reason", _reason())
        finally:
            await session.close()

    monkeypatch.setattr(Provider, "complete", reject)
    asyncio.run(exercise())


def test_session_stops_before_any_credential_or_provider_check(tmp_path, monkeypatch, calls):
    monkeypatch.setenv("SKYDIP_LOCAL_ONLY", "1")
    async def run():
        session = Session(tmp_path / "db")
        for method in ["reason", "sail.check", "vercel.check", "vultr.check"]:
            with pytest.raises(Invalid, match="Local only"):
                await session.handle(method, _reason())
        assert session.provider is None and not calls and not (tmp_path / "db").exists()
    asyncio.run(run())
