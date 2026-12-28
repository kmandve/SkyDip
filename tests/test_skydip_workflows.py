"""Offline regression fixtures use synthetic data and have no desktop authority."""
import asyncio
import csv
import io
import json
import threading
from pathlib import Path

import pytest

from skydive_agent.config import ContextConfig
from skydive_agent.context.memory import SharedKVCacheMemory32K
from skydive_agent.skydip.workflows import InvoiceIndex, TaskState, WorkflowError, reconcile_csv


INVOICES = """\ufeffInvoice ID,Due Date,amount,note
A,2026-06-01,10.05,"=SUM(10,0.05)"
B,2026-06-15,12.00,paid
C,2026-06-30,16.25,"first line
second line"
D,2026-07-01,2,today
E,2026-05-31,10,May
F,2026-06-14,99,skipped
G,2026-06-06,10,refund
H,2026-06-01,42,payment after cutoff
"""
PAYMENTS = """invoice_id,amount,paid_date,payment_id
B,10,2026-05-01,1
B,2,2026-06-20,2
A,10.04,2026-06-02,3
G,10,2026-06-05,4
G,-3.50,2026-06-05,5
H,42,2026-07-02,6
"""
AS_OF = "2026-07-01"


def test_join_preserves_cells_and_matches_reviewed_ids_only():
    result = reconcile_csv(INVOICES, PAYMENTS, as_of=AS_OF, month="2026-06", exclude=["F"])
    assert result["ids"] == ["A", "C", "G", "H"]
    assert result["verified"] and result["total"] == 8 and result["selected"] == 4
    assert result["exceptions"] == []
    rows = list(csv.reader(io.StringIO(result["csv"])))
    assert [row[:-3] for row in rows] == list(csv.reader(io.StringIO(INVOICES.lstrip("\ufeff"))))
    assert [row[-3:] for row in rows[1:]] == [
        ["overdue", "0.01", ""], ["paid", "0.00", ""], ["overdue", "16.25", ""],
        ["outside_scope", "2.00", ""], ["outside_scope", "10.00", ""], ["skipped", "99.00", ""],
        ["overdue", "3.50", ""], ["overdue", "42.00", ""],
    ]


def test_change_scope_reuses_index_and_declines_misspelled_id():
    index = InvoiceIndex(INVOICES, PAYMENTS, as_of=AS_OF)
    assert index.preview()["ids"] == ["A", "C", "E", "F", "G", "H"]
    assert index.preview(month="2026-05")["ids"] == ["E"]
    assert index.preview(month="2026-07")["ids"] == []
    assert index.preview(exclude=["C", "H"])["ids"] == ["A", "E", "F", "G"]
    with pytest.raises(WorkflowError, match="excluded ID"):
        index.preview(exclude=["missing"])


def test_invalid_amount_date_duplicates_missing_and_orphan_are_reported():
    invoices = """invoice_id,due_date,amount
D,2026-06-01,9
D,2026-06-02,9
,2026-06-01,8
E,06/01/2026,9
F,2026-06-01,12.345
G,,22
H,2026-06-01,3
I,2026-06-01,3
J,2026-06-01,9
K,2026-06-01,9
L,2026-06-01,9
"""
    payments = """invoice_id,amount,payment_id
Z,1,orphan
H,nan,wrong
I,-12,negative
J,2,repeated
K,5,repeated
"""
    result = reconcile_csv(invoices, payments, as_of=AS_OF)
    assert result["ids"] == ["L"]
    assert len(result["exceptions"]) == 11
    assert sum(row[-3] == "review" for row in csv.reader(io.StringIO(result["csv"]))) == 10


@pytest.mark.parametrize("value", [
    "2026-13-01", "2026-02-29", "20260304", "", None, "2026-W01-2", 20260101,
])
def test_bad_cutoff(value):
    with pytest.raises(WorkflowError):
        reconcile_csv(INVOICES, PAYMENTS, as_of=value)


@pytest.mark.parametrize("value", ["2026-00", "2026-7", "2026-06-01", False, ""])
def test_bad_month(value):
    with pytest.raises(WorkflowError):
        reconcile_csv(INVOICES, PAYMENTS, as_of=AS_OF, month=value)


@pytest.mark.parametrize("value", [
    "invoice_id,amount,invoice_id\nA,5,A", "invoice_id,amount,skydip_status\nA,5,OK",
    "invoice_id,amount\nA,5,x", "invoice_id,amount\n,10", "invoice_id,amount\nA,\"unclosed",
    "not csv", "a\0b", "/Users/example/input.csv", "invoice_id,amount\nA,5\n" * 26000,
])
def test_malformed_and_unselected_data(value):
    with pytest.raises(WorkflowError):
        reconcile_csv(INVOICES, value, as_of=AS_OF)


def test_byte_limit_and_invalid_exclusion_types():
    with pytest.raises(WorkflowError):
        reconcile_csv("☀" * 800000, PAYMENTS, as_of=AS_OF)
    for value in ["A", {"A": True}, [1]]:
        with pytest.raises(WorkflowError):
            reconcile_csv(INVOICES, PAYMENTS, as_of=AS_OF, exclude=value)


def test_independent_readback_rejects_deleted_extra_mutated_and_misselected_rows():
    index = InvoiceIndex(INVOICES, PAYMENTS, as_of=AS_OF)
    preview = index.preview()["csv"]
    for altered in [preview.replace("overdue", "paid"), preview.replace("paid,", "overdue,"),
                    preview.replace("=SUM", "=OTHER"), preview.replace("0.01", "1.01"), preview + "extra\n",
                    preview[:preview.rfind("H,")]]:
        with pytest.raises(WorkflowError):
            index._verify(altered, None, set())


def test_task_exclusion_survives_repeated_context_compaction():
    state = TaskState("Select open invoices")
    revision = state.correct("Skip IL17", exclude=["IL17"], constraints={"month": "2026-06"})
    context = SharedKVCacheMemory32K("Summarize.", ContextConfig())
    context.set_server_max_model_len(8192)
    context.append_user("Skip IL17")
    context.append_assistant("Understood")
    events = 0
    for _ in range(100):
        events += context.append_user("Another observation. " * 65)
        context.append_assistant("Checked.")
    assert events >= 2
    assert "IL17" not in str(context.messages())
    with pytest.raises(WorkflowError, match="excluded"):
        state.propose("1", "edit", "IL17", {"selected": True}, revision=revision)
    assert state.snapshot()["exclude"] == ["IL17"]


def test_state_rejects_stale_evidence_affected_work_and_duplicate_dispatch():
    state = TaskState("Reconcile")
    state.propose("1", "highlight", "IL17", {"selected": True}, revision=1)
    state.dispatch("1", revision=1)
    with pytest.raises(WorkflowError):
        state.dispatch("1", revision=1)
    assert state.observe("1", {"selected": True}, revision=1)
    state.propose("2", "read", "IL18", {"count": 10}, revision=1)
    assert state.observe("2", {"count": 10}, revision=1)
    state.propose("3", "highlight", "IL19", {"selected": True}, revision=1, depends_on=["month"])
    assert state.observe("3", {"selected": True}, revision=1)
    state.propose("4", "highlight", "IL20", {"selected": True}, revision=1)
    assert state.correct("June only. Skip IL17.", constraints={"month": 6}, exclude=["IL17"]) == 2
    with pytest.raises(WorkflowError):
        state.observe("4", {"selected": True}, revision=1)
    with pytest.raises(WorkflowError):
        state.propose("4", "highlight", "IL20", {"selected": True}, revision=2)
    statuses = [step["status"] for step in state.snapshot()["steps"].values()]
    assert statuses == ["review", "verified", "review", "cancelled"]


def test_untrusted_patch_cannot_change_facts_and_a_wrong_save_blocks_dispatch():
    params, required = {"scope": ["A"]}, {"saved": True}
    state = TaskState("Save A", constraints=params)
    state.propose("save", "save", "A", required, revision=1)
    params["scope"].append("B")
    required["saved"] = False
    view = state.snapshot()
    view["steps"]["save"]["expected"]["saved"] = False
    assert state.snapshot()["constraints"]["scope"] == ["A"]
    assert json.dumps(state.snapshot(), allow_nan=False)
    state.dispatch("save", revision=1)
    assert not state.observe("save", {"saved": 1}, revision=1)
    state.propose("edit", "edit", "B", {"text": "changed"}, revision=1)
    with pytest.raises(WorkflowError, match="prior effect"):
        state.dispatch("edit", revision=1)


def test_lost_ack_then_late_result_requires_fresh_proof():
    state = TaskState("Save A")
    state.propose("1", "save", "A", {"version": 2}, revision=1)
    state.dispatch("1", revision=1)
    state.unknown("1", revision=1)
    with pytest.raises(WorkflowError):
        state.observe("1", {"version": 2}, revision=1)
    state.correct("Only B", exclude=["A"])
    state.propose("2", "save", "B", {"version": 4}, revision=2)
    with pytest.raises(WorkflowError):
        state.observe("1", {"version": 2}, revision=1)
    with pytest.raises(WorkflowError):
        state.dispatch("2", revision=2)
    assert state.reconcile("1", {"version": 2, "saved": True}, revision=2)
    assert state.snapshot()["steps"]["1"]["status"] == "review"
    state.dispatch("2", revision=2)
    assert state.observe("2", {"version": 4}, revision=2)


def test_explicit_resume_global_limits_and_terminal_stop():
    clock = [1.0]
    state = TaskState("edit", max_steps=1, clock=lambda: clock[0], timeout=8)
    state.propose("1", "edit", "A", {"ok": True}, revision=1)
    state.pause()
    with pytest.raises(WorkflowError):
        state.dispatch("1", revision=1)
    assert state.resume() == 2
    with pytest.raises(WorkflowError, match="Step limit"):
        state.propose("2", "edit", "B", {"ok": True}, revision=2)
    clock[0] += 8
    with pytest.raises(WorkflowError, match="Time limit"):
        state.correct("New work")
    assert state.snapshot()["status"] == "expired"
    state.stop()
    with pytest.raises(WorkflowError):
        state.resume()


def test_hard_jobs_overlap_indexing_with_a_single_decision():
    async def run():
        state = TaskState("June")
        started = threading.Event()
        request_count = 0

        async def rule():
            nonlocal request_count
            request_count += 1
            assert await asyncio.to_thread(started.wait, 1)
            return "2026-06"

        def read():
            started.set()
            return InvoiceIndex(INVOICES, PAYMENTS, as_of=AS_OF)

        index, month = await state.prepare(read, rule, revision=1)
        assert request_count == 1
        assert index.preview(month=month)["ids"] == ["A", "C", "F", "G", "H"]

    asyncio.run(run())


@pytest.mark.parametrize("action", ["correct", "stop", "pause"])
def test_cancel_delayed_model_work(action):
    async def run():
        state = TaskState("June")
        started = asyncio.Event()
        exited = asyncio.Event()

        async def rule():
            started.set()
            try:
                await asyncio.sleep(30)
            finally:
                exited.set()

        running = asyncio.create_task(state.prepare(lambda: "A", rule, revision=1))
        await started.wait()
        if action == "correct":
            state.correct("July")
        else:
            getattr(state, action)()
        with pytest.raises(asyncio.CancelledError):
            await running
        assert exited.is_set()
        with pytest.raises(WorkflowError):
            await state.prepare(lambda: "A", rule, revision=1)

    asyncio.run(run())


def test_session_reconciles_selected_contents_offline(tmp_path):
    from skydive_agent.skydip.server import Invalid, Session

    session = Session(tmp_path / "unused.sqlite")
    request = {"invoices": INVOICES, "payments": PAYMENTS, "as_of": AS_OF,
               "month": "2026-06", "exclude": ["F"]}
    result = asyncio.run(session.handle("reconcile", request))
    assert result["ids"] == ["A", "C", "G", "H"]
    assert not any(tmp_path.iterdir())
    with pytest.raises(Invalid):
        asyncio.run(session.handle("reconcile", {**request, "month": "June"}))
    assert session.provider is None


def test_uncertain_effect_with_mismatched_readback_fails_closed():
    state = TaskState("Save")
    state.propose("A", "save", "A", {"version": 5}, revision=1)
    state.dispatch("A", revision=1)
    state.pause()
    revision = state.resume()
    assert not state.reconcile("A", {"version": 4}, revision=revision)
    state.propose("B", "save", "B", {"version": 7}, revision=revision)
    with pytest.raises(WorkflowError):
        state.dispatch("B", revision=revision)


def test_parallel_task_deadline_is_not_reset_by_correction():
    async def run():
        now = [0.0]
        state = TaskState("Find", timeout=30, clock=lambda: now[0])
        now[0] += 29
        revision = state.correct("Only unpaid")

        async def blocked():
            now[0] += 2
            return "late"

        with pytest.raises(WorkflowError, match="Time limit"):
            await state.prepare(lambda: (), blocked, revision=revision)
        assert state.snapshot()["status"] == "expired"

    asyncio.run(run())


@pytest.mark.parametrize("limit", [0, 1])
def test_decision_limit_is_literal_and_survives_corrections(limit):
    state = TaskState("Review", max_decisions=limit)
    calls = []

    async def decide():
        calls.append(True)
        return 42

    async def run():
        if limit:
            assert await state.prepare(lambda: 7, decide, revision=1) == (7, 42)
        revision = state.correct("Skip IL17", exclude=["IL17"])
        with pytest.raises(WorkflowError, match="Decision limit"):
            await state.prepare(lambda: 8, decide, revision=revision)
        assert state.snapshot()["decisions_remaining"] == 0
        assert len(calls) == limit

    asyncio.run(run())


def test_readme_comparison_and_correction():
    sample = Path(__file__).resolve().parents[1] / "examples" / "skydip"
    invoices = (sample / "invoices.csv").read_text(encoding="utf-8")
    payments = (sample / "payments.csv").read_text(encoding="utf-8")
    index = InvoiceIndex(invoices, payments, as_of="2026-07-01")
    first = index.preview(month="2026-06")
    assert first["verified"] and first["ids"] == ["I-14", "I-16"]
    assert len(first["exceptions"]) == 1
    rows = {r["invoice_id"]: r for r in csv.DictReader(io.StringIO(first["csv"]))}
    assert rows["I-14"]["skydip_outstanding"] == "350.00"
    assert rows["I-18"]["skydip_status"] == "review"
    assert index.preview(month="2026-06", exclude=["I-14"])["ids"] == ["I-16"]
