from pathlib import Path
from zoneinfo import ZoneInfo

from pydantic_settings import BaseSettings, SettingsConfigDict

SERVER_DIR = Path(__file__).resolve().parent.parent
REPO_DIR = SERVER_DIR.parent


class Settings(BaseSettings):
    # Fields have no defaults on purpose: .env.example is the single list of values.
    model_config = SettingsConfigDict(env_file=REPO_DIR / ".env", env_file_encoding="utf-8")

    server_host: str
    server_port: int
    database_path: Path
    timezone: ZoneInfo

    ollama_base_url: str
    ollama_model: str
    ollama_timeout_seconds: float
    ollama_keep_alive: str

    model_think: bool
    model_temperature: float
    model_seed: int
    model_context_tokens: int
    model_max_output_tokens: int

    agent_history_turns: int
    agent_max_steps: int
    agent_list_limit: int

    @property
    def database_file(self) -> Path:
        return SERVER_DIR / self.database_path
