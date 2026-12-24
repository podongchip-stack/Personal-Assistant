import datetime as dt

from app.schemas import HealthLogIn
from app.tools import run_tool


def test_summary_comparison_is_computed_by_the_server(store):
    for day, hours in ((1, 6.0), (2, 7.0), (8, 7.5), (9, 8.0)):
        store.create("health_log", HealthLogIn(kind="sleep", date=dt.date(2026, 3, day), sleep_hours=hours))
    turn_id = store.start_turn("compare")
    args = {"kind": "sleep", "start": "2026-03-08", "end": "2026-03-14"}
    compare = {"compare_start": "2026-03-01", "compare_end": "2026-03-07"}
    result = run_tool(store, "summarize_health", args | compare, turn_id, 50)
    assert result["period_minus_compared_to"] == {"sleep_hours": {"avg": 1.25, "sum": 2.5}}
    assert "error" in run_tool(store, "summarize_health", args | {"compare_start": "2026-03-01"}, turn_id, 50)


def test_list_reports_how_many_rows_were_left_out(store):
    for day in range(1, 6):
        store.create("health_log", HealthLogIn(kind="meal", date=dt.date(2026, 3, day), note="밥"))
    turn_id = store.start_turn("list")
    result = run_tool(store, "list_health_logs", {"start": "2026-03-01", "end": "2026-03-31"}, turn_id, 3)
    assert (result["total"], result["returned"], len(result["entries"])) == (5, 3, 3)
