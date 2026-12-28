"""Local task state and verified spreadsheet previews for SkyDip.

These helpers own no input devices, files, network connections or model sessions.
Use one TaskState on the session event loop. Only committed instructions may
change it. Model output is a proposal, never evidence that a change succeeded.
"""
from __future__ import annotations

import asyncio
import csv
import io
import json
import math
import re
import time
from collections import Counter, defaultdict
from collections.abc import Awaitable, Callable, Iterable
from copy import deepcopy
from dataclasses import dataclass
from datetime import date
from typing import Any, Literal, TypeVar


_Evidence = TypeVar("_Evidence")
_Decision = TypeVar("_Decision")


class WorkflowError(ValueError):
    """An expected workflow failure suitable for showing without user content."""


def _text(value: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise WorkflowError("Expected a non-empty instruction or identifier.")
    return value.strip()


def _ids(values: Iterable[str]) -> set[str]:
    if not isinstance(values, (list, tuple, set, frozenset)):
        raise WorkflowError("Provide a list of identifiers.")
    return {_text(item) for item in values}


def _record(value: dict) -> dict:
    if not isinstance(value, dict) or not all(isinstance(key, str) and key for key in value):
        raise WorkflowError("Expected named fields.")
    try:
        # Detach nested data from the caller. Reject NaN and non-JSON objects.
        return json.loads(json.dumps(value, allow_nan=False))
    except (TypeError, ValueError, RecursionError) as exc:
        raise WorkflowError("Expected finite, structured fields.") from exc


def _matches(expected: dict, actual: dict) -> bool:
    # Python's True == 1 would incorrectly certify a numeric change as a flag.
    if not expected.keys() <= actual.keys():
        return False
    fields = {k: actual[k] for k in expected}
    return json.dumps(expected, sort_keys=True) == json.dumps(fields, sort_keys=True)


@dataclass
class _Step:
    revision: int
    operation: str
    target: str
    expected: dict
    depends_on: frozenset[str]
    status: Literal["prepared", "dispatched", "unknown", "verified", "review", "failed", "cancelled"] = "prepared"


class TaskState:
    """Bounded proof of progress, independent of the model's rolling context.

    Call dispatch immediately before a possible effect. A dropped reply blocks
    further effects until freshly observed. For read-only checks, propose may
    be followed directly by observe. Never serialize this local state to disk.
    """

    def __init__(
        self, goal: str, *, constraints: dict | None = None, exclude: Iterable[str] = (),
        max_steps: int = 128, max_decisions: int = 12, timeout: float = 300,
        clock: Callable[[], float] = time.monotonic,
    ):
        if (type(max_steps) is not int or max_steps < 1 or type(max_decisions) is not int
                or max_decisions < 0 or type(timeout) not in (int, float)
                or not math.isfinite(timeout) or timeout <= 0):
            raise WorkflowError("Invalid task limits.")
        self.goal = _text(goal)
        self.revision = 1
        self._constraints = _record({} if constraints is None else constraints)
        self._excluded = _ids(exclude)
        self._steps: dict[str, _Step] = {}
        self._instructions: list[str] = []
        self._max_steps = max_steps
        self._decisions_left = max_decisions
        self._clock = clock
        self._deadline = clock() + timeout
        self._state = "active"
        self._pending: asyncio.Future | None = None

    async def prepare(
        self, read: Callable[[], _Evidence], decide: Callable[[], Awaitable[_Decision]], *, revision: int,
    ) -> tuple[_Evidence, _Decision]:
        """Overlap a bounded, read-only local index with one independent decision.

        The caller validates the returned decision before proposing any effect.
        Input data must be a snapshot. On cancellation the read can finish in a
        worker, but the stale result cannot be consumed or update this task.
        """
        self._check(revision)
        if self._pending is not None:
            raise WorkflowError("An independent decision is already pending.")
        if not self._decisions_left:
            raise WorkflowError("Decision limit reached. Check the remaining items.")
        self._decisions_left -= 1
        decision = asyncio.ensure_future(decide())
        index = asyncio.create_task(asyncio.to_thread(read))
        pending = self._pending = asyncio.gather(index, decision)
        try:
            async with asyncio.timeout(self._deadline - self._clock()):
                evidence, answer = await pending
            self._check(revision)
            return evidence, answer
        except TimeoutError:
            self._check(revision)
            raise WorkflowError("The decision timed out. No change was made.") from None
        finally:
            index.cancel()
            decision.cancel()
            if self._pending is pending:
                self._pending = None

    def _check(self, revision: int) -> None:
        if type(revision) is not int or revision != self.revision:
            raise WorkflowError("The instruction has changed.")
        if self._state != "active":
            raise WorkflowError("This task is no longer active.")
        if self._clock() >= self._deadline:
            self._invalidate()
            self._state = "expired"
            raise WorkflowError("Time limit reached. Check the remaining items.")

    def _invalidate(self) -> None:
        self.revision += 1
        if self._pending is not None:
            self._pending.cancel()
            self._pending = None
        for step in self._steps.values():
            if step.status == "prepared":
                step.status = "cancelled"
            elif step.status == "dispatched":
                step.status = "unknown"

    def correct(
        self, instruction: str, *, exclude: Iterable[str] = (), constraints: dict | None = None,
    ) -> int:
        self._check(self.revision)
        instruction = _text(instruction)
        changes = _record({} if constraints is None else constraints)
        additions = _ids(exclude)
        if len(self._instructions) >= self._max_steps:
            raise WorkflowError("Correction limit reached. Start a fresh task.")
        self._invalidate()
        self._excluded.update(additions)
        self._constraints.update(changes)
        self._instructions.append(instruction)
        for step in self._steps.values():
            if step.status == "verified" and (
                step.target in self._excluded or step.depends_on.intersection(changes)
            ):
                step.status = "review"
        return self.revision

    def propose(
        self, command_id: str, operation: str, target: str, expected: dict, *,
        revision: int, depends_on: Iterable[str] = (),
    ) -> None:
        self._check(revision)
        command_id, operation, target = map(_text, (command_id, operation, target))
        evidence = _record(expected)
        if not evidence:
            raise WorkflowError("A verifiable outcome is required.")
        if target in self._excluded:
            raise WorkflowError("This target is excluded.")
        if command_id in self._steps:
            raise WorkflowError("Duplicate command.")
        if len(self._steps) >= self._max_steps:
            raise WorkflowError("Step limit reached. Check the remaining items.")
        self._steps[command_id] = _Step(revision, operation, target, evidence, frozenset(_ids(depends_on)))

    def _step(self, command_id: str, revision: int, *statuses: str) -> _Step:
        self._check(revision)
        step = self._steps.get(command_id)
        if step is None or step.revision != revision or step.status not in statuses:
            raise WorkflowError("The command is no longer pending.")
        return step

    def dispatch(self, command_id: str, *, revision: int) -> None:
        step = self._step(command_id, revision, "prepared")
        if any(s.status in ("dispatched", "unknown", "failed") for s in self._steps.values()):
            raise WorkflowError("Resolve the prior effect before making another change.")
        step.status = "dispatched"

    def unknown(self, command_id: str, *, revision: int) -> None:
        self._step(command_id, revision, "dispatched").status = "unknown"

    def observe(self, command_id: str, actual: dict, *, revision: int) -> bool:
        step = self._step(command_id, revision, "prepared", "dispatched")
        ok = _matches(step.expected, _record(actual))
        step.status = "verified" if ok else "failed"
        return ok

    def reconcile(self, command_id: str, fresh: dict, *, revision: int) -> bool:
        """Re-read an unknown effect under the new scope. Never replay it."""
        self._check(revision)
        step = self._steps.get(command_id)
        if step is None or step.status != "unknown":
            raise WorkflowError("No uncertain effect to reconcile.")
        if not _matches(step.expected, _record(fresh)):
            step.status = "failed"
            return False
        # An earlier revision may have affected an item outside today's scope.
        step.status = "review" if step.revision != revision else "verified"
        return True

    def pause(self) -> None:
        self._check(self.revision)
        self._invalidate()
        self._state = "paused"

    def resume(self) -> int:
        if self._state != "paused":
            raise WorkflowError("Only a paused task can resume.")
        self._state = "active"
        self._check(self.revision)
        return self.revision

    def stop(self) -> None:
        if self._state != "stopped":
            self._invalidate()
            self._state = "stopped"

    def snapshot(self) -> dict[str, Any]:
        return {
            "goal": self.goal, "revision": self.revision, "status": self._state,
            "instructions": list(self._instructions), "constraints": deepcopy(self._constraints),
            "exclude": sorted(self._excluded), "steps_remaining": self._max_steps - len(self._steps),
            "seconds_remaining": max(0, self._deadline - self._clock()),
            "decisions_remaining": self._decisions_left,
            "steps": {
                cid: {"operation": s.operation, "target": s.target, "revision": s.revision,
                      "expected": deepcopy(s.expected), "status": s.status}
                for cid, s in self._steps.items()
            },
        }


_MAX_BYTES = 2 * 1024 * 1024
_OUTPUT = ("skydip_status", "skydip_outstanding", "skydip_note")


def _parse_csv(text: str, required: set[str]) -> tuple[list[str], dict[str, int], list[list[str]]]:
    if not isinstance(text, str) or "\x00" in text:
        raise WorkflowError("Choose a UTF-8 CSV file.")
    try:
        if len(text) > _MAX_BYTES or len(text.encode("utf-8")) > _MAX_BYTES:
            raise WorkflowError("CSV files may be up to 2 MiB each.")
    except UnicodeEncodeError as exc:
        raise WorkflowError("Choose a UTF-8 CSV file.") from exc
    reader = csv.reader(io.StringIO(text.removeprefix("\ufeff"), newline=""), strict=True)
    try:
        header = next(reader, [])
        names = [key.strip().lower().replace(" ", "_") for key in header]
        index = {key: n for n, key in enumerate(names)}
        if not required <= index.keys():
            raise WorkflowError("Required CSV columns include " + ", ".join(sorted(required)) + ".")
        if not all(names) or len(header) > 64 or len(index) != len(header) or set(index).intersection(_OUTPUT):
            raise WorkflowError("Use unique original column names and at most 64 columns.")
        rows = []
        for row in reader:
            if not row:
                continue
            if len(row) != len(header):
                raise WorkflowError(f"Check the number of cells near line {reader.line_num}.")
            if len(rows) >= 25_000:
                raise WorkflowError("CSV files may have up to 25,000 data rows.")
            rows.append(row)
        return header, index, rows
    except csv.Error as exc:
        raise WorkflowError(f"Check CSV quoting or field length near line {reader.line_num}.") from exc


def _date(text: str) -> date:
    if not isinstance(text, str) or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", text):
        raise WorkflowError("Use YYYY-MM-DD dates.")
    try:
        return date.fromisoformat(text)
    except ValueError as exc:
        raise WorkflowError("Check the calendar date.") from exc


def _cents(text: str) -> int:
    if not re.fullmatch(r"-?[0-9]{1,14}(?:\.[0-9]{1,2})?", text):
        raise WorkflowError("Check the amount. Use a decimal point and at most two fractional digits.")
    whole, _, fraction = text.lstrip("-").partition(".")
    cents = int(whole) * 100 + int(fraction.ljust(2, "0"))
    return -cents if text.startswith("-") else cents


@dataclass(frozen=True)
class _Invoice:
    key: str
    due: date | None
    outstanding: int | None
    issue: str


class InvoiceIndex:
    """One indexed join, reusable for corrections without rereading a file.

    Required fields are invoice_id, due_date, amount on invoices and invoice_id,
    amount on payments. Dates are ISO. A negative payment is a refund. Without
    paid_date the input is taken as a snapshot through the chosen date.
    """

    def __init__(self, invoices: str, payments: str, *, as_of: str):
        self._cutoff = _date(as_of)
        self._header, columns, self._source = _parse_csv(invoices, {"invoice_id", "due_date", "amount"})
        _, fields, transfers = _parse_csv(payments, {"invoice_id", "amount"})
        if not self._source:
            raise WorkflowError("The invoice sheet is empty.")
        keys = [row[columns["invoice_id"]].strip() for row in self._source]
        occurrences = Counter(keys)
        paid: dict[str, int] = defaultdict(int)
        issues: dict[str, str] = {}
        self._exceptions: list[str] = []
        payment_ids = (Counter(row[fields["payment_id"]].strip() for row in transfers)
                       if "payment_id" in fields else None)
        for n, row in enumerate(transfers, start=2):
            key = row[fields["invoice_id"]].strip()
            if not key:
                raise WorkflowError(f"Payment row {n} is missing its invoice ID.")
            if key not in occurrences:
                self._exceptions.append(f"Payment row {n} has no matching invoice.")
                continue
            try:
                if payment_ids is not None:
                    payment_id = row[fields["payment_id"]].strip()
                    if not payment_id or payment_ids[payment_id] != 1:
                        raise WorkflowError("Provide a unique payment ID.")
                if "paid_date" in fields and _date(row[fields["paid_date"]].strip()) > self._cutoff:
                    continue
                paid[key] += _cents(row[fields["amount"]].strip())
            except WorkflowError as exc:
                issues[key] = f"Payment row {n}. {exc}"
        self._keys = set(occurrences)
        self._invoices: list[_Invoice] = []
        for n, (row, key) in enumerate(zip(self._source, keys), start=2):
            try:
                if not key or occurrences[key] > 1:
                    raise WorkflowError("Provide a unique invoice ID.")
                if key in issues:
                    raise WorkflowError(issues[key])
                due = _date(row[columns["due_date"]].strip())
                amount = _cents(row[columns["amount"]].strip())
                if amount <= 0 or paid[key] < 0:
                    raise WorkflowError("Check the invoice amount and refunds.")
                item = _Invoice(key, due, max(0, amount - paid[key]), "")
            except WorkflowError as exc:
                self._exceptions.append(f"Invoice row {n}. {exc}")
                item = _Invoice(key, None, None, str(exc))
            self._invoices.append(item)

    def preview(self, *, month: str | None = None, exclude: Iterable[str] = ()) -> dict[str, Any]:
        """Build and check a new CSV in memory. Original cells stay unmodified."""
        skip = _ids(exclude)
        if skip - self._keys:
            raise WorkflowError("An excluded ID has no matching invoice. Check the spelling.")
        first = None
        if month is not None:
            if not isinstance(month, str):
                raise WorkflowError("Use YYYY-MM for the due month.")
            first = _date(month + "-01")
        output = io.StringIO(newline="")
        writer = csv.writer(output)
        writer.writerow([*self._header, *_OUTPUT])
        for row, item in zip(self._source, self._invoices):
            balance = ""
            if item.outstanding is not None:
                balance = f"{item.outstanding // 100}.{item.outstanding % 100:02}"
            if item.due is None:
                status = "review"
            elif item.key in skip:
                status = "skipped"
            elif first and item.due.replace(day=1) != first:
                status = "outside_scope"
            elif not item.outstanding:
                status = "paid"
            elif item.due >= self._cutoff:
                status = "not_yet_due"
            else:
                status = "overdue"
            writer.writerow([*row, status, balance, item.issue])

        preview = output.getvalue()
        ids = self._verify(preview, month, skip)
        return {"csv": preview, "ids": ids, "exceptions": list(self._exceptions),
                "total": len(self._source), "selected": len(ids), "verified": True}

    def _verify(self, preview: str, month: str | None, skip: set[str]) -> list[str]:
        """Scan the serialized copy for accidentally changed, missing or extra rows."""
        reader = csv.reader(io.StringIO(preview, newline=""), strict=True)
        if next(reader, []) != [*self._header, *_OUTPUT]:
            raise WorkflowError("The output header changed unexpectedly.")
        ids = []
        for original, item in zip(self._source, self._invoices):
            row = next(reader, [])
            if len(row) != len(original) + 3 or row[:-3] != original:
                raise WorkflowError("The output changed an original cell.")
            eligible = (
                item.key not in skip and item.due is not None and item.due < self._cutoff
                and (month is None or item.due.isoformat()[:7] == month)
                and item.outstanding is not None and item.outstanding > 0
            )
            amount = _cents(row[-2]) if row[-2] else None
            if amount != item.outstanding or row[-1] != item.issue:
                raise WorkflowError("Balance or review note mismatch.")
            if eligible != (row[-3] == "overdue"):
                raise WorkflowError("Selection mismatch. Review the source data.")
            if eligible:
                ids.append(item.key)
        if next(reader, None) is not None:
            raise WorkflowError("Unexpected extra rows in the output.")
        return ids


def reconcile_csv(
    invoices: str, payments: str, *, as_of: str, month: str | None = None, exclude: Iterable[str] = (),
) -> dict[str, Any]:
    """Return a local preview from caller-selected CSV text. No paths are accepted."""
    return InvoiceIndex(invoices, payments, as_of=as_of).preview(month=month, exclude=exclude)
