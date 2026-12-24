import datetime as dt
import logging
import threading
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Annotated, Any
from uuid import UUID

import httpx
from fastapi import FastAPI, Query, Request
from fastapi.responses import JSONResponse
from pydantic import ValidationError

from app.agent import Agent, AgentError
from app.config import Settings
from app.schemas import (
    Change,
    ChatIn,
    ChatTurn,
    DailySteps,
    Event,
    EventIn,
    EventPatch,
    HealthKind,
    HealthLog,
    HealthLogIn,
    HealthLogPatch,
    Route,
    SummaryKind,
    WorkoutIn,
)
from app.store import Conflict, InvalidInput, NotFound, Store, describe_errors

logger = logging.getLogger("uvicorn.error")

ERROR_STATUS = {NotFound: 404, Conflict: 409, InvalidInput: 422, AgentError: 502}


def _preload(agent: Agent) -> None:
    try:
        agent.preload()
    except AgentError as error:
        # Direct entry works without the model, so the server keeps running.
        logger.warning("Model preload failed; chat will not work until Ollama is available: %s", error)
    else:
        logger.info("Model loaded")


def create_app(settings: Settings, client: httpx.Client | None = None) -> FastAPI:
    store = Store(settings.database_file)
    client = client or httpx.Client(base_url=settings.ollama_base_url, timeout=settings.ollama_timeout_seconds)
    agent = Agent(settings, store, client)

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        threading.Thread(target=_preload, args=(agent,), daemon=True).start()
        yield
        client.close()

    app = FastAPI(title="Personal-Assistant", lifespan=lifespan)

    async def handle_error(_: Request, error: Exception) -> JSONResponse:
        return JSONResponse({"detail": str(error)}, status_code=ERROR_STATUS[type(error)])

    for error_type in ERROR_STATUS:
        app.add_exception_handler(error_type, handle_error)

    @app.get("/status")
    def status() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/events", response_model=list[Event])
    def list_events(start: dt.date, end: dt.date) -> list[dict[str, Any]]:
        return store.list_events(start, end)

    @app.post("/events", response_model=Event, status_code=201)
    def create_event(data: EventIn) -> dict[str, Any]:
        return store.create("event", data)

    @app.patch("/events/{event_id}", response_model=Event)
    def update_event(event_id: int, data: EventPatch) -> dict[str, Any]:
        return store.update("event", event_id, data.model_dump(mode="json", exclude_unset=True))

    @app.delete("/events/{event_id}", status_code=204)
    def delete_event(event_id: int) -> None:
        store.delete("event", event_id)

    @app.get("/health-logs", response_model=list[HealthLog])
    def list_health_logs(start: dt.date, end: dt.date, kind: HealthKind | None = None) -> list[dict[str, Any]]:
        return store.list_health_logs(start, end, kind)

    @app.get("/health-logs/summary")
    def summarize_health(kind: SummaryKind, start: dt.date, end: dt.date) -> dict[str, Any]:
        return store.summarize_health(kind, start, end)

    @app.post("/health-logs", response_model=HealthLog, status_code=201)
    def create_health_log(data: HealthLogIn) -> dict[str, Any]:
        return store.create("health_log", data)

    @app.patch("/health-logs/{log_id}", response_model=HealthLog)
    def update_health_log(log_id: int, data: HealthLogPatch) -> dict[str, Any]:
        return store.update("health_log", log_id, data.model_dump(mode="json", exclude_unset=True))

    @app.delete("/health-logs/{log_id}", status_code=204)
    def delete_health_log(log_id: int) -> None:
        store.delete("health_log", log_id)

    @app.get("/health-logs/{log_id}/route")
    def get_route(log_id: int) -> Route:
        return store.get_route(log_id)

    @app.put("/workouts/{workout_id}", status_code=204)
    def save_workout(workout_id: UUID, data: WorkoutIn) -> None:
        try:
            log = HealthLogIn(kind="exercise", **data.model_dump(exclude={"route"}))
        except ValidationError as error:
            raise InvalidInput(describe_errors(error)) from error
        store.save_workout(str(workout_id), log, data.route)

    @app.get("/steps", response_model=list[DailySteps])
    def list_steps(start: dt.date, end: dt.date) -> list[dict[str, Any]]:
        return store.list_steps(start, end)

    @app.put("/steps", status_code=204)
    def save_steps(days: list[DailySteps]) -> None:
        store.save_steps(days)

    @app.post("/changes/{change_id}/undo", response_model=Change)
    def undo_change(change_id: int) -> dict[str, Any]:
        return store.undo(change_id)

    @app.get("/chat", response_model=list[ChatTurn])
    def list_chat(
        limit: Annotated[int, Query(ge=1, le=100)] = 30, before: int | None = None
    ) -> list[dict[str, Any]]:
        return store.list_turns(limit, before)

    @app.post("/chat", response_model=ChatTurn)
    def send_chat(data: ChatIn) -> dict[str, Any]:
        return agent.reply(data.message)

    @app.post("/chat/reset", status_code=204)
    def reset_chat() -> None:
        store.reset_chat()

    return app
