"""One owned SkyDip backend per app. No legacy configuration or input executor."""
from __future__ import annotations

import asyncio
import base64
import contextlib
import json
import logging
import os
from pathlib import Path
import secrets
import sys
from typing import Any

from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

PROTOCOL = 1
MAX_REQUEST = 14 * 1024**2
MAX_TEXT = 12_000
LEDGER = Path.home() / "Library/Application Support/SkyDip/usage.sqlite3"


class Invalid(ValueError):
    pass


class Limited(Invalid):
    def __init__(self, message: str, seconds: int):
        super().__init__(message)
        self.seconds = seconds


def _unique_fields(pairs: list[tuple]) -> dict:
    fields = dict(pairs)
    if len(fields) != len(pairs):
        raise Invalid("Duplicate request field.")
    return fields


def _text(data: dict, key: str, limit: int) -> str:
    value = data.get(key)
    if not isinstance(value, str) or not value.strip() or len(value.encode()) > limit:
        raise Invalid("Invalid field: " + key)
    return value


def _reconcile(data: dict) -> dict:
    from .workflows import reconcile_csv, WorkflowError

    exclude = data.get("exclude", [])
    if not isinstance(exclude, list) or any(not isinstance(x, str) for x in exclude):
        raise Invalid("Invalid exclusion list.")
    month = data.get("month")
    if month is not None and not isinstance(month, str):
        raise Invalid("Invalid month.")
    try:
        return reconcile_csv(
            _text(data, "invoices", 2 << 20), _text(data, "payments", 2 << 20),
            as_of=_text(data, "as_of", 10), month=month or None, exclude=exclude,
        )
    except WorkflowError as e:
        raise Invalid(str(e)[:180]) from None


def _mail(data: dict) -> dict:
    from .mail import parse_message
    from .workflows import WorkflowError

    if set(data) != {"message"}:
        raise Invalid("Choose a local email file.")
    try:
        raw = base64.b64decode(_text(data, "message", 3 << 20), validate=True)
        if not 0 < len(raw) <= 2 << 20:
            raise Invalid("Choose a message up to 2 MiB.")
        return parse_message(raw)
    except (ValueError, WorkflowError):
        raise Invalid("Unable to read this email. Choose a valid .eml file up to 2 MiB.") from None


def _workbook(method: str, data: dict) -> dict:
    """Only handle supplied bytes. Never open a client-supplied path."""
    from .sheets import edit_workbook, inspect_workbook
    from .workflows import WorkflowError

    expected = {"book"} if method == "workbook.inspect" else {"book", "sheet", "edits"}
    if set(data) != expected:
        raise Invalid("Unexpected workbook fields.")
    try:
        book = base64.b64decode(_text(data, "book", 3 << 20), validate=True)
    except ValueError:
        raise Invalid("Invalid workbook encoding.") from None
    if not 0 < len(book) <= 2 << 20:
        raise Invalid("Use a workbook up to 2 MiB.")
    try:
        if method == "workbook.inspect":
            return inspect_workbook(book)
        edits = data["edits"]
        if not isinstance(edits, list) or not 1 <= len(edits) <= 50 or not all(
                isinstance(edit, dict) for edit in edits):
            raise Invalid("Choose 1 to 50 workbook operations.")
        updated, changes = edit_workbook(book, _text(data, "sheet", 160), edits)
        if len(updated) > 4 << 20 or not changes:
            raise Invalid("No verified workbook output within the size limit.")
        return {"book": base64.b64encode(updated).decode("ascii"), "changes": changes}
    except WorkflowError as error:
        raise Invalid(str(error)[:180]) from None


class Session:
    """Local document transforms and opt-in reasoning. No filesystem paths or input."""
    def __init__(self, ledger: Path):
        self.ledger = ledger
        self.provider = None
        self._profile = None

    async def close(self):
        if self.provider is not None:
            await self.provider.aclose()
            self.provider = self._profile = None

    async def handle(self, method: str, data: dict) -> dict:
        if os.environ.get("SKYDIP_LOCAL_ONLY") == "1" and (method == "reason" or method.endswith(".check")):
            raise Invalid("Local only. Provider requests are disabled.")
        if method == "reconcile":
            return await asyncio.to_thread(_reconcile, data)
        if method == "mail.inspect":
            return await asyncio.to_thread(_mail, data)
        if method in ("workbook.inspect", "workbook.preview"):
            return await asyncio.to_thread(_workbook, method, data)
        if method in ("vercel.check", "sail.check", "vultr.check"):
            from .providers import check_sail, check_vercel, check_vultr, ProviderError
            if set(data) != {"api_key"}:
                raise Invalid("The access check accepts only an API key.")
            try:
                check = {"sail.check": check_sail, "vercel.check": check_vercel, "vultr.check": check_vultr}[method]
                return await check(_text(data, "api_key", 1024))
            except ProviderError as e:
                raise Invalid(str(e)[:200]) from None
        if method != "reason":
            raise Invalid("Unknown method.")
        from .providers import Profile, Provider, ProviderError, RateLimit

        options = data.get("profile")
        if not isinstance(options, dict) or options.get("consent") is not True:
            raise Invalid("Enable a verified free profile first.")
        provider = _text(options, "provider", 16)
        if provider not in ("vercel", "sail", "vultr") or options.get("dedicated_free") is not True or options.get("auto_billing") is not False:
            raise Invalid("Only a dedicated free account with billing disabled is allowed.")
        if provider == "sail" and options.get("automatic_sail") is not True and options.get("sail_rates_verified") is not True:
            raise Invalid("Confirm Sail Starter ASAP pricing and no surcharges.")
        flag = "automatic_" + provider
        if any(key.startswith("automatic_") and key != flag for key in options):
            raise Invalid("Mismatched cloud settings.")
        if provider == "vultr" and (options.get(flag) is not True or options.get("allow_images") is not False or "jpeg" in data):
            raise Invalid("Vultr Free is available for text only.")
        automatic = options.get(flag, False)
        if automatic is not False and (
            automatic is not True or
            set(options) != {"provider", "api_key", "consent", "dedicated_free", "auto_billing",
                             "allow_images", flag}
        ):
            raise Invalid("Invalid automatic cloud profile.")
        if (not automatic and type(options.get("cycle_end")) is not int) or data.get("confirmed") is not True:
            raise Invalid("Confirm this request and the free credit period.")
        prompt = _text(data, "prompt", MAX_TEXT)
        images = ()
        if "jpeg" in data:
            if options.get("allow_images") is not True:
                raise Invalid("Image sharing is off.")
            try:
                jpeg = base64.b64decode(_text(data, "jpeg", 2 << 20), validate=True)
            except ValueError:
                raise Invalid("Invalid image.") from None
            if not jpeg.startswith(b"\xff\xd8") or not jpeg.endswith(b"\xff\xd9"):
                raise Invalid("Expected a cropped JPEG.")
            images = (jpeg,)
        effort = data.get("effort")
        if effort not in ("none", "low", "high"):
            raise Invalid("Unknown effort.")
        try:
            if self._profile != options:
                await self.close()
                profile = Profile(provider=provider, automatic_vercel=automatic and provider == "vercel",
                                  automatic_sail=automatic and provider == "sail",
                                  automatic_vultr=automatic and provider == "vultr",
                                  account="SkyDip" if automatic else _text(options, "account", 128),
                                  api_key=_text(options, "api_key", 1024),
                                  cycle_end=0 if automatic else options["cycle_end"],
                                  free_usd="0" if automatic else _text(options, "free_usd", 18),
                                  enabled=True, dedicated_free=True, auto_billing=False,
                                  allow_images=options.get("allow_images") is True,
                                  sail_rates_verified=options.get("sail_rates_verified") is True)
                self.provider = Provider(profile, self.ledger)
                self._profile = options.copy()
            # DeepSeek counts private reasoning against the completion
            # budget. Leave room for a complete action, even on low effort.
            tokens, deadline = (2048, 18.0) if effort == "high" else (256, 6.0)
            if automatic and provider in ("sail", "vultr"):
                tokens, deadline = {"none": (512, 7.0), "low": (1024, 12.0),
                                    "high": (2048, 18.0)}[effort]
            answer = await self.provider.complete(prompt, images=images, effort=effort,
                                                  max_tokens=tokens, timeout=deadline)
            return {"answer": answer, "budget": self.provider.budget()}
        except RateLimit as e:
            raise Limited(str(e), e.seconds) from None
        except ProviderError as e:
            raise Invalid(str(e)[:200]) from None


async def connection(socket, token: str, port: int, ledger: Path):
    session = Session(ledger)
    active = None
    try:
        host = socket.request.headers.get("Host", "")
        if host != f"127.0.0.1:{port}" or socket.request.path != "/v1/session":
            return await socket.close(1008)
        raw = await asyncio.wait_for(socket.recv(), 3)
        if not isinstance(raw, str) or not raw.isascii() or not secrets.compare_digest(raw, token):
            return await socket.close(1008)
        await socket.send(json.dumps({"v": PROTOCOL, "ready": True, "drive": False}))
        seen = set()

        async def reply(request_id, method, payload):
            try:
                async with asyncio.timeout(24):
                    result = await session.handle(method, payload)
                message = {"id": request_id, "result": result}
            except Limited as e:
                message = {"id": request_id, "error": str(e), "retry_after": e.seconds}
            except Invalid as e:
                message = {"id": request_id, "error": str(e)}
            except Exception:
                # Never include request bodies, account identifiers or provider errors in logs.
                message = {"id": request_id, "error": "Request failed. Check the inputs and free profile."}
            await socket.send(json.dumps(message, ensure_ascii=False, allow_nan=False))

        async for raw in socket:
            request = json.loads(raw, object_pairs_hook=_unique_fields)
            if not isinstance(request, dict) or type(request.get("v")) is not int or request["v"] != PROTOCOL:
                return await socket.close(1008)
            rid = request.get("id")
            payload = request.get("payload")
            if (not isinstance(rid, str) or not 1 <= len(rid) <= 64 or rid in seen
                    or len(seen) >= 4096 or not isinstance(payload, dict)
                    or (active is not None and not active.done())):
                return await socket.close(1008)
            seen.add(rid)
            active = asyncio.create_task(reply(rid, request.get("method"), payload))
    except (ConnectionClosed, TimeoutError, ValueError, TypeError, KeyError, RecursionError):
        pass
    finally:
        if active:
            active.cancel()
            await asyncio.gather(active, return_exceptions=True)
        await session.close()


async def run():
    os.umask(0o077)
    logging.disable(logging.CRITICAL)
    loop = asyncio.get_running_loop()
    done = asyncio.Event()
    # The private stdin pipe closes on quit or a parent crash.
    loop.add_reader(sys.stdin.fileno(), done.set)
    token = secrets.token_urlsafe(32)
    async with serve(lambda ws: connection(ws, token, port, LEDGER),
                     "127.0.0.1", 0, origins=[None], compression=None, max_size=MAX_REQUEST,
                     max_queue=2, close_timeout=0.3, ping_interval=None) as server:
        port = server.sockets[0].getsockname()[1]
        print(json.dumps({"port": port, "token": token, "v": PROTOCOL}), flush=True)
        await done.wait()


if __name__ == "__main__":
    asyncio.run(run())
