"""Checks against the real model. Run with: pytest -m live"""

import datetime as dt
import re
from collections.abc import Iterator

import httpx
import pytest

from app.agent import Agent
from app.schemas import DailySteps, EventIn, HealthLogIn

pytestmark = pytest.mark.live


@pytest.fixture
def agent(settings, store) -> Iterator[Agent]:
    with httpx.Client(base_url=settings.ollama_base_url, timeout=settings.ollama_timeout_seconds) as client:
        yield Agent(settings, store, client)


@pytest.fixture
def today(settings) -> dt.date:
    return dt.datetime.now(settings.timezone).date()


def summary(turn):
    print(turn["message"], "->", turn["reply"], turn["changes"])
    if turn["changes"]:
        saved = {(c["after"] or c["before"])["date"][5:] for c in turn["changes"]}
        stated = re.findall(r"\d{4}-(\d\d)-(\d\d)|(\d{1,2})월\s*(\d{1,2})일", turn["reply"])
        assert {f"{int(a or c):02}-{int(b or d):02}" for a, b, c, d in stated} <= saved
    return [(c["entity"], c["action"]) for c in turn["changes"]]


def test_add_then_change_then_delete_event(agent, store, today):
    tomorrow = today + dt.timedelta(days=1)
    turn = agent.reply("내일 오후 3시에 치과 예약 있어")
    assert summary(turn) == [("event", "create")]
    assert (turn["changes"][0]["after"]["date"], turn["changes"][0]["after"]["time"]) == (tomorrow.isoformat(), "15:00")
    turn = agent.reply("그거 4시 반으로 바꿔줘")
    assert summary(turn) == [("event", "update")]
    assert store.list_events(tomorrow, tomorrow)[0]["time"] == "16:30"
    assert summary(agent.reply("치과 일정 취소해줘")) == [("event", "delete")]


def test_several_health_entries_in_one_message(agent, today):
    turn = agent.reply("오늘 몸무게 72.4kg이고, 어젯밤에 7시간 반 잤어. 아침엔 5km 30분 동안 달렸고 점심은 김치찌개 먹었어")
    assert summary(turn) == [("health_log", "create")] * 4
    logs = {c["after"]["kind"]: c["after"] for c in turn["changes"]}
    assert logs["weight"]["weight_kg"] == 72.4
    assert (logs["sleep"]["sleep_hours"], logs["sleep"]["date"]) == (7.5, today.isoformat())
    assert (logs["exercise"]["distance_km"], logs["exercise"]["duration_min"]) == (5, 30)
    assert "김치찌개" in logs["meal"]["note"]
    assert logs["meal"]["date"] == today.isoformat()


@pytest.mark.parametrize(
    "message, entity, expected",
    [
        ("모레 저녁 7시에 민수랑 저녁 먹기로 했어", "event", {"time": "19:00"}),
        ("모레 오후 2시에 병원 예약 있어", "event", {"time": "14:00"}),
        ("내일 오전 11시에 미용실 가", "event", {"time": "11:00"}),
        ("내일 저녁 6시 반에 회식 있어", "event", {"time": "18:30"}),
        ("다음 주 수요일 오전 9시 반 건강검진", "event", {"time": "09:30"}),
        ("오늘 5시간밖에 못 잤네", "health_log", {"kind": "sleep", "sleep_hours": 5}),
        ("방금 재봤더니 71.8킬로 나왔어", "health_log", {"kind": "weight", "weight_kg": 71.8}),
        ("헬스장에서 한 시간 근력운동 했어", "health_log", {"kind": "exercise", "duration_min": 60}),
        ("아침에 바나나랑 요거트 먹음", "health_log", {"kind": "meal"}),
    ],
)
def test_plain_statements_are_saved(agent, today, message, entity, expected):
    turn = agent.reply(message)
    assert summary(turn) == [(entity, "create")]
    after = turn["changes"][0]["after"]
    monday = today - dt.timedelta(days=today.weekday())
    if message.startswith("모레"):
        expected = expected | {"date": (today + dt.timedelta(days=2)).isoformat()}
    elif message.startswith("내일"):
        expected = expected | {"date": (today + dt.timedelta(days=1)).isoformat()}
    elif message.startswith("다음 주"):
        expected = expected | {"date": (monday + dt.timedelta(days=9)).isoformat()}
    else:
        expected = expected | {"date": today.isoformat()}
    assert {key: after[key] for key in expected} == expected


@pytest.mark.parametrize(
    "message, days_from_monday",
    [
        ("이번 주 일요일 오후 1시에 결혼식 있어", 6),
        ("다음 주 월요일 오전 10시 팀 회의", 7),
        ("다음 주 목요일 오후 4시에 면접 있어", 10),
        ("다음주 토요일 등산 가기로 했어", 12),
        ("다음 주 금요일 저녁 7시 동창회", 11),
        ("담주 화욜 3시 치과", 8),
        ("다다음 주 수요일에 휴가야", 16),
    ],
)
def test_weekdays_resolve_to_the_right_date(agent, today, message, days_from_monday):
    turn = agent.reply(message)
    assert summary(turn) == [("event", "create")]
    monday = today - dt.timedelta(days=today.weekday())
    assert turn["changes"][0]["after"]["date"] == (monday + dt.timedelta(days=days_from_monday)).isoformat()


def test_two_weekdays_in_one_message(agent, today):
    turn = agent.reply("다음 주 화요일이랑 목요일 아침 7시에 수영 가")
    assert summary(turn) == [("event", "create")] * 2
    monday = today - dt.timedelta(days=today.weekday())
    dates = {c["after"]["date"] for c in turn["changes"]}
    assert dates == {(monday + dt.timedelta(days=days)).isoformat() for days in (8, 10)}


def test_past_weekday(agent, today):
    turn = agent.reply("지난주 토요일에 10km 뛰었어")
    assert summary(turn) == [("health_log", "create")]
    monday = today - dt.timedelta(days=today.weekday())
    assert turn["changes"][0]["after"]["date"] == (monday - dt.timedelta(days=2)).isoformat()


@pytest.mark.parametrize("message", ["안녕, 넌 뭘 할 수 있어?", "잠을 잘 자려면 어떻게 해야 해?"])
def test_questions_save_nothing(agent, message):
    assert summary(agent.reply(message)) == []


def test_condition_and_all_day_event(agent, today):
    turn = agent.reply("오늘 머리가 좀 아프고 피곤해. 기록해줘")
    summary(turn)
    assert {c["after"]["kind"] for c in turn["changes"]} == {"condition"}
    turn = agent.reply("모레는 엄마 생신이야. 일정에 넣어줘")
    assert summary(turn) == [("event", "create")]
    after = turn["changes"][0]["after"]
    assert (after["date"], after["time"]) == ((today + dt.timedelta(days=2)).isoformat(), None)


@pytest.mark.parametrize("message, days_ago", [("어젯밤에 6시간 잤어", 0), ("어제 7시간 반 잤어", 1)])
def test_sleep_is_logged_on_the_day_of_waking(agent, today, message, days_ago):
    turn = agent.reply(message)
    assert summary(turn) == [("health_log", "create")]
    assert turn["changes"][0]["after"]["date"] == (today - dt.timedelta(days=days_ago)).isoformat()


def test_asks_when_information_is_missing(agent):
    turn = agent.reply("병원 예약 기록해줘")
    assert summary(turn) == []


def test_asks_which_entry_when_ambiguous(agent, store, today):
    for time in ("10:00", "15:00"):
        store.create("event", EventIn(title="회의", date=today, time=time))
    assert summary(agent.reply("오늘 회의 삭제해줘")) == []


def test_uses_server_statistics(agent, store, today):
    monday = today - dt.timedelta(days=today.weekday())
    for offset, hours in ((-7, 6.0), (-6, 6.5), (0, 7.5)):
        store.create("health_log", HealthLogIn(kind="sleep", date=monday + dt.timedelta(days=offset), sleep_hours=hours))
    turn = agent.reply("이번 주 평균 수면 시간을 지난주랑 비교해줘")
    assert summary(turn) == []
    assert "7.5" in turn["reply"] and "6.25" in turn["reply"]


def test_answers_about_steps(agent, store, today):
    store.save_steps([DailySteps(date=today, steps=6421)])
    turn = agent.reply("오늘 몇 걸음 걸었어?")
    assert summary(turn) == []
    assert "6421" in turn["reply"].replace(",", "")


def test_reports_missing_data(agent):
    turn = agent.reply("이번 달 평균 몸무게 알려줘")
    assert summary(turn) == []
    assert "없" in turn["reply"]


@pytest.mark.parametrize("question", ["치과 몇 시였지?", "내일 일정 알려줘", "아까 말한 치과 예약 언제야?"])
def test_answers_reflect_edits_made_in_the_app(agent, store, question):
    [change] = agent.reply("내일 오후 3시에 치과 예약 있어")["changes"]
    store.update("event", change["entity_id"], {"time": "17:00"})
    turn = agent.reply(question)
    assert summary(turn) == []
    assert "5시" in turn["reply"].replace(" ", "") or "17:00" in turn["reply"]


def test_undone_entry_is_no_longer_reported(agent, store):
    [change] = agent.reply("오늘 몸무게 72.4")["changes"]
    store.undo(change["id"])
    turn = agent.reply("오늘 몸무게 몇이었지?")
    assert summary(turn) == []
    assert any(word in turn["reply"] for word in ("없", "취소", "삭제"))
