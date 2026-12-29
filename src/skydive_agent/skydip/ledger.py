"""Crash-safe free credit reservations. No prompts, frames or keys live here."""

from __future__ import annotations

import hashlib
import os
import sqlite3
import time
import uuid
from contextlib import closing, contextmanager
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation, ROUND_CEILING
from pathlib import Path


class ProviderError(RuntimeError):
    """A user-facing provider failure. Never include raw upstream data."""


def dollars(value: object) -> Decimal:
    if isinstance(value, bool) or not isinstance(value, (str, int, float, Decimal)):
        raise ProviderError("Invalid credit amount.")
    try:
        amount = Decimal(str(value))
    except InvalidOperation:
        raise ProviderError("Invalid credit amount.") from None
    if not amount.is_finite() or amount < 0 or amount > 1_000_000:
        raise ProviderError("Invalid credit amount.")
    return amount


_SCALE = 10**12
_CAP = Decimal("4.50")
_WINDOW = 32 * 86400
# One persistent, non-expiring cycle keeps pending attempts and overrun
# suspensions intact. Dated profiles cannot open a parallel cycle for it.
_ROLLING_CYCLE = 2**63 - 1


def _units(usd: Decimal) -> int:
    # Round spend up, budget limits down.
    return int((dollars(usd) * _SCALE).to_integral_value(rounding=ROUND_CEILING))


@dataclass(frozen=True)
class Account:
    provider: str
    account: str
    expires: int | None
    cap: Decimal

    def __post_init__(self) -> None:
        if self.provider == "vultr" and self.expires is None and self.account == "SkyDip" and self.cap == Decimal(0):
            return
        if self.expires is None and (
            self.provider not in ("vercel", "sail") or self.account != "SkyDip"
            or not isinstance(self.cap, Decimal) or dollars(self.cap) != _CAP
        ):
            raise ProviderError("Unexpected automatic credit settings.")

    @property
    def scope(self) -> str:
        identity = self.provider + "/" + self.account.strip().casefold()
        return hashlib.sha256(identity.encode()).hexdigest()


class Ledger:
    """An attempt starts fully charged and only shrinks after reliable evidence."""

    def __init__(self, path: Path, account: Account, max_usd: Decimal | None = None):
        self.path = Path(path)
        self.account = account
        self.scope = account.scope
        self.cycle = _ROLLING_CYCLE if account.expires is None else account.expires
        self.session = uuid.uuid4().hex
        self.max_units = None if max_usd is None else int(dollars(max_usd) * _SCALE)
        self.cap = int(min(dollars(account.cap), _CAP) * _SCALE)
        try:
            self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            if str(self.path) == ":memory:":
                raise ProviderError("A persistent free credit ledger is required.")
            fd = os.open(self.path, os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0), 0o600)
            os.close(fd)
        except OSError:
            raise ProviderError("Unable to open the free credit ledger.") from None
        with self._transaction() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS cycles(
                scope TEXT NOT NULL, cycle INTEGER NOT NULL, cap INTEGER NOT NULL,
                blocked INTEGER DEFAULT 0, PRIMARY KEY (scope,cycle))""")
            db.execute("""CREATE TABLE IF NOT EXISTS attempts(
                id TEXT PRIMARY KEY, scope TEXT NOT NULL, cycle INTEGER NOT NULL,
                session TEXT NOT NULL, started REAL NOT NULL,
                reserved INTEGER NOT NULL, charged INTEGER NOT NULL,
                status TEXT NOT NULL, generation TEXT)""")
            db.execute("CREATE INDEX IF NOT EXISTS by_cycle ON attempts(scope, cycle)")
            if account.expires is None and account.provider != "vultr":
                db.execute("""CREATE TABLE IF NOT EXISTS vercel_balances(
                    attempt TEXT PRIMARY KEY, ceiling INTEGER NOT NULL, settled REAL)""")
            previous = db.execute(
                "SELECT cycle FROM cycles WHERE scope=? ORDER BY cycle DESC LIMIT 1",
                (self.scope,),
            ).fetchone()
            if previous and previous[0] != self.cycle and previous[0] > time.time():
                raise ProviderError("This account already has an active credit cycle.")
            db.execute("""INSERT INTO cycles(scope,cycle,cap) VALUES(?,?,?)
                ON CONFLICT(scope,cycle) DO UPDATE SET cap=min(cap,excluded.cap)""",
                (self.scope, self.cycle, self.cap))

    @contextmanager
    def _transaction(self):
        try:
            with closing(sqlite3.connect(self.path, timeout=0.6)) as db, db:
                db.execute("BEGIN IMMEDIATE")
                yield db
        except sqlite3.Error:
            raise ProviderError("Free credit ledger unavailable. Stay local.") from None

    def _totals(self, db: sqlite3.Connection, now: float) -> tuple[dict[str, int], int]:
        cap, blocked = db.execute(
            "SELECT cap,blocked FROM cycles WHERE scope=? AND cycle=?",
            (self.scope, self.cycle),
        ).fetchone()
        remaining = min(cap, self.cap)
        if self.account.expires is None and self.account.provider != "vultr":
            # Count every unresolved attempt, then count actual charges for
            # 32 days from settlement, including late reconciliations.
            cutoff = now - _WINDOW
            confirmed, estimated, pending, lifetime, ceiling, incomplete = db.execute("""
                SELECT coalesce(sum(charged) FILTER (WHERE status='confirmed' AND settled>?),0),
                       coalesce(sum(charged) FILTER (WHERE status='estimated' AND settled>?),0),
                       coalesce(sum(charged) FILTER (WHERE status='pending'),0),
                       coalesce(sum(charged),0),
                       min(ceiling) FILTER (WHERE started>?),
                       count(*) FILTER (WHERE ceiling IS NULL OR (status!='pending' AND settled IS NULL))
                FROM attempts LEFT JOIN vercel_balances ON attempt=id
                WHERE scope=? AND cycle=?""",
                (cutoff, cutoff, cutoff, self.scope, self.cycle)).fetchone()
            if incomplete:
                raise ProviderError("Incomplete free credit ledger. Stay local.")
            totals = {"confirmed": confirmed, "estimated": estimated, "pending": pending}
            settled = lifetime - pending
            remaining -= sum(totals.values())
            if ceiling is not None:
                remaining = min(remaining, ceiling - lifetime)
        else:
            totals = dict.fromkeys(("confirmed", "estimated", "pending"), 0)
            totals.update(db.execute("""SELECT status,sum(charged) FROM attempts
                WHERE scope=? AND cycle=? GROUP BY status""", (self.scope, self.cycle)))
            settled = totals["confirmed"] + totals["estimated"]
            remaining -= sum(totals.values())
        if self.max_units is not None:
            spent, = db.execute("SELECT coalesce(sum(charged),0) FROM attempts WHERE session=?",
                                (self.session,)).fetchone()
            remaining = min(remaining, self.max_units - spent)
        totals["remaining"] = 0 if blocked or now >= self.cycle else max(0, remaining)
        return totals, settled

    def budget(self) -> dict[str, str]:
        with self._transaction() as db:
            totals, _ = self._totals(db, time.time())
            return {k: format(Decimal(v) / _SCALE, "f") for k, v in totals.items()}

    def reserve(self, upper: Decimal, balance: Decimal, *, seconds: float) -> str:
        amount = _units(upper)
        with self._transaction() as db:
            now = time.time()
            if now + seconds >= self.cycle:
                raise ProviderError("Reconfirm the free balance and reset time.")
            totals, settled = self._totals(db, now)
            attempt = uuid.uuid4().hex
            if self.account.provider == "vultr":
                # The free-only endpoint throttles by account, including retries.
                calls, active = db.execute("""SELECT count(*),coalesce(sum(status='pending'),0)
                    FROM attempts WHERE scope=? AND started>?""", (self.scope, now - 60)).fetchone()
                if calls >= 30 or active >= 4:
                    raise ProviderError("Vultr free request limit reached.")
            else:
                verified = dollars(balance)
                if self.account.expires is None and verified > 5:
                    raise ProviderError("Balance exceeds the free allowance.")
                available = int(verified * _SCALE)
                if not amount or amount > totals["remaining"] or amount + totals["pending"] > available:
                    raise ProviderError("Insufficient verified free credits. Stay local.")
                # Provider balance reads can lag previously completed attempts.
                # Don't let several successful calls each spend the same snapshot.
                ceiling = available + settled
                if self.account.expires is None:
                    # Express each balance as a limit on lifetime charges so
                    # older spend aging out cannot release a newer balance.
                    db.execute("INSERT INTO vercel_balances(attempt,ceiling) VALUES(?,?)",
                               (attempt, ceiling))
                else:
                    db.execute("UPDATE cycles SET cap=min(cap,?) WHERE scope=? AND cycle=?",
                               (ceiling, self.scope, self.cycle))
            db.execute("""INSERT INTO attempts
                (id,scope,cycle,session,started,reserved,charged,status)
                VALUES(?,?,?,?,?,?,?,'pending')""",
                (attempt, self.scope, self.cycle, self.session, now, amount, amount))
        return attempt

    def identify(self, attempt: str, generation: str) -> None:
        with self._transaction() as db:
            db.execute("""UPDATE attempts SET generation=? WHERE scope=? AND cycle=? AND id=?
                AND status='pending'""", (generation, self.scope, self.cycle, attempt))

    def outstanding(self, limit: int = 1) -> list[tuple[str, str]]:
        with self._transaction() as db:
            return list(db.execute("""SELECT id,generation FROM attempts
                WHERE scope=? AND cycle=? AND status='pending' AND generation IS NOT NULL
                ORDER BY started LIMIT ?""", (self.scope, self.cycle, limit)))

    def settle(self, attempt: str, charge: Decimal, *, estimated: bool = False) -> None:
        actual = _units(charge)
        with self._transaction() as db:
            row = db.execute("""SELECT reserved,status FROM attempts WHERE id=? AND scope=?
                AND cycle=?""", (attempt, self.scope, self.cycle)).fetchone()
            if not row or row[1] != "pending":
                raise ProviderError("Invalid or already settled provider attempt.")
            db.execute("UPDATE attempts SET charged=?,status=? WHERE id=?",
                       (actual, "estimated" if estimated else "confirmed", attempt))
            if self.account.expires is None and self.account.provider != "vultr":
                db.execute("UPDATE vercel_balances SET settled=? WHERE attempt=?",
                           (time.time(), attempt))
            if actual > row[0]:
                db.execute("UPDATE cycles SET blocked=1 WHERE scope=? AND cycle=?",
                           (self.scope, self.cycle))
        if actual > row[0]:
            raise ProviderError("Charge exceeded reserved price. Cloud use suspended.")
