import json
import time
from collections.abc import Callable, Iterator
from typing import Any

import httpx
import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app

MARCH = {"start": "2026-03-01", "end": "2026-03-31"}


class FakeOllama:
    """Plays back scripted model answers and records the requests."""

    def __init__(self) -> None:
        self.answers: list[dict[str, Any] | httpx.Response] = []
        self.requests: list[dict[str, Any]] = []

    def __call__(self, request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        if not body["messages"]:
            return httpx.Response(200, json={"message": {"role": "assistant", "content": ""}, "done_reason": "load"})
        self.requests.append(body)
        answer = self.answers.pop(0)
        if isinstance(answer, httpx.Response):
            return answer
        return httpx.Response(200, json={"message": {"role": "assistant", **answer}, "done_reason": "stop"})


def call(name: str, **arguments: Any) -> dict[str, Any]:
    return {"content": "", "tool_calls": [{"function": {"name": name, "arguments": arguments}}]}


def say(content: str) -> dict[str, Any]:
    return {"content": content}


@pytest.fixture
def ollama() -> FakeOllama:
    return FakeOllama()


@pytest.fixture
def api(settings: Settings, ollama: FakeOllama) -> Iterator[TestClient]:
    client = httpx.Client(base_url="http://ollama", transport=httpx.MockTransport(ollama))
    with TestClient(create_app(settings, client)) as test_client:
        yield test_client


@pytest.fixture
def events(api: TestClient) -> Callable[[], list[dict[str, Any]]]:
    return lambda: api.get("/events", params=MARCH).json()


def test_event_crud(api, events):
    created = api.post("/events", json={"title": "치과", "date": "2026-03-05", "time": "15:00"})
    assert created.status_code == 201
    url = f"/events/{created.json()['id']}"
    assert api.patch(url, json={"time": "16:00"}).json()["time"] == "16:00"
    assert events()[0]["title"] == "치과"
    assert api.patch(url, json={"time": None}).json()["time"] is None
    assert api.delete(url).status_code == 204
    assert events() == []
    assert api.patch(url, json={"time": "16:00"}).status_code == 404


def test_multi_day_event_is_listed_when_it_overlaps(api, events):
    api.post("/events", json={"title": "여행", "date": "2026-02-27", "end_date": "2026-03-02"})
    api.post("/events", json={"title": "2월", "date": "2026-02-28"})
    assert [e["title"] for e in events()] == ["여행"]


@pytest.mark.parametrize(
    "path, body",
    [
        ("/events", {"title": " ", "date": "2026-03-05"}),
        ("/events", {"title": "a", "date": "2026-03-05", "time": "25:00"}),
        ("/events", {"title": "a", "date": "2026-03-05", "end_time": "10:00"}),
        ("/events", {"title": "a", "date": "2026-03-05", "time": "15:00", "end_time": "14:00"}),
        ("/events", {"title": "a", "date": "2026-03-05", "end_date": "2026-03-04"}),
        ("/health-logs", {"kind": "weight", "date": "2026-03-05"}),
        ("/health-logs", {"kind": "weight", "date": "2026-03-05", "sleep_hours": 7}),
        ("/health-logs", {"kind": "meal", "date": "2026-03-05"}),
        ("/health-logs", {"kind": "exercise", "date": "2026-03-05"}),
        ("/health-logs", {"kind": "sleep", "date": "2026-03-05", "sleep_hours": 25}),
    ],
)
def test_invalid_entries_are_rejected(api, path, body):
    assert api.post(path, json=body).status_code == 422
    assert api.get(path, params=MARCH).json() == []


def test_invalid_patch_changes_nothing(api, events):
    event = api.post("/events", json={"title": "a", "date": "2026-03-05", "time": "15:00"}).json()
    for body in ({}, {"title": None}, {"end_time": "14:00"}):
        assert api.patch(f"/events/{event['id']}", json=body).status_code == 422
    assert events() == [event]


def test_health_summary(api):
    for date, weight in (("2026-03-01", 72.0), ("2026-03-02", 73.5), ("2026-04-01", 90.0)):
        api.post("/health-logs", json={"kind": "weight", "date": date, "weight_kg": weight})
    summary = api.get("/health-logs/summary", params={"kind": "weight", **MARCH}).json()
    assert summary["metrics"]["weight_kg"] == {"count": 2, "avg": 72.75, "min": 72.0, "max": 73.5, "sum": 145.5}
    empty = api.get("/health-logs/summary", params={"kind": "sleep", **MARCH}).json()
    assert empty["count"] == 0 and empty["metrics"]["sleep_hours"]["avg"] is None
    reversed_range = {"kind": "sleep", "start": "2026-03-02", "end": "2026-03-01"}
    assert api.get("/health-logs/summary", params=reversed_range).status_code == 422


WORKOUT_URL = "/workouts/6f0c1c52-3a6b-4a55-9d53-0c5f3f6f5f01"
WORKOUT = {
    "date": "2026-03-05",
    "note": "달리기",
    "duration_min": 30.5,
    "distance_km": 5.02,
    "calories_kcal": 387,
    "route": [[[37.5, 127.0], [37.501, 127.001]], [[37.51, 127.01]]],
}


def test_workout_is_saved_once_with_its_route(api):
    for _ in range(2):  # The iPhone sends it again if the answer was lost.
        assert api.put(WORKOUT_URL, json=WORKOUT).status_code == 204
    [log] = api.get("/health-logs", params=MARCH).json()
    assert (log["kind"], log["note"], log["distance_km"], log["calories_kcal"]) == ("exercise", "달리기", 5.02, 387)
    assert "route" not in log
    assert api.get(f"/health-logs/{log['id']}/route").json() == WORKOUT["route"]
    summary = api.get("/health-logs/summary", params={"kind": "exercise", **MARCH}).json()
    assert summary["metrics"]["calories_kcal"]["sum"] == 387

    api.delete(f"/health-logs/{log['id']}")
    assert api.get(f"/health-logs/{log['id']}/route").status_code == 404
    api.put(WORKOUT_URL, json=WORKOUT)
    assert api.get("/health-logs", params=MARCH).json() == []


def test_exercise_without_a_measurement_has_an_empty_route(api):
    log = api.post("/health-logs", json={"kind": "exercise", "date": "2026-03-05", "note": "수영"}).json()
    assert api.get(f"/health-logs/{log['id']}/route").json() == []


@pytest.mark.parametrize("change", [{"duration_min": 0}, {"calories_kcal": -1}, {"route": [[[91, 0]]]}, {"note": ""}])
def test_invalid_workout_is_rejected(api, change):
    assert api.put(WORKOUT_URL, json=WORKOUT | change).status_code == 422
    assert api.get("/health-logs", params=MARCH).json() == []


def test_route_is_not_sent_to_the_model(api, ollama):
    ollama.answers = [say("네"), call("list_health_logs", **MARCH), say("달리기를 했어요.")]
    api.post("/chat", json={"message": "안녕"})
    api.put(WORKOUT_URL, json=WORKOUT)
    api.post("/chat", json={"message": "운동 보여줘"})
    sent = json.dumps(ollama.requests[-1], ensure_ascii=False)
    assert "387" in sent and "127.0" not in sent


def test_steps_are_replaced_per_day_and_summarized(api):
    api.put("/steps", json=[{"date": "2026-03-01", "steps": 4000}, {"date": "2026-03-02", "steps": 100}])
    assert api.put("/steps", json=[{"date": "2026-03-02", "steps": 8000}]).status_code == 204
    assert api.get("/steps", params=MARCH).json() == [
        {"date": "2026-03-01", "steps": 4000},
        {"date": "2026-03-02", "steps": 8000},
    ]
    summary = api.get("/health-logs/summary", params={"kind": "steps", **MARCH}).json()
    assert summary["metrics"]["steps"] == {"count": 2, "avg": 6000, "min": 4000, "max": 8000, "sum": 12000}
    assert api.put("/steps", json=[{"date": "2026-03-03", "steps": -1}]).status_code == 422
    assert api.post("/health-logs", json={"kind": "steps", "date": "2026-03-03", "note": "x"}).status_code == 422


def test_chat_saves_and_undoes(api, ollama, events):
    ollama.answers = [call("add_event", title="치과", date="2026-03-05", time="15:00", note=None), say("저장했어요.")]
    turn = api.post("/chat", json={"message": "3월 5일 3시 치과"}).json()
    assert turn["reply"] == "저장했어요."
    [change] = turn["changes"]
    assert (change["action"], change["source"], change["can_undo"]) == ("create", "agent", True)
    assert events() == [change["after"]]
    assert ollama.requests[1]["messages"][-1]["role"] == "tool"

    undone = api.post(f"/changes/{change['id']}/undo").json()
    assert undone["undone_at"] and not undone["can_undo"] and undone["current"] is None
    assert events() == []
    assert api.post(f"/changes/{change['id']}/undo").status_code == 409
    assert api.get("/chat").json()[0]["changes"] == [undone]


def test_agent_update_and_delete_are_undone_in_reverse_order(api, ollama, events):
    event = api.post("/events", json={"title": "치과", "date": "2026-03-05", "time": "15:00"}).json()
    ollama.answers = [
        call("update_event", id=event["id"], time="16:00"),
        call("delete_event", id=event["id"]),
        say("삭제했어요."),
    ]
    update, delete = api.post("/chat", json={"message": "바꾸고 지워줘"}).json()["changes"]
    assert events() == []
    assert not update["can_undo"] and delete["can_undo"]
    assert api.post(f"/changes/{update['id']}/undo").status_code == 409
    api.post(f"/changes/{delete['id']}/undo")
    assert events()[0]["time"] == "16:00"
    api.post(f"/changes/{update['id']}/undo")
    assert events() == [event]


def test_undo_does_not_overwrite_a_later_user_edit(api, ollama, events):
    ollama.answers = [call("add_event", title="치과", date="2026-03-05"), say("저장했어요.")]
    [change] = api.post("/chat", json={"message": "치과"}).json()["changes"]
    api.patch(f"/events/{change['entity_id']}", json={"title": "안과"})
    [change] = api.get("/chat").json()[0]["changes"]
    assert change["can_undo"] is False
    assert (change["after"]["title"], change["current"]["title"]) == ("치과", "안과")
    assert api.post(f"/changes/{change['id']}/undo").status_code == 409
    assert events()[0]["title"] == "안과"


def test_tool_mistakes_are_returned_to_the_model(api, ollama):
    ollama.answers = [
        call("add_event", title="치과"),
        call("update_event", id=99, title="x"),
        call("no_such_tool"),
        say("날짜를 알려주세요."),
    ]
    turn = api.post("/chat", json={"message": "치과"}).json()
    assert turn["changes"] == []
    results = [json.loads(m["content"]) for m in ollama.requests[-1]["messages"] if m["role"] == "tool"]
    assert len(results) == 3 and all("error" in result for result in results)


def test_history_is_sent_with_the_next_message(api, ollama):
    ollama.answers = [say("하나"), say("둘")]
    api.post("/chat", json={"message": "첫째"})
    api.post("/chat", json={"message": "둘째"})
    messages = ollama.requests[-1]["messages"]
    assert [m["role"] for m in messages] == ["system", "user", "assistant", "user"]
    assert messages[1]["content"].endswith("] 첫째") and messages[3]["content"].endswith("] 둘째")


def test_model_is_told_about_changes_made_in_the_app(api, ollama):
    ollama.answers = [
        call("add_event", title="치과", date="2026-03-05"),
        call("add_event", title="안과", date="2026-03-06"),
        say("저장했어요."),
        say("하나"),
        say("둘"),
    ]
    edited, undone = api.post("/chat", json={"message": "예약 둘"}).json()["changes"]
    assert "Note from the app" not in ollama.requests[-1]["messages"][-1]["content"]
    api.patch(f"/events/{edited['entity_id']}", json={"time": "17:00"})
    api.post(f"/changes/{undone['id']}/undo")
    time.sleep(0.05)  # Changes at the same clock tick as a turn are repeated in the next note.

    api.post("/chat", json={"message": "첫째"})
    note = ollama.requests[-1]["messages"][-1]["content"].split("[Note from the app")[1]
    entries = [json.loads(line) for line in note.splitlines()[1:]]
    assert {e["id"]: e["now"] if e["now"] == "deleted" else e["now"]["time"] for e in entries} == {
        edited["entity_id"]: "17:00",
        undone["entity_id"]: "deleted",
    }

    api.post("/chat", json={"message": "둘째"})
    messages = ollama.requests[-1]["messages"]
    assert "Note from the app" not in messages[-1]["content"]
    assert any("Note from the app" in m["content"] for m in messages[:-1] if m["role"] == "user")


@pytest.mark.parametrize("claim", ["치과를 저장했습니다.", "일정에 추가해 드릴게요.", "일정을 확인합니다."])
def test_unconfirmed_claim_is_sent_back_once(api, ollama, events, claim):
    ollama.answers = [say(claim), call("add_event", title="치과", date="2026-03-05"), say("저장했습니다.")]
    turn = api.post("/chat", json={"message": "3월 5일 치과"}).json()
    assert len(turn["changes"]) == len(events()) == 1
    assert "no entry was saved" in ollama.requests[1]["messages"][-1]["content"]

    ollama.answers = [say("그 기록은 삭제되었습니다."), say("그 기록은 삭제되었습니다.")]
    turn = api.post("/chat", json={"message": "기록 있어?"}).json()
    assert (turn["reply"], turn["changes"]) == ("그 기록은 삭제되었습니다.", [])


def test_question_to_the_user_is_not_treated_as_a_claim(api, ollama):
    ollama.answers = [say("날짜를 알려주시면 저장하겠습니다.")]
    assert api.post("/chat", json={"message": "병원 예약 기록해줘"}).json()["reply"] == "날짜를 알려주시면 저장하겠습니다."


def test_model_failure_is_reported_and_keeps_saved_changes(api, ollama, events):
    ollama.answers = [call("add_event", title="치과", date="2026-03-05"), httpx.Response(500, text="out of memory")]
    response = api.post("/chat", json={"message": "치과"})
    assert response.status_code == 502 and "out of memory" in response.json()["detail"]
    [turn] = api.get("/chat").json()
    assert turn["reply"] is None and "out of memory" in turn["error"]
    assert turn["changes"][0]["after"] == events()[0]


def test_step_limit(api, ollama, settings):
    ollama.answers = [call("list_events", **MARCH)] * settings.agent_max_steps
    assert api.post("/chat", json={"message": "반복"}).status_code == 502


def test_reset_starts_a_new_conversation_and_keeps_entries(api, ollama, events):
    assert api.post("/chat/reset").status_code == 204  # Nothing to reset yet
    ollama.answers = [call("add_event", title="치과", date="2026-03-05"), say("저장했어요."), say("하나"), say("둘")]
    first = api.post("/chat", json={"message": "치과"}).json()
    api.patch(f"/events/{first['changes'][0]['entity_id']}", json={"time": "17:00"})
    for _ in range(2):
        assert api.post("/chat/reset").status_code == 204
    assert api.get("/chat").json() == []
    assert api.get("/chat", params={"before": first["id"] + 1}).json() == []
    assert events()[0]["time"] == "17:00"

    second = api.post("/chat", json={"message": "첫째"}).json()
    messages = ollama.requests[-1]["messages"]
    assert [m["role"] for m in messages] == ["system", "user"]
    assert "Note from the app" not in messages[-1]["content"]
    assert api.get("/chat").json() == [second]

    api.post("/chat", json={"message": "둘째"})
    assert [m["role"] for m in ollama.requests[-1]["messages"]] == ["system", "user", "assistant", "user"]


def test_reset_while_a_reply_is_being_written(settings, api, ollama):
    def reset_then_answer(request: httpx.Request) -> httpx.Response:
        if json.loads(request.content)["messages"]:
            api.post("/chat/reset")
            ollama.answers = [say("답")]
        return ollama(request)

    client = httpx.Client(base_url="http://ollama", transport=httpx.MockTransport(reset_then_answer))
    with TestClient(create_app(settings, client)) as busy_api:
        assert busy_api.post("/chat", json={"message": "m"}).json()["reply"] == "답"
    assert api.get("/chat").json() == []


def test_chat_paging(api, ollama):
    ollama.answers = [say(str(i)) for i in range(3)]
    ids = [api.post("/chat", json={"message": "m"}).json()["id"] for _ in range(3)]
    assert [t["id"] for t in api.get("/chat", params={"limit": 2}).json()] == ids[1:]
    assert [t["id"] for t in api.get("/chat", params={"before": ids[1]}).json()] == ids[:1]
