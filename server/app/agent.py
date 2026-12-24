import datetime as dt
import json
import re
import threading
from typing import Any

import httpx

from app.config import Settings
from app.dates import build_calendar, write_out_dates
from app.store import Store
from app.tools import TOOL_SPECS, run_tool

SYSTEM_PROMPT = """\
You are the user's personal schedule and health assistant. Reply in Korean, briefly.

- Each user message starts with the time it was sent. Resolve words such as "today" from that time.
- Save, change, delete or look up entries only through the tools. Never say something was saved, changed or \
deleted unless a tool result in this turn confirms it.
- When the user tells you about an appointment, a plan or a health fact, call the tool to save it immediately, \
in the same response. Do not announce it first and do not ask for confirmation: the user can undo every change. \
Choose a short title yourself.
- If one message contains several facts, call a tool once for each of them.
- Words such as "tomorrow" or "next Tuesday" already give the date. Never ask the user to confirm a date. \
Dates in the form YYYY-MM-DD in a user message were filled in by the app and are correct.
- Only if the user gave no date for a schedule entry, or no value for a health entry, ask for it instead of guessing. \
Health entries without a date are for today.
- Log sleep on the day the user woke up: "어젯밤" and "간밤" mean today's date.
- Before changing or deleting an entry, find its id with a list tool. If several entries could match, ask which one.
- The user also changes entries in the app. A user message may end with a note listing them; \
the note is more recent than anything said before it.
- For averages, totals and comparisons, call summarize_health and use its numbers. Never calculate them yourself.
- Daily step counts come from the Health app on the iPhone. Read them with summarize_health, kind=steps; \
they cannot be added or changed here, and today's count is not final.
- If a tool returns no data, say so. Do not diagnose illnesses.
"""

# Replies that say something was or will be done: "저장했습니다", "추가해 드릴게요", "일정을 확인합니다"
ANNOUNCED = r"합니다|하겠|할게|해\s*(드리겠|드릴게|보겠|볼게)"
CHANGE_CLAIM = re.compile(
    rf"(저장|기록|추가|등록|예약|변경|수정|삭제|취소)[을를이가]?\s*(완료)?\s*(했|하였|됐|되었|{ANNOUNCED})"
)
LOOKUP_CLAIM = re.compile(rf"(조회|확인)[을를]?\s*({ANNOUNCED})")
# Replies that ask the user for something: "날짜를 알려주시면 저장하겠습니다"
ASKS_USER = re.compile(r"\?|주세요|주시면|주십시오")
UNCONFIRMED_CLAIM_NOTE = (
    "[Note from the app: your reply was not shown, because no entry was saved, changed, deleted or looked up "
    "as it says. If the user's message asks for that, call the tool now. Otherwise answer the user's message again.]"
)


class AgentError(Exception):
    pass


class Agent:
    def __init__(self, settings: Settings, store: Store, client: httpx.Client) -> None:
        self.settings = settings
        self.store = store
        self.client = client
        # One conversation and one GPU: turns run one at a time.
        self.lock = threading.Lock()

    def preload(self) -> None:
        """Load the model into GPU memory so the first chat message does not wait for it."""
        self._request([])

    def reply(self, message: str) -> dict[str, Any]:
        with self.lock:
            history = [m for turn in self.store.recent_transcripts(self.settings.agent_history_turns) for m in turn]
            turn_id = self.store.start_turn(message)
            try:
                reply, transcript = self._run(turn_id, message, history)
            except Exception as error:
                self.store.fail_turn(turn_id, str(error))
                raise
            self.store.finish_turn(turn_id, reply, transcript)
            return self.store.get_turn(turn_id)

    def _run(
        self, turn_id: int, message: str, history: list[dict[str, Any]]
    ) -> tuple[str, list[dict[str, Any]]]:
        now = dt.datetime.now(self.settings.timezone)
        content = f"[{now:%Y-%m-%d %H:%M %A}] {write_out_dates(message, now.date())}" + self._app_changes_note()
        transcript: list[dict[str, Any]] = [{"role": "user", "content": content}]
        # The calendar is only sent for the current message; it is not kept in the history.
        context = [
            {"role": "system", "content": SYSTEM_PROMPT},
            *history,
            {"role": "user", "content": f"{build_calendar(now.date())}\n\n{content}"},
        ]
        claim_checked = False
        for _ in range(self.settings.agent_max_steps):
            data = self._request([*context, *transcript[1:]])
            if data.get("done_reason") == "length":
                raise AgentError("the model reached its output or context limit")
            answer = data["message"]
            calls = answer.get("tool_calls") or []
            content = answer.get("content", "").strip()
            if not calls:
                if not content:
                    raise AgentError("the model returned an empty reply")
                transcript.append({"role": "assistant", "content": content})
                if not claim_checked and self._is_unconfirmed_claim(content, turn_id, transcript):
                    claim_checked = True
                    transcript.append({"role": "user", "content": UNCONFIRMED_CLAIM_NOTE})
                    continue
                return content, transcript
            transcript.append({"role": "assistant", "content": content, "tool_calls": calls})
            for call in calls:
                name = call["function"]["name"]
                result = run_tool(
                    self.store, name, call["function"]["arguments"], turn_id, self.settings.agent_list_limit
                )
                transcript.append(
                    {"role": "tool", "tool_name": name, "content": json.dumps(result, ensure_ascii=False)}
                )
        raise AgentError("the model did not finish within the step limit")

    def _is_unconfirmed_claim(self, reply: str, turn_id: int, transcript: list[dict[str, Any]]) -> bool:
        if ASKS_USER.search(reply):
            return False
        if CHANGE_CLAIM.search(reply):
            return not self.store.get_turn(turn_id)["changes"]
        used_tool = any(message["role"] == "tool" for message in transcript)
        return bool(LOOKUP_CLAIM.search(reply)) and not used_tool

    def _app_changes_note(self) -> str:
        entries = self.store.entries_changed_since_last_turn()
        if not entries:
            return ""
        limit = self.settings.agent_list_limit
        lines = [json.dumps(entry, ensure_ascii=False) for entry in entries[:limit]]
        if len(entries) > limit:
            lines.append(f"{len(entries) - limit} more entries changed; use the list tools to see them.")
        return "\n\n[Note from the app: current state of entries changed since the last message]\n" + "\n".join(lines)

    def _request(self, messages: list[dict[str, Any]]) -> dict[str, Any]:
        try:
            response = self.client.post(
                "/api/chat",
                json={
                    "model": self.settings.ollama_model,
                    "messages": messages,
                    "tools": TOOL_SPECS,
                    "stream": False,
                    "think": self.settings.model_think,
                    "keep_alive": self.settings.ollama_keep_alive,
                    "options": {
                        "temperature": self.settings.model_temperature,
                        "seed": self.settings.model_seed,
                        "num_ctx": self.settings.model_context_tokens,
                        "num_predict": self.settings.model_max_output_tokens,
                    },
                },
            )
            response.raise_for_status()
        except httpx.HTTPStatusError as error:
            raise AgentError(f"Ollama returned {error.response.status_code}: {error.response.text}") from error
        except httpx.HTTPError as error:
            raise AgentError(f"Ollama request failed: {error!r}") from error
        return response.json()
