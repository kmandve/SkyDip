"""Offline tests for automatic SkyDip Vercel credit accounting."""

import sqlite3
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from dataclasses import replace
from decimal import Decimal as D
from types import SimpleNamespace

import pytest

from skydive_agent.skydip import ledger
from skydive_agent.skydip.ledger import Account, Ledger, ProviderError

DAY = 86400
AUTO = Account("vercel", "SkyDip", None, D("4.50"))


@pytest.fixture
def clock(monkeypatch):
    now = SimpleNamespace(seconds=1_800_000_000)
    monkeypatch.setattr(ledger, "time", SimpleNamespace(time=lambda: now.seconds))
    return now


@pytest.mark.parametrize("change", [
    {"provider": "unknown"}, {"provider": "vultr"}, {"account": "other"},
    {"account": "skydip"}, {"account": " SkyDip "}, {"cap": D("4.49")}, {"cap": D("5")},
    {"cap": "4.50"},
])
def test_automatic_account_is_fixed(change):
    with pytest.raises(ProviderError):
        replace(AUTO, **change)


def test_trailing_limit_across_restarts_and_window_boundaries(tmp_path, clock):
    path = tmp_path / "credits"
    first = Ledger(path, AUTO)
    first.settle(first.reserve(D("1"), D("5"), seconds=10), D("1"))
    clock.seconds += 31 * DAY
    second = Ledger(path, AUTO)
    second.settle(second.reserve(D("3.5"), D("5"), seconds=10), D("3.5"))
    assert first.budget()["remaining"] == "0"
    with pytest.raises(ProviderError):
        first.reserve(D(".01"), D("5"), seconds=10)

    clock.seconds += DAY
    restarted = Ledger(path, AUTO)
    assert restarted.budget() == {
        "confirmed": "3.5", "estimated": "0", "pending": "0", "remaining": "1",
    }
    with pytest.raises(ProviderError):
        restarted.reserve(D("1.01"), D("5"), seconds=10)
    first.reserve(D("1"), D("5"), seconds=10)
    assert restarted.budget()["remaining"] == "0"


@pytest.mark.parametrize("balance,upper", [("5", "3"), (".01", ".006")])
def test_concurrent_attempts_share_cap_and_balance(tmp_path, balance, upper):
    path = tmp_path / "credits"
    ledgers = [Ledger(path, AUTO) for _ in range(2)]

    def claim(book):
        try:
            return book.reserve(D(upper), D(balance), seconds=10)
        except ProviderError:
            return None

    with ThreadPoolExecutor(max_workers=2) as pool:
        attempts = [attempt for attempt in pool.map(claim, ledgers) if attempt]
    assert len(attempts) == 1
    assert D(Ledger(path, AUTO).budget()["pending"]) == D(upper)


def test_pending_and_settled_attempts_cannot_reuse_the_same_balance(tmp_path):
    path = tmp_path / "credits"
    first, second = Ledger(path, AUTO), Ledger(path, AUTO)
    a = first.reserve(D(".002"), D(".004"), seconds=10)
    b = second.reserve(D(".002"), D(".004"), seconds=10)
    second.settle(b, D(".0015"))
    assert first.budget()["remaining"] == "0.0005"
    with pytest.raises(ProviderError):
        first.reserve(D(".001"), D(".004"), seconds=10)
    first.settle(a, D(".0015"))
    assert Ledger(path, AUTO).budget()["remaining"] == "0.001"


def test_missing_balance_record_never_releases_a_reservation(tmp_path):
    path = tmp_path / "credits"
    book = Ledger(path, AUTO)
    book.reserve(D("3"), D("5"), seconds=10)
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("DROP TABLE vercel_balances")
    with pytest.raises(ProviderError):
        Ledger(path, AUTO).reserve(D("3"), D("5"), seconds=10)


def test_delayed_balance_and_decreased_balance_survive_restarts(tmp_path, clock):
    path = tmp_path / "credits"
    book = Ledger(path, AUTO)
    book.settle(book.reserve(D(".003"), D(".004"), seconds=10), D(".002"))
    assert book.budget()["remaining"] == "0.002"
    with pytest.raises(ProviderError):
        book.reserve(D(".003"), D(".004"), seconds=10)
    clock.seconds += 31 * DAY
    # A lower verified balance also binds after the older reservation ages out.
    attempt = book.reserve(D(".0009"), D(".001"), seconds=10)
    book.settle(attempt, D(".0008"), estimated=True)
    clock.seconds += DAY
    restarted = Ledger(path, AUTO)
    assert restarted.budget() == {
        "confirmed": "0", "estimated": "0.0008", "pending": "0", "remaining": "0.0002",
    }
    with pytest.raises(ProviderError):
        restarted.reserve(D(".0003"), D(".001"), seconds=10)
    clock.seconds += 31 * DAY
    assert restarted.budget()["remaining"] == "4.5"
    restarted.reserve(D("4.5"), D("5"), seconds=10)


def test_pending_survives_and_late_settlement_counts_from_confirmation(tmp_path, clock):
    path = tmp_path / "credits"
    book = Ledger(path, AUTO)
    attempt = book.reserve(D("2"), D("5"), seconds=10)
    book.identify(attempt, "gen_trial")
    clock.seconds += 40 * DAY
    restarted = Ledger(path, AUTO)
    assert restarted.outstanding() == [(attempt, "gen_trial")]
    assert restarted.budget()["remaining"] == "2.5"
    with pytest.raises(ProviderError):
        restarted.reserve(D("1"), D("2.99"), seconds=10)
    restarted.settle(attempt, D(".75"))
    assert book.budget() == {
        "confirmed": "0.75", "estimated": "0", "pending": "0", "remaining": "3.75",
    }
    with pytest.raises(ProviderError):
        book.settle(attempt, D("0"))
    assert not restarted.outstanding()


def test_overrun_is_accounted_for_and_blocks_further_use(tmp_path, clock):
    path = tmp_path / "credits"
    book = Ledger(path, AUTO)
    attempt = book.reserve(D(".01"), D("5"), seconds=10)
    with pytest.raises(ProviderError, match="exceeded"):
        book.settle(attempt, D(".0100000000001"))
    assert book.budget()["confirmed"] == "0.010000000001"
    clock.seconds += 40 * DAY
    restarted = Ledger(path, AUTO)
    assert restarted.budget()["remaining"] == "0"
    with pytest.raises(ProviderError):
        restarted.reserve(D(".001"), D("5"), seconds=10)


@pytest.mark.parametrize("balance", [None, False, "NaN", "-1", "0", "0.00099999999999", "5.01"])
def test_each_request_requires_an_adequate_verified_free_balance(tmp_path, balance):
    book = Ledger(tmp_path / "credits", AUTO)
    book.settle(book.reserve(D(".01"), D("5"), seconds=10), D(".01"))
    with pytest.raises(ProviderError):
        book.reserve(D(".001"), balance, seconds=10)
    assert book.budget()["pending"] == "0"


def test_session_cap_and_existing_dated_accounts_are_preserved(tmp_path, clock):
    path = tmp_path / "credits"
    dated = replace(AUTO, expires=clock.seconds + DAY)
    Ledger(path, dated)
    with pytest.raises(ProviderError, match="active credit cycle"):
        Ledger(path, AUTO)
    clock.seconds += DAY
    book = Ledger(path, AUTO, max_usd=D(".02"))
    with pytest.raises(ProviderError, match="active credit cycle"):
        Ledger(path, replace(dated, expires=clock.seconds + DAY))
    book.reserve(D(".019"), D("5"), seconds=10)
    assert book.budget()["remaining"] == "0.001"
    with pytest.raises(ProviderError):
        book.reserve(D(".002"), D("5"), seconds=10)
    assert Ledger(path, AUTO).budget()["remaining"] == "4.481"
    other = replace(dated, account="other", expires=clock.seconds + DAY)
    assert Ledger(path, other).budget()["remaining"] == "4.5"
