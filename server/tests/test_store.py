import datetime as dt
import sqlite3

from app.schemas import HealthLogIn
from app.store import Store


def test_calories_are_added_to_an_older_database(tmp_path):
    path = tmp_path / "old.db"
    conn = sqlite3.connect(path)
    conn.execute(
        "CREATE TABLE health_logs (id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, date TEXT NOT NULL, "
        "weight_kg REAL, sleep_hours REAL, duration_min REAL, distance_km REAL, note TEXT)"
    )
    conn.execute("INSERT INTO health_logs (kind, date, note) VALUES ('exercise', '2026-03-05', '수영')")
    conn.commit()
    conn.close()

    day = dt.date(2026, 3, 5)
    for _ in range(2):
        store = Store(path)
    store.create("health_log", HealthLogIn(kind="exercise", date=day, calories_kcal=200))
    assert [log["calories_kcal"] for log in store.list_health_logs(day, day)] == [None, 200]


def test_undoing_a_delete_brings_the_route_back(store):
    day = dt.date(2026, 3, 5)
    store.save_workout("w", HealthLogIn(kind="exercise", date=day, note="걷기"), [[(37.5, 127.0)]])
    [log] = store.list_health_logs(day, day)
    turn_id = store.start_turn("지워줘")
    store.delete("health_log", log["id"], turn_id)
    store.undo(store.get_turn(turn_id)["changes"][0]["id"])
    assert store.get_route(log["id"]) == [[[37.5, 127.0]]]
