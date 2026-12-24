# Personal-Assistant

A self-hosted agent for managing a personal schedule and health log, and for analyzing that data. It runs on a local Qwen 3.5 9B model, so personal data stays on your own machine.

> **Status:** the server works. The iOS app is new and has not been tested much yet.

## Planned features

- Record schedule and health entries directly in the iOS app.
- Record entries by chatting: the agent calls tools to save them.
- Dictate chat messages. Speech is turned into text on the iPhone, and you check it before sending.
- See every entry the agent saves in the chat, and edit or undo it.
- Measure walks and runs with GPS: distance, time, pace, route and estimated calories.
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

## Building the iOS app

Requirements: a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen), and an iPhone with iOS 18 or later.

1. Create `ios/Config/Signing.local.xcconfig`. Git ignores this file:

   ```text
   DEVELOPMENT_TEAM = <your team ID>
   PRODUCT_BUNDLE_IDENTIFIER = <a unique ID, such as com.example.personal-assistant>
   ```

2. Run `xcodegen` in `ios/`, then open `PersonalAssistant.xcodeproj`.
3. Select your iPhone and run the app. Allow it to read steps and motion data when asked.
4. On the PC, run `tailscale serve --bg --http=80 8000` to share the server inside your tailnet. Enter the PC's full Tailscale name (ending in `.ts.net`) in the app. Plain HTTP is allowed only for these names, because Tailscale already encrypts the traffic.

Step counts are copied from the Health app when the app opens. Sleep is only suggested, from the time the iPhone lay still at night, and saved when you confirm it.

Walks and runs are measured with GPS after you start them in the Health tab, also while the screen is off. Calories are a rough estimate from distance, time and body weight (ACSM equations for level ground). Routes are stored only in the server's database and are never sent to the model. A deleted workout's route stays in the database so that the deletion can be undone. Showing a map loads tiles for that area from Apple Maps.

The lettering of the name on the launch screen is drawn from [Nanum Brush Script](https://fonts.google.com/specimen/Nanum+Brush+Script) (SIL Open Font License).
