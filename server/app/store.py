import datetime as dt
import json
import sqlite3
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Any

from pydantic import ValidationError

from app.schemas import HEALTH_FIELDS, DailySteps, EventIn, HealthLogIn, Route

SCHEMA = """
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    title TEXT NOT NULL,
    date TEXT NOT NULL,
    time TEXT,
    end_date TEXT,
    end_time TEXT,
    note TEXT
);
CREATE INDEX IF NOT EXISTS events_date ON events (date);

CREATE TABLE IF NOT EXISTS health_logs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL,
    date TEXT NOT NULL,
    weight_kg REAL,
    sleep_hours REAL,
    duration_min REAL,
    distance_km REAL,
    note TEXT,
    calories_kcal REAL
);
CREATE INDEX IF NOT EXISTS health_logs_date ON health_logs (date);

-- Routes are kept apart from health_logs so that they are never sent to the model.
-- A route outlives its deleted entry, because undo restores the entry with the same id.
CREATE TABLE IF NOT EXISTS workouts (
    id TEXT PRIMARY KEY,
    health_log_id INTEGER NOT NULL UNIQUE,
    route TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS daily_steps (
    date TEXT PRIMARY KEY,
    steps INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS chat_turns (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    message TEXT NOT NULL,
    reply TEXT,
    error TEXT,
    transcript TEXT,
    created_at TEXT NOT NULL
);

-- Each row starts a new conversation after that turn. Older turns are kept but no longer shown or sent.
CREATE TABLE IF NOT EXISTS chat_resets (
    last_turn_id INTEGER PRIMARY KEY REFERENCES chat_turns (id)
);

CREATE TABLE IF NOT EXISTS changes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    turn_id INTEGER REFERENCES chat_turns (id),
    entity TEXT NOT NULL,
    entity_id INTEGER NOT NULL,
    action TEXT NOT NULL,
    before TEXT,
    after TEXT,
    created_at TEXT NOT NULL,
    undone_at TEXT
);
CREATE INDEX IF NOT EXISTS changes_entity ON changes (entity, entity_id);
CREATE INDEX IF NOT EXISTS changes_turn ON changes (turn_id);
"""

TABLES = {"event": "events", "health_log": "health_logs"}
MODELS = {"event": EventIn, "health_log": HealthLogIn}

# The last turn before the current conversation, or 0
LAST_RESET = "(SELECT COALESCE(MAX(last_turn_id), 0) FROM chat_resets)"

# Only the newest active change of an entity can be undone, so undo never overwrites later edits.
SELECT_CHANGES = """
SELECT c.*, c.undone_at IS NULL AND NOT EXISTS (
    SELECT 1 FROM changes later
    WHERE later.entity = c.entity AND later.entity_id = c.entity_id
      AND later.id > c.id AND later.undone_at IS NULL
) AS can_undo
FROM changes c
"""

SELECT_TURNS = "SELECT id, message, reply, error, created_at FROM chat_turns"


class NotFound(Exception):
    pass


class Conflict(Exception):
    pass


class InvalidInput(Exception):
    pass


def describe_errors(error: ValidationError) -> str:
    return "; ".join(
        f"{'.'.join(map(str, e['loc']))}: {e['msg']}" if e["loc"] else e["msg"] for e in error.errors()
    )


def _now() -> str:
    return dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")


def _check_range(start: dt.date, end: dt.date) -> None:
    if end < start:
        raise InvalidInput("end is before start")


def _find(conn: sqlite3.Connection, entity: str, entity_id: int) -> dict[str, Any] | None:
    row = conn.execute(f"SELECT * FROM {TABLES[entity]} WHERE id = ?", (entity_id,)).fetchone()
    return dict(row) if row else None


def _to_change(conn: sqlite3.Connection, row: sqlite3.Row) -> dict[str, Any]:
    change = dict(row)
    change["current"] = _find(conn, change["entity"], change["entity_id"])
    turn_id = change.pop("turn_id")
    change["source"] = "app" if turn_id is None else "agent"
    change["can_undo"] = bool(change["can_undo"])
    for key in ("before", "after"):
        change[key] = json.loads(change[key]) if change[key] else None
    return change


class Store:
    def __init__(self, path: Path) -> None:
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)
        with self._transaction() as conn:
            conn.execute("PRAGMA journal_mode = WAL")
        with self._transaction() as conn:
            conn.executescript(SCHEMA)
            # Databases made before calories were recorded
            if "calories_kcal" not in {row["name"] for row in conn.execute("PRAGMA table_info(health_logs)")}:
                conn.execute("ALTER TABLE health_logs ADD COLUMN calories_kcal REAL")

    @contextmanager
    def _transaction(self) -> Iterator[sqlite3.Connection]:
        conn = sqlite3.connect(self.path)
        try:
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA foreign_keys = ON")
            with conn:
                yield conn
        finally:
            conn.close()

    # Entities

    def create(self, entity: str, data: EventIn | HealthLogIn, turn_id: int | None = None) -> dict[str, Any]:
        row = data.model_dump(mode="json")
        with self._transaction() as conn:
            row["id"] = self._insert(conn, entity, row)
            self._record(conn, turn_id, entity, row["id"], "create", None, row)
        return row

    def update(
        self, entity: str, entity_id: int, fields: dict[str, Any], turn_id: int | None = None
    ) -> dict[str, Any]:
        if not fields:
            raise InvalidInput("no fields to change")
        with self._transaction() as conn:
            conn.execute("BEGIN IMMEDIATE")
            before = self._get(conn, entity, entity_id)
            merged = {k: v for k, v in before.items() if k != "id"} | fields
            try:
                after = MODELS[entity].model_validate(merged).model_dump(mode="json")
            except ValidationError as error:
                raise InvalidInput(describe_errors(error)) from error
            after["id"] = entity_id
            if after != before:
                self._write(conn, entity, after)
                self._record(conn, turn_id, entity, entity_id, "update", before, after)
        return after

    def delete(self, entity: str, entity_id: int, turn_id: int | None = None) -> dict[str, Any]:
        with self._transaction() as conn:
            conn.execute("BEGIN IMMEDIATE")
            before = self._get(conn, entity, entity_id)
            self._remove(conn, entity, entity_id)
            self._record(conn, turn_id, entity, entity_id, "delete", before, None)
        return before

    def list_events(self, start: dt.date, end: dt.date) -> list[dict[str, Any]]:
        _check_range(start, end)
        with self._transaction() as conn:
            rows = conn.execute(
                "SELECT * FROM events WHERE date <= ? AND COALESCE(end_date, date) >= ? ORDER BY date, time, id",
                (end.isoformat(), start.isoformat()),
            )
            return [dict(row) for row in rows]

    def list_health_logs(self, start: dt.date, end: dt.date, kind: str | None = None) -> list[dict[str, Any]]:
        _check_range(start, end)
        with self._transaction() as conn:
            rows = conn.execute(
                "SELECT * FROM health_logs WHERE date BETWEEN ? AND ? AND (? IS NULL OR kind = ?) ORDER BY date, id",
                (start.isoformat(), end.isoformat(), kind, kind),
            )
            return [dict(row) for row in rows]

    def summarize_health(self, kind: str, start: dt.date, end: dt.date) -> dict[str, Any]:
        _check_range(start, end)
        params = {"kind": kind, "start": start.isoformat(), "end": end.isoformat()}
        if kind == "steps":
            fields = {"steps"}
            where = "FROM daily_steps WHERE date BETWEEN :start AND :end"
        else:
            fields = HEALTH_FIELDS[kind]
            where = "FROM health_logs WHERE kind = :kind AND date BETWEEN :start AND :end"
        with self._transaction() as conn:
            total = conn.execute(f"SELECT COUNT(*) AS count, COUNT(DISTINCT date) AS days {where}", params).fetchone()
            metrics = {}
            for field in sorted(fields):
                row = conn.execute(
                    f"SELECT COUNT({field}) AS count, ROUND(AVG({field}), 2) AS avg, MIN({field}) AS min, "
                    f"MAX({field}) AS max, ROUND(SUM({field}), 2) AS sum {where}",
                    params,
                ).fetchone()
                metrics[field] = dict(row)
        return {**params, **dict(total), "metrics": metrics}

    # Workouts

    def save_workout(self, workout_id: str, log: HealthLogIn, route: Route) -> None:
        """Save a measured workout once, even if the iPhone sends it again."""
        row = log.model_dump(mode="json")
        with self._transaction() as conn:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM workouts WHERE id = ?", (workout_id,)).fetchone():
                return
            row["id"] = self._insert(conn, "health_log", row)
            self._record(conn, None, "health_log", row["id"], "create", None, row)
            conn.execute(
                "INSERT INTO workouts (id, health_log_id, route) VALUES (?, ?, ?)",
                (workout_id, row["id"], json.dumps(route)),
            )

    def get_route(self, log_id: int) -> Route:
        """Return the route of a health entry, which is empty if it was not measured."""
        with self._transaction() as conn:
            self._get(conn, "health_log", log_id)
            row = conn.execute("SELECT route FROM workouts WHERE health_log_id = ?", (log_id,)).fetchone()
        return json.loads(row["route"]) if row else []

    # Steps

    def save_steps(self, days: list[DailySteps]) -> None:
        with self._transaction() as conn:
            conn.executemany(
                "INSERT INTO daily_steps (date, steps) VALUES (?, ?) "
                "ON CONFLICT (date) DO UPDATE SET steps = excluded.steps",
                [(day.date.isoformat(), day.steps) for day in days],
            )

    def list_steps(self, start: dt.date, end: dt.date) -> list[dict[str, Any]]:
        _check_range(start, end)
        with self._transaction() as conn:
            rows = conn.execute(
                "SELECT * FROM daily_steps WHERE date BETWEEN ? AND ? ORDER BY date",
                (start.isoformat(), end.isoformat()),
            )
            return [dict(row) for row in rows]

    # Changes

    def undo(self, change_id: int) -> dict[str, Any]:
        with self._transaction() as conn:
            conn.execute("BEGIN IMMEDIATE")
            change = self._get_change(conn, change_id)
            if change["undone_at"]:
                raise Conflict("change is already undone")
            if not change["can_undo"]:
                raise Conflict("a later change to the same entry must be undone first")
            entity = change["entity"]
            if change["action"] == "create":
                self._remove(conn, entity, change["entity_id"])
            elif change["action"] == "update":
                self._write(conn, entity, change["before"])
            else:
                self._insert(conn, entity, change["before"])
            conn.execute("UPDATE changes SET undone_at = ? WHERE id = ?", (_now(), change_id))
            return self._get_change(conn, change_id)

    # Chat

    def start_turn(self, message: str) -> int:
        with self._transaction() as conn:
            return conn.execute(
                "INSERT INTO chat_turns (message, created_at) VALUES (?, ?)", (message, _now())
            ).lastrowid

    def finish_turn(self, turn_id: int, reply: str, transcript: list[dict[str, Any]]) -> None:
        with self._transaction() as conn:
            conn.execute(
                "UPDATE chat_turns SET reply = ?, transcript = ? WHERE id = ?",
                (reply, json.dumps(transcript, ensure_ascii=False), turn_id),
            )

    def fail_turn(self, turn_id: int, error: str) -> None:
        with self._transaction() as conn:
            conn.execute("UPDATE chat_turns SET error = ? WHERE id = ?", (error, turn_id))

    def reset_chat(self) -> None:
        """Start a new conversation. Saved entries and their changes stay as they are."""
        with self._transaction() as conn:
            conn.execute(
                "INSERT OR IGNORE INTO chat_resets (last_turn_id) SELECT id FROM chat_turns ORDER BY id DESC LIMIT 1"
            )

    def recent_transcripts(self, limit: int) -> list[list[dict[str, Any]]]:
        with self._transaction() as conn:
            rows = conn.execute(
                f"SELECT transcript FROM chat_turns WHERE transcript IS NOT NULL AND id > {LAST_RESET} "
                "ORDER BY id DESC LIMIT ?",
                (limit,),
            ).fetchall()
        return [json.loads(row["transcript"]) for row in reversed(rows)]

    def entries_changed_since_last_turn(self) -> list[dict[str, Any]]:
        """Return entries whose state differs from what the chat history says.

        These were changed in the app, undone, or changed by a failed turn, which is not part of the history.
        """
        with self._transaction() as conn:
            rows = conn.execute(
                f"""
                WITH last AS (
                    SELECT created_at FROM chat_turns
                    WHERE transcript IS NOT NULL AND id > {LAST_RESET} ORDER BY id DESC LIMIT 1
                )
                SELECT c.entity, c.entity_id FROM changes c
                JOIN last LEFT JOIN chat_turns t ON t.id = c.turn_id
                WHERE (t.transcript IS NULL AND c.created_at >= last.created_at) OR c.undone_at >= last.created_at
                GROUP BY c.entity, c.entity_id ORDER BY MAX(c.id) DESC
                """
            ).fetchall()
            entries = []
            for entity, entity_id in rows:
                entries.append(
                    {"entity": entity, "id": entity_id, "now": _find(conn, entity, entity_id) or "deleted"}
                )
        return entries

    def get_turn(self, turn_id: int) -> dict[str, Any]:
        # Also finds a turn that was still running when the chat was reset.
        with self._transaction() as conn:
            row = conn.execute(f"{SELECT_TURNS} WHERE id = ?", (turn_id,)).fetchone()
            if row is None:
                raise NotFound(f"chat turn {turn_id} not found")
            return self._to_turn(conn, row)

    def list_turns(self, limit: int, before: int | None = None) -> list[dict[str, Any]]:
        """Return the newest turns of the current conversation, oldest first."""
        with self._transaction() as conn:
            rows = conn.execute(
                f"{SELECT_TURNS} WHERE id > {LAST_RESET} AND (? IS NULL OR id < ?) ORDER BY id DESC LIMIT ?",
                (before, before, limit),
            ).fetchall()
            return [self._to_turn(conn, row) for row in reversed(rows)]

    # Helpers that run inside a transaction

    def _to_turn(self, conn: sqlite3.Connection, row: sqlite3.Row) -> dict[str, Any]:
        changes = conn.execute(f"{SELECT_CHANGES} WHERE c.turn_id = ? ORDER BY c.id", (row["id"],))
        return {**dict(row), "changes": [_to_change(conn, change) for change in changes]}

    def _get(self, conn: sqlite3.Connection, entity: str, entity_id: int) -> dict[str, Any]:
        entry = _find(conn, entity, entity_id)
        if entry is None:
            raise NotFound(f"{entity} {entity_id} not found")
        return entry

    def _insert(self, conn: sqlite3.Connection, entity: str, row: dict[str, Any]) -> int:
        columns = ", ".join(row)
        values = ", ".join(f":{name}" for name in row)
        return conn.execute(f"INSERT INTO {TABLES[entity]} ({columns}) VALUES ({values})", row).lastrowid

    def _write(self, conn: sqlite3.Connection, entity: str, row: dict[str, Any]) -> None:
        assignments = ", ".join(f"{name} = :{name}" for name in row if name != "id")
        conn.execute(f"UPDATE {TABLES[entity]} SET {assignments} WHERE id = :id", row)

    def _remove(self, conn: sqlite3.Connection, entity: str, entity_id: int) -> None:
        conn.execute(f"DELETE FROM {TABLES[entity]} WHERE id = ?", (entity_id,))

    def _record(
        self,
        conn: sqlite3.Connection,
        turn_id: int | None,
        entity: str,
        entity_id: int,
        action: str,
        before: dict[str, Any] | None,
        after: dict[str, Any] | None,
    ) -> None:
        conn.execute(
            "INSERT INTO changes (turn_id, entity, entity_id, action, before, after, created_at) "
            "VALUES (?, ?, ?, ?, ?, ?, ?)",
            (
                turn_id,
                entity,
                entity_id,
                action,
                json.dumps(before, ensure_ascii=False) if before else None,
                json.dumps(after, ensure_ascii=False) if after else None,
                _now(),
            ),
        )

    def _get_change(self, conn: sqlite3.Connection, change_id: int) -> dict[str, Any]:
        row = conn.execute(f"{SELECT_CHANGES} WHERE c.id = ?", (change_id,)).fetchone()
        if row is None:
            raise NotFound(f"change {change_id} not found")
        return _to_change(conn, row)
