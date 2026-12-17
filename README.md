# Burble

A personal dictation app for macOS that lives in the menu bar. Hold a key, speak, and the text is typed wherever your cursor is. Speech recognition runs on your Mac.

Inspired by Handy and Wispr Flow.

## Features

- **Hold-to-talk hotkey**: hold Right Option to dictate, release to paste. **Double-tap** to lock recording on, then tap once to stop. Choose another modifier key, or record any custom shortcut (e.g. ⌃⌥Space, or a chord like ⌃⌥) in Settings › General.
- **Menu bar status**: the icon shows ready / listening / transcribing / paused-for-call / off. Turn dictation on and off from the menu (⌘D).
- **On-device speech-to-text**: WhisperKit with Whisper large-v3 turbo, on the Neural Engine. Works offline.
- **Word memory**: a dictionary of names and jargon (used to steer Whisper and to fix capitalization), plus "when I say X, write Y" replacement rules.
- **Teams call detection**: dictation pauses automatically while Microsoft Teams has the microphone open, and resumes when the call ends. The menu offers "Use anyway during this call". More apps (Zoom, Meet…) can be added in Settings › Meetings.
- **Dock icon (optional)**: Burble lives in the menu bar; turn on Settings › General › Show in Dock to keep it in the Dock too.
- **Prompt mode**: hold a second key (Right Command by default) and describe what you want an AI to do. Burble rewrites it as a structured prompt with XML sections (`<context>`, `<task>`, `<instructions>`, `<output_format>`…) following Anthropic's prompting best practices, then pastes it. Written by Claude or Apple's on-device model.
- **Build** (Figma): select a frame in Figma, dictate a prompt and choose **Run in Figma**. Burble checks (read-only) that a frame is selected, shows Claude's plan, and only after you click **Build in this frame** does Claude Code (on your Claude plan, not API billing) build it inside that frame with your Figma MCP connection. A progress bar (step, step count, timer, Stop) stays on screen while it builds, and the menu bar shows progress too. Every build is kept in **Settings › Build › History** (prompt, plan, steps, result, Open in Figma); click the build line in the menu to jump there. Optionally set a dedicated **Build key** (Settings › Build) to skip the first question.
- **Fits into existing text**: dictating into the middle of a sentence gives lowercase, no stray period and correct spacing (reads the text around the cursor via Accessibility; Settings › General › Match surrounding text).
- **Choose your AI**: cleanup and prompt mode can each use Claude API, Apple's on-device model, **GitHub Copilot CLI** (your Copilot subscription) or a **local OpenAI-compatible server** such as Kobashi; Build can run on Claude Code or Copilot CLI. Each provider has a Test speed button, and Last dictation shows which AI ran and how long it took.
- **Sounds**: pick the start and stop sounds (or none), set their volume, or turn them off in Settings › General.
- **Optional AI cleanup**: Off, on-device (Apple Intelligence), or Claude API. Removes "um"s, fixes punctuation, and applies self-corrections. If cleanup fails or is slow, the raw text is pasted instead.

## Requirements

- macOS 26 (Tahoe). Apple silicon recommended. Intel Macs work too: WhisperKit crashes on Intel, so Burble uses Apple Speech there (Apple processes the audio on its servers), and on-device AI cleanup isn't available, so use Claude
- Xcode 26
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Build and run

```bash
git clone https://github.com/cspidey9/Burble.git && cd Burble
```

```bash
xcodegen generate
```

```bash
open Burble.xcodeproj
```

In Xcode, press ⌘R. (The signing team is set in `project.yml` as `DEVELOPMENT_TEAM`; change it there if you build with a different Apple ID.)

On first launch:

1. Allow **Microphone** access.
2. Allow **Accessibility** (System Settings › Privacy & Security). This is needed to paste.
3. Allow **Input Monitoring** if asked. This is needed to see the hotkey in other apps.
4. Wait for the menu bar icon to change from ⬇︎ (downloading the ~630 MB model, first launch only) to the waveform.

Signing with your own team keeps permissions stable between rebuilds. With ad-hoc signing, macOS forgets them on every build.

## Install (run without Xcode)

Builds a Release copy, installs it in /Applications and starts it. Run it again after each `git pull` to update:

```bash
./scripts/install.sh
```

Then turn on **Settings › General › Launch at login**. If macOS asks for permissions again, allow them for the copy in Applications.

## Run the unit tests

The logic (hotkey timing, vocabulary, status rules, meeting detection, Claude request/response handling) lives in the `BurbleCore` package and is tested without a microphone:

```bash
cd BurbleCore && swift test
```

## Project layout

```
project.yml            XcodeGen spec (the .xcodeproj is generated, not committed)
BurbleCore/            Platform-independent logic + unit tests
Burble/
  App/                 App entry, menu, AppController (the dictation pipeline)
  Hotkey/              CGEventTap key monitor
  Audio/               Microphone capture (16 kHz mono) and the floating HUD
  Transcription/       WhisperKit engine
  Cleanup/             Apple Foundation Models and Claude cleanup providers
  Vocabulary/          Word-memory storage
  Insertion/           Clipboard + ⌘V paste with clipboard restore
  Meetings/            CoreAudio "who has the mic" detector
  Settings/            Preferences and the Settings window
  Support/             Permissions and Keychain helpers
```

## App icon

The master artwork is `Design/AppIcon.svg` (coral speech bubble with a waveform). The PNG sizes in `Burble/Assets.xcassets/AppIcon.appiconset/` are rendered from it. If you edit the SVG, re-export all ten sizes with the same file names.

## Privacy

- Audio never leaves your Mac. It's held in memory only, and is written to disk only if you choose **Save last recording…** in the menu.
- Your vocabulary is stored at `~/Library/Application Support/Burble/vocabulary.json`.
- With Claude cleanup on, only the transcript **text** is sent to the Anthropic API. The API key is stored in your Keychain.

## Roadmap

- Searchable dictation history (kept on the Mac, auto-deleted after 30 days)
- Learn corrections from edits you make right after a paste
- Microphone picker; per-app styles (casual in Slack, formal in Mail)
