**English** | [简体中文](./README.zh-CN.md) | [Changelog](./CHANGELOG.md#english)

# 🚦 AITrafficLight

> A native macOS **multi-agent conversation manager, progress monitor & notification widget** (MacBook Notch & Menu Bar) for **Claude Code**, **Codex** (local & Cloud), **Gemini (Antigravity)**, and **Tencent WorkBuddy** sessions.
>
> 面向 macOS 的 **多 Agent 对话管理、并行状态监控与审批/完成通知提醒工具**（MacBook 刘海屏 / 菜单栏悬浮红绿灯）。

---

## ✨ Why AITrafficLight?

As **multi-agent workflows** and **parallel AI coding sessions** become part of daily engineering, running multiple long-running conversations across different desktop apps makes tracking progress hard:

- You switch to another task and lose track of which background agent finished, which is still running, and which is blocked waiting for approval or user input;
- Flipping through windows to manage **multi-agent collaboration** breaks focus;
- Clicking into a finished chat once and getting pulled away often makes you forget to review the result.

**AITrafficLight** gives you an instant, zero-clutter **multi-agent status & notification overview** right beside your MacBook notch or floating above your menu bar:

- 🔴 **Red (Needs Attention)**: An agent is waiting for command permission, plan confirmation, multi-choice selection, or user input (blinking alert with embedded count).
- 🟡 **Yellow (In Progress)**: Conversations actively thinking or running tools in the background (breathing glow with embedded count).
- 🟢 **Green (Completed · Unread)**: Tasks that finished cleanly and await your review (blinking alert with embedded count).

---

## 🚀 Key Features

- **MacBook Notch Dock + Free Floating Dual Modes**
  - **Notch Mode (Default)** places the matte-black light capsule against either edge of the MacBook notch. The menu bar lets you choose left or right.
  - **Floating Mode**: Frosted glass HUD capsule that can be dragged anywhere and remembers its position, with one-click reset to top-left.
- **High-Contrast Counts Inside Each Light**
  - Counts render directly centered inside each circular light (white on red, crisp dark text on yellow/green), never truncating.
- **Explicit Manual Read Clearing**
  - Clicking a task row jumps straight into the app **without** clearing its Green status, so you never lose track before reading the output. Only clicking **Mark Read** (or **Mark All Read**) clears the Green light, persisted across restarts.
  - Starts with a clean current-time baseline so historical conversations never flood Green on first launch.
- **Zero Premature Green Flashes**
  - Adaptive backward tail scanning (`64 KB → 16 MB`) for large Codex rollout logs, plus active-tool / commentary detection and a `3s` completion settle window so multi-step runs never flash Green mid-turn.
- **One-Click Conversation Jump**
  - Jumps directly into the exact conversation via native deep links (`codex://threads/...`, `claude://resume?session=...` / `claude://code/...`, `workbuddy://chat/...`) and Accessibility sidebar navigation for **Antigravity (Gemini)** and **Codex Cloud (`☁️`)**.
- **Lightweight & 100% Native**
  - Built with SwiftUI, AppKit, and system `SQLite3` — zero third-party dependencies, ~75–85 MB RAM, menu bar controls, and LaunchAgent auto-start support.

---

## 🧩 Supported Desktop Apps & Detection

| AI App | Local Read-Only Sources | State Signals | Jump Target |
| :--- | :--- | :--- | :--- |
| **Gemini (Antigravity)** | `~/.gemini/antigravity/conversation_summaries.db`<br>`~/.gemini/antigravity/brain/*/transcript.jsonl` | Running / pending tool calls → 🟡<br>`ask_question` / `WAITING` / `APPROVAL` → 🔴<br>Settled idle after turn → 🟢 | Direct Accessibility sidebar click (`AXURL` `/c/<id>`) |
| **Codex Desktop** | `~/.codex/state_*.sqlite`<br>`~/.codex/sessions/**/rollout-*.jsonl`<br>Optional macOS Accessibility (`AXUIElement`) | `task_started` / tool calls / `commentary` → 🟡<br>`request_user_input*` / approval / Cloud sidebar `需要用户输入` → 🔴<br>Settled `task_complete` / Cloud completion → 🟢 | `codex://threads/<id>`<br>Direct sidebar AX click for Cloud (`☁️`) / fallback |
| **Claude Code Desktop** | `~/.claude/projects/*/*.jsonl`<br>Optional real-time hook stream | `UserPromptSubmit` / `tool_use` → 🟡<br>`PermissionRequest` / `AskUserQuestion` / `ExitPlanMode` → 🔴<br>`Stop` / `end_turn` → 🟢 | `claude://resume?session=<uuid>`<br>`claude://code/continue?session=<local_id>`<br>`claude://code/needs-input?session=<local_id>` |
| **Tencent WorkBuddy** | `~/.workbuddy/workbuddy.db` | Waiting for input after session activity → 🔴<br>Planning / working → 🟡<br>Completed → 🟢 | `workbuddy://chat/<id>` |

> 💡 **Claude Code Real-Time Approval Hook (Optional — Why only Claude has this?)**:
> - **Gemini (Antigravity)** and local **Codex** write approval/input-waiting states directly into their local SQLite/JSONL logs (and **Codex Cloud `☁️`** is read via macOS Accessibility), so no extra hook is needed.
> - **WorkBuddy** exposes conversation states in its local SQLite database.
> - **Claude Code** logs normal turns, questions (`AskUserQuestion`), and plan reviews (`ExitPlanMode`), but **does not flush `PermissionRequest` confirmation prompts to `~/.claude/projects/*/*.jsonl` until you click Allow or Deny** — reading logs alone cannot tell "still running" apart from "blocked on a permission dialog".
> - Fortunately, Claude Code provides an official local **Hooks API** (`PermissionRequest`, `Notification`, `Stop`). Clicking **"Enable Claude Real-Time Hook"** in the drawer footer or menu bar safely appends a purely local, non-intercepting, reversible hook to `~/.claude/settings.json` (preserving all existing settings) for instant Red alerts without silently modifying your config.
>
> ☁️ **Accessibility Permission (for Codex Cloud `☁️` & Exact Sidebar Jump)**: Codex local threads are monitored automatically from SQLite and rollout logs. Granting macOS Accessibility permission (click **"开启云端检测 / Enable Cloud Detection"** in the drawer footer) enables both **Codex Cloud (`☁️`)** status monitoring & jumping and **Gemini (Antigravity)** exact conversation jumping (clicking directly selects the matching sidebar conversation instead of only bringing the app to the front).

---

## 🆕 Recent Updates & Bug Fixes

- **Code review hardening (Hook isolation, UTF-8 tail, LRU memory & TTLs)**: Switched Claude Hook script to `python3 -I` isolated mode, fixed `idle_prompt`/generic notification overwrites, added `PostToolUse` + script cleanup on uninstall, fixed mid-UTF-8 Chinese truncation mojibake in `TailFileReader`, enforced a 24 MB LRU tail cache, added cache TTLs and single-instance launch protection.
- **Security hardening for Claude Hook (`~/.claude/settings.json`)**: Made `ClaudeHookManager` strictly fail-closed on malformed JSON or read errors (never silently overwriting `permissions.deny` or `env`), added UTF-8 BOM support, automatic `0600` backup, advisory file locking, POSIX `0600`/original permission preservation, and UI error feedback.
- **Fixed missing Red alert on Antigravity (Gemini) approvals & subagents**: Decoded `CascadeTrajectorySummary.waiting_steps` (protobuf field 8 in `raw_summary`) for both root conversations and active subagents (such as `webview_browser` / `run_command` approvals), so approvals immediately show Red.
- **Added subtle inner capsule housing in Notch mode**: Wrapped the 3 lights inside a refined `0.75pt` recessed capsule frame inside the matte-black notch wing for crisp visibility even when all lights are off or over dark menu bars.
- **Fixed lights going dark when AI apps idle or across Space switches**: Added read-only `?mode=ro&immutable=1` fallback when SQLite WAL checkpoints remove `-shm`/`-wal` (preventing `SQLITE_CANTOPEN`), retained the last good DB snapshot on transient read errors, and preserved Codex Cloud (`☁️`) snapshots when switching macOS Spaces.
- **Fixed clicking tasks not jumping to the exact conversation**: Added `AntigravityAccessibilityJumper` to click matching sidebar `AXLink` (`/c/<id>`) items in Antigravity, fixed Claude Code CLI UUID routing (`claude://resume?session=<uuid>`), and hardened Codex multi-window & truncated-title sidebar clicking.
- **Fixed background polling pauses (macOS App Nap)**: Disabled App Nap (`NSAppSleepDisabled` + `beginActivity`), added `250ms` AX IPC timeouts, and added instant refresh when switching apps or Spaces.
- **Fixed washed-out drawer over white/light screens**: Forced `.darkAqua` smoked-glass styling and higher-contrast labels/badges.
- **Added Codex Cloud (`☁️`) support & async prompt tracking**: Added Codex sidebar Accessibility detection for Cloud tasks, fixed `request_user_input_async` clearing Red too early, and renamed the Red filter to **待处理**.
- **Clarified Accessibility refresh on updates**: After pulling updates (`git pull`) and rebuilding, users must remove (`-`) and re-add (`+`) the app in Accessibility settings rather than toggling the switch off and on.

> Full version history: [CHANGELOG.md](./CHANGELOG.md#english)

---

## 🏗️ Architecture

```mermaid
flowchart LR
    A["AntigravityMonitor<br/>(SQLite + Transcript)"] --> S["StateStore<br/>(Baseline / Read State)"]
    B["CodexMonitor<br/>(SQLite + Adaptive Tail)"] --> S
    C["ClaudeMonitor<br/>(JSONL + Optional Hook)"] --> S
    W["WorkBuddyMonitor<br/>(SQLite)"] --> S
    S --> M["MonitorCoordinator<br/>(1.5s Background Poll)"]
    M --> UI["TrafficLightCapsuleView<br/>(Notch / Floating Pill)"]
    M --> D["TaskDrawerView<br/>(Grouped List + Manual Read)"]
    D -->|Click Task| J["AppJumper<br/>(Deep Link Jump)"]
```

---

## 🛠️ Quick Start

### Requirements
- macOS 14.0+
- Swift 5.9+ (Xcode or Xcode Command Line Tools)

### 1. Build & Package `.app`
```bash
git clone https://github.com/Wuyf5275/AITrafficLight.git
cd AITrafficLight
./scripts/build_app.sh
```
This builds the release binary and produces `build/AITrafficLight.app` (ad-hoc signed).

### 2. Install to `/Applications` & Launch
```bash
cp -R build/AITrafficLight.app /Applications/AITrafficLight.app
open /Applications/AITrafficLight.app
```
Use the menu bar icon to choose **Pin Left of Notch**, **Pin Right of Notch**, or **Free Floating**. The app remembers which side you used last.

### 3. Enable macOS Accessibility Permission (for Codex Cloud `☁️` & Antigravity Exact Jump)
If you want to monitor **Codex Cloud (`☁️`)** conversations and jump directly to exact sidebar conversations in **Codex Cloud** and **Gemini (Antigravity)**:
1. Open **System Settings → Privacy & Security → Accessibility** (or click **「● 开启云端检测 / Enable Cloud Detection」** in the drawer footer to jump straight to this settings pane).
2. Enable the toggle for **`AITrafficLight`** (if it is not listed yet, click **`+`** at the bottom-left and select `/Applications/AITrafficLight.app`).
3. **Updating (`git pull`) & rebuilding**: because ad-hoc code signatures change on every rebuild, macOS TCC stays bound to the old binary's signature hash. **Simply toggling the switch off and back on will NOT work** — you must select the old `AITrafficLight` entry, click **`-`** to remove it completely, and click **`+`** to re-add `/Applications/AITrafficLight.app`.

### 4. CLI Smoke Test & Unit Tests
```bash
# Inspect live reconciled tasks without launching the GUI
.build/release/AITrafficLight --dump-once

# Run unit tests (use `swift test` with Xcode; pass CommandLineTools Testing.framework rpaths if without Xcode)
swift test
```

---

## 🔒 Privacy & Security

- **100% Local**: No backend server, no outbound network requests, and zero telemetry.
- **Strictly Read-Only DB Access**: Antigravity and Codex SQLite databases are opened with `SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX` and `PRAGMA query_only = ON`.
- **Subagent Filtering**: Automatically excludes background subagents and child threads so only your top-level conversations appear.

---

## 📁 Project Structure

```text
AITrafficLight/
├── Package.swift
├── LICENSE
├── README.md
├── README.zh-CN.md
├── scripts/
│   └── build_app.sh
├── Sources/
│   ├── AITrafficLightCore/       # Core models, SQLite/Tail readers, monitors, StateStore, AppJumper
│   └── AITrafficLightApp/        # SwiftUI + AppKit panels, notch mode, task drawer, menu bar
└── Tests/
    └── AITrafficLightTests/      # Swift Testing unit tests
```

---

## 🤝 Contributing & Experimental Branch (`community`)

- **`main`**: Clean, stable release branch maintained by the repository owner.
- **`community`**: Open experimental branch for community features, themes/skins, and additional AI app integrations. Please target **`community`** when opening a Pull Request — see [CONTRIBUTING.md](./CONTRIBUTING.md#english) for details.

---

## 📄 License

[MIT License](./LICENSE)
