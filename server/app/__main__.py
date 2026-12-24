import uvicorn

from app.config import Settings
from app.main import create_app

settings = Settings()
uvicorn.run(create_app(settings), host=settings.server_host, port=settings.server_port)
