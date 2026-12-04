**English** | [简体中文](./README.zh-CN.md)

# 🚦 AITrafficLight

> A native macOS cross-app AI conversation status monitor — turn your background **Gemini (Antigravity)**, **Codex**, and **Claude Code** sessions into an always-visible traffic light beside your MacBook notch.

---

## ✨ Why AITrafficLight?

When you run several long-running AI conversations across different desktop apps at once, it is easy to lose track:

- You switch to another task and forget which background session finished, which is still running, and which is blocked waiting for approval or user input;
- Switching windows one by one to check progress breaks focus;
- Clicking into a finished chat once and getting pulled away often makes you forget to review the result.

**AITrafficLight** gives you an instant, zero-clutter traffic-light overview:

- 🔴 **Red (Needs Attention)**: An agent is waiting for command permission, plan confirmation, multi-choice selection, or user input (blinking alert with embedded count).
- 🟡 **Yellow (In Progress)**: Conversations actively thinking or running tools in the background (breathing glow with embedded count).
- 🟢 **Green (Unread)** marks completed tasks and, when enabled, requests that have reached the red light waiting time.

---

## 🚀 Key Features

- **MacBook Notch Dock + Free Floating Dual Modes**
  - **Notch Mode (Default)**: Seamlessly fuses onto the right side of the MacBook Pro physical notch (`32pt` tall) in matte black — **zero extra screen space consumed**.
  - **Floating Mode**: Frosted glass HUD capsule that can be dragged anywhere and remembers its position, with one-click reset to top-left.
- **High-Contrast Counts Inside Each Light**
  - Counts render directly centered inside each circular light (white on red, crisp dark text on yellow/green), never truncating.
- **Explicit Manual Read Clearing**
  - Clicking a task row jumps straight into the app **without** clearing its Green status, so you never lose track before reading the output. Only clicking **Mark Read** (or **Mark All Read**) clears the Green light, persisted across restarts.
  - Starts with a clean current-time baseline so historical conversations never flood Green on first launch.
- **Red Light Waiting Time**
  - Open **红灯等待时间** in the menu bar and enter a number of minutes. A pending request turns green when the wait reaches that duration and is labeled as timed out. It still needs input in the original app. Enter **0** (the default) to disable the transition.
- **Zero Premature Green Flashes**
  - Adaptive backward tail scanning (`64 KB → 16 MB`) for large Codex rollout logs, plus active-tool / commentary detection and a `3s` completion settle window so multi-step runs never flash Green mid-turn.
- **One-Click Deep Link Jump**
  - Opens the target desktop app directly via native URL schemes (`codex://threads/...`, `claude://code/...`, `antigravity://conversation/...`).
- **Lightweight & 100% Native**
  - Built with SwiftUI, AppKit, and system `SQLite3` — zero third-party dependencies, ~75–85 MB RAM, menu bar controls, and LaunchAgent auto-start support.

---

## 🧩 Supported Desktop Apps & Detection

| AI App | Local Read-Only Sources | State Signals | Jump Target |
| :--- | :--- | :--- | :--- |
| **Gemini (Antigravity)** | `~/.gemini/antigravity/conversation_summaries.db`<br>`~/.gemini/antigravity/brain/*/transcript.jsonl` | Running / pending tool calls → 🟡<br>`ask_question` / `WAITING` / `APPROVAL` → 🔴<br>Settled idle after turn → 🟢 | `antigravity://conversation/<id>` + activate app |
| **Codex Desktop** | `~/.codex/state_*.sqlite`<br>`~/.codex/sessions/**/rollout-*.jsonl`<br>Optional macOS Accessibility (`AXUIElement`) | `task_started` / tool calls / `commentary` → 🟡<br>`request_user_input*` / approval / Cloud sidebar `需要用户输入` → 🔴<br>Settled `task_complete` / Cloud completion → 🟢 | `codex://threads/<id>`<br>Direct sidebar AX click for Cloud (`☁️`) |
| **Claude Code Desktop** | `~/.claude/projects/*/*.jsonl`<br>Optional real-time hook stream | `UserPromptSubmit` / `tool_use` → 🟡<br>`PermissionRequest` / `AskUserQuestion` / `ExitPlanMode` → 🔴<br>`Stop` / `end_turn` → 🟢 | `claude://code/continue?session=<id>`<br>`claude://code/needs-input?session=<id>` |

> 💡 **Claude Code Real-Time Approval Hook (Optional)**: Click **"Enable Claude Real-Time Hook"** in the drawer footer or menu bar to safely append a non-destructive notification hook to `~/.claude/settings.json` (preserving all existing settings) for instant Red alerts on `PermissionRequest`.
>
> ☁️ **Codex Cloud (`☁️`) Support (Optional)**: Codex local threads are monitored automatically from SQLite and rollout logs. For **Codex Cloud (`☁️`)** threads (which run remotely without local rollout logs), click **"Enable Cloud Detection"** in the drawer footer or menu bar and grant macOS Accessibility permission — AITrafficLight will then read the Codex sidebar status (`Needs user input`, running, completed) and jump directly into Cloud threads on click.

---

## 🏗️ Architecture

```mermaid
flowchart LR
    A["AntigravityMonitor<br/>(SQLite + Transcript)"] --> S["StateStore<br/>(Baseline / Read State)"]
    B["CodexMonitor<br/>(SQLite + Adaptive Tail)"] --> S
    C["ClaudeMonitor<br/>(JSONL + Optional Hook)"] --> S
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
From the menu bar icon, you can toggle **Launch at Login** and switch between **Pin to Notch** and **Free Floating**.

### 3. Enable macOS Accessibility Permission (for Codex Cloud `☁️` & Direct Sidebar Jump)
If you want to monitor **Codex Cloud (`☁️`)** conversations and jump directly into Cloud threads from the drawer:
1. Open **System Settings → Privacy & Security → Accessibility** (or click **「● 开启云端检测 / Enable Cloud Detection」** in the drawer footer to jump straight to this settings pane).
2. Enable the toggle for **`AITrafficLight`** (if it is not listed yet, click **`+`** at the bottom-left and select `/Applications/AITrafficLight.app`).
3. **After rebuilding/re-signing locally**: because ad-hoc code signatures change on rebuild, macOS may require refreshing the permission — select the old `AITrafficLight` entry, click **`-`** to remove it, and click **`+`** to re-add `/Applications/AITrafficLight.app`.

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

## 📄 License

[MIT License](./LICENSE)
