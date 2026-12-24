# Personal-Assistant

A self-hosted agent for managing a personal schedule and health log, and for analyzing that data. It runs on a local Qwen 3.5 9B model, so personal data stays on your own machine.

> **Status:** early setup. The server and the iOS app are not implemented yet.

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

## Configuration

Copy `.env.example` to `.env` and adjust the values. `.env`, databases, logs, and model weights are ignored by git.
