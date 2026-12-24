from pathlib import Path

import pytest

from app.config import REPO_DIR, Settings
from app.store import Store


@pytest.fixture
def settings(tmp_path: Path) -> Settings:
    # An absolute path replaces server/ when joined, so tests never touch the real database.
    return Settings(_env_file=REPO_DIR / ".env.example", database_path=tmp_path / "test.db")


@pytest.fixture
def store(settings: Settings) -> Store:
    return Store(settings.database_file)
