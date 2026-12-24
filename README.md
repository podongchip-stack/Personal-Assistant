# Personal-Assistant

A self-hosted agent for managing a personal schedule and health log, and for analyzing that data. It runs on a local Qwen 3.5 9B model, so personal data stays on your own machine.

> **Status:** the server works. The iOS app is not implemented yet.

## Planned features

- Record schedule and health entries directly in the iOS app.
- Record entries by chatting: the agent calls tools to save them.
- See every entry the agent saves in the chat, and edit or undo it.
- Ask questions about your data. The server computes the numbers and the model interprets them.

## Architecture

```text
iPhone (SwiftUI) -> Tailscale -> Windows PC: FastAPI -> Ollama (Qwen 3.5 9B)
                                                     -> SQLite
```

The server is reachable only through Tailscale and is never exposed directly to the internet.

## Planned repository layout

| Path | Contents |
| --- | --- |
| `server/` | FastAPI server, database, and agent tools |
| `ios/` | SwiftUI app |
| `docs/` | Design notes |

## Running the server

Requirements: Python 3.12 and [Ollama](https://ollama.com) with about 11 GB of free GPU memory.

1. Copy `.env.example` to `.env` and adjust the values. `.env`, databases, logs, and model weights are ignored by git.
2. Start Ollama and download the model: `ollama pull qwen3.5:9b-q8_0`
3. Install the packages: `pip install -r server/requirements.txt`
4. Start the server from `server/`: `python -m app`

The interactive API reference is at <http://127.0.0.1:8000/docs>.

The API has no login of its own. Keep `SERVER_HOST` on loopback and share it only inside your tailnet.

## Tests

Run these from `server/`:

- `pytest` runs the automated tests. They do not need Ollama.
- `pytest -m live` checks Korean tool calling against the real model.
