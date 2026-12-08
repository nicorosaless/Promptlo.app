# Promptlo (formerly OptiPrompt)

> **Archived.** Side project from October 2025, no longer maintained.

macOS app to optimize and refine prompts locally using models managed by Ollama.

## Key Features
- Global hotkey: select text in any app, optimize it, and replace it.
- Embedded FastAPI backend (Python source only). The app can create an external venv on first run if needed; end users only need Ollama.
- Automatic model prewarming to reduce first-use latency.
- Metrics (TTFB and total duration) and notifications.
- Management of selected model and fallback if not installed.

## First Use (End User)
1. Install Ollama from https://ollama.com/download and run the app (leave the daemon running).
2. (Optional) Download a lightweight model in the terminal:
  ```bash
  ollama pull gemma2:2b
  ```
3. Open Promptlo.app. You will see the main window, and after a few seconds, the backend will be ready (automatic prewarm + embedded backend).
4. Open any editor, select text, and press the default shortcut `⌘⇧O` (cmd+shift+o) (or your configured hotkey).
5. The text will be replaced with the optimized version; notification with latency and model.

If the model was not installed, the backend will try to install it (may take a while) or will temporarily fall back to another.

## Shortcuts / Settings
- Change model and system prompt in Settings (gear icon or Settings menu).
- You can disable automatic replacement to only see the result and copy it.

## Simplified Structure (after build)
```
Promptlo.app
  Contents/
   MacOS/ (Swift binary)
   Resources/
    backend_py/
      app.py
      requirements.txt
```

## Backend Embedding & Prewarm
The Python FastAPI backend lives in `Resources/backend_py` and is copied automatically into the app bundle via a Run Script build phase (`Embed Backend`). No manual setup is required for users. On first run, the app can create an external venv under Application Support based on the bundled `requirements.txt`. A lightweight request is launched after the first successful health check to load model weights (disable by setting `PROMPTLO_DISABLE_PREWARM=1`).

If you modify backend Python dependencies for local dev:
```bash
./Scripts/prepare_backend.sh   # create/update a local venv in build/backend_venv (not bundled)
```
Then rebuild the app so the updated folder is re‑embedded.

## Quick Development
```bash
# Build app (no sudo) and zip artifact
./Scripts/build_app.sh Release

# Prepare local venv (optional, for running backend manually)
./Scripts/prepare_backend.sh
# Run manual backend (optional)
python OptiPrompt/OptiPrompt/OptiPrompt/Resources/backend_py/app.py
```

# Launch app from Xcode

Note: do not use sudo to run any of the scripts, as it can break Xcode permissions and the build will be blocked by the script's guard.

## Sign and notarize (optional, for distribution)

Set up a notarytool profile once (outside the repo):

```bash
xcrun notarytool store-credentials PROMPTLO_NOTARY \
  --apple-id "you@example.com" --team-id "TEAMID1234" --password "app-specific-password"
```

Then sign and notarize the built app:

```bash
export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID1234)"
export TEAM_ID="TEAMID1234"
export NOTARY_PROFILE="PROMPTLO_NOTARY"
./Scripts/sign_and_notarize.sh build/Promptlo.app
```
```

## Common Issues
| Symptom | Cause | Solution |
|---|---|---|
| FastAPI import error | venv not created / not embedded | Run `prepare_backend.sh` and rebuild |
| Model not found | Not installed in Ollama | `ollama pull gemma2:2b` or rely on auto‑pull |
| High TTFB first use | Model cold start | Prewarm (automatic) |
| Download progress stalls at ~93% | Synthetic ramp waiting for real layer metrics | Pending enhancement: parse layer counts & bytes (see TODO) |

## Roadmap (Short List)
| Item | Status |
|------|--------|
| Real-time parsing of layer counts for pull progress (replace synthetic > 93%) | Planned |
| Smarter adaptive polling (reduce CPU) | In place (2-stage) |
| Configurable model presets & quality tiers | Planned |
| Improved non-modal notifications | Planned |

## License
MIT (add your license text here if applicable).

---
Document generated for initial distribution. Adjust as the project evolves.
