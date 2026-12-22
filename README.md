<p align="center">
  <img src="docs/icon.png" width="96" height="96" alt="Benson app icon" />
</p>

<h1 align="center">Benson</h1>

<p align="center">
  A native macOS (Apple Silicon, macOS 15+) voice and vision desktop agent built in Swift 6.<br/>
  Watches your screen when needed, listens 100% locally ($0 voice API fees), and controls your Mac with your own API keys (BYOK).
</p>

<p align="center">
  <img src="docs/hud-states.png" width="560" alt="Benson Listening, Thinking, and Working status pills" />
</p>

https://github.com/user-attachments/assets/a097c641-787c-4eeb-92fe-eb5b4cdb278a

## Benson fork

This fork of [kenveroworks/benson](https://github.com/kenveroworks/benson) adds a dedicated Settings window, a five-item menu bar menu, and Fish Audio voice replies with a speech speed control.

[Download Benson 0.5.21 for Apple Silicon](https://github.com/perryraskin/benson/releases/tag/benson-0.5.21) (macOS 15 or later). The ZIP uses the Benson Local Dev certificate and has no Apple notarization. Verify the download against `SHA256SUMS.txt`. Upgrading from the ad-hoc signed 0.5.2 release may require macOS permissions and Keychain approval again.

## Selected changes from [upstream 0.5.12](https://github.com/kenveroworks/benson/releases/tag/v0.5.12) (local build 0.5.21)

- **Settings > Advanced > Request Efficiency** lets you turn off any of three defaults. Benson skips screenshots for simple navigation when the destination is elsewhere, removes earlier commands’ images while retaining their text, and prioritizes relevant controls in long accessibility lists.
- **Settings > Advanced > Local Models** shows downloaded speech models and their disk usage. Choose the active Parakeet pack under Voice. Deleting a model requires confirmation and may turn off its feature.
- Benson checks supported switches before clicking, waits for browser loading signals after navigation, and retries a blank-looking capture once.
- Benson repairs common formatting mistakes in model actions locally. Shell, AppleScript and page script operations still require exact names. Existing action approvals apply.
- Run `python3 scripts/latency_report.py --last 50` to summarize recent turns and model requests. The local timing logs under `~/Library/Logs/Benson/` record sizes, timings and tool outcomes without storing prompts, screenshots or API keys.

The local build keeps the Benson Local Dev identity, Keychain helper, Fish Audio playback, voice interruptions and Parakeet English v2 with Ultra fallback.

## Voice interruptions and latency (local build 0.5.20)

Enable **Interrupt While Speaking** to lower playback volume when speech starts. Say “stop” to end a reply or use the wake word for a new request. During an open conversation, a directed follow-up can interrupt without the wake word. Benson restores the volume after 900 ms if it hears no clear request. Confirmation prompts keep the mic muted during playback. This uses the existing local speech detector and recognizer.

Fish Audio warms its connection with a throttled HEAD request containing no key or speech. Playback can start with 30 ms of PCM instead of 120 ms. Typed requests also warm the model connection during setup, adapted from [upstream](https://github.com/kenveroworks/benson/commit/fec9dd4).

## Selected upstream changes (local build 0.5.19)

Benson distinguishes direct wake requests from mentions of its name. It waits less after complete commands and gives unfinished phrases more time. Open-mic follow-ups can include natural questions and short answers to a question Benson just asked.

Moving the mouse during an action pauses the task. Click **Resume** or say “continue” to let Benson look again. Pauses expire after five minutes. Press Escape twice to stop.

Benson can find a control by its label when a step runs, check for an expected result and stop the batch if a step fails. Temporary provider errors get up to two retries before the first streamed action or reply. Retries stay with the selected provider.

The last 200 timing records live in `~/Library/Logs/Benson/stage-timings.jsonl`. They include word counts and elapsed times for speech processing, dispatch, first streamed output, first action and completion when available. They omit transcripts and screenshots. Screenshot hashing samples rows directly when possible. Reply cards reuse Markdown rendering for unchanged text.

This build keeps Fish Audio, Parakeet English v2 with Ultra fallback, the existing Keychain helper and on-demand screenshots. It does not include upstream’s rolling screen history.

## Window controls (local build 0.5.18)

Benson sends your request to your configured AI provider. The planner uses conversation history and a live inventory of eligible windows to resolve app nicknames and follow-ups. This adds model latency and API usage to window requests.

Benson scans windows alongside desktop capture on regular and speculative requests. It reads each window’s state in one Accessibility call when supported. The planner still interprets each request, so response time depends on the provider and session history.

The inventory includes app names, temporary window IDs, focus and minimized state, and up to eight recent window changes. It omits window titles. The regular desktop context and screenshot settings still apply. New Session clears the window history.

The planner selects a window ID or requests a batch. Swift checks the target again through macOS Accessibility and verifies the change. Hidden apps and apps excluded by Privacy Shield are unavailable. Minimizing all windows skips full-screen and already minimized windows. Undo uses the recorded window IDs. AppleScript keeps its existing approval rules.

Benson keeps the selected Parakeet model in memory while wake listening is on. This uses more idle RAM to avoid repeated cold starts.

## Selected upstream fixes (local build 0.5.14)

This fork incorporates selected changes through [upstream v0.5.6](https://github.com/kenveroworks/benson/commit/3452209733e0dbb0d3615e6967ff668362d9c81b). The custom menu, Settings window, Fish Audio, microphone calibration, window undo, and signed Keychain helper remain in place.

- Earlybird resets once per quiet pause. It keeps 550 ms before speech and 450 ms afterward to catch soft syllables.
- **Settings > Voice > Listening > Parakeet Model** offers English (v2) and Multilingual (Ultra). Existing Ultra installations can keep using Ultra. Select a model and choose **Download** if needed. Earlybird still listens for the wake word.
- Replies avoid focused fields and speech controls. Clarifying questions stay visible for 20 seconds. When a task reaches its step limit, Benson explains where it stopped.
- Benson checks a fresh screenshot once after an apparently missed final click. Dense interfaces get sharper screenshots. Custom endpoints can override coordinate scaling. Native OpenAI keeps pixel coordinates.
- Switching apps clears old annotations. Whole-page questions keep the full screenshot.

## Settings and voice feedback (source builds)

Spoken replies leave 12 points below the status panel so the orb and Stop button stay clear of the text through fade-out.

- **Model & Keys** shows the selected model under a compact provider menu. Select one of five reasoning tabs from Lowest to Max. The filled bars indicate effort. Voice and Advanced use the same menus, with tabs for push-to-talk mode and audio buffer duration. A saved key that needs permission offers **Authorize access**. The key’s options menu asks for confirmation before removal.
- **Voice** shows a live microphone waveform and the latest transcript. “Wake word detected” appears for 2.5 seconds when a wake match starts command capture. Use **Play preview** and **Stop preview** to check your voice and speed. Fish Audio previews use the configured API.
- The menu shows Benson’s status above Command Bar, New Session, Stop Current Action, Open All Settings, and Quit. The status pill distinguishes speech preparation from playback. Recording and confirmation controls stay available.

## Direct requests (source builds)

Benson marks wake-word, push-to-talk and typed requests as direct even after removing the wake word. If the model mistakes a direct question for background conversation, Benson asks for clarification. Passive follow-ups still use side-conversation filtering.

## Microphone (source builds from 0.5.13)

Open **Settings > Voice > Microphone**. Choose **System Default** to follow macOS, or pick an input for Benson. Check the active microphone under the picker. If the preferred mic disconnects, Benson tries the system input and switches back when the mic returns.

1. Enable wake listening and grant microphone access. Choose **Calibrate** and stay quiet for 3 seconds. Benson saves the median room level for that microphone, without saving a recording. Recalibrate after changing rooms.
2. Say “Benson, what time is it?” from your usual seat. **Automatic gain** boosts quiet speech in the local Earlybird and Parakeet audio path. The macOS input volume and direct Apple Speech feed stay unchanged.
3. **Far-field listening** lowers the speech thresholds and allows more gain for distant voices. Both switches start on. Turn far-field listening off if background voices cause extra wakes. Room noise tracking continues automatically.

## Wake sensitivity (source builds after 0.5.2)

Open **Settings > Voice > Listening > Wake Sensitivity** to choose how closely speech must match the wake word.

- **Strict** requires the exact wake word to start a session.
- **Balanced** (default) keeps normal wake matching. If Earlybird hears a similar name alone, the selected Parakeet model checks up to 3 seconds of audio locally after a pause. “Vincent” alone needs a second reading of “Benson” or a close spelling.
- **High** also accepts selected sound-alikes when both models agree. Use Balanced if someone named Vincent triggers Benson.

Say “Benson, can you check this?” in one breath, or pause after “Benson.” After the chime, you have 5.5 seconds to start your request. Balanced and High recognize selected sound-alikes at the start of direct requests such as “Vincent, can you…” Strict keeps exact matching.

Benson waits longer after unfinished phrases such as “could you” and responds sooner to complete requests like “undo that.” If voice activity resumes before the fallback timer expires, Benson gives the transcript up to 1.6 extra seconds to catch up. An empty wake capture shows a quiet retry message.

The second check requires Earlybird and an installed Parakeet model. It starts an empty listening session. It never runs the second transcript as a command.

## Features

- **Fast & low cost (BYOK):** Often faster than Skydive on common tasks, and at parity across most everyday desktop workflows (outside real-time games). Runs best with **Anthropic Claude Haiku 5.5** *(Recommended)* or **OpenAI GPT-6 Luna** (stateless `store: false`), with opt-in **Deep Model Escalation** (Sonnet 5.5 / Sol on hard or stuck turns), **OpenAI Fast Mode** (`service_tier: fast`, ~2x token cost), **OpenAI WebSocket Mode (Beta)** (persistent connection with automatic REST fallback), **Speculative Open-Mic Overlap**, and custom/local endpoints (**Ollama**, **LM Studio**, **MLX**, **OpenRouter**, plus a 1-click **Vercel DeepSeek 1k/s** preset) under Advanced. Uses a faster static-screen and Turn-1 pipeline, adaptive screenshot resolution (`1024px` routine, `1280px` detail/annotations), and deterministic prompt caching.
- **Hands-free local voice ($0):** Native offline speech recognition with a selectable **Voice Engine** picker: **Earlybird-29M** (fast streaming trigger) + optional **Parakeet v2 or Ultra** on the Apple Neural Engine (recommended, ~2.5x better on casual speech, with automatic custom vocabulary boosting), built-in **Apple Speech**, or optional cloud refine (**OpenAI** `gpt-4o-mini-transcribe` or **Groq** `whisper-large-v3-turbo`). Includes **Silero VAD** speech detection, opt-in **Smart Turn v3.2** (Beta, ~16 MB CoreML download) to detect when you finish a thought, opt-in **Voice ID** (`wespeaker_v2`, Beta, macOS 15+, ~8 MB, stores only a ~1 KB local fingerprint and zero raw audio), and opt-in **Speaker Echo Cancellation** (`LocalVQE`, Beta, macOS 14.2+, ~19 MB, cancels loud laptop-speaker media via Core Audio Process Tap). Say your wake word once to start a session, keep talking naturally, or redirect Benson mid-task.
- **Optional offline voice replies:** Build the standalone [Darian Voice](https://github.com/AustinAWay/Darian-Voice) binaries (not bundled in git) and place them in `Resources/Darian/` before running `./scripts/build_app.sh`.
- **Instant local commands & routines ($0):** Open and close apps or websites (reusing exact-host browser tabs), custom **`shortcuts.md`** voice routines, live voice scrolling, live dictation, YouTube seeking, window tiling, screen recording, and multi-step undo.
- **Native macOS UI & grounding:** Transcription-free floating status pill (hidden from Benson's own screenshots) with a voice-reactive orb and spring animations, warm glass chimes, a silent `Option + Space` Notch Command Bar, active watcher indicator, draining countdown bars on Undo and Confirm, live-streaming adaptive light/dark reply cards (safe inline Markdown, 1-click actions, hover to pause, scroll long replies), stronger grounding (AX BFS + 2x Retina zoom), OCR-snapped semantic on-screen drawings, interactive step-by-step guides, optional **Launch at Login**, and a keyless **Try Demo** preview.
- **Private & secure by default:**
  - Hardened **Local Privacy Shield** excludes password managers and custom blocked apps from ScreenCaptureKit, Accessibility, and OCR, and masks password fields, API keys, JWTs, PEM keys, SSNs, and credit cards locally before upload.
  - API keys are stored only in macOS Keychain.
  - Hardened OS-level **SafetyGate** blocks credential/system tampering, confirms destructive actions, and includes instant kill-switches (`"STOP"`, `Option + Esc`, `Esc × 2`, or moving your mouse).
- **Hardened MCP server (`Benson --mcp`):** Drive macOS safely from Claude Code, Cursor, or Codex with `benson_*` tools (legacy `jarvis_*` aliases still accepted), covered by macOS PR CI.

## Build & Run

Requires Apple Silicon Mac running macOS 15+ and Xcode / Swift 6.2. Prebuilt Apple Silicon releases include an ad-hoc signed app and `SHA256SUMS.txt`. [GitHub Releases](https://github.com/perryraskin/benson/releases)

```zsh
git clone https://github.com/perryraskin/benson.git
cd benson
swift test
./scripts/build_app.sh
open build/Benson.app
```

1. Click **Benson** in the menu bar and choose **Open All Settings…**.
2. Add an **Anthropic** *(Recommended)* or **OpenAI** API key.
3. Grant **Microphone**, **Accessibility**, and **Screen Recording** permissions.
4. Say **"Benson, open YouTube"** or press **`Option + Space`** to type.

### Keychain access (source builds after 0.5.3)

Local builds signed with `Benson Local Dev` from 0.5.11 use a signed XPC service named **BensonKeychain**. Benson and its helper check each other’s bundle ID and signing certificate. The build reuses the installed helper when its sources and signing identity match. Routine app updates then keep the same Keychain identity.

On the first upgrade, click **Authorize access** for each saved key. Choose **Always Allow** in the macOS prompt for BensonKeychain to retain access. Changing the helper or certificate, resetting Keychain permissions, or switching to another distribution may require approval again.

Benson checks saved keys silently at startup, during New Session, and when handling commands. A locked key stays in Keychain. Open **Settings > Model & Keys** or **Voice > Fish Audio Connection** and click **Authorize access** beside a locked key. macOS may ask for permission when you authorize, save, or remove a key. Enter your password only in the macOS dialog.

In source builds after 0.5.4, **Ready** means Benson can read the saved key. The provider still validates it when you send a request. **Locked** means the key exists and needs permission. Use **Authorize** without removing or re-entering the key. If a model key is inaccessible, Benson retries once before reporting the problem. Failed lookups no longer persist until restart.

Keep the same signing certificate across local builds. The build script recognizes a certificate named `Benson Local Dev`. Reusing its name with a new certificate creates a different signing identity.

For Fish Audio, open **Voice**, choose **Fish Audio**, then add your voice reference ID and API key under **Fish Audio Connection**. Adjust **Speech Speed** and use **Play Preview** to hear the result. Benson stores the key in macOS Keychain and sends reply text to Fish Audio for synthesis.

When publishing a release, update this README for changes to installation, settings, or behavior and link the current download.

## License

- **Benson:** [MIT License](LICENSE)
- **FluidAudio:** Apache License 2.0 (`Resources/LICENSES/FLUIDAUDIO-LICENSE.txt`)
- **Earlybird-29M / Moonshine:** MIT License (`Resources/LICENSES/EARLYBIRD-LICENSE.txt`)
- **Darian Voice / CMU Dict:** MIT + BSD-2-Clause (`Resources/LICENSES/DARIAN-LICENSE.txt`)
- Optional runtime-downloaded models (**Parakeet Ultra** CC-BY-4.0, **Silero VAD**, **Smart Turn v3.2** BSD-2-Clause, **wespeaker_v2** CC BY 4.0, **LocalVQE** Apache License 2.0) are fetched on demand to local Application Support storage and are not bundled in this repository.
