"""Offline, synthetic provider contract and accounting checks."""

import asyncio
import json
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from decimal import Decimal as D

import httpx
import pytest

from skydive_agent.skydip.ledger import Ledger
from skydive_agent.skydip.providers import Profile, Provider, ProviderError, token_cost

VERCEL = "deepseek/deepseek-v4.1-flash-1214"
SAIL = "deepseek-ai/DeepSeek-V4.1-Flash-1214"
VULTR = "deepseek-v4.1-flash-1214:free"
IMAGE = b"\xff\xd8synthetic\xff\xd9"
EXPIRY = int(time.time()) + 7200


def profile(provider="vercel", **options):
    p = Profile(provider=provider, account="dedicated-account", api_key="test-only-" + provider,
                cycle_end=EXPIRY, free_usd="4.50", enabled=True, dedicated_free=True,
                auto_billing=False, sail_rates_verified=True)
    return replace(p, **options)


def chunks(text="café", charge="0.0004", provider="particle", reason="stop"):
    metadata = {"generationId": "gen_trial", "routing": {"finalProvider": provider},
                "cost": "0.012"}
    if charge is not None:
        metadata["gatewayCost"] = charge
    return [
        {"id": "gen_trial", "choices": [{"delta": {"reasoning_content": "do not expose"}}]},
        {"id": "gen_trial", "choices": [{"delta": {"content": text}}]},
        {"id": "gen_trial", "choices": [{"delta": {"provider_metadata": {"gateway": metadata}},
                                         "finish_reason": reason}]},
        {"choices": [], "usage": {"cost": 2, "prompt_tokens": 1000, "completion_tokens": 200,
                                  "prompt_tokens_details": {"cached_tokens": 100}}},
    ]


class Stream(httpx.AsyncByteStream):
    def __init__(self, events, done=True, stall=False):
        self.events = events
        self.done = done
        self.stall = stall

    async def __aiter__(self):
        yield b": heartbeat\r\n\r\n"
        for event in self.events:
            encoded = json.dumps(event, ensure_ascii=False).encode()
            for byte in b"data: " + encoded + b"\r\n\r\n":
                yield bytes([byte])
        if self.stall:
            await asyncio.sleep(60)
        if self.done:
            yield b"data: [DONE]\r\n\r\n"


class Service:
    def __init__(self, events=None, codes=(), done=True, stall=False):
        self.events = chunks() if events is None else events
        self.codes = list(codes)
        self.done, self.stall = done, stall
        self.posts = []
        self.gets = []
        self.endpoints = {"data": {
            "id": VERCEL, "reasoning": {"supported_efforts": ["none", "low", "high"]},
            "endpoints": [{"provider_name": "particle", "context_length": 1048576,
                           "pricing": {"prompt": "0.00000005", "completion": "0.0000009",
                                       "input_cache_read": "0.000000003", "image": "0"},
                           "has_no_training": True, "status": 0, "tags": ["vision", "reasoning"]}]}}
        self.catalog = {
            "request_context_availability": {"http": {"status": "available"}},
            "data": [{"id": VERCEL, "model_eligibility": {
                "status": "eligible", "evaluated_runtime": "http"}}],
        }
        self.credits = {"balance": "4.50"}
        self.sail = {"available": True, "balance_unavailable": False, "balance": 450}
        self.vultr = {"data": [
            {"id": VULTR, "requires_funding": False, "pricing": {"prompt": "0", "completion": "0"},
             "rate_limits": {"text": {"requests_per_minute": 30, "concurrent_requests": 4}},
             "reasoning": {"supported_efforts": ["low", "high"]}}
        ]}

    def client(self, path, p=None, **kw):
        return Provider(p or profile(), path, transport=httpx.MockTransport(self), **kw)

    async def __call__(self, request):
        if request.method == "GET":
            self.gets.append(request)
            path = request.url.raw_path.decode()
            return httpx.Response(200, json={
                "/v1/models?include_availability": self.catalog,
                f"/v1/models/{VERCEL}/endpoints": self.endpoints,
                "/v1/credits": self.credits,
                "/v2/usage/summary": self.sail,
                "/v1/models?format=openrouter": self.vultr,
                "/v1/generation?id=gen_trial": {"data": {
                    "id": "gen_trial", "gateway_cost": 0.00013, "provider_name": "particle",
                    "model": VERCEL, "is_byok": False}},
            }[path])
        self.posts.append(request)
        assert request.url.path == "/v1/chat/completions"
        if self.codes:
            return httpx.Response(self.codes.pop(0), headers={"Retry-After": "0"})
        return httpx.Response(200, headers={"Content-Type": "text/event-stream"},
                              stream=Stream(self.events, done=self.done, stall=self.stall))


def ask(client, **options):
    async def run():
        try:
            return await client.complete("choose one", **options)
        finally:
            await client.aclose()
    return asyncio.run(run())


def test_vercel_split_unicode_trailing_usage_and_request_shape(tmp_path):
    service = Service()
    client = service.client(tmp_path / "db", profile(allow_images=True))
    assert ask(client, images=(IMAGE, IMAGE), effort="none") == "café"
    req, = service.posts
    assert req.url.host == "ai-gateway.vercel.sh"
    body = json.loads(req.content)
    assert body["model"] == VERCEL and body["reasoning_effort"] == "none"
    assert "reasoning" not in body and body["max_completion_tokens"] == 256
    gateway = body["providerOptions"]["gateway"]
    assert gateway["only"] == ["particle"] and gateway["has"] == ["vision"]
    assert gateway["disallowPromptTraining"] is True
    assert len(body["messages"][0]["content"]) == 3
    assert client.budget() == {"confirmed": "0.0004", "estimated": "0", "pending": "0", "remaining": "4.4996"}
    data = (tmp_path / "db").read_bytes()
    assert all(x not in data for x in (b"dedicated-account", b"choose one", IMAGE, b"test-only"))


@pytest.mark.parametrize("overrides", [
    {"enabled": False}, {"dedicated_free": False}, {"auto_billing": True},
    {"provider": "other"}, {"account": ""}, {"api_key": ""}, {"cycle_end": 123},
    {"free_usd": "0"}, {"free_usd": "-1"}, {"free_usd": "nan"}, {"free_usd": "6.00"},
    {"provider": "sail", "sail_rates_verified": False},
])
def test_disabled_by_default_and_reject_invalid_enrollment(tmp_path, overrides):
    service = Service()
    with pytest.raises(ProviderError):
        service.client(tmp_path / "db", Profile())
    with pytest.raises(ProviderError):
        service.client(tmp_path / "db", profile(**overrides))
    assert not service.gets


@pytest.mark.parametrize("mutation", ["eligibility", "credit", "quota", "paid", "rate", "privacy", "fee"])
def test_ambiguous_free_status_fails_closed(tmp_path, mutation):
    service = Service()
    endpoint = service.endpoints["data"]["endpoints"][0]
    if mutation == "eligibility":
        service.catalog["data"][0]["model_eligibility"]["status"] = "unknown"
    elif mutation == "credit":
        service.credits["balance"] = "0"
    elif mutation == "paid":
        service.credits["token_pass"] = {"remaining": "5"}
    elif mutation == "quota":
        service.catalog["request_context_availability"]["http"] = "unavailable"
    elif mutation == "rate":
        endpoint["pricing"]["prompt"] = "0.9"
    elif mutation == "privacy":
        endpoint["has_no_training"] = False
    else:
        endpoint["pricing"]["image"] = "0.1"
    with pytest.raises(ProviderError):
        ask(service.client(tmp_path / "db"))
    assert service.posts == []


@pytest.mark.parametrize("events,done", [
    (chunks(reason="length"), True), (chunks(provider="other"), True),
    (chunks(text=""), True), (chunks(), False), (chunks()[:2], False),
    (chunks()[:2] + [{"error": "bad"}], True), (chunks() + chunks(), True),
    ([{"choices": [{"delta": {"tool_calls": ["click"]}}]}], True),
    ([{"choices": [{"delta": {"content": "ok"}}, {"delta": {}}]}], True),
    (chunks()[:2] + [{"choices": [{}]}], True),
])
def test_invalid_or_incomplete_stream_never_returns(tmp_path, events, done):
    service = Service(events, done=done)
    with pytest.raises(ProviderError):
        ask(service.client(tmp_path / "db"))
    assert len(service.posts) == 1


def test_sail_exact_cost_idempotency_and_balance(tmp_path):
    assert token_cost(92000, 0, 8200) == D("0.010740")
    assert token_cost(92000, 32476, 8200) == D("0.008012016")
    service = Service(codes=[429])
    client = service.client(tmp_path / "db", profile("sail", allow_images=True))
    assert ask(client, images=(IMAGE,) * 6) == "café"
    a, b = service.posts
    assert a.url.host == "api.sailresearch.com"
    assert a.headers["Idempotency-Key"] == b.headers["Idempotency-Key"]
    assert a.content == b.content
    body = json.loads(a.content)
    assert body["model"] == SAIL and body["service_tier"] == "asap"
    assert "providerOptions" not in body
    budget = client.budget()
    assert D(budget["estimated"]) == token_cost(1000, 100, 200)
    assert D(budget["pending"]) == 0  # Sail refused before inference
    assert D(budget["remaining"]) + D(budget["estimated"]) + D(budget["pending"]) == D("4.50")
    service.sail["balance"] = 0.01
    with pytest.raises(ProviderError):
        ask(service.client(tmp_path / "new", profile("sail")))
    assert len(service.posts) == 2


def test_sail_cooldown_is_fast_unbilled_and_obeys_retry_after(tmp_path):
    from skydive_agent.skydip.providers import RateLimit

    class Slowed(Service):
        async def __call__(self, request):
            if request.method != "POST":
                return await super().__call__(request)
            self.posts.append(request)
            return httpx.Response(429, headers={"Retry-After": "34.1"})

    async def exercise():
        service = Slowed()
        provider = service.client(tmp_path / "db", profile("sail", allow_images=True))
        try:
            for _ in range(2):
                with pytest.raises(RateLimit) as error:
                    await provider.complete("Choose", images=(IMAGE,))
                assert error.value.seconds == 35
            assert len(service.posts) == 1 and len(service.gets) == 1
            assert provider.budget()["pending"] == "0"
            assert D(provider.budget()["remaining"]) == D("4.5")
        finally:
            await provider.aclose()
    asyncio.run(exercise())


def test_sail_unknown_server_failure_stays_reserved(tmp_path):
    service = Service(codes=[503, 503])
    provider = service.client(tmp_path / "db", profile("sail"))
    with pytest.raises(ProviderError):
        ask(provider)
    assert D(provider.budget()["pending"]) > 0


def test_vultr_free_text_enrollment_and_price_lock(tmp_path):
    from skydive_agent.skydip.providers import check_vultr
    service = Service()
    async def transport(request):
        if request.url.path == "/v1/health":
            assert request.headers["Authorization"] == "Bearer vultr-fixture"
            return httpx.Response(200, json={"status": "healthy"})
        return await service(request)
    assert asyncio.run(check_vultr("vultr-fixture", transport=httpx.MockTransport(transport))) == {
        "model": VULTR, "free": True}
    assert not service.posts
    p = profile("vultr", account="SkyDip", cycle_end=0, free_usd="0", automatic_vultr=True)
    assert ask(service.client(tmp_path / "db", p), effort="none") == "café"
    body = json.loads(service.posts[0].content)
    assert body["model"] == VULTR and body["reasoning_effort"] == "low"
    assert isinstance(body["messages"][0]["content"], str)
    with pytest.raises(ProviderError):
        ask(service.client(tmp_path / "db", p), images=(IMAGE,))
    with pytest.raises(ProviderError):
        replace(p, allow_images=True).validate()
    for update in ({"requires_funding": True}, {"id": VULTR.split(":")[0]},
                   {"pricing": {"prompt":"0","completion":"0","request":"0.001"}}):
        old = service.vultr["data"][0].copy()
        service.vultr["data"][0].update(update)
        with pytest.raises(ProviderError):
            ask(service.client(tmp_path / "db", p))
        service.vultr["data"][0] = old
    assert len(service.posts) == 1


def test_vultr_key_cannot_be_validated_by_public_catalog():
    from skydive_agent.skydip.providers import check_vultr
    async def transport(request):
        if request.url.path == "/v1/health":
            return httpx.Response(401)
        return await Service()(request)
    with pytest.raises(ProviderError, match="key"):
        asyncio.run(check_vultr("vultr-fixture", transport=httpx.MockTransport(transport)))


def test_vultr_free_synthetic_only(tmp_path):
    service = Service()
    with pytest.raises(ProviderError):
        ask(service.client(tmp_path / "db", profile("vultr")))
    assert not service.gets
    assert ask(service.client(tmp_path / "db", profile("vultr")), synthetic=True) == "café"
    req, = service.posts
    body = json.loads(req.content)
    assert req.url.host == "api.vultrinference.com"
    assert body["model"] == VULTR and body["max_tokens"] == 256
    service.vultr["data"][0]["pricing"]["completion"] = "1"
    with pytest.raises(ProviderError):
        ask(service.client(tmp_path / "db", profile("vultr")), synthetic=True)
    assert len(service.posts) == 1


@pytest.mark.parametrize("codes", [[401], [402], [403], [400], [307], [429, 429], [500, 503]])
def test_retry_limits(tmp_path, codes):
    service = Service(codes=codes)
    client = service.client(tmp_path / "db")
    with pytest.raises(ProviderError):
        ask(client)
    assert len(service.posts) == len(codes)
    assert D(client.budget()["pending"]) > 0


def test_recover_late_charge_after_restart(tmp_path):
    service = Service(events=chunks(charge=None))
    client = service.client(tmp_path / "db")
    assert ask(client) == "café"
    assert D(client.budget()["pending"]) > 0

    async def lookup():
        restarted = service.client(tmp_path / "db")
        try:
            assert restarted.budget() == client.budget()
            assert await restarted.reconcile() == 1
            assert await restarted.reconcile() == 0
            assert restarted.budget()["confirmed"] == "0.00013"
            assert restarted.budget()["pending"] == "0"
        finally:
            await restarted.aclose()
    asyncio.run(lookup())


def test_deadline_keeps_unresolved_reservation(tmp_path):
    service = Service(stall=True)
    client = service.client(tmp_path / "db")
    with pytest.raises(ProviderError):
        ask(client, timeout=0.1)
    assert len(service.posts) == 1
    assert D(client.budget()["pending"]) > 0


def test_concurrent_reservations_and_cycle_guard(tmp_path):
    path = tmp_path / "ledger"
    account = profile(free_usd=".01").validate()
    one, two = Ledger(path, account), Ledger(path, account)

    def claim(ledger):
        try:
            return ledger.reserve(D(".006"), D(".01"), seconds=5)
        except ProviderError:
            return None
    with ThreadPoolExecutor(max_workers=2) as pool:
        successes = [r for r in pool.map(claim, (one, two)) if r]
    assert len(successes) == 1
    assert Ledger(path, profile().validate()).budget()["remaining"] == "0.004"
    with pytest.raises(ProviderError):
        Ledger(path, replace(account, expires=EXPIRY + 1))
    assert Ledger(path, profile("sail").validate()).budget()["pending"] == "0"
    with pytest.raises(ProviderError):
        two.settle(successes[0], D(".007"))
    assert one.budget()["remaining"] == "0"


def test_account_rotation_and_cap(tmp_path):
    service = Service()
    path = tmp_path / "db"
    client = service.client(path, profile(account="other", api_key="second-only"), max_usd=".00001")
    with pytest.raises(ProviderError):
        ask(client)
    assert not service.posts
    assert all(r.headers["Authorization"] == "Bearer second-only" for r in service.gets)
    assert ask(service.client(path)) == "café"
    assert service.posts[0].headers["Authorization"] == "Bearer test-only-vercel"
    assert client.budget()["confirmed"] == "0"


@pytest.mark.parametrize("enabled,count", [(False, 1), (True, 7)])
def test_image_privacy_and_attachment_cap(tmp_path, enabled, count):
    service = Service()
    with pytest.raises(ProviderError):
        ask(service.client(tmp_path / "db", profile(allow_images=enabled)), images=(IMAGE,) * count)
    assert not service.gets and not service.posts


def test_lagging_balance_cannot_extend_approved_funds(tmp_path):
    ledger = Ledger(tmp_path / "ledger", profile().validate())
    attempt = ledger.reserve(D(".003"), D(".004"), seconds=12)
    ledger.settle(attempt, D(".002"))
    assert ledger.budget()["remaining"] == "0.002"
    with pytest.raises(ProviderError):
        ledger.reserve(D(".003"), D(".004"), seconds=12)


def test_vultr_in_flight_and_rate_limits_survive_restart(tmp_path):
    path = tmp_path / "db"
    account = profile("vultr").validate()
    ledger = Ledger(path, account)

    def reserve(ledger):
        return ledger.reserve(D(0), D(0), seconds=5)

    in_flight = [reserve(ledger) for _ in range(4)]
    with pytest.raises(ProviderError):
        reserve(Ledger(path, account))
    for attempt in in_flight:
        ledger.settle(attempt, D(0))
    for _ in range(26):
        ledger.settle(reserve(ledger), D(0))
    with pytest.raises(ProviderError):
        reserve(Ledger(path, account))


def test_cancelled_stream_never_retries_or_releases_balance(tmp_path):
    service = Service(stall=True)
    path = tmp_path / "db"
    client = service.client(path)

    async def run():
        task = asyncio.create_task(client.complete("choose one"))
        while not service.posts:
            await asyncio.sleep(0)
        task.cancel()
        with pytest.raises(asyncio.CancelledError):
            await task
        await client.aclose()
    asyncio.run(run())
    assert D(Ledger(path, profile().validate()).budget()["pending"]) > 0
    assert len(service.posts) == 1


def test_vercel_access_is_metadata_only(tmp_path, monkeypatch):
    from skydive_agent.skydip.server import Session, Invalid

    gateway = Service()
    key = "vck_fixture"

    async def dispatch(client, request, **kwargs):
        assert not client.trust_env and not client.follow_redirects
        assert request.url.host == "ai-gateway.vercel.sh" and request.method == "GET" and not request.content
        assert request.headers["Authorization"] == "Bearer " + key
        return await gateway(request)

    monkeypatch.setattr(httpx.AsyncClient, "send", dispatch)

    async def exercise():
        session = Session(tmp_path / "ledger")
        data = {"api_key": key}
        for field in ("prompt", "jpeg", "account", "model", "url"):
            with pytest.raises(Invalid):
                await session.handle("vercel.check", {**data, field: "private fixture"})
        assert not gateway.gets
        result = await session.handle("vercel.check", data)
        assert result == {"model": VERCEL, "balance": "4.50"}
        assert session.provider is None and session._profile is None
        assert {r.url.raw_path.decode() for r in gateway.gets} == {
            "/v1/credits", "/v1/models?include_availability", f"/v1/models/{VERCEL}/endpoints"}
        assert not gateway.posts and not list(tmp_path.iterdir())

    asyncio.run(exercise())


@pytest.mark.parametrize("code", [401, 402, 403, 429, 503, 307])
def test_vercel_access_failure_never_echoes_upstream_or_key(code):
    from skydive_agent.skydip.providers import check_vercel

    def reject(request):
        assert request.url.host == "ai-gateway.vercel.sh"
        return httpx.Response(code, headers={"Location": "https://example.invalid/"},
                              text="vck_private_fixture - never show this")

    with pytest.raises(ProviderError) as error:
        asyncio.run(check_vercel("vck_private_fixture", transport=httpx.MockTransport(reject)))
    assert "fixture" not in str(error.value) and "never show" not in str(error.value)


@pytest.mark.parametrize("problem", ["zero", "token_pass", "high", "none", "ineligible", "price", "unavailable", "excess"])
def test_vercel_check_rejects_unusable_team(problem):
    from skydive_agent.skydip.providers import check_vercel

    gateway = Service()
    if problem == "zero":
        gateway.credits["balance"] = "0"
    if problem == "token_pass":
        gateway.credits["token_pass"] = {"remaining": "0"}
    if problem in ("high", "none"):
        gateway.endpoints["data"]["reasoning"]["supported_efforts"].remove(problem)
    if problem == "ineligible":
        gateway.catalog["data"][0]["model_eligibility"]["status"] = "ineligible"
    if problem == "price":
        gateway.endpoints["data"]["endpoints"][0]["pricing"]["internal_reasoning"] = "0.001"
    if problem == "unavailable":
        gateway.catalog["request_context_availability"]["http"] = "unknown"
    if problem == "excess":
        gateway.credits["balance"] = "5.10"
    with pytest.raises(ProviderError):
        asyncio.run(check_vercel("vck_fixture", transport=httpx.MockTransport(gateway)))
    assert not gateway.posts


def test_vercel_automatic_session_end_to_end(tmp_path, monkeypatch):
    from skydive_agent.skydip.server import Session, Invalid

    gateway = Service(events=chunks(text='{"action":"answer","text":"Green"}'))
    data = {"profile": {"api_key": "vck_fixture", "automatic_vercel": True, "provider": "vercel",
                        "allow_images": False, "consent": True, "dedicated_free": True, "auto_billing": False},
            "confirmed": True, "prompt": "synthetic fixture", "effort": "none"}

    async def dispatch(client, request, **kwargs):
        result = await gateway(request)
        result.request = request
        return result

    monkeypatch.setattr(httpx.AsyncClient, "send", dispatch)

    async def exercise():
        session = Session(tmp_path / "ledger")
        try:
            for override in [{"account": "bypass"}, {"cycle_end": EXPIRY}, {"free_usd": "5"},
                             {"consent": False}, {"provider": "sail"}, {"automatic_vercel": 1}]:
                with pytest.raises(Invalid):
                    await session.handle("reason", {**data, "profile": {**data["profile"], **override}})
            with pytest.raises(Invalid):
                await session.handle("reason", {**data, "confirmed": False})
            assert not gateway.posts and not gateway.gets
            reply = await session.handle("reason", data)
            assert json.loads(reply["answer"]) == {"action": "answer", "text": "Green"}
            assert D(reply["budget"]["remaining"]) == D("4.4996")
            request, = gateway.posts
            assert json.loads(request.content)["model"] == VERCEL
            gateway.credits["balance"] = "0"
            with pytest.raises(Invalid, match="No credit"):
                await session.handle("reason", data)
            assert len(gateway.posts) == 1
        finally:
            await session.close()

    asyncio.run(exercise())


def sail_catalog():
    return {"data": [{
        "id": SAIL, "context_length": 1048576, "input_modalities": ["image", "text"],
        "service_tiers": ["asap", "flex"], "reasoning": {"supported_efforts": ["none", "low", "high"]},
        "pricing_usd_per_million_tokens": {"asap": {"input": .09, "cached_input": .006, "output": .30}},
    }]}


@pytest.mark.parametrize("balance", [600, 500, 12.375])
def test_starter_with_promotion_does_not_increase_spending_limit(tmp_path, monkeypatch, balance):
    from skydive_agent.skydip.server import Session, Invalid

    gateway = Service(events=chunks(text='{"action":"answer","text":"Green"}'))
    gateway.sail.update(balance=balance, promotional=True)
    calls = []

    async def dispatch(client, request, **kwargs):
        assert request.url.host == "api.sailresearch.com"
        assert not client.trust_env and not client.follow_redirects
        calls.append(request.url.path)
        if request.url.path == "/v1/models":
            return httpx.Response(200, json=sail_catalog(), request=request)
        result = await gateway(request)
        result.request = request
        return result

    monkeypatch.setattr(httpx.AsyncClient, "send", dispatch)

    async def exercise():
        session = Session(tmp_path / "usage")
        creds = {"api_key": "sk-synthetic"}
        settings = {**creds, "provider": "sail", "automatic_sail": True, "consent": True,
                    "dedicated_free": True, "auto_billing": False, "allow_images": False}
        packet = {"profile": settings, "effort": "none", "prompt": "Blue or Green?", "confirmed": True}
        with pytest.raises(Invalid):
            await session.handle("sail.check", {**creds, "prompt": "private"})
        assert not calls
        access = await session.handle("sail.check", creds)
        assert access["model"] == SAIL and D(access["balance"]) == D(str(balance)) / 100
        assert set(calls) == {"/v1/models", "/v2/usage/summary"} and not list(tmp_path.iterdir())
        for bad in ({"account": "reopen"}, {"automatic_sail": 1}, {"provider": "vercel"},
                    {"consent": False}, {"free_usd": "6"}, {"cycle_end": EXPIRY}, {"auto_billing": True}):
            with pytest.raises(Invalid):
                await session.handle("reason", {**packet, "profile": {**settings, **bad}})
        assert not gateway.posts
        result = await session.handle("reason", packet)
        assert json.loads(result["answer"])["text"] == "Green"
        cap = min(D("4.50"), D(str(balance)) / 100)
        # 900 fresh tokens, 100 cached, 200 generated, at Sail ASAP rates.
        assert D(result["budget"]["remaining"]) == cap - D(".0001416")
        gateway.sail["balance"] = 0
        with pytest.raises(Invalid, match="credit"):
            await session.handle("reason", packet)
        assert len(gateway.posts) == 1
        await session.close()

    asyncio.run(exercise())


@pytest.mark.parametrize("state", ["no-credit", "mixed", "price", "effort", "tier", "unknown", "denied", "wrong-model"])
def test_sail_rejects_missing_credit_or_route(state, tmp_path, monkeypatch):
    from skydive_agent.skydip.server import Session, Invalid
    catalog = sail_catalog()
    row = catalog["data"][0]
    summary = {"available": True, "balance_unavailable": False, "balance": 600, "promotional": True}
    if state == "no-credit": summary["balance"] = 0
    if state == "mixed": summary["promotional"] = False
    if state == "unknown": summary["balance_unavailable"] = True
    if state == "price": row["pricing_usd_per_million_tokens"]["asap"]["input"] = 1
    if state == "effort": row["reasoning"]["supported_efforts"].remove("none")
    if state == "tier": row["service_tiers"].remove("asap")
    if state == "wrong-model": row["id"] = "similar"
    calls = []

    async def dispatch(client, request, **kwargs):
        calls.append(request.method)
        if state == "denied":
            return httpx.Response(401, text="sk-synthetic", request=request)
        return httpx.Response(200, json=catalog if request.url.path == "/v1/models" else summary, request=request)

    monkeypatch.setattr(httpx.AsyncClient, "send", dispatch)
    with pytest.raises(Invalid) as failure:
        asyncio.run(Session(tmp_path / "ledger").handle("sail.check", {"api_key": "sk-synthetic"}))
    assert "sk-synthetic" not in str(failure.value)
    assert calls and set(calls) == {"GET"}


@pytest.mark.parametrize("name", ["vultr", "vercel", "sail"])
@pytest.mark.parametrize("stage", ["GET", "POST"])
def test_automatic_profiles_surface_cooldown_once_with_no_replay(tmp_path, name, stage):
    from skydive_agent.skydip.providers import RateLimit
    recorded = []
    class Busy(Service):
        async def __call__(self, request):
            if request.method == stage:
                recorded.append(request.method)
                return httpx.Response(429, headers={"Retry-After": "1.1"})
            return await super().__call__(request)
    async def run():
        service = Busy()
        auto = Profile(provider=name, enabled=True, dedicated_free=True, auto_billing=False, account="SkyDip",
                       api_key="test-only", **{"automatic_" + name: True})
        client = service.client(tmp_path / "db", auto)
        try:
            if name == "sail" and stage == "POST":
                client._rates_until = time.monotonic() + 100
                service.sail["promotional"] = True
            for _ in range(2):
                with pytest.raises(RateLimit) as error:
                    await client.complete("synthetic", effort="low")
                assert error.value.seconds == 2
            assert len(recorded) == (3 if stage == "GET" and name == "vercel" else
                                     2 if stage == "GET" and name == "sail" else 1)
        finally:
            await client.aclose()
    asyncio.run(run())


def test_local_policy_blocks_even_direct_metadata_checks(monkeypatch):
    from skydive_agent.skydip.providers import check_sail, check_vercel, check_vultr
    monkeypatch.setenv("SKYDIP_LOCAL_ONLY", "1")
    def reject(request):
        pytest.fail("Local-only must never reach HTTP transport")
    for f, key in [(check_sail, "test-only"), (check_vercel, "vck_fake"), (check_vultr, "test-only")]:
        with pytest.raises(ProviderError, match="Local only"):
            asyncio.run(f(key, transport=httpx.MockTransport(reject)))


@pytest.mark.parametrize("model", [
    VULTR.split(":")[0], VULTR + " ", VULTR.replace("flash", "fl4sh"),
    VULTR.upper(), "deepseek:free", None,
])
def test_vultr_wire_body_must_have_exact_verified_id(tmp_path, model):
    service = Service()
    p = profile("vultr", account="SkyDip", cycle_end=0, free_usd="0", automatic_vultr=True)
    client = service.client(tmp_path / "db", p)
    client._model = model
    with pytest.raises(ProviderError):
        ask(client)
    assert not service.posts


@pytest.mark.parametrize("field", ["model", "models", "provider", "fallback", "fallbacks"])
def test_vultr_transport_checks_final_payload_even_after_good_preflight(tmp_path, field):
    service = Service()
    p = profile("vultr", account="SkyDip", cycle_end=0, free_usd="0", automatic_vultr=True)
    client = service.client(tmp_path / "db", p)
    original = client._body
    def changed(*args):
        body, bound = original(*args)
        body[field] = VULTR.split(":")[0]
        return body, bound
    client._body = changed
    with pytest.raises(ProviderError):
        ask(client)
    assert not service.posts


def test_vultr_free_price_is_checked_fresh_and_never_selects_paid_sibling(tmp_path):
    async def run():
        service = Service()
        p = profile("vultr", account="SkyDip", cycle_end=0, free_usd="0", automatic_vultr=True)
        client = service.client(tmp_path / "db", p)
        row = service.vultr["data"][0]
        paid = dict(row, id=VULTR.split(":")[0], pricing={"prompt":"0.00000015","completion":"0.0000006"})
        service.vultr["data"].insert(0, paid)
        try:
            await client.complete("test")
            assert json.loads(service.posts[0].content)["model"] == "deepseek-v4.1-flash-1214:free"
            for change in [dict(pricing={"prompt":"0","completion":"0","extra":"1e-30"}),
                           dict(requires_funding=True), dict(id="missing")]:
                service.vultr["data"] = [paid, dict(row, **change)]
                with pytest.raises(ProviderError):
                    await client.complete("test")
            assert len(service.posts) == 1
        finally:
            await client.aclose()
    asyncio.run(run())
