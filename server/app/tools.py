import datetime as dt
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

from pydantic import Field, ValidationError

from app.schemas import EventIn, EventPatch, HealthKind, HealthLogIn, HealthLogPatch, Input, SummaryKind
from app.store import InvalidInput, NotFound, Store, describe_errors


class EntryId(Input):
    id: int = Field(description="Entry id from a list tool or an earlier tool result")


class UpdateEvent(EventPatch, EntryId):
    pass


class UpdateHealthLog(HealthLogPatch, EntryId):
    pass


class DateRange(Input):
    start: dt.date = Field(description="First day, YYYY-MM-DD")
    end: dt.date = Field(description="Last day, inclusive, YYYY-MM-DD")


class ListHealthLogs(DateRange):
    kind: HealthKind | None = None


class SummarizeHealth(DateRange):
    kind: SummaryKind
    compare_start: dt.date | None = Field(None, description="First day of a second period to compare with")
    compare_end: dt.date | None = Field(None, description="Last day of the second period")


@dataclass(frozen=True)
class Tool:
    description: str
    args: type[Input]
    run: Callable[[Store, Any, int, int], dict[str, Any]]


def _listing(rows: list[dict[str, Any]], limit: int) -> dict[str, Any]:
    return {"total": len(rows), "returned": min(len(rows), limit), "entries": rows[:limit]}


def _update(entity: str) -> Callable[[Store, Any, int, int], dict[str, Any]]:
    def run(store: Store, args: Any, turn_id: int, limit: int) -> dict[str, Any]:
        fields = args.model_dump(mode="json", exclude_unset=True, exclude={"id"})
        return {"updated": store.update(entity, args.id, fields, turn_id)}

    return run


def _summarize(store: Store, args: SummarizeHealth, turn_id: int, limit: int) -> dict[str, Any]:
    if (args.compare_start is None) != (args.compare_end is None):
        raise InvalidInput("compare_start and compare_end must be given together")
    period = store.summarize_health(args.kind, args.start, args.end)
    if args.compare_start is None:
        return period
    other = store.summarize_health(args.kind, args.compare_start, args.compare_end)
    difference = {}
    for field, stats in period["metrics"].items():
        base = other["metrics"][field]
        if stats["count"] and base["count"]:
            difference[field] = {key: round(stats[key] - base[key], 2) for key in ("avg", "sum")}
    return {"period": period, "compared_to": other, "period_minus_compared_to": difference}


TOOLS = {
    "add_event": Tool(
        "Save a schedule entry.",
        EventIn,
        lambda store, args, turn_id, limit: {"saved": store.create("event", args, turn_id)},
    ),
    "list_events": Tool(
        "List schedule entries in a date range, with their ids.",
        DateRange,
        lambda store, args, turn_id, limit: _listing(store.list_events(args.start, args.end), limit),
    ),
    "update_event": Tool("Change a schedule entry. Send only the fields to change.", UpdateEvent, _update("event")),
    "delete_event": Tool(
        "Delete a schedule entry.",
        EntryId,
        lambda store, args, turn_id, limit: {"deleted": store.delete("event", args.id, turn_id)},
    ),
    "add_health_log": Tool(
        "Save one health entry. Call once per entry.",
        HealthLogIn,
        lambda store, args, turn_id, limit: {"saved": store.create("health_log", args, turn_id)},
    ),
    "list_health_logs": Tool(
        "List health entries in a date range, with their ids.",
        ListHealthLogs,
        lambda store, args, turn_id, limit: _listing(
            store.list_health_logs(args.start, args.end, args.kind), limit
        ),
    ),
    "update_health_log": Tool(
        "Change a health entry. Send only the fields to change.", UpdateHealthLog, _update("health_log")
    ),
    "delete_health_log": Tool(
        "Delete a health entry.",
        EntryId,
        lambda store, args, turn_id, limit: {"deleted": store.delete("health_log", args.id, turn_id)},
    ),
    "summarize_health": Tool(
        "Compute count, average, min, max and sum of health entries or daily step counts in a period, "
        "optionally compared with a second period.",
        SummarizeHealth,
        _summarize,
    ),
}

TOOL_SPECS = [
    {
        "type": "function",
        "function": {"name": name, "description": tool.description, "parameters": tool.args.model_json_schema()},
    }
    for name, tool in TOOLS.items()
]


def run_tool(store: Store, name: str, arguments: dict[str, Any], turn_id: int, limit: int) -> dict[str, Any]:
    """Run a tool the model asked for. Mistakes the model can correct are returned as an error result."""
    if name not in TOOLS:
        return {"error": f"unknown tool: {name}"}
    tool = TOOLS[name]
    # The model may fill fields it has no value for with null or "".
    given = {key: value for key, value in arguments.items() if value not in (None, "")}
    try:
        return tool.run(store, tool.args.model_validate(given), turn_id, limit)
    except ValidationError as error:
        return {"error": describe_errors(error)}
    except (InvalidInput, NotFound) as error:
        return {"error": str(error)}
