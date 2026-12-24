import datetime as dt

import pytest

from app.dates import build_calendar, write_out_dates

THURSDAY = dt.date(2026, 12, 24)


@pytest.mark.parametrize("day", [dt.date(2026, 12, 28), dt.date(2026, 12, 31), dt.date(2027, 1, 3)])
def test_calendar(day):
    lines = dict(line[2:].split(": ") for line in build_calendar(day).splitlines()[1:])
    for name, monday, sunday in (
        ("last week", "2026-12-21", "2026-12-27"),
        ("this week", "2026-12-28", "2027-01-03"),
        ("next week", "2027-01-04", "2027-01-10"),
    ):
        assert lines[name] == f"{monday} to {sunday}"
    assert lines["today"].endswith(str(day))
    assert lines["tomorrow"].endswith(str(day + dt.timedelta(days=1)))


@pytest.mark.parametrize(
    "message, expected",
    [
        ("다음 주 목요일 면접", "2026-12-31(목요일) 면접"),
        ("담주 화욜 치과", "2026-12-29(화요일) 치과"),
        ("다다음주 월요일", "2027-01-04(월요일)"),
        ("지난주 일요일에 뛰었어", "2026-12-20(일요일)에 뛰었어"),
        ("이번 주 월요일", "2026-12-21(월요일)"),
        ("다음 주 화요일이랑 목요일 수영", "2026-12-29(화요일)이랑 2026-12-31(목요일) 수영"),
        ("금요일 회식", "금요일(다가오는 2026-12-25 또는 지난 2026-12-18) 회식"),
        ("목요일", "목요일(2026-12-24)"),
        ("내일 치과, 모레 등산", "내일(2026-12-25) 치과, 모레(2026-12-26) 등산"),
        ("내일모레 회의", "내일모레(2026-12-26) 회의"),
        ("그저께랑 어제", "그저께(2026-12-22)랑 어제(2026-12-23)"),
        ("생일은 1월 3일", "생일은 1월 3일"),
    ],
)
def test_write_out_dates(message, expected):
    assert write_out_dates(message, THURSDAY) == expected
