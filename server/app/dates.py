"""Date facts computed for the model, because it makes mistakes when it calculates dates itself."""

import datetime as dt
import re

WEEKDAYS = "월화수목금토일"
WEEK_OFFSETS = {"지지난": -2, "지난": -1, "저번": -1, "이번": 0, "다음": 1, "담": 1, "다다음": 2}
DAY_OFFSETS = {"그저께": -2, "그제": -2, "어제": -1, "내일모레": 2, "내일": 1, "모레": 2}
DATE_PATTERN = re.compile(
    rf"(?P<day>{'|'.join(DAY_OFFSETS)})"
    rf"|(?:(?P<week>{'|'.join(WEEK_OFFSETS)})\s*주\s*)?(?P<weekday>[{WEEKDAYS}])(?:요일|욜)"
)


def _monday(today: dt.date) -> dt.date:
    return today - dt.timedelta(days=today.weekday())


def write_out_dates(message: str, today: dt.date) -> str:
    """Put the actual date next to words such as "내일", and in place of "다음 주 목요일".

    A weekday without a week belongs to the week named before it: "다음 주 화요일이랑 목요일".
    """
    offset = None

    def replace(match: re.Match[str]) -> str:
        nonlocal offset
        if day := match["day"]:
            return f"{day}({today + dt.timedelta(days=DAY_OFFSETS[day])})"
        if match["week"]:
            offset = WEEK_OFFSETS[match["week"]]
        index = WEEKDAYS.index(match["weekday"])
        name = f"{match['weekday']}요일"
        if offset is not None:
            return f"{_monday(today) + dt.timedelta(weeks=offset, days=index)}({name})"
        if index == today.weekday():
            return f"{name}({today})"
        coming = today + dt.timedelta(days=(index - today.weekday()) % 7)
        return f"{name}(다가오는 {coming} 또는 지난 {coming - dt.timedelta(days=7)})"

    return DATE_PATTERN.sub(replace, message)


def build_calendar(today: dt.date) -> str:
    monday = _monday(today)
    lines = ["Calendar (weeks run from Monday to Sunday):"]
    for name, offset in (("last week", -1), ("this week", 0), ("next week", 1)):
        start = monday + dt.timedelta(weeks=offset)
        lines.append(f"- {name}: {start} to {start + dt.timedelta(days=6)}")
    for name, offset in (("yesterday", -1), ("today", 0), ("tomorrow", 1), ("day after tomorrow", 2)):
        day = today + dt.timedelta(days=offset)
        lines.append(f"- {name}: {day:%A} {day}")
    return "\n".join(lines)
