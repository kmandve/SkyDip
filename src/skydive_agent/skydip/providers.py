"""Free-only, explicitly provisioned inference for SkyDip.

This module has no desktop or tool access. A returned string is untrusted
assistant content. The caller must validate the entire proposal and its
current target before passing it to the native input policy.
"""

from __future__ import annotations

import asyncio
import base64
import json
import math
import os
import re
import time
import uuid
from collections.abc import AsyncIterator
from dataclasses import dataclass, field
from decimal import Decimal
from email.utils import parsedate_to_datetime
from pathlib import Path

import httpx

from .ledger import Account, Ledger, ProviderError, dollars


def _allow_service() -> None:
    if os.environ.get("SKYDIP_LOCAL_ONLY") == "1":
        raise ProviderError("Local only. Provider requests are disabled.")

# Pinned retail prices per million tokens: uncached input, read, output.
# A changed tariff requires fresh qualification instead of silent fallback.
_MILLION = Decimal(10**6)
_CONTEXT = 1_048_576
_PARTICLE = (Decimal(".05"), Decimal(".003"), Decimal(".90"))
_SAIL = (Decimal(".09"), Decimal(".006"), Decimal(".30"))
_MODELS = {
    "vercel": ("https://ai-gateway.vercel.sh", "deepseek/deepseek-v4.1-flash-1214"),
    "sail": ("https://api.sailresearch.com", "deepseek-ai/DeepSeek-V4.1-Flash-1214"),
    "vultr": ("https://api.vultrinference.com", "deepseek-v4.1-flash-1214:free"),
}


@dataclass(frozen=True)
class Profile:
    provider: str = "vercel"
    account: str = field(default="", repr=False)
    api_key: str = field(default="", repr=False)
    cycle_end: int = 0
    free_usd: str = "0"
    enabled: bool = False
    dedicated_free: bool = False
    auto_billing: bool = True
    allow_images: bool = False
    sail_rates_verified: bool = False
    automatic_vercel: bool = False
    automatic_sail: bool = False
    automatic_vultr: bool = False

    def validate(self) -> Account:
        _allow_service()
        # Admission APIs don't distinguish every billing source. Enrollment
        # must confirm dedicated free-only use, no BYOK, fees, or auto-reload.
        if (self.provider not in _MODELS or self.enabled is not True or
                self.dedicated_free is not True or self.auto_billing is not False):
            raise ProviderError("Enable a dedicated free account with billing disabled.")
        if (not isinstance(self.account, str) or not self.account.strip() or
                not isinstance(self.api_key, str) or not re.fullmatch(r"[!-~]{1,4096}", self.api_key)):
            raise ProviderError("Missing provider account or key.")
        if self.automatic_vultr is not False:
            if (self.automatic_vultr is not True or self.provider != "vultr" or self.account != "SkyDip"
                    or self.cycle_end != 0 or self.free_usd != "0" or self.allow_images is not False
                    or self.automatic_vercel is not False or self.automatic_sail is not False):
                raise ProviderError("Vultr Free is available for text only.")
            return Account("vultr", "SkyDip", None, Decimal(0))
        if self.automatic_vercel is not False or self.automatic_sail is not False:
            if ((self.automatic_sail is not (self.provider == "sail")) or
                    (self.automatic_vercel is not (self.provider == "vercel")) or
                    self.account != "SkyDip" or self.cycle_end != 0 or self.free_usd != "0"):
                raise ProviderError("Unexpected automatic credit settings.")
            return Account(self.provider, "SkyDip", None, Decimal("4.50"))
        if self.provider == "sail" and self.sail_rates_verified is not True:
            raise ProviderError("Confirm Sail Starter ASAP pricing and no surcharges.")
        if (type(self.cycle_end) is not int or
                not 0 < self.cycle_end - time.time() <= 32 * 86400):
            raise ProviderError("Confirm the provider's current free cycle end.")
        allocation = dollars(self.free_usd)
        if self.provider != "vultr" and not 0 < allocation <= 5:
            raise ProviderError("Confirm the remaining free allocation in USD.")
        return Account(self.provider, self.account, self.cycle_end, allocation)


def token_cost(prompt: int, cached: int, output: int, rates=_SAIL) -> Decimal:
    """Completion tokens already include billed reasoning tokens."""
    if any(type(x) is not int or not 0 <= x <= _CONTEXT for x in (prompt, cached, output)) or cached > prompt:
        raise ProviderError("Invalid reported token counts.")
    fresh_price, read_price, output_price = rates
    return ((prompt - cached) * fresh_price + cached * read_price + output * output_price) / _MILLION


def _check(condition: bool) -> None:
    if not condition:
        raise ProviderError("Provider response or free eligibility could not be verified.")


def _unique_object(pairs: list[tuple]) -> dict:
    obj = dict(pairs)
    _check(len(obj) == len(pairs))
    return obj


def _row(rows: list, key: str, name: str) -> dict:
    matches = [row for row in rows if row.get(key) == name]
    _check(len(matches) == 1)
    return matches[0]


def _verify_particle(catalog: dict, endpoints: dict, model: str, effort: str) -> None:
    availability = catalog["request_context_availability"]["http"]
    if isinstance(availability, dict):
        availability = availability["status"]
    if availability != "available":
        raise ProviderError("Vercel access unavailable. Check team verification, payment method and quota.")
    eligibility = _row(catalog["data"], "id", model)["model_eligibility"]
    if eligibility["status"] != "eligible" or eligibility["evaluated_runtime"] != "http":
        raise ProviderError("DeepSeek V4.1 Flash 1214 is unavailable for this team. Stay local.")
    data = endpoints["data"]
    _check(data["id"] == model and effort in data["reasoning"]["supported_efforts"])
    endpoint = _row(data["endpoints"], "provider_name", "particle")
    _check(endpoint["has_no_training"] is True and endpoint["status"] == 0 and
           {"vision", "reasoning"}.issubset(endpoint["tags"]) and
           endpoint["context_length"] <= _CONTEXT)
    prices = endpoint["pricing"]
    for key, expected in zip(("prompt", "input_cache_read", "completion"), _PARTICLE):
        if dollars(prices[key]) * _MILLION != expected:
            raise ProviderError("The Vercel route price changed. Check for a SkyDip update.")
    for key, value in prices.items():
        if key not in ("prompt", "input_cache_read", "completion"):
            _check(dollars(value) == 0)


async def _read_metadata(client: httpx.AsyncClient, path: str) -> dict:
    _allow_service()
    response = await client.get(path)
    if response.status_code == 429:
        raise RateLimit.from_response(response)
    if response.status_code != 200:
        if response.request.url.host == "api.vultrinference.com" and response.status_code in (401, 403):
            raise ProviderError("Vultr rejected this key. Use an active serverless inference key.")
        if response.request.url.host == "api.sailresearch.com":
            reasons = {
                401: "Sail rejected this key. Paste an active key from Sail.",
                402: "No Sail credit available. Check your Starter balance.",
                403: "This key cannot access Sail usage or models. Check its permissions.",
                429: "Sail is rate limited. Wait a minute and try again.",
            }
            raise ProviderError(reasons.get(response.status_code, f"Sail access check failed (HTTP {response.status_code})."))
        if response.request.url.host == "ai-gateway.vercel.sh":
            reasons = {
                401: "Vercel rejected the key. Use an active AI Gateway API key.",
                402: "No Vercel credit available. Check the free tier in AI Gateway.",
                403: "Vercel denied access. Check the key, team and free tier in AI Gateway.",
                429: "Vercel rate limit reached. Wait a minute before checking again.",
            }
            if response.status_code in reasons:
                raise ProviderError(reasons[response.status_code])
        raise ProviderError(f"Unable to verify free eligibility (HTTP {response.status_code}).")
    result = json.loads(response.content, parse_float=Decimal, object_pairs_hook=_unique_object)
    _check(isinstance(result, dict))
    return result


def _verify_vultr(catalog: dict, effort: str) -> None:
    model = _MODELS["vultr"][1]
    _check(model == "deepseek-v4.1-flash-1214:free")
    row = _row(catalog["data"], "id", model)
    prices = row["pricing"]
    _check(model.endswith(":free") and row["requires_funding"] is False and
           {"prompt", "completion"} <= prices.keys() and all(dollars(value) == 0 for value in prices.values()))
    limits = row["rate_limits"]["text"]
    _check(limits["requests_per_minute"] >= 30 and limits["concurrent_requests"] >= 4)
    _check(effort in row["reasoning"]["supported_efforts"])


async def _vultr_free_wire(request: httpx.Request) -> None:
    """Last gate before transport. Validate *serialized* bytes independently of
    the model registry, catalog selection and request builder. No aliases,
    extra routing fields, redirects, alternate hosts or billable siblings.
    """
    _allow_service()
    _check(request.url.scheme == "https" and request.url.host == "api.vultrinference.com"
           and request.url.port in (None, 443) and not request.url.userinfo)
    if request.method == "GET":
        _check(request.url.raw_path in {b"/v1/health", b"/v1/models?format=openrouter"})
        return
    _check(request.method == "POST" and request.url.raw_path == b"/v1/chat/completions")
    body = json.loads(request.content, object_pairs_hook=_unique_object)
    _check(isinstance(body, dict) and set(body) == {"model", "messages", "stream", "stream_options",
                                                    "max_tokens", "reasoning_effort"})
    _check(body["model"] == "deepseek-v4.1-flash-1214:free")
    _check(body["stream"] is True and body["stream_options"] == {"include_usage": True})


async def check_vultr(api_key: str, *, transport: httpx.AsyncBaseTransport | None = None) -> dict:
    _allow_service()
    if not isinstance(api_key, str) or not re.fullmatch(r"[!-~]{6,1024}", api_key) or api_key.startswith("vck_"):
        raise ProviderError("Use a Vultr Serverless Inference key.")
    origin, model = _MODELS["vultr"]
    try:
        async with asyncio.timeout(12), httpx.AsyncClient(
            event_hooks={"request": [_vultr_free_wire]},
            base_url=origin, transport=transport, trust_env=False, follow_redirects=False,
            headers={"Authorization": "Bearer " + api_key}, timeout=httpx.Timeout(10, connect=4),
        ) as client:
            # The catalog is public, so check the protected health route too.
            health, catalog = await asyncio.gather(
                _read_metadata(client, "/v1/health"), _read_metadata(client, "/v1/models?format=openrouter"))
            _check(isinstance(health.get("status"), str) and bool(health["status"]))
            _verify_vultr(catalog, "low")
            _verify_vultr(catalog, "high")
            return {"model": model, "free": True}
    except (TimeoutError, httpx.HTTPError):
        raise ProviderError("Cannot reach Vultr. Check your connection and retry.") from None
    except (ValueError, TypeError, KeyError, AttributeError, RecursionError):
        raise ProviderError("Could not verify the Vultr Free model. Stay local.") from None


async def _vercel_metadata(client: httpx.AsyncClient, cached: tuple[float, dict, dict] | None,
                           effort: str) -> tuple[Decimal, tuple[float, dict, dict]]:
    _, model = _MODELS["vercel"]
    if cached is None or time.monotonic() >= cached[0]:
        catalog, endpoints, credits = await asyncio.gather(
            _read_metadata(client, "/v1/models?include_availability"),
            _read_metadata(client, f"/v1/models/{model}/endpoints"),
            _read_metadata(client, "/v1/credits"),
        )
        cached = (time.monotonic() + 30, catalog, endpoints)
    else:
        credits = await _read_metadata(client, "/v1/credits")
    if credits.get("token_pass") is not None:
        raise ProviderError("Token Pass detected. Use a dedicated free-tier team.")
    balance = dollars(credits["balance"])
    if balance == 0:
        raise ProviderError("No credit yet. Check the free tier in Vercel. For first use try the free-tier Playground, then recheck.")
    if balance > 5:
        raise ProviderError("Balance exceeds the free allowance. Use a dedicated free-tier team.")
    _verify_particle(cached[1], cached[2], model, effort)
    return balance, cached


async def check_vercel(api_key: str, *, transport: httpx.AsyncBaseTransport | None = None) -> dict[str, str]:
    _allow_service()
    """Metadata only. No enrollment, inference, spending ledger, or desktop data."""
    if not isinstance(api_key, str) or not re.fullmatch(r"vck_[!-~]{1,1020}", api_key):
        raise ProviderError("Use an AI Gateway key starting with vck_ and no spaces.")
    origin, model = _MODELS["vercel"]
    try:
        async with asyncio.timeout(12), httpx.AsyncClient(
            base_url=origin, transport=transport, trust_env=False, follow_redirects=False,
            headers={"Authorization": "Bearer " + api_key}, timeout=httpx.Timeout(10, connect=3),
        ) as client:
            balance, metadata = await _vercel_metadata(client, None, "low")
            for effort in ("none", "high"):
                _verify_particle(metadata[1], metadata[2], model, effort)
            return {"model": model, "balance": format(balance, "f")}
    except (TimeoutError, httpx.HTTPError):
        raise ProviderError("Cannot reach Vercel. Check the connection and try again.") from None
    except (ValueError, TypeError, KeyError, AttributeError, RecursionError):
        raise ProviderError("Vercel returned unexpected access or pricing information. Stay local.") from None


def _verify_sail(catalog: dict) -> None:
    model = _MODELS["sail"][1]
    row = _row(catalog["data"], "id", model)
    if ("asap" not in row["service_tiers"] or
            not {"text", "image"}.issubset(row["input_modalities"]) or
            not {"none", "low", "high"}.issubset(row["reasoning"]["supported_efforts"]) or
            not 0 < row["context_length"] <= _CONTEXT):
        raise ProviderError("Sail no longer lists the required DeepSeek Flash capabilities.")
    rates = row["pricing_usd_per_million_tokens"]["asap"]
    if (tuple(dollars(rates[k]) for k in ("input", "cached_input", "output")) != _SAIL or
            any(dollars(v) for k, v in rates.items() if k not in ("input", "cached_input", "output"))):
        raise ProviderError("Sail’s ASAP rates changed. Update SkyDip before using this route.")


async def _sail_metadata(client: httpx.AsyncClient, refresh_model: bool = True) -> Decimal:
    # Sail infers the organization from the key. Its billing_window describes
    # the *query*, not a free-credit reset. Never use it to reset the ledger.
    if refresh_model:
        summary, catalog = await asyncio.gather(
            _read_metadata(client, "/v2/usage/summary"), _read_metadata(client, "/v1/models"))
        _verify_sail(catalog)
    else:
        summary = await _read_metadata(client, "/v2/usage/summary")
    if summary.get("available") is not True or summary.get("balance_unavailable") is not False:
        raise ProviderError("Sail cannot verify the balance right now. Try again in a moment.")
    balance = dollars(summary["balance"]) / 100
    if balance <= 0:
        raise ProviderError("No Sail credit available. Check Starter credits in your Sail dashboard.")
    # A signup grant can coexist with the monthly allowance. This is NOT
    # proof of the billing plan. Free-only enrollment is independently required.
    if summary.get("promotional") is not True:
        raise ProviderError("Sail did not confirm promotional credit. Use a free Starter account.")
    return balance


async def check_sail(api_key: str, *, transport: httpx.AsyncBaseTransport | None = None) -> dict[str, str]:
    _allow_service()
    if not isinstance(api_key, str) or not re.fullmatch(r"[!-~]{6,1024}", api_key) or api_key.startswith("vck_"):
        raise ProviderError("Paste a Sail API key without spaces.")
    origin, model = _MODELS["sail"]
    try:
        async with asyncio.timeout(12), httpx.AsyncClient(
            base_url=origin, transport=transport, trust_env=False, follow_redirects=False,
            headers={"Authorization": "Bearer " + api_key}, timeout=httpx.Timeout(10, connect=4),
        ) as client:
            balance = await _sail_metadata(client)
            return {"model": model, "balance": format(balance, "f")}
    except (TimeoutError, httpx.HTTPError):
        raise ProviderError("Cannot reach Sail. Check your connection and retry.") from None
    except (ValueError, TypeError, KeyError, AttributeError, RecursionError):
        raise ProviderError("Unexpected Sail usage or pricing data. No prompt was sent.") from None


async def _events(response: httpx.Response) -> AsyncIterator[dict]:
    """Bounded strict SSE. Accept arbitrary packet boundaries and CRLF."""
    _check(response.headers.get("content-type", "").split(";")[0].strip().lower() == "text/event-stream")
    response.encoding = "utf-8"
    fields = []
    length = 0
    async for line in response.aiter_lines():
        length += len(line)
        _check(length <= 2_000_000 and "\ufffd" not in line)
        if line.startswith("event:") and line[6:].strip() == "error":
            raise ProviderError("Provider returned a stream error.")
        if line.startswith("data:"):
            fields.append(line[5:].removeprefix(" "))
        if line or not fields:
            continue
        payload = "\n".join(fields)
        fields.clear()
        if payload.strip() == "[DONE]":
            return
        event = json.loads(payload, parse_float=Decimal, object_pairs_hook=_unique_object)
        _check(isinstance(event, dict) and not event.get("error"))
        yield event
    raise ProviderError("Incomplete provider stream.")


@dataclass
class _Completion:
    parts: list[str] = field(default_factory=list)
    stopped: bool = False
    usage: dict | None = None
    gateway: dict | None = None
    stream_id: str | None = None

    def consume(self, event: dict) -> None:
        if "id" in event:
            _check(isinstance(event["id"], str) and self.stream_id in (None, event["id"]))
            self.stream_id = event["id"]
        if event.get("usage") is not None:
            _check(self.usage is None and isinstance(event["usage"], dict))
            self.usage = event["usage"]
        choices = event.get("choices", [])
        _check(isinstance(choices, list) and len(choices) <= 1)
        if not choices:
            return
        choice = choices[0]
        _check(not self.stopped and choice.get("index", 0) == 0)
        delta = choice["delta"]
        _check(delta.get("role", "assistant") == "assistant" and not delta.get("tool_calls")
               and not delta.get("function_call") and not delta.get("refusal"))
        if delta.get("content") is not None:
            _check(isinstance(delta["content"], str))
            self.parts.append(delta["content"])
        # Never surface reasoning, tool calls, or action text before a stop.
        if choice.get("finish_reason") is not None:
            _check(choice["finish_reason"] == "stop")
            self.gateway = delta.get("provider_metadata", {}).get("gateway")
            self.stopped = True


class RateLimit(ProviderError):
    """A known refusal before inference. Only the retry delay crosses IPC."""

    def __init__(self, delay: float, name: str = "Sail"):
        self.seconds = min(2**31 - 1, max(1, math.ceil(delay))) if math.isfinite(delay) and delay >= 0 else 60
        super().__init__(f"{name} is at its request limit. Try again in {self.seconds} seconds.")

    @classmethod
    def from_response(cls, response: httpx.Response):
        name = next((name.title() for name, (url, _) in _MODELS.items()
                     if httpx.URL(url).host == response.request.url.host), "Provider")
        retry = response.headers.get("Retry-After", "15")
        try:
            delay = float(retry)
        except ValueError:
            try:
                stamp = parsedate_to_datetime(retry)
                delay = max(1, stamp.timestamp() - time.time()) if stamp.tzinfo else 60
            except (ValueError, TypeError, OverflowError, OSError):
                delay = 60
        return cls(delay, name)


class _Transient(Exception):
    def __init__(self, delay: float):
        self.delay = delay


class Provider:
    """One immutable account and one connection pool for a user session."""

    def __init__(self, profile: Profile, ledger_path: Path, *, max_usd: str | None = None,
                 transport: httpx.AsyncBaseTransport | None = None, http2: bool = False):
        account = profile.validate()
        self._profile = profile
        origin, self._model = _MODELS[profile.provider]
        self._ledger = Ledger(ledger_path, account, None if max_usd is None else dollars(max_usd))
        self._client = httpx.AsyncClient(
            base_url=origin, transport=transport, http2=http2, trust_env=False,
            event_hooks={"request": [_vultr_free_wire]} if profile.provider == "vultr" else None,
            follow_redirects=False, headers={"Authorization": "Bearer " + profile.api_key},
            timeout=httpx.Timeout(10, connect=3),
        )
        self._session = uuid.uuid4().hex
        self._verified: tuple[float, dict, dict] | None = None
        self._balance: Decimal | None = None
        self._rates_until = 0.0
        self._limited_until = 0.0

    async def aclose(self) -> None:
        await self._client.aclose()

    def budget(self) -> dict[str, str]:
        result = self._ledger.budget()
        if self._balance is not None:
            available = max(Decimal(0), self._balance - dollars(result["pending"]))
            result["remaining"] = format(min(dollars(result["remaining"]), available), "f")
        return result

    async def _preflight(self, effort: str) -> Decimal:
        provider = self._profile.provider
        if provider == "vercel":
            balance, self._verified = await _vercel_metadata(self._client, self._verified, effort)
        elif self._profile.automatic_sail:
            refresh = time.monotonic() >= self._rates_until
            balance = await _sail_metadata(self._client, refresh)
            if refresh:
                self._rates_until = time.monotonic() + 120
            # Promotional balances can exceed $5. Only put the bounded
            # allowance at the disposal of the rolling reservation ledger.
            balance = min(balance, Decimal("4.50"))
        elif provider == "sail":
            summary = await _read_metadata(self._client, "/v2/usage/summary")
            _check(summary["available"] is True and summary["balance_unavailable"] is False)
            balance = dollars(summary["balance"]) / 100
        else:
            _verify_vultr(await _read_metadata(self._client, "/v1/models?format=openrouter"), effort)
            return Decimal(0)
        self._balance = balance
        _check(Decimal(0) < balance <= 5)
        return balance

    def _body(self, prompt: str, images: tuple[bytes, ...], effort: str,
              max_tokens: int, synthetic: bool) -> tuple[dict, Decimal]:
        profile = self._profile
        text_bytes = len(prompt.encode("utf-8"))
        _check(prompt.strip() != "" and text_bytes <= 65536)
        _check(type(max_tokens) is int and 1 <= max_tokens <= 8192)
        _check(effort in ("none", "low", "high", "max"))
        if profile.automatic_vultr and images:
            raise ProviderError("Vultr Free is available for text only.")
        if profile.provider == "vultr" and not profile.automatic_vultr and synthetic is not True:
            raise ProviderError("Vultr accepts synthetic experiments only. Media may be cached.")
        if images and (profile.allow_images is not True or len(images) > 6):
            raise ProviderError("Images require permission and a maximum of six attachments.")
        parts = [{"type": "text", "text": prompt}]
        for jpeg in images:
            _check(isinstance(jpeg, bytes) and jpeg.startswith(b"\xff\xd8") and
                   jpeg.endswith(b"\xff\xd9") and len(jpeg) <= 2_000_000)
            url = "data:image/jpeg;base64," + base64.b64encode(jpeg).decode("ascii")
            parts.append({"type": "image_url", "image_url": {"url": url}})
        body = {
            "model": self._model,
            "messages": [{"role": "user", "content": parts if images else prompt}],
            "stream": True,
            "stream_options": {"include_usage": True},
            "max_completion_tokens": max_tokens,
            "reasoning_effort": effort,
        }
        if profile.provider == "vercel":
            body["providerOptions"] = {"gateway": {
                "only": ["particle"], "has": ["vision"], "sort": "ttft",
                "disallowPromptTraining": True, "sessionId": self._session,
            }}
        elif profile.provider == "sail":
            body.update(service_tier="asap", prompt_cache_key=self._session)
        else:
            body["max_tokens"] = body.pop("max_completion_tokens")
            return body, Decimal(0)
        # The image tokenizer is opaque. Charge the full context against the
        # reservation instead of guessing a per-image average. For one plain
        # text message allow 4 tokens per UTF-8 byte plus 8K framing tokens.
        prompt_bound = _CONTEXT if images else 4 * text_bytes + 8192
        rates = _PARTICLE if profile.provider == "vercel" else _SAIL
        return body, token_cost(prompt_bound, 0, max_tokens, rates) + Decimal("0.000001")

    async def _read(self, response: httpx.Response, attempt: str) -> str:
        completion = _Completion()
        provider = self._profile.provider
        saved_id = None
        async for chunk in _events(response):
            completion.consume(chunk)
            if provider == "vercel":
                gen = (completion.gateway or {}).get("generationId") or completion.stream_id
                if gen and gen != saved_id and re.fullmatch(r"gen_[A-Za-z0-9_-]{1,128}", gen):
                    self._ledger.identify(attempt, gen)
                    saved_id = gen
        _check(completion.stopped)
        if provider == "vercel":
            gateway = completion.gateway
            _check(isinstance(gateway, dict) and gateway["routing"]["finalProvider"] == "particle")
            if gateway.get("gatewayCost") is not None:
                self._ledger.settle(attempt, dollars(gateway["gatewayCost"]))
        elif provider == "sail" and completion.usage is not None:
            usage = completion.usage
            cached = usage.get("prompt_tokens_details", {}).get("cached_tokens", 0)
            amount = token_cost(usage["prompt_tokens"], cached, usage["completion_tokens"])
            self._ledger.settle(attempt, amount, estimated=True)
        elif provider == "vultr":
            self._ledger.settle(attempt, Decimal(0))
        result = "".join(completion.parts).strip()
        if not result:
            raise ProviderError("Provider returned no assistant content.")
        return result

    async def _post(self, body: dict, attempt: str, request_id: str) -> str:
        _allow_service()
        headers = {"Idempotency-Key": request_id} if self._profile.provider == "sail" else {}
        async with self._client.stream("POST", "/v1/chat/completions", json=body, headers=headers) as response:
            status = response.status_code
            automatic = self._profile.automatic_sail or self._profile.automatic_vultr or self._profile.automatic_vercel
            if automatic and status == 429:
                # Let the reviewed native router select an eligible backup
                # immediately. Only release a reservation with known cost.
                if self._profile.provider in {"sail", "vultr"}:
                    self._ledger.settle(attempt, Decimal(0))
                raise RateLimit.from_response(response)
            if automatic and 500 <= status < 600:
                # Acceptance/cost is uncertain. Never silently issue a
                # second completion or move the request to another server.
                raise ProviderError("Provider temporarily unavailable.")
            if status in (429, 500, 502, 503, 504):
                try:
                    delay = float(response.headers.get("Retry-After", "0.2"))
                except ValueError:
                    delay = math.inf
                if status == 429 and self._profile.provider == "sail":
                    # https://docs.sailresearch.com/retries — a 429 precedes
                    # inference. Other errors may have consumed credits.
                    self._ledger.settle(attempt, Decimal(0))
                    if "Retry-After" not in response.headers:
                        delay = 15
                    if delay != 0:
                        error = RateLimit(delay)
                        self._limited_until = time.monotonic() + error.seconds
                        raise error
                raise _Transient(delay)
            if self._profile.provider == "vercel" and status in (401, 402, 403):
                raise ProviderError(f"Vercel refused the request (HTTP {status}). Check the key budget, model access and free balance.")
            if self._profile.provider == "sail" and status in (401, 402, 403):
                raise ProviderError(f"Sail refused the request (HTTP {status}). Check the key and Starter balance.")
            if status != 200:
                raise ProviderError(f"Inference rejected (HTTP {status}). Check free eligibility.")
            return await self._read(response, attempt)

    async def complete(self, prompt: str, *, images: tuple[bytes, ...] = (), effort: str = "low",
                       max_tokens: int = 256, timeout: float = 12.0, synthetic: bool = False) -> str:
        """No live request is possible without confirmed free enrollment."""
        try:
            _check(math.isfinite(timeout) and 0 < timeout <= 120 and not self._client.is_closed)
            self._profile.validate()
            if self._profile.automatic_vultr and effort == "none":
                effort = "low"
            body, upper = self._body(prompt, images, effort, max_tokens, synthetic)
            cooldown = self._limited_until - time.monotonic()
            if cooldown > 0:
                raise RateLimit(cooldown, self._profile.provider.title())
            request_id = uuid.uuid4().hex
            async with asyncio.timeout(timeout) as timer:
                for retry in (False, True):
                    balance = await self._preflight(effort)
                    attempt = self._ledger.reserve(upper, balance, seconds=timeout)
                    try:
                        return await self._post(body, attempt, request_id)
                    except _Transient as failure:
                        # Even a rejected attempt may have consumed credits. Hold its
                        # reservation and independently reserve the second attempt.
                        if retry or not 0 <= failure.delay <= 2 or (
                            asyncio.get_running_loop().time() + failure.delay >= timer.when()
                        ):
                            raise ProviderError("Provider temporarily unavailable.") from None
                        await asyncio.sleep(failure.delay)
        except RateLimit as error:
            self._limited_until = max(self._limited_until, time.monotonic() + error.seconds)
            raise
        except TimeoutError:
            raise ProviderError("Provider deadline reached.") from None
        except (httpx.HTTPError, ValueError, TypeError, KeyError, AttributeError, RecursionError):
            raise ProviderError("Unable to validate the provider response.") from None

    async def reconcile(self) -> int:
        """Caller-initiated interrupted Vercel generation lookup. No polling."""
        if self._profile.provider != "vercel":
            return 0
        self._profile.validate()
        count = 0
        try:
            for attempt, gen in self._ledger.outstanding(limit=4):
                data = (await _read_metadata(self._client, f"/v1/generation?id={gen}"))["data"]
                _check(data["id"] == gen and data.get("provider_name") == "particle" and
                       data.get("model") == self._model and data.get("is_byok") is False)
                self._ledger.settle(attempt, dollars(data["gateway_cost"]))
                count += 1
        except (httpx.HTTPError, ValueError, TypeError, KeyError, AttributeError):
            raise ProviderError("Unable to reconcile the interrupted request.") from None
        return count
