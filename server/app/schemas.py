import datetime as dt
from typing import Annotated, Any, Literal, Self

from pydantic import BaseModel, ConfigDict, Field, model_validator

ClockTime = Annotated[str, Field(pattern=r"^([01]\d|2[0-3]):[0-5]\d$", description="HH:MM, 24-hour")]
Title = Annotated[str, Field(min_length=1, max_length=200)]
Note = Annotated[str, Field(min_length=1, max_length=2000)]
HealthKind = Literal["weight", "sleep", "exercise", "meal", "condition"]
# Step counts come from the Health app on the iPhone, so they can be summarized but not logged by hand.
SummaryKind = HealthKind | Literal["steps"]
EntityName = Literal["event", "health_log"]

HEALTH_FIELDS: dict[str, set[str]] = {
    "weight": {"weight_kg"},
    "sleep": {"sleep_hours"},
    "exercise": {"duration_min", "distance_km", "calories_kcal"},
    "meal": set(),
    "condition": set(),
}


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class EventPatch(Input):
    title: Title | None = None
    date: dt.date | None = Field(None, description="Start date, YYYY-MM-DD")
    time: ClockTime | None = Field(None, description="Start time, HH:MM. Omit for all-day events")
    end_date: dt.date | None = Field(None, description="Only for events that span several days")
    end_time: ClockTime | None = Field(None, description="End time, HH:MM. Omit if not stated")
    note: Note | None = None


class EventIn(EventPatch):
    title: Title
    date: dt.date = Field(description="Start date, YYYY-MM-DD")

    @model_validator(mode="after")
    def check_order(self) -> Self:
        if self.end_time and not self.time:
            raise ValueError("end_time requires time")
        end_date = self.end_date or self.date
        if end_date < self.date:
            raise ValueError("end_date is before date")
        if end_date == self.date and self.end_time and self.end_time < self.time:
            raise ValueError("end_time is before time; set end_date if the event ends on a later day")
        return self


class Event(EventIn):
    id: int


class HealthLogPatch(Input):
    date: dt.date | None = Field(None, description="YYYY-MM-DD")
    weight_kg: float | None = Field(None, gt=0, lt=500, description="Only for kind=weight")
    sleep_hours: float | None = Field(None, gt=0, le=24, description="Only for kind=sleep")
    duration_min: float | None = Field(None, gt=0, le=1440, description="Only for kind=exercise")
    distance_km: float | None = Field(None, gt=0, le=1000, description="Only for kind=exercise")
    calories_kcal: float | None = Field(
        None, gt=0, le=20_000, description="Calories burned, only for kind=exercise and only if the user states them"
    )
    note: Note | None = Field(
        None, description="Exercise type, food eaten or how the user felt. Required for meal and condition"
    )


class HealthLogIn(HealthLogPatch):
    kind: HealthKind
    date: dt.date = Field(description="YYYY-MM-DD")

    @model_validator(mode="after")
    def check_fields(self) -> Self:
        allowed = HEALTH_FIELDS[self.kind]
        numeric = set().union(*HEALTH_FIELDS.values())
        present = {name for name in numeric if getattr(self, name) is not None}
        if extra := present - allowed:
            raise ValueError(f"{', '.join(sorted(extra))} not allowed for kind={self.kind}")
        if self.kind in ("weight", "sleep") and not present:
            raise ValueError(f"{', '.join(allowed)} is required for kind={self.kind}")
        if not present and not self.note:
            raise ValueError(f"kind={self.kind} needs {', '.join(sorted(allowed | {'note'}))}")
        return self


class HealthLog(HealthLogIn):
    id: int


# Latitude and longitude
Coordinate = tuple[Annotated[float, Field(ge=-90, le=90)], Annotated[float, Field(ge=-180, le=180)]]
# One list of points for each stretch between pauses
Route = list[list[Coordinate]]


class WorkoutIn(Input):
    """A walk or run measured by the iPhone."""

    date: dt.date
    note: Note
    duration_min: float
    distance_km: float | None = None
    calories_kcal: float | None = None
    route: Route


class DailySteps(Input):
    date: dt.date
    steps: int = Field(ge=0, le=200_000)


class Change(BaseModel):
    id: int
    entity: EntityName
    entity_id: int
    action: Literal["create", "update", "delete"]
    source: Literal["app", "agent"]
    before: dict[str, Any] | None
    after: dict[str, Any] | None
    current: dict[str, Any] | None
    created_at: str
    undone_at: str | None
    can_undo: bool


class ChatIn(Input):
    message: str = Field(min_length=1, max_length=4000)


class ChatTurn(BaseModel):
    id: int
    message: str
    reply: str | None
    error: str | None
    created_at: str
    changes: list[Change]
